// Tether for iPhone. Backups of what Tether keeps on this iPhone (Fit3Kit's TetherBackup): once a day into a
// folder the person picks in Files, whenever they ask, and restoring one. A backup is read back only after
// the whole file has been checked and its picture made again from its pixels. Nothing is uploaded: the file
// goes only into the folder the person picked, which iCloud Drive keeps in iCloud if the folder is there.
import Fit3Kit
import Foundation
import UIKit

@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    /// The folder's name as Files shows it; nil while daily backups are off.
    @Published private(set) var folderName: String?
    @Published private(set) var lastBackup: Date?
    /// What went wrong with the last backup, in words for the person; nil once one works.
    @Published private(set) var problem: String?
    /// A backup or a restore is under way.
    @Published private(set) var working = false

    /// Daily backups kept in the folder. Older ones Tether wrote are removed; no other file is touched.
    nonisolated static let keep = 7
    private static let bookmarkKey = "backup.folder"
    private static let nameKey = "backup.folderName"
    private static let lastKey = "backup.last"
    /// After a try, automatic backups wait this long before the next.
    private static let retryAfter: TimeInterval = 3600
    private var lastAttempt = Date.distantPast
    private var holdID = UIBackgroundTaskIdentifier.invalid

    private init() {
        let defaults = UserDefaults.standard
        if defaults.data(forKey: Self.bookmarkKey) != nil {
            folderName = defaults.string(forKey: Self.nameKey) ?? "your folder"
        }
        let last = defaults.double(forKey: Self.lastKey)
        lastBackup = last > 0 ? Date(timeIntervalSince1970: last) : nil
    }

    var isOn: Bool { folderName != nil }

    /// "today at 07:12", "yesterday at 21:30", "on Sat 19 Dec at 07:12".
    static func when(_ date: Date) -> String {
        let day = Format.dayTitle(date)
        let time = date.formatted(date: .omitted, time: .shortened)
        return day == "Today" || day == "Yesterday" ? "\(day.lowercased()) at \(time)" : "on \(day) at \(time)"
    }

    /// The Help and data row's line.
    var summary: String {
        guard let folderName else { return "Keep a copy of your data in Files, to put back on a new iPhone." }
        if problem != nil { return "The last backup didn't work. Open Backup to fix it." }
        guard let lastBackup else { return "Each day to \(folderName)." }
        return "Each day to \(folderName). The last one was \(Self.when(lastBackup))."
    }

    // MARK: The folder

    /// Uses a folder picked in Files for the daily backups, and backs up into it straight away.
    func useFolder(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            let name = (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            UserDefaults.standard.set(name, forKey: Self.nameKey)
            folderName = name
            problem = nil
            Logbook.shared.add("backup: daily backups go to \(name)")
        } catch {
            problem = "Tether can't keep using that folder. Choose another one."
            Logbook.shared.add("backup: couldn't keep the folder (\(Self.describe(error)))")
            return
        }
        await backUpNow()
    }

    /// Stops the daily backups. The backups already in the folder stay.
    func stop() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.nameKey)
        folderName = nil
        problem = nil
        Logbook.shared.add("backup: daily backups stopped")
    }

    // MARK: Backing up

    /// Backs up when daily backups are on and there isn't one from today yet. Runs when Tether comes to the
    /// front and after each sync, at most once an hour.
    func runIfDue(now: Date = Date()) {
        guard isOn, !working, now.timeIntervalSince(lastAttempt) > Self.retryAfter else { return }
        if let lastBackup, Calendar.current.isDate(lastBackup, inSameDayAs: now) { return }
        Task { await backUpNow(automatic: true) }
    }

    /// Writes today's backup into the folder, in place of an earlier one from today, then removes Tether's daily
    /// backups beyond the newest 7. True when it's written.
    @discardableResult
    func backUpNow(automatic: Bool = false) async -> Bool {
        guard !working, let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return false }
        let store = BandManager.shared.store
        guard store.reloadIfNeeded() else {
            // Until the first unlock after a restart the health file can't be read.
            if !automatic { problem = "Unlock your iPhone, then back up again." }
            return false
        }
        working = true
        lastAttempt = Date()
        beginHold()
        defer {
            working = false
            endHold()
        }
        let now = Date()
        let parcel = BackupCarrier(makeBackup(store, now: now))
        let name = TetherBackup.fileName(day: TetherBackup.day(now))
        let result = await Task.detached(priority: .utility) {
            Self.write(parcel.value, named: name, bookmark: bookmark, prune: true)
        }.value
        if let fresh = result.freshBookmark { UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey) }
        guard let failure = result.failure else {
            lastBackup = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastKey)
            problem = nil
            return true
        }
        problem = failure == .unreachable
            ? "Tether can't reach \(folderName ?? "the folder") any more. Choose the folder again."
            : "Tether couldn't write to \(folderName ?? "the folder"). Check there's space, or choose another folder."
        return false
    }

    /// What a backup holds now: the health data, the profile, the goals and the picture.
    private func makeBackup(_ store: HealthStore, now: Date) -> TetherBackup {
        let defaults = UserDefaults.standard
        func goal(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            let value = defaults.object(forKey: key) as? Int ?? fallback
            return min(max(value, range.lowerBound), range.upperBound)
        }
        let goals = ActivityGoals(steps: goal("goal.steps", 6000, GoalCodec.stepsRange),
                                  activeMinutes: goal("goal.activeMinutes", 90, GoalCodec.activeMinutesRange),
                                  calories: goal("goal.calories", 500, GoalCodec.caloriesRange))
        // Only a picture a backup may hold: a JPEG under the size limit, as Tether saves it.
        let photo = ProfileStore.photoURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { $0.count <= TetherBackup.maxPhotoBytes && $0.starts(with: [0xFF, 0xD8, 0xFF]) ? $0 : nil }
        return TetherBackup(created: now, app: "build \(UpdateCheck.installedBuild)", health: store.backupHealth(now: now),
                            profile: ProfileStore.shared.profile, goals: goals, photo: photo)
    }

    private enum WriteFailure: Sendable {
        case unreachable, unwritable
    }

    private struct WriteResult: Sendable {
        var failure: WriteFailure?
        /// A new bookmark when the old one went stale, as when the folder moved.
        var freshBookmark: Data?
    }

    /// Encodes the backup and writes it into the bookmarked folder, coordinated with Files, then removes the
    /// daily backups beyond the newest 7 when `prune` is set.
    nonisolated private static func write(_ backup: TetherBackup, named name: String, bookmark: Data,
                                          prune: Bool) -> WriteResult {
        let raw: Data
        do {
            raw = try backup.encoded()
        } catch {
            Logbook.shared.add("backup: \(name) couldn't be encoded (\(describe(error)))")
            return WriteResult(failure: .unwritable)
        }
        // A backup Tether can't read back would be a bug in Tether: say so in the log, and write it anyway.
        do {
            _ = try TetherBackup.decode(raw, now: Date())
        } catch {
            Logbook.shared.add("backup: \(name) wouldn't restore (\(detail(error)))")
        }
        var stale = false
        let folder: URL
        do {
            folder = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            Logbook.shared.add("backup: the folder can't be found (\(describe(error)))")
            return WriteResult(failure: .unreachable)
        }
        guard folder.startAccessingSecurityScopedResource() else {
            Logbook.shared.add("backup: no access to the folder")
            return WriteResult(failure: .unreachable)
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        var fresh: Data?
        if stale {
            fresh = try? folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                             relativeTo: nil)
        }
        let target = folder.appendingPathComponent(name)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { url in
            do {
                try raw.write(to: url, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let error = coordinationError ?? writeError {
            Logbook.shared.add("backup: couldn't write \(name) (\(describe(error)))")
            return WriteResult(failure: .unwritable, freshBookmark: fresh)
        }
        Logbook.shared.add("backup: wrote \(name), \(raw.count / 1024) KB")
        if prune { removeOutdated(in: folder) }
        return WriteResult(failure: nil, freshBookmark: fresh)
    }

    /// Removes Tether's daily backups beyond the newest 7. Files of any other name stay.
    nonisolated private static func removeOutdated(in folder: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in TetherBackup.outdated(names, keep: keep) {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(name), options: .forDeleting,
                                           error: &error) { url in
                try? FileManager.default.removeItem(at: url)
            }
            Logbook.shared.add(error == nil ? "backup: removed \(name)" : "backup: couldn't remove \(name)")
        }
    }

    // MARK: Restoring

    /// A backup file the person picked: checked in full, with its picture made again from its pixels, or why
    /// it was refused. Nothing on the iPhone changes yet.
    enum Opened {
        case ready(TetherBackup)
        case refused(String)
    }

    func open(_ url: URL) async -> Opened {
        await Task.detached(priority: .userInitiated) { BackupCarrier(Self.read(url)) }.value.value
    }

    nonisolated private static func read(_ url: URL) -> Opened {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var raw: Data?
        var size = 0
        var coordinationError: NSError?
        var readError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= TetherBackup.maxBytes else { return }
            do {
                raw = try Data(contentsOf: url)
            } catch {
                readError = error
            }
        }
        guard size <= TetherBackup.maxBytes else {
            Logbook.shared.add("backup: refused a file of \(size / 1024) KB")
            return .refused(TetherBackup.Problem.tooLarge.message)
        }
        guard let raw else {
            Logbook.shared.add("backup: couldn't read the file (\((coordinationError ?? readError).map(describe) ?? "empty"))")
            return .refused("Tether couldn't open that file. If it's in iCloud Drive, wait for it to download, then try again.")
        }
        var backup: TetherBackup
        do {
            backup = try TetherBackup.decode(raw, now: Date())
        } catch {
            Logbook.shared.add("backup: refused a file (\(detail(error)))")
            return .refused((error as? TetherBackup.Problem)?.message ?? TetherBackup.Problem.notABackup.message)
        }
        if let photo = backup.photo {
            // Made again from its pixels, the same way as a picture chosen in Photos.
            guard let fresh = ProfileStore.prepare(photo) else {
                Logbook.shared.add("backup: refused a file (its picture doesn't open)")
                return .refused("This backup's picture isn't one Tether can use, so Tether didn't use the backup.")
            }
            backup.photo = fresh
        }
        Logbook.shared.add("backup: opened a backup made by \(backup.app)")
        return .ready(backup)
    }

    /// Puts a checked backup's health data, profile, goals and picture in place of what's on this iPhone. With
    /// daily backups on and data here, what's here goes into the folder first. Returns what to tell the person.
    func restore(_ backup: TetherBackup) async -> String {
        guard !working else { return "Tether is busy with a backup. Try again in a moment." }
        let store = BandManager.shared.store
        guard store.reloadIfNeeded() else { return "Unlock your iPhone, then restore again." }
        working = true
        beginHold()
        defer {
            working = false
            endHold()
        }
        let now = Date()
        let hasData = !store.backupHealth(now: now).isEmpty || !ProfileStore.shared.profile.isEmpty
        if hasData, let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) {
            let parcel = BackupCarrier(makeBackup(store, now: now))
            let name = TetherBackup.beforeRestoringName(day: TetherBackup.day(now))
            let result = await Task.detached(priority: .userInitiated) {
                Self.write(parcel.value, named: name, bookmark: bookmark, prune: false)
            }.value
            guard result.failure == nil else {
                return "Tether couldn't first save what's on this iPhone to \(folderName ?? "the folder"), so nothing "
                    + "changed. Choose the folder again, or stop daily backups, then restore."
            }
        }
        guard store.restore(backup.health, now: now) else {
            Logbook.shared.add("backup: couldn't write the restored health data (\(store.lastError ?? "unknown"))")
            return "Tether couldn't write the health data, so nothing changed. Unlock your iPhone and try again."
        }
        ProfileStore.shared.profile = backup.profile
        let defaults = UserDefaults.standard
        defaults.set(backup.goals.steps, forKey: "goal.steps")
        defaults.set(backup.goals.activeMinutes, forKey: "goal.activeMinutes")
        defaults.set(backup.goals.calories, forKey: "goal.calories")
        GoalSync.shared.changed()
        if let photo = backup.photo {
            _ = await ProfileStore.shared.setPhoto(photo)
        } else {
            ProfileStore.shared.removePhoto()
        }
        BandManager.shared.dataReplaced()
        Logbook.shared.add("backup: restored the backup made by \(backup.app)")
        return "Restored the backup from \(Self.when(backup.created))."
    }

    // MARK: Helpers

    /// Asks iOS for a little time to finish if Tether goes to the background meanwhile.
    private func beginHold() {
        guard holdID == .invalid else { return }
        holdID = UIApplication.shared.beginBackgroundTask(withName: "Tether backup") { [weak self] in
            MainActor.assumeIsolated { () -> Void in self?.endHold() }
        }
    }

    private func endHold() {
        guard holdID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(holdID)
        holdID = .invalid
    }

    nonisolated static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    /// A refusal's reason, for the log.
    nonisolated static func detail(_ error: Error) -> String {
        switch error as? TetherBackup.Problem {
        case .damaged(let why)?: return why
        case .tooLarge?: return "too large"
        case .notABackup?: return "not a backup"
        case .newerVersion?: return "from a newer Tether"
        case nil: return describe(error)
        }
    }
}

/// Carries a value that isn't Sendable into or out of a background task. Each one is handed over once and
/// never touched from two places at a time.
private final class BackupCarrier<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}
