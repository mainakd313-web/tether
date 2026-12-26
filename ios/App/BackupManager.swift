// Tether for iPhone. Backups of what Tether keeps on this iPhone (Fit3Kit's TetherBackup): once a day into a
// folder the person picks in Files, again after a night or a workout, whenever they ask, and restoring one. A
// backup that may be the only copy of older data is never written over (`TetherBackup.earlier`) or removed
// (`TetherBackup.clearing`). One is read back only after the whole file has been checked and its picture made again
// from its pixels. Nothing is uploaded: the file goes only into the folder the person picked, which iCloud Drive
// keeps in iCloud if the folder is there.
import Fit3Kit
import Foundation
import UIKit

@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    /// The folder's name as Files shows it; nil while daily backups are off.
    @Published private(set) var folderName: String?
    /// When the last backup in this folder was made.
    @Published private(set) var lastBackup: Date?
    /// When the backups were made that were in the folder before and have data this iPhone lacks, the one with the most
    /// first. The names of their files end in "earlier". Restoring one takes it off the list.
    @Published private(set) var earlier: [Date] = []
    /// What went wrong with the last backup, in words for the person; nil once one works.
    @Published private(set) var problem: String?
    /// A backup or a restore is under way.
    @Published private(set) var working = false

    /// Daily backups kept in the folder. Older ones Tether wrote are removed; no other file is touched.
    nonisolated static let keep = 7
    private static let bookmarkKey = "backup.folder"
    private static let nameKey = "backup.folderName"
    private static let lastKey = "backup.last"
    /// The end of the newest sleep or workout that the last backup holds, Unix ms.
    private static let heldKey = "backup.held"
    private static let earlierKey = "backup.earlier"
    private var lastAttempt: Date?
    private var holdID = UIBackgroundTaskIdentifier.invalid

    private init() {
        let defaults = UserDefaults.standard
        if defaults.data(forKey: Self.bookmarkKey) != nil {
            folderName = defaults.string(forKey: Self.nameKey) ?? "your folder"
        }
        earlier = (defaults.array(forKey: Self.earlierKey) as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }
        let last = defaults.double(forKey: Self.lastKey)
        lastBackup = last > 0 ? Date(timeIntervalSince1970: last) : nil
        if let way = SimStart.env["SIM_BACKUP"] {   // branch sim only
            folderName = "Tether backups"
            lastBackup = Date().addingTimeInterval(-9_000)
            if way == "earlier" { earlier = [Date().addingTimeInterval(-86_400 * 40), Date().addingTimeInterval(-86_400 * 400)] }
            if way == "failed" { problem = "The folder can't be found. Choose it again." }
        }
    }

    var isOn: Bool { folderName != nil }

    /// "today at 07:12", "yesterday at 21:30", "on Sat 19 Dec at 07:12", and with the year when it's another one.
    static func when(_ date: Date) -> String {
        let day = Format.dayTitle(date)
        let time = date.formatted(date: .omitted, time: .shortened)
        if day == "Today" || day == "Yesterday" { return "\(day.lowercased()) at \(time)" }
        if Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) { return "on \(day) at \(time)" }
        return "on \(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())) at \(time)"
    }

    /// The Help and data row's line.
    var summary: String {
        guard let folderName else { return "Keep a copy of your data in Files, to put back on a new iPhone." }
        if problem != nil { return "The last backup didn't work. Open Backup to fix it." }
        guard let lastBackup else { return "Each day to \(folderName)." }
        return "Each day to \(folderName). The last one was \(Self.when(lastBackup))."
            + (earlier.isEmpty ? "" : " An earlier one there has data this iPhone doesn't have.")
    }

    // MARK: The folder

    /// Uses a folder picked in Files for the daily backups, and backs up into it straight away, once a backup that's
    /// under way has ended. True when the new one is written.
    @discardableResult
    func useFolder(_ url: URL) async -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        while working {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
        }
        let own = lastBackup
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            let name = (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
            // The last backup went into the folder used until now: until one is written here, there's none.
            remember(last: nil, held: nil, earlier: [])
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            UserDefaults.standard.set(name, forKey: Self.nameKey)
            folderName = name
            problem = nil
            Logbook.shared.add("backup: a folder for daily backups was chosen")
        } catch {
            problem = "Tether can't keep using that folder. Choose another one."
            Logbook.shared.add("backup: couldn't keep the folder (\(Self.describe(error)))")
            return false
        }
        return await backUpNow(own: own)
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

    /// Backs up when daily backups are on and one is due (`TetherBackup.isDue`): the day's first, or one more after a
    /// night or a workout. Runs when Tether comes to the front and after each sync.
    func runIfDue(now: Date = Date()) {
        let held = (UserDefaults.standard.object(forKey: Self.heldKey) as? NSNumber)?.int64Value
        guard isOn, !working,
              TetherBackup.isDue(now: now, last: lastBackup, tried: lastAttempt, held: held,
                                 newest: BandManager.shared.store.newestSleepOrWorkoutEnd) else { return }
        Task { await backUpNow(automatic: true) }
    }

    /// Writes today's backup into the folder, in place of an earlier one from today, then removes Tether's daily
    /// backups beyond the newest 7. A backup from before that may be the only copy of older data is copied to a name
    /// of its own first. True when it's written; false without a `problem` when there's nothing to back up yet.
    /// `own` is when this install made its last backup, for a folder that has just been chosen: it may be in there.
    @discardableResult
    func backUpNow(automatic: Bool = false, own: Date? = nil) async -> Bool {
        guard !working, let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return false }
        let store = BandManager.shared.store
        guard store.reloadIfNeeded() else {
            // Until the first unlock after a restart the health file can't be read.
            if !automatic { problem = "Unlock your iPhone, then back up again." }
            return false
        }
        let now = Date()
        let backup = makeBackup(store, now: now)
        guard !backup.isEmpty else { return false }
        working = true
        lastAttempt = now
        beginHold()
        defer {
            working = false
            endHold()
        }
        let newest = store.newestSleepOrWorkoutEnd, beganAfresh = store.beganAfresh
        let mustKeep = TetherBackup.mustKeepEarlier(last: lastBackup, beganAfresh: beganAfresh)
        let target = Target.daily(TetherBackup.day(now),
                                  before: mustKeep ? Before(own: own ?? lastBackup, beganAfresh: beganAfresh) : nil)
        let parcel = BackupCarrier(backup)
        let result = await Task.detached(priority: .utility) {
            Self.write(parcel.value, to: target, bookmark: bookmark)
        }.value
        renew(bookmark, with: result.freshBookmark)
        guard let failure = result.failure else {
            remember(last: now, held: newest, earlier: result.earlier ?? earlier)
            problem = nil
            return true
        }
        // Without a folder, daily backups were stopped meanwhile.
        guard let folderName else { return false }
        switch failure {
        case .unreachable:
            problem = "Tether can't reach \(folderName) any more. Choose the folder again."
        case .unwritable:
            problem = "Tether couldn't write to \(folderName). Check there's space, or choose another folder."
        case .unreadable:
            problem = "Tether can't read back the backup it just made, so all the older ones in \(folderName) stay. "
                + "To have this repaired, open Help and data, then Log, and share the log."
        case .earlierNotKept:
            problem = "Tether couldn't make sure the backups already in \(folderName) are kept, so it wrote nothing. "
                + "Check that you're online and there's space, then back up again, or choose another folder."
        }
        return false
    }

    /// Keeps the notes about the folder in use, on screen and for the next launch.
    private func remember(last: Date?, held: Int64?, earlier: [Date]) {
        let defaults = UserDefaults.standard
        lastBackup = last
        defaults.set(last?.timeIntervalSince1970, forKey: Self.lastKey)
        defaults.set(held.map { NSNumber(value: $0) }, forKey: Self.heldKey)
        remember(earlier: earlier)
    }

    private func remember(earlier dates: [Date]) {
        earlier = dates
        UserDefaults.standard.set(dates.map(\.timeIntervalSince1970), forKey: Self.earlierKey)
    }

    /// A fresh bookmark takes the stale one's place, unless daily backups were stopped meanwhile.
    private func renew(_ bookmark: Data, with fresh: Data?) {
        guard let fresh, UserDefaults.standard.data(forKey: Self.bookmarkKey) == bookmark else { return }
        UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey)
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

    /// Which file in the folder a backup goes into.
    private enum Target: Sendable {
        /// The one of this day ("YYYY-MM-DD"), in place of an earlier one from then. With `before`, the backups that
        /// may be the only copy of older data are copied first.
        case daily(String, before: Before?)
        /// One of its own, for what was here before a restore at this time.
        case beforeRestoring(Date)
    }

    /// What `TetherBackup.earlier` has to know to pick the backups to copy.
    private struct Before: Sendable {
        let own: Date?
        let beganAfresh: Int64?
    }

    private enum WriteFailure: Sendable {
        case unreachable, unwritable, unreadable, earlierNotKept
    }

    private struct WriteResult: Sendable {
        var failure: WriteFailure?
        /// A new bookmark when the old one went stale, as when the folder moved.
        var freshBookmark: Data?
        /// When the earlier backups were made that have data this iPhone lacks; nil when the ones known stay.
        var earlier: [Date]?
    }

    /// Encodes the backup and writes it into the bookmarked folder, coordinated with Files. A daily one then removes
    /// the daily ones beyond the newest 7, once what only they have is kept.
    nonisolated private static func write(_ backup: TetherBackup, to target: Target, bookmark: Data) -> WriteResult {
        var name: String
        switch target {
        case .daily(let day, _): name = TetherBackup.fileName(day: day)
        case .beforeRestoring(let time): name = TetherBackup.beforeRestoringName(time)
        }
        let raw: Data
        do {
            raw = try backup.encoded()
        } catch {
            Logbook.shared.add("backup: \(name) couldn't be encoded (\(describe(error)))")
            return WriteResult(failure: .unwritable)
        }
        // A backup Tether can't read back would be a bug in Tether. It is written anyway, for a build that can read it, but
        // no other backup makes room for it: they may be the only ones that can be restored.
        var isReadable = true
        do {
            _ = try TetherBackup.decode(raw, now: Date())
        } catch {
            isReadable = false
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
        // A deleted folder is still found, in Recently Deleted, but goes for good after a while.
        guard !folder.pathComponents.contains(".Trash"), folder.startAccessingSecurityScopedResource() else {
            Logbook.shared.add("backup: no access to the folder")
            return WriteResult(failure: .unreachable)
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        var fresh: Data?
        if stale {
            fresh = try? folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                             relativeTo: nil)
        }
        var missing: [Date]?
        switch target {
        case .daily where !isReadable:
            if let today = contents(of: name, in: folder), (try? TetherBackup.decode(today, now: Date())) != nil {
                return WriteResult(failure: .unreadable, freshBookmark: fresh)
            }
        case .daily(_, let before):
            guard let before else { break }
            guard let files = fileNames(in: folder),
                  let earlier = TetherBackup.earlier(in: files, than: backup, own: before.own,
                                                     beganAfresh: before.beganAfresh, now: Date(),
                                                     read: { contents(of: $0, in: folder) }) else {
                Logbook.shared.add("backup: couldn't read the backups in the folder")
                return WriteResult(failure: .earlierNotKept, freshBookmark: fresh)
            }
            guard put(earlier, in: folder) else { return WriteResult(failure: .earlierNotKept, freshBookmark: fresh) }
            missing = earlier.missing
        case .beforeRestoring:
            name = TetherBackup.freeName(name, in: fileNames(in: folder) ?? [])
        }
        if let error = put(raw, as: name, in: folder) {
            Logbook.shared.add("backup: couldn't write \(name) (\(describe(error)))")
            return WriteResult(failure: .unwritable, freshBookmark: fresh)
        }
        Logbook.shared.add("backup: wrote \(name), \(raw.count / 1024) KB")
        if case .daily(let day, _) = target {
            guard isReadable else { return WriteResult(failure: .unreadable, freshBookmark: fresh) }
            missing = removeOutdated(in: folder, today: day, beside: backup) ?? missing
        }
        return WriteResult(failure: nil, freshBookmark: fresh, earlier: missing)
    }

    /// The names of the files in the folder. On a new iPhone, Files may first have to fetch the list from iCloud Drive.
    /// Nil when it can't be read, so that a folder never passes for an empty one.
    nonisolated private static func fileNames(in folder: URL) -> [String]? {
        var names: [String]?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [], error: &coordinationError) { url in
            names = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        }
        return names
    }

    /// Writes a file into the folder. Nil when that worked, or else what went wrong.
    nonisolated private static func put(_ raw: Data, as name: String, in folder: URL) -> Error? {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(name), options: .forReplacing,
                                       error: &coordinationError) { url in
            do {
                try raw.write(to: url, options: .atomic)
            } catch {
                writeError = error
            }
        }
        return coordinationError ?? writeError
    }

    /// Writes the copies of backups from before. False when one can't be written.
    nonisolated private static func put(_ earlier: TetherBackup.Earlier, in folder: URL) -> Bool {
        for copy in earlier.copies {
            if let error = put(copy.contents, as: copy.name, in: folder) {
                Logbook.shared.add("backup: couldn't write \(copy.name) (\(describe(error)))")
                return false
            }
            Logbook.shared.add("backup: kept \(copy.name)")
        }
        return true
    }

    /// A file's contents, which Files first fetches from iCloud Drive when they aren't on the iPhone. Empty for a file
    /// too large to be a backup, nil when it can't be read.
    nonisolated private static func contents(of name: String, in folder: URL) -> Data? {
        var raw: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder.appendingPathComponent(name), options: [],
                                       error: &coordinationError) { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > TetherBackup.maxBytes { raw = Data() } else { raw = try? Data(contentsOf: url) }
        }
        return raw
    }

    /// Removes Tether's daily backups beyond the newest 7, once what `new` lacks of them is kept under other names
    /// (`TetherBackup.clearing`). Files of any other name stay. Returns when the backups were made that have it, or nil
    /// when `new` lacks nothing.
    nonisolated private static func removeOutdated(in folder: URL, today: String, beside new: TetherBackup) -> [Date]? {
        let outdated = TetherBackup.clearing(fileNames(in: folder) ?? [], keep: keep, today: today, beside: new,
                                             now: Date(), read: { contents(of: $0, in: folder) })
        if let earlier = outdated.earlier, !put(earlier, in: folder) { return nil }
        for name in outdated.remove {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(name), options: .forDeleting,
                                           error: &error) { url in
                try? FileManager.default.removeItem(at: url)
            }
            Logbook.shared.add(error == nil ? "backup: removed \(name)" : "backup: couldn't remove \(name)")
        }
        return outdated.earlier?.missing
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

    /// Adds a checked backup's health data to what's on this iPhone, and puts its profile, goals and picture in place
    /// of the ones here. With daily backups on and data here, what's here goes into the folder first. Returns what to
    /// tell the person.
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
        let here = makeBackup(store, now: now)
        if !here.isEmpty, let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) {
            let parcel = BackupCarrier(here)
            let result = await Task.detached(priority: .userInitiated) {
                Self.write(parcel.value, to: .beforeRestoring(now), bookmark: bookmark)
            }.value
            renew(bookmark, with: result.freshBookmark)
            guard result.failure == nil else {
                return "Tether couldn't first save what's on this iPhone to \(folderName ?? "the folder"), so nothing "
                    + "changed. Check there's space, choose the folder again or stop daily backups, then restore."
            }
        }
        guard store.restore(backup.health, now: now) else {
            Logbook.shared.add("backup: couldn't write the restored health data (\(store.lastError ?? "unknown"))")
            return "Tether couldn't save the health data, so nothing changed. Check there's space on your iPhone, "
                + "then restore again."
        }
        ProfileStore.shared.profile = backup.profile
        let defaults = UserDefaults.standard
        defaults.set(backup.goals.steps, forKey: "goal.steps")
        defaults.set(backup.goals.activeMinutes, forKey: "goal.activeMinutes")
        defaults.set(backup.goals.calories, forKey: "goal.calories")
        GoalSync.shared.changed()
        // Before the wait for the picture: a sync that ends during it must know that the data was replaced.
        BandManager.shared.dataReplaced()
        remember(earlier: earlier.filter { abs($0.timeIntervalSince(backup.created)) > 1 })
        var pictured = true
        if let photo = backup.photo {
            pictured = await ProfileStore.shared.setPhoto(photo)
        } else {
            ProfileStore.shared.removePhoto()
        }
        Logbook.shared.add("backup: restored the backup made by \(backup.app)"
            + (pictured ? "" : ", without its picture"))
        return "Restored the backup made \(Self.when(backup.created))."
            + (pictured ? "" : " Its picture couldn't be saved.")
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
