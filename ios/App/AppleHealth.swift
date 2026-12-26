// Tether for iPhone. Copies the band's steps, distance, active calories, heart rate, blood oxygen, sleep and
// workouts into Apple Health after each sync, when the person turns it on and this install may. What goes in, what
// comes out again and how far back is worked out by Fit3Kit's AppleHealthPlan.
//
// Apple Health needs the HealthKit entitlement, which comes from the provisioning profile siboot signs with. siboot
// asks for it only when its Tools › Entitlements switch is on for Tether's app ID, and Tether is installed again
// after that. Without it, Tether never calls HealthKit and offers the one tap that has siboot do both
// (UpdateInstaller), then asks for Apple Health's permission by itself when Tether opens again. When an install
// without it follows one that copied, a notification says once that copying has stopped.
//
// Every sample carries a sync identifier and a version (when it was written): a sample written again replaces
// the earlier one with the same identifier rather than adding a second, so sending a stretch of time again never
// counts it twice. A sleep is written again only when it changed; a workout only once.
import Foundation
import Fit3Kit
import HealthKit
import UIKit

@MainActor
final class AppleHealth: ObservableObject {
    static let shared = AppleHealth()

    enum Status: Equatable {
        /// This device has no Apple Health.
        case unavailable
        /// This install has no Apple Health permission: siboot didn't ask for it.
        case needsSiboot
        case off
        case on
    }

    /// What the person chose. Saved as it changes.
    @Published private var setting: AppleHealthPlan.Setting {
        didSet {
            defaults.set(setting.on, forKey: Self.onKey)
            defaults.set(setting.wanted, forKey: Self.wantedKey)
        }
    }
    @Published private(set) var lastExport: Date?
    @Published private(set) var problem: String?
    @Published private(set) var working = false
    /// The kinds of data Apple Health doesn't let Tether write, as the page names them.
    @Published private(set) var switchedOff: [String] = []
    /// Ids of the workouts of the last 30 days that Apple Health doesn't take.
    @Published private(set) var leftOut: [String]
    /// A sync finished while a copy was running: copy again once it's done.
    private var again = false
    /// Tether has started and not copied yet.
    private var isFirst = true
    /// A backup was restored while a copy ran. How far that copy came doesn't count: the next one starts over.
    private var startsOver = false
    /// Keeps iOS from suspending Tether in the middle of a copy.
    private var holdID = UIBackgroundTaskIdentifier.invalid
    /// Shows the Apple Health page over the app (ContentView): when an install that may use Apple Health opens while
    /// Turn on Apple Health is still waiting, and when one that may not does.
    @Published var showSheet = false
    /// Why this install still may not use Apple Health, until the next try.
    @Published private(set) var setupStopped: String?

    private let defaults = UserDefaults.standard
    private lazy var health = HKHealthStore()
    private static let onKey = "appleHealth.on"
    /// Turn on Apple Health was tapped: Tether asks for permission by itself once an install may use it.
    private static let wantedKey = "appleHealth.wanted"
    private static let lastKey = "appleHealth.last"
    /// Data before this moment (ms since 1970), less an hour, is in Apple Health already (AppleHealthPlan.mark).
    private static let throughKey = "appleHealth.through"
    /// The kinds of data Apple Health allowed at the last copy.
    private static let allowedKey = "appleHealth.allowed"
    /// The version of the samples the last copy wrote: when it began (ms since 1970).
    private static let versionKey = "appleHealth.version"
    /// Ids of the workouts already written or left out.
    private static let workoutsKey = "appleHealth.workouts2"
    /// The workouts that didn't go in yet, by id: since when Tether has tried (ms since 1970).
    private static let failingKey = "appleHealth.workoutFails"
    private static let leftOutKey = "appleHealth.leftOut"
    /// The stretches of sleep in Apple Health (AppleHealthPlan.SleepCopy), and since when they have their names.
    private static let stretchesKey = "appleHealth.stretches"
    private static let stretchesSinceKey = "appleHealth.stretchesSince"
    /// The install that the last notification that copying has stopped was about.
    private static let stoppedForKey = "appleHealth.stoppedFor"
    /// What builds up to 41 had written: the sleep by day, and workouts without their pauses.
    private static let earlierSleepKey = "appleHealth.sleep"
    private static let earlierWorkoutsKey = "appleHealth.workouts"

    /// The provisioning profile this install was signed with grants Apple Health. True without a profile (the
    /// simulator), where HealthKit itself says what's missing.
    nonisolated static let entitled: Bool = {
        // Branch sim only: an install with or without Apple Health's permission.
        if let way = SimStart.env["SIM_HEALTH"] { return way == "on" || way == "off" }
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.upperBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil),
              let profile = plist as? [String: Any] else { return true }
        let entitlements = profile["Entitlements"] as? [String: Any]
        return entitlements?["com.apple.developer.healthkit"] as? Bool == true
    }()

    init() {
        let defaults = UserDefaults.standard
        lastExport = defaults.object(forKey: Self.lastKey) as? Date
        // Only builds up to 41 keep that note. When one was installed again in between, it has written the workouts with
        // their pauses once more, so they go in again.
        if defaults.object(forKey: Self.earlierWorkoutsKey) != nil {
            for key in [Self.earlierWorkoutsKey, Self.workoutsKey, Self.failingKey, Self.leftOutKey] {
                defaults.removeObject(forKey: key)
            }
        }
        leftOut = defaults.stringArray(forKey: Self.leftOutKey) ?? []
        setting = AppleHealthPlan.Setting(on: defaults.bool(forKey: Self.onKey),
                                          wanted: defaults.bool(forKey: Self.wantedKey), allowed: Self.entitled)
        // A wish that has come true is over.
        defaults.set(setting.wanted, forKey: Self.wantedKey)
    }

    var status: Status {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        guard setting.allowed else { return .needsSiboot }
        return setting.on ? .on : .off
    }

    /// Copying is on, but this install may not use Apple Health: nothing is copied until one that may follows it.
    var stopped: Bool { status == .needsSiboot && setting.stopped }

    /// One line for the log at launch: whether this install may use Apple Health. After siboot installs
    /// Tether again, the next launch says whether HealthKit came with it.
    static func launchNote() -> String {
        guard HKHealthStore.isHealthDataAvailable() else { return "apple health: not on this device" }
        let isOn = UserDefaults.standard.bool(forKey: onKey)
        guard entitled else {
            return "apple health: this install has no HealthKit permission" + (isOn ? ", so copying has stopped" : "")
        }
        return "apple health: this install has HealthKit, copying " + (isOn ? "is on" : "is off")
    }

    /// What Tether copies: Apple Health's type, and its name on the page.
    private static let kinds: [(type: HKSampleType, name: String)] = [
        (type: HKQuantityType(.stepCount), name: "steps"),
        (type: HKQuantityType(.distanceWalkingRunning), name: "distance"),
        (type: HKQuantityType(.activeEnergyBurned), name: "active calories"),
        (type: HKQuantityType(.heartRate), name: "heart rate"),
        (type: HKQuantityType(.oxygenSaturation), name: "blood oxygen"),
        (type: HKCategoryType(.sleepAnalysis), name: "sleep"),
        (type: HKObjectType.workoutType(), name: "workouts"),
    ]
    static var kindNames: [String] { kinds.map { $0.name } }
    private static var shareTypes: Set<HKSampleType> { Set(kinds.map { $0.type }) }

    private static let allowHint = "Apple Health doesn't let Tether write anything. In the Health app, tap your picture, then Apps, then Tether, and turn the data on."

    /// Asks Apple Health for permission to write, then copies everything Tether keeps.
    func turnOn() async {
        guard status == .off, !working else { return }
        setting.wanted = false
        setupStopped = nil
        do {
            try await health.requestAuthorization(toShare: Self.shareTypes, read: [])
        } catch {
            problem = Self.refusal(error)
            Logbook.shared.add("apple health: couldn't ask for permission (\(error.localizedDescription))")
            return
        }
        // Copy to Apple Health may have been tapped twice.
        guard status == .off else { return }
        guard Self.shareTypes.contains(where: { health.authorizationStatus(for: $0) == .sharingAuthorized }) else {
            problem = Self.allowHint
            return
        }
        startOver()
        setting.turnOn()
        problem = nil
        Logbook.shared.add("apple health: turned on")
        await export()
    }

    func turnOff() {
        setting.turnOff()
        problem = nil
        again = false
        tellIfStopped()
        Logbook.shared.add("apple health: turned off")
    }

    // MARK: - Setting up through siboot

    /// Turn on Apple Health was tapped: siboot installs Tether again with HealthKit on (UpdateInstaller). False when
    /// a-Shell mini didn't open: then nothing is under way, so there is nothing to wait for either.
    func setUp() async -> Bool {
        let wanted = setting.wanted
        setting.wanted = true
        setupStopped = nil
        let opened = await UpdateInstaller.shared.start()
        if !opened { setting.wanted = wanted }
        return opened
    }

    /// Tether was installed again (UpdateInstaller). While Turn on Apple Health is waiting, its page comes up: it asks
    /// for the permission, or, once, says that this install still may not.
    func installedAgain() {
        guard setting.wanted, !showSheet else { return }
        if status == .needsSiboot {
            setting.wanted = false
            setupStopped = "Tether was installed again, but still without Apple Health's permission. The page in a-Shell mini may say why. Try again, or do it by hand below."
        }
        showSheet = true
    }

    /// tether-fit3://apple-health, opened by the helper that builds up to 41 use: `?done=1` once siboot installed
    /// Tether again, `?stopped=<why>` when it stopped. Any app or web page can open it, so its words count only while
    /// Turn on Apple Health is under way.
    func opened(_ url: URL) {
        guard url.scheme?.lowercased() == "tether-fit3", url.host?.lowercased() == "apple-health" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let stopped = items.first(where: { $0.name == "stopped" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if stopped.isEmpty {
            installedAgain()
        } else if setting.wanted {
            setupStopped = "The last try stopped: " + stopped.prefix(300)
            Logbook.shared.add("apple health: siboot stopped: \(Self.withoutEmail(String(stopped.prefix(300))))")
        }
        showSheet = true
    }

    /// Tether came to the front: while Turn on Apple Health is waiting, an install that may use Apple Health opens
    /// the page that asks.
    func resumeIfWanted() {
        if status == .off, setting.asks, !showSheet {
            showSheet = true
        }
    }

    /// The Apple Health page appeared: asks for permission by itself, once, after Turn on Apple Health.
    func askIfWanted() async {
        guard status == .off, !working, setting.asks else { return }
        // Once the page has settled, so Apple Health's own sheet can come up over it.
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled, status == .off, !working, setting.asks else { return }
        await turnOn()
    }

    /// siboot's words without any email address (the Apple Account), for the log.
    nonisolated static func withoutEmail(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false)
            .map { $0.contains("@") ? "(email)" : String($0) }
            .joined(separator: " ")
    }

    // MARK: - Copying

    /// After each sync: copies what's new, when it's on.
    func exportIfOn() {
        tellIfStopped()
        guard status == .on else { return }
        Task { await export() }
    }

    /// The health data was replaced (a backup restored): copy the last 30 days again. Samples already there
    /// are replaced, not added twice.
    func dataReplaced() {
        defaults.removeObject(forKey: Self.throughKey)
        startsOver = working
        exportIfOn()
    }

    /// Copies what's new. A copy asked for while one runs follows it.
    func export() async {
        guard status == .on else { return }
        guard !working else {
            again = true
            return
        }
        working = true
        beginHold()
        let trouble = await copy()
        endHold()
        working = false
        // Stop copying may have been tapped meanwhile.
        problem = status == .on ? trouble : nil
        if again {
            again = false
            await export()
        }
    }

    private func beginHold() {
        guard holdID == .invalid else { return }
        holdID = UIApplication.shared.beginBackgroundTask(withName: "Tether to Apple Health") { [weak self] in
            MainActor.assumeIsolated { () -> Void in self?.endHold() }
        }
    }

    private func endHold() {
        guard holdID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(holdID)
        holdID = .invalid
    }

    /// The notification that copying has stopped.
    nonisolated static let stoppedID = "appleHealth.stopped"

    /// Says in a notification, once for each install, that it can't go on copying. One that may takes the notification
    /// back, and copies what was missed.
    private func tellIfStopped() {
        let toldFor = defaults.string(forKey: Self.stoppedForKey)
        guard stopped else {
            guard toldFor != nil else { return }
            defaults.removeObject(forKey: Self.stoppedForKey)
            LocalNotifier.shared.cancel(id: Self.stoppedID)
            return
        }
        // The end of the profile inside the app: siboot's Refresh leaves it as it is, and is no new install.
        let install = "\(UpdateCheck.installedBuild) \(Int(UpdateCheck.profileEnd?.timeIntervalSince1970 ?? 0))"
        guard AppleHealthPlan.tellsStopped(setting, install: install, toldFor: toldFor) else { return }
        defaults.set(install, forKey: Self.stoppedForKey)
        Logbook.shared.add("apple health: copying has stopped, this install has no HealthKit permission")
        Task {
            _ = await LocalNotifier.shared.post(
                id: Self.stoppedID, title: "Copying to Apple Health stopped",
                body: "This install of Tether can't use Apple Health. In Tether's Band tab, open Version and renew Tether with the button there. Then it copies what was missed, up to 4 weeks back.",
                after: 1)
        }
    }

    /// Why HealthKit refused. A missing entitlement means siboot's switch is on but Tether was refreshed, not
    /// installed again.
    private static func refusal(_ error: Error) -> String {
        if error.localizedDescription.localizedCaseInsensitiveContains("entitlement") {
            return "This install doesn't have Apple Health's permission yet. In the Band tab, open Version and renew Tether with the button there: that installs Tether again with it."
        }
        return "Apple Health didn't let Tether in (\(error.localizedDescription))."
    }

    /// Looks up which kinds of data Apple Health lets Tether write. The person can change that in the Health app.
    func lookUpAllowed() {
        guard status == .on else { return }
        let off = Self.kinds.filter { health.authorizationStatus(for: $0.type) != .sharingAuthorized }.map { $0.name }
        if switchedOff != off { switchedOff = off }
        if off.count < Self.kinds.count {
            if problem == Self.allowHint { problem = nil }
        } else if Self.kinds.contains(where: { health.authorizationStatus(for: $0.type) == .sharingDenied }) {
            // Said at once: until the next copy the page would name everything as copied.
            problem = Self.allowHint
        }
    }

    /// The next copy sends everything of the last 30 days again.
    private func startOver() {
        for key in [Self.throughKey, Self.workoutsKey, Self.failingKey, Self.leftOutKey] {
            defaults.removeObject(forKey: key)
        }
        leftOut = []
        // The stretches of sleep already written stay known, so one that doesn't belong there can still be taken out.
        defaults.set(AppleHealthPlan.writtenAgain(stretches), forKey: Self.stretchesKey)
    }

    /// Writes the steps, distance and calories in ten-minute stretches and the heart rate and blood oxygen
    /// readings since the last copy (less an hour; the last 30 days the first time), then the sleep that changed
    /// and the workouts not written yet. When something didn't go in, the words for the page.
    private func copy() async -> String? {
        startsOver = false
        lookUpAllowed()
        let allowed = Self.kinds.map { $0.type }.filter { health.authorizationStatus(for: $0) == .sharingAuthorized }
        let store = BandManager.shared.store
        let asked = store.lastAsked
        let now = Date()
        let nowMs = Self.ms(now)
        let types = allowed.map { $0.identifier }.sorted()
        let through = (defaults.object(forKey: Self.throughKey) as? NSNumber)?.int64Value
        let addsKind = AppleHealthPlan.addsKind(types, to: defaults.stringArray(forKey: Self.allowedKey))
        let mark = AppleHealthPlan.mark(addsKind ? nil : through, change: store.takeOldestChange(), isFirst: isFirst,
                                        now: nowMs)
        isFirst = false
        // Kept before anything is written, so a copy that breaks off, or finds that Apple Health takes nothing, is made
        // again from here, also when iOS has stopped Tether in between.
        keep(mark)
        guard !allowed.isEmpty else { return nothingAllowed() }
        defaults.set(types, forKey: Self.allowedKey)
        // Milliseconds, and always more than the last copy's, even when the iPhone's clock was set back: a sample
        // written again always replaces the one before it.
        let lastCopy = (defaults.object(forKey: Self.versionKey) as? NSNumber)?.int64Value
        let version = Int(max(nowMs, (lastCopy ?? 0) + 1))
        defaults.set(version, forKey: Self.versionKey)

        let from = AppleHealthPlan.start(mark: mark, now: nowMs)
        let samples = AppleHealthPlan.readings(in: store, from: from, now: nowMs)
            .map { Self.sample($0, version: version) }
            .filter { types.contains($0.quantityType.identifier) }
        do {
            try await save(samples)
        } catch {
            return Self.trouble(error, writing: "your steps and readings")
        }
        if !startsOver { keep(AppleHealthPlan.mark(copiedFrom: mark, asked: asked.map(Self.ms))) }

        var trouble: String?
        var sleeps = 0
        do {
            sleeps = try await writeSleep(store, nowMs: nowMs, version: version)
        } catch {
            trouble = Self.trouble(error, writing: "your sleep")
        }
        let workouts = await writeWorkouts(store, nowMs: nowMs, version: version, lastCopy: lastCopy)
        if let error = workouts.failure {
            let words = Self.trouble(error, writing: "your workouts")
            trouble = trouble ?? words
        }
        defaults.set(now, forKey: Self.lastKey)
        lastExport = now
        Logbook.shared.add("apple health: wrote \(samples.count) samples, \(sleeps) sleep stretches and "
            + "\(workouts.written) workouts")
        return trouble
    }

    /// Apple Health takes nothing from Tether: the words for the page.
    private func nothingAllowed() -> String? {
        guard Self.kinds.allSatisfy({ health.authorizationStatus(for: $0.type) == .notDetermined }) else {
            return Self.allowHint
        }
        // Apple Health was never asked about this install: Tether has a new app ID, or the iPhone is a new one. While
        // the iPhone is locked it may only look that way.
        guard UIApplication.shared.isProtectedDataAvailable else { return problem }
        setting.askAgain()
        Logbook.shared.add("apple health: Tether has to ask for the permission again")
        if UIApplication.shared.applicationState == .active { resumeIfWanted() }
        return nil
    }

    /// Notes how far the copy has come (AppleHealthPlan.mark).
    private func keep(_ mark: Int64?) {
        if let mark {
            defaults.set(NSNumber(value: mark), forKey: Self.throughKey)
        } else {
            defaults.removeObject(forKey: Self.throughKey)
        }
    }

    private func save(_ samples: [HKSample]) async throws {
        var index = 0
        while index < samples.count {
            let part = Array(samples[index..<min(index + 500, samples.count)])
            try await health.save(part)
            index += part.count
        }
    }

    /// Notes what couldn't be written. The words for the page, or nil when it only waits for an unlocked iPhone.
    private static func trouble(_ error: Error, writing what: String) -> String? {
        if isLocked(error) {
            Logbook.shared.add("apple health: the iPhone is locked, \(what) go in with a later copy")
            return nil
        }
        Logbook.shared.add("apple health: couldn't write \(what) (\(code(error)))")
        return "Tether couldn't write \(what) to Apple Health. It tries again after the next sync. If this stays, check that your iPhone has free storage, then restart it."
    }

    /// A reading as Apple Health takes it.
    private static func sample(_ reading: AppleHealthPlan.Reading, version: Int) -> HKQuantitySample {
        let kind: HKQuantityTypeIdentifier, unit: HKUnit
        switch reading.kind {
        case .steps:
            kind = .stepCount
            unit = .count()
        case .distance:
            kind = .distanceWalkingRunning
            unit = .meter()
        case .calories:
            kind = .activeEnergyBurned
            unit = .kilocalorie()
        case .heart:
            kind = .heartRate
            unit = HKUnit.count().unitDivided(by: .minute())
        case .spo2:
            kind = .oxygenSaturation
            unit = .percent()
        }
        // Apple Health counts percent from 0 to 1.
        let value = reading.kind == .spo2 ? reading.value / 100 : reading.value
        return HKQuantitySample(type: HKQuantityType(kind), quantity: HKQuantity(unit: unit, doubleValue: value),
                                start: date(reading.start), end: date(reading.end),
                                metadata: meta(reading.name, version))
    }

    // MARK: Sleep

    /// The stretches of sleep in Apple Health, as the last copy left them.
    private var stretches: [String: String] {
        defaults.dictionary(forKey: Self.stretchesKey) as? [String: String] ?? [:]
    }

    /// Makes the sleep in Apple Health the same as Tether's (AppleHealthPlan.sleepCopy). The number of stretches
    /// written.
    private func writeSleep(_ store: HealthStore, nowMs: Int64, version: Int) async throws -> Int {
        let type = HKCategoryType(.sleepAnalysis)
        guard health.authorizationStatus(for: type) == .sharingAuthorized else { return 0 }
        let namedByDay = defaults.object(forKey: Self.earlierSleepKey) != nil
        if namedByDay || defaults.object(forKey: Self.stretchesSinceKey) == nil {
            // The first copy of this install, or the first after one by a build that named the sleep by its day.
            defaults.set(NSNumber(value: nowMs), forKey: Self.stretchesSinceKey)
            defaults.removeObject(forKey: Self.stretchesKey)
            defaults.removeObject(forKey: Self.earlierSleepKey)
        }
        let since = (defaults.object(forKey: Self.stretchesSinceKey) as? NSNumber)?.int64Value ?? nowMs
        // Removing samples needs the iPhone unlocked; writing them doesn't.
        let plan = AppleHealthPlan.sleepCopy(AppleHealthPlan.sleeps(in: store), written: stretches, namedSince: since,
                                             canRemove: UIApplication.shared.isProtectedDataAvailable, now: nowMs)
        try await save(plan.write.map { stretch in
            HKCategorySample(type: type, value: Self.sleepValue(stretch.kind),
                             start: Self.date(stretch.start), end: Self.date(stretch.end),
                             metadata: Self.meta(stretch.name, version, zone: stretch.zone))
        })
        if !plan.remove.isEmpty { try await delete(type, matching: Self.named(plan.remove)) }
        for earlier in plan.earlier {
            let during = HKQuery.predicateForSamples(withStart: Self.date(earlier.start), end: Self.date(earlier.end),
                                                     options: [])
            try await delete(type, matching: Self.both(Self.named(earlier.names), during))
        }
        // Noted only once all of it worked: what breaks off is done again whole.
        defaults.set(plan.written, forKey: Self.stretchesKey)
        if plan.waiting > 0 {
            Logbook.shared.add("apple health: the iPhone is locked, \(plan.waiting) sleeps go in with a later copy")
        }
        return plan.write.count
    }

    nonisolated private static func sleepValue(_ kind: Int) -> Int {
        switch kind {
        case HealthCodec.SleepStageKind.awake: return HKCategoryValueSleepAnalysis.awake.rawValue
        case HealthCodec.SleepStageKind.light: return HKCategoryValueSleepAnalysis.asleepCore.rawValue
        case HealthCodec.SleepStageKind.deep: return HKCategoryValueSleepAnalysis.asleepDeep.rawValue
        case HealthCodec.SleepStageKind.rem: return HKCategoryValueSleepAnalysis.asleepREM.rawValue
        default: return HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
        }
    }

    /// Tether's samples with these names (AppleHealthPlan), and those that match both.
    nonisolated private static func named(_ names: [String]) -> NSPredicate {
        HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                                    allowedValues: names.map { "tether." + $0 })
    }

    nonisolated private static func both(_ one: NSPredicate, _ other: NSPredicate) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [one, other])
    }

    /// Removes Tether's own samples that match (Apple Health lets an app remove only its own).
    private func delete(_ type: HKObjectType, matching predicate: NSPredicate) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            health.deleteObjects(of: type, predicate: predicate) { _, _, error in
                if let error, (error as? HKError)?.code != .errorNoData {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    // MARK: Workouts

    /// Writes the workouts of the last 30 days that aren't in Apple Health yet: the number written, and why another
    /// didn't go in. Every copy tries that one again, until it's left out for good, because Apple Health calls it
    /// invalid or it has failed for days (AppleHealthPlan.leavesOut). On a locked iPhone those wait that may be there
    /// already.
    private func writeWorkouts(_ store: HealthStore, nowMs: Int64, version: Int,
                               lastCopy: Int64?) async -> (written: Int, failure: Error?) {
        let type = HKObjectType.workoutType()
        guard health.authorizationStatus(for: type) == .sharingAuthorized else { return (0, nil) }
        let recent = AppleHealthPlan.workouts(in: store, now: nowMs)
        // Removing samples needs the iPhone unlocked; writing them doesn't.
        let canRemove = UIApplication.shared.isProtectedDataAvailable
        // Only what is known of workouts still within reach is kept.
        let ids = Set(recent.map(\.id))
        var done = Set(defaults.stringArray(forKey: Self.workoutsKey) ?? []).intersection(ids)
        var failing = (defaults.dictionary(forKey: Self.failingKey) as? [String: NSNumber] ?? [:])
            .filter { ids.contains($0.key) }
        var out = leftOut.filter { ids.contains($0) }
        var written: [String] = []
        var failure: Error?
        var waiting = 0
        for workout in recent where !done.contains(workout.id) {
            guard canRemove || !AppleHealthPlan.mayBeThere(workout, lastCopy: lastCopy) else {
                waiting += 1
                continue
            }
            var refusal: Error?
            for way in Self.ways(workout) {
                do {
                    try await writeOne(workout, way, zone: store.timeZoneName(at: workout.start), version: version)
                    refusal = nil
                    break
                } catch {
                    refusal = error
                    // Another way is only for a workout Apple Health calls invalid, or didn't take at an earlier copy
                    // either. After a failure that passes, the next copy brings it in whole.
                    guard Self.isInvalid(error) || (failing[workout.id] != nil && !Self.isLocked(error)) else { break }
                }
            }
            if let refusal, Self.isLocked(refusal) {
                failure = failure ?? refusal
                break
            }
            if let refusal {
                let since = failing[workout.id]?.int64Value
                guard AppleHealthPlan.leavesOut(isInvalid: Self.isInvalid(refusal), failingSince: since,
                                                now: nowMs) else {
                    failing[workout.id] = NSNumber(value: since ?? nowMs)
                    failure = failure ?? refusal
                    continue
                }
                out.append(workout.id)
                Logbook.shared.add("apple health: left out a workout Apple Health didn't take (\(Self.code(refusal)))")
            } else {
                written.append(workout.id)
            }
            failing[workout.id] = nil
            done.insert(workout.id)
        }
        if canRemove, !written.isEmpty {
            // A workout written again has taken the place of its earlier copy. Should that still be there, it goes.
            let older = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncVersion, operatorType: .lessThan,
                                                    value: NSNumber(value: version))
            do {
                try await delete(type, matching: Self.both(Self.named(written.map { "workout.\($0)" }), older))
            } catch {
                // The iPhone was locked meanwhile: a later copy writes them again and takes the earlier ones out.
                if Self.isLocked(error) { done.subtract(written) }
            }
        }
        // Noted last: what breaks off is done again whole.
        defaults.set(Array(done), forKey: Self.workoutsKey)
        defaults.set(failing, forKey: Self.failingKey)
        defaults.set(out, forKey: Self.leftOutKey)
        if leftOut != out { leftOut = out }
        if waiting > 0 {
            Logbook.shared.add("apple health: the iPhone is locked, \(waiting) workouts go in with a later copy")
        }
        return (written.count, failure)
    }

    /// A way to write a workout: Apple Health's kind, where a swim was, and the pause (Unix ms).
    private struct Way {
        var activity: HKWorkoutActivityType
        var location = HKWorkoutSwimmingLocationType.unknown
        var pause: (start: Int64, end: Int64)?
    }

    /// The ways to write a workout, the best one first. The band swims in pools; should Apple Health want a lap length
    /// for that, the swim goes in plain. Should it not take the pause, the workout goes in at its full length.
    private static func ways(_ workout: Workout) -> [Way] {
        let activity = activityType(workout.kind)
        let pause = AppleHealthPlan.pause(of: workout)
        var ways = [Way(activity: activity, pause: pause)]
        if activity == .swimming { ways.insert(Way(activity: activity, location: .pool, pause: pause), at: 0) }
        if pause != nil { ways.append(Way(activity: activity)) }
        return ways
    }

    private func writeOne(_ workout: Workout, _ way: Way, zone: String, version: Int) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = way.activity
        configuration.swimmingLocationType = way.location
        let builder = HKWorkoutBuilder(healthStore: health, configuration: configuration, device: nil)
        let metadata = Self.meta("workout.\(workout.id)", version, zone: zone)
        do {
            try await Self.step { builder.beginCollection(withStart: Self.date(workout.start), completion: $0) }
            try await Self.step { builder.addMetadata(metadata, completion: $0) }
            if let pause = way.pause {
                let events = [Self.event(.pause, at: pause.start), Self.event(.resume, at: pause.end)]
                try await Self.step { builder.addWorkoutEvents(events, completion: $0) }
            }
            try await Self.step { builder.endCollection(withEnd: Self.date(workout.end), completion: $0) }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                builder.finishWorkout { _, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    /// Apple Health takes a pause and its end only as single moments.
    private static func event(_ type: HKWorkoutEventType, at ms: Int64) -> HKWorkoutEvent {
        HKWorkoutEvent(type: type, dateInterval: DateInterval(start: date(ms), duration: 0), metadata: nil)
    }

    /// Runs one HKWorkoutBuilder step that answers with (success, error).
    private static func step(_ body: (@escaping @Sendable (Bool, Error?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            body { ok, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if !ok {
                    continuation.resume(throwing: CocoaError(.coderInvalidValue))
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// Apple Health's kind of workout for Samsung Health's code (`Workout.kindName`).
    nonisolated static func activityType(_ kind: Int) -> HKWorkoutActivityType {
        switch kind {
        case 1001: return .walking
        case 1002, 15005: return .running
        case 11007, 13004, 15003: return .cycling
        case 13001: return .hiking
        case 14001: return .swimming
        case 15001: return .stairClimbing
        case 15002: return .traditionalStrengthTraining
        case 15004, 14010: return .rowing
        case 15006: return .elliptical
        case 9001: return .pilates
        case 9002: return .yoga
        case 10001: return .flexibility
        case 10002: return .jumpRope
        case 10007: return .crossTraining
        case 10012: return .functionalStrengthTraining
        case 10025: return .coreTraining
        case 12001: return .mixedCardio
        case 8002: return .socialDance
        case 6002: return .tennis
        case 6003: return .badminton
        case 6004: return .tableTennis
        case 4003: return .basketball
        case 4004: return .soccer
        case 2003: return .cricket
        default: return .other
        }
    }

    // MARK: Helpers

    nonisolated private static func ms(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    nonisolated private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// The metadata of a sample: its name (AppleHealthPlan), its version and, for sleep and workouts, the time zone.
    nonisolated private static func meta(_ name: String, _ version: Int, zone: String? = nil) -> [String: Any] {
        var meta: [String: Any] = [HKMetadataKeySyncIdentifier: "tether." + name, HKMetadataKeySyncVersion: version]
        if let zone { meta[HKMetadataKeyTimeZone] = zone }
        return meta
    }

    /// The iPhone is locked, and Apple Health closed with it.
    nonisolated private static func isLocked(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorDatabaseInaccessible
    }

    nonisolated private static func isInvalid(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorInvalidArgument
    }

    /// An error for the log. Its words may hold readings, so only its kind and number go there.
    nonisolated private static func code(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}
