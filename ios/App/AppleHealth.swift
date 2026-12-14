// Tether for iPhone. Copies the band's steps, distance, active calories, heart rate, blood oxygen, sleep and
// workouts into Apple Health after each sync, when the person turns it on and this install may.
//
// Apple Health needs the HealthKit entitlement, which comes from the provisioning profile siboot signs with. siboot
// asks for it only when its Tools › Entitlements switch is on for Tether's app ID, and Tether is installed again
// after that. Without it, Tether never calls HealthKit and offers the one tap that has siboot do both
// (AppleHealthSetup), then asks for Apple Health's permission by itself when Tether opens again.
//
// Every sample carries a sync identifier and a version (when it was written): a sample written again replaces
// the earlier one with the same identifier rather than adding a second, so sending a stretch of time again never
// counts it twice. A day's sleep is written again only when it changed; a workout only once.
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

    @Published private(set) var status: Status
    @Published private(set) var lastExport: Date?
    @Published private(set) var problem: String?
    @Published private(set) var working = false
    /// A sync finished while a copy was running: copy again once it's done.
    private var again = false
    /// Shows the Apple Health page over the app (ContentView): when the siboot helper opens Tether, and when an
    /// install that may use Apple Health opens while Turn on Apple Health is still waiting.
    @Published var showSheet = false
    /// Why the siboot helper stopped, in its words, until the next try.
    @Published private(set) var setupStopped: String?
    /// When Turn on Apple Health last handed the setup to siboot, until siboot's answer opens Tether or it's
    /// too old to wait for: siboot is still at it, so the page says so rather than offering another start.
    @Published private(set) var handoff: Date?
    /// The hand-off whose early return to Tether is in the log already.
    private var returnNoted: Date?

    private let defaults = UserDefaults.standard
    private lazy var health = HKHealthStore()
    private static let onKey = "appleHealth.on"
    private static let lastKey = "appleHealth.last"
    /// Data before this moment (ms since 1970), less an hour, is in Apple Health already.
    private static let throughKey = "appleHealth.through"
    /// Ids of the workouts already written.
    private static let workoutsKey = "appleHealth.workouts"
    /// Each day's sleep as last written, by the day it ended on: see `SleepEntry`.
    private static let sleepKey = "appleHealth.sleep"
    /// Turn on Apple Health was tapped: Tether asks for permission by itself once an install may use it.
    private static let wantedKey = "appleHealth.wanted"
    /// When the setup was last handed to siboot (`handoff`).
    private static let handoffKey = "appleHealth.handoff"
    /// How long a hand-off is waited for. The helper skips a tap older than this (tools/siboot).
    static let handoffWait: TimeInterval = 15 * 60
    /// How soon the page offers to start again: siboot needs about a minute, and a second tap only queues
    /// another run behind the first in a-Shell.
    static let startAgainAfter: TimeInterval = 3 * 60
    private static let day: Int64 = 86_400_000
    /// How far back a copy reaches.
    private static let window: Int64 = 30 * day

    /// The provisioning profile this install was signed with grants Apple Health. True without a profile (the
    /// simulator), where HealthKit itself says what's missing.
    nonisolated static let entitled: Bool = {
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
        status = Self.currentStatus(on: defaults.bool(forKey: Self.onKey))
        if let at = defaults.object(forKey: Self.handoffKey) as? Date, status == .needsSiboot,
           Date().timeIntervalSince(at) < Self.handoffWait {
            handoff = at
        } else {
            defaults.removeObject(forKey: Self.handoffKey)
        }
    }

    /// One line for the log at launch: whether this install may use Apple Health. After siboot installs
    /// Tether again, the next launch says whether HealthKit came with it.
    static func launchNote() -> String {
        guard HKHealthStore.isHealthDataAvailable() else { return "apple health: not on this device" }
        guard entitled else { return "apple health: this install has no HealthKit permission" }
        return "apple health: this install has HealthKit, copying "
            + (UserDefaults.standard.bool(forKey: onKey) ? "is on" : "is off")
    }

    private static func currentStatus(on: Bool) -> Status {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        guard entitled else { return .needsSiboot }
        return on ? .on : .off
    }

    private static let quantityKinds: [HKQuantityTypeIdentifier] = [
        .stepCount, .distanceWalkingRunning, .activeEnergyBurned, .heartRate, .oxygenSaturation,
    ]
    private static let shareTypes: Set<HKSampleType> = {
        var types: Set<HKSampleType> = [HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
        for kind in quantityKinds { types.insert(HKQuantityType(kind)) }
        return types
    }()

    private static let allowHint = "Apple Health doesn't let Tether write anything. In the Health app, tap your picture, then Apps, then Tether, and turn the data on."

    /// Asks Apple Health for permission to write, then copies everything Tether keeps.
    func turnOn() async {
        guard status == .off, !working else { return }
        defaults.removeObject(forKey: Self.wantedKey)
        setupStopped = nil
        do {
            try await health.requestAuthorization(toShare: Self.shareTypes, read: [])
        } catch {
            problem = Self.refusal(error)
            Logbook.shared.add("apple health: couldn't ask for permission (\(error.localizedDescription))")
            return
        }
        guard Self.shareTypes.contains(where: { health.authorizationStatus(for: $0) == .sharingAuthorized }) else {
            problem = Self.allowHint
            return
        }
        defaults.set(true, forKey: Self.onKey)
        startOver()
        status = .on
        problem = nil
        Logbook.shared.add("apple health: turned on")
        await export()
    }

    func turnOff() {
        defaults.set(false, forKey: Self.onKey)
        status = Self.currentStatus(on: false)
        problem = nil
        again = false
        Logbook.shared.add("apple health: turned off")
    }

    // MARK: - Setting up through siboot

    /// Turn on Apple Health was tapped (AppleHealthSetup).
    func setupStarted() {
        defaults.set(true, forKey: Self.wantedKey)
        setupStopped = nil
        let now = Date()
        handoff = now
        defaults.set(now, forKey: Self.handoffKey)
        Logbook.shared.add("apple health: handed to siboot")
    }

    private func endHandoff() {
        handoff = nil
        defaults.removeObject(forKey: Self.handoffKey)
    }

    /// tether-fit3://apple-health, opened by the siboot helper: `?done=1` once siboot installed Tether again,
    /// `?stopped=<why>` when it stopped. Shows the Apple Health page, which asks for permission when it can.
    func opened(_ url: URL) {
        guard url.scheme?.lowercased() == "tether-fit3", url.host?.lowercased() == "apple-health" else { return }
        endHandoff()
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let stopped = items.first(where: { $0.name == "stopped" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !stopped.isEmpty {
            let why = String(stopped.prefix(300))
            setupStopped = why
            Logbook.shared.add("apple health: siboot stopped: \(Self.withoutEmail(why))")
        } else if items.contains(where: { $0.name == "done" }) {
            if status == .needsSiboot {
                setupStopped = "siboot installed Tether again, but this install still has no Apple Health permission. Try once more, or do it by hand below."
            }
            Logbook.shared.add("apple health: siboot installed Tether again, "
                + (status == .needsSiboot ? "still without HealthKit" : "with HealthKit"))
        }
        showSheet = true
    }

    /// Tether came to the front: while Turn on Apple Health is waiting, an install that may use Apple Health
    /// opens the page that asks (in case the siboot helper couldn't open Tether itself).
    func resumeIfWanted() {
        if let handoff {
            let waited = Date().timeIntervalSince(handoff)
            if status != .needsSiboot {
                endHandoff()
            } else if waited >= Self.handoffWait {
                endHandoff()
                Logbook.shared.add("apple health: no word from siboot within \(Int(Self.handoffWait / 60)) minutes")
            } else if returnNoted != handoff {
                // Back before siboot answered: a-Shell stops while Tether is in front, so the setup waits.
                returnNoted = handoff
                Logbook.shared.add("apple health: back in Tether \(Int(waited)) s after the hand-off, no word from siboot yet")
            }
        }
        if status == .off, defaults.bool(forKey: Self.wantedKey), !showSheet {
            showSheet = true
        }
    }

    /// The Apple Health page appeared: asks for permission by itself, once, after Turn on Apple Health.
    func askIfWanted() async {
        guard status == .off, !working, defaults.bool(forKey: Self.wantedKey) else { return }
        // Once the page has settled, so Apple Health's own sheet can come up over it.
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled, status == .off, !working, defaults.bool(forKey: Self.wantedKey) else { return }
        await turnOn()
    }

    /// siboot's words without any email address (the Apple Account), for the log.
    nonisolated static func withoutEmail(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false)
            .map { $0.contains("@") ? "(email)" : String($0) }
            .joined(separator: " ")
    }

    /// After each sync: copies what's new, when it's on.
    func exportIfOn() {
        guard status == .on else { return }
        Task { await export() }
    }

    /// The health data was replaced (a backup restored): copy the last 30 days again. Samples already there
    /// are replaced, not added twice.
    func dataReplaced() {
        defaults.removeObject(forKey: Self.throughKey)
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
        await copy()
        working = false
        if again {
            again = false
            await export()
        }
    }

    /// Why HealthKit refused. A missing entitlement means siboot's switch is on but Tether was refreshed, not
    /// installed again.
    private static func refusal(_ error: Error) -> String {
        if error.localizedDescription.localizedCaseInsensitiveContains("entitlement") {
            return "This install doesn't have Apple Health's permission. In siboot, check HealthKit is on under Tools, then Entitlements, then install Tether again. Refresh isn't enough."
        }
        return "Apple Health didn't let Tether in (\(error.localizedDescription))."
    }

    /// The next copy sends everything of the last 30 days again.
    private func startOver() {
        defaults.removeObject(forKey: Self.throughKey)
        defaults.removeObject(forKey: Self.workoutsKey)
        // Each day's sleep is written again, but how many samples it had is kept, so any it no longer needs
        // can still be removed.
        let sleep = (defaults.dictionary(forKey: Self.sleepKey) as? [String: String] ?? [:]).compactMapValues {
            SleepEntry($0).map { SleepEntry(count: $0.count, print: "-", end: $0.end).text }
        }
        defaults.set(sleep, forKey: Self.sleepKey)
    }

    /// Writes the steps, distance and calories in ten-minute stretches and the heart rate and blood oxygen
    /// readings since the last copy (less an hour; the last 30 days the first time), then the days whose sleep
    /// changed and the workouts not written yet.
    private func copy() async {
        let allowedTypes = Self.shareTypes.filter { health.authorizationStatus(for: $0) == .sharingAuthorized }
        guard !allowedTypes.isEmpty else {
            if Self.shareTypes.allSatisfy({ health.authorizationStatus(for: $0) == .notDetermined }) {
                // A new install of Tether (a new app ID) that Apple Health hasn't been asked about yet.
                defaults.set(false, forKey: Self.onKey)
                status = Self.currentStatus(on: false)
                problem = nil
            } else {
                problem = Self.allowHint
            }
            return
        }
        let allowed = Set(Self.quantityKinds.filter { allowedTypes.contains(HKQuantityType($0)) })
        let store = BandManager.shared.store
        let asked = store.lastAsked
        let now = Date()
        let nowMs = Self.ms(now)
        let through = (defaults.object(forKey: Self.throughKey) as? NSNumber)?.int64Value
        let from = max((through ?? 0) - 3_600_000, nowMs - Self.window)
        // Milliseconds: larger every copy, so a sample written again always replaces the one before it.
        let version = Int(nowMs)
        var samples: [HKSample] = []
        var ids = Set<String>()
        func add(_ kind: HKQuantityTypeIdentifier, _ unit: HKUnit, _ value: Double, _ start: Int64, _ end: Int64,
                 _ key: String) {
            guard allowed.contains(kind), ids.insert(key).inserted else { return }
            samples.append(HKQuantitySample(type: HKQuantityType(kind), quantity: HKQuantity(unit: unit, doubleValue: value),
                                            start: Self.date(start), end: Self.date(max(start, end)),
                                            metadata: Self.meta(key, version)))
        }
        for b in store.activityBuckets(from: from, to: nowMs) {
            let end = min(b.end, nowMs)
            add(.stepCount, .count(), Double(b.steps), b.start, end, "steps.\(b.start)")
            if b.distance > 0 { add(.distanceWalkingRunning, .meter(), b.distance, b.start, end, "distance.\(b.start)") }
            if b.calories > 0 { add(.activeEnergyBurned, .kilocalorie(), b.calories, b.start, end, "calories.\(b.start)") }
        }
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        for r in store.heartRates(from: from, to: nowMs) where (25...250).contains(r.value) {
            add(.heartRate, perMinute, Double(r.value), r.at, r.at, "heart.\(r.at)")
        }
        for r in store.spo2Readings(now: now, days: 31) where r.at >= from && r.at <= nowMs && (50...100).contains(r.value) {
            add(.oxygenSaturation, .percent(), Double(r.value) / 100, r.at, r.at, "spo2.\(r.at)")
        }

        do {
            var index = 0
            while index < samples.count {
                let part = Array(samples[index..<min(index + 500, samples.count)])
                try await health.save(part)
                index += part.count
            }
        } catch {
            problem = "Couldn't write to Apple Health (\(error.localizedDescription)). Tether tries again after the next sync."
            Logbook.shared.add("apple health: couldn't write (\(error.localizedDescription))")
            return
        }
        defaults.set(NSNumber(value: asked.map(Self.ms) ?? nowMs), forKey: Self.throughKey)

        var trouble: String?
        var sleeps = 0
        var workouts = 0
        do {
            sleeps = try await writeSleep(store, nowMs: nowMs, version: version)
        } catch {
            trouble = "Couldn't write sleep to Apple Health (\(error.localizedDescription)). Tether tries again after the next sync."
            Logbook.shared.add("apple health: couldn't write sleep (\(error.localizedDescription))")
        }
        do {
            workouts = try await writeWorkouts(store, nowMs: nowMs, version: version)
        } catch {
            trouble = trouble ?? "Couldn't write workouts to Apple Health (\(error.localizedDescription)). Tether tries again after the next sync."
            Logbook.shared.add("apple health: couldn't write workouts (\(error.localizedDescription))")
        }
        defaults.set(now, forKey: Self.lastKey)
        lastExport = now
        problem = trouble
        Logbook.shared.add("apple health: wrote \(samples.count) samples, \(sleeps) sleep stretches and \(workouts) workouts")
    }

    // MARK: Sleep

    /// A day's sleep as written: how many samples, a fingerprint of them ("-" to write them again), and when
    /// the night ended (Unix ms), kept as "count:print:end".
    private struct SleepEntry {
        var count: Int
        var print: String
        var end: Int64

        init(count: Int, print: String, end: Int64) {
            self.count = count
            self.print = print
            self.end = end
        }

        init?(_ text: String) {
            let parts = text.components(separatedBy: ":")
            guard parts.count == 3, let count = Int(parts[0]), let end = Int64(parts[2]) else { return nil }
            self.init(count: count, print: parts[1], end: end)
        }

        var text: String { "\(count):\(print):\(end)" }
    }

    /// Writes each day's sleep of the last 30 days that changed since it was last written: the night's stages
    /// when the band measured them, else the night as one sleep, then the naps. The number of stretches written.
    private func writeSleep(_ store: HealthStore, nowMs: Int64, version: Int) async throws -> Int {
        let type = HKCategoryType(.sleepAnalysis)
        guard health.authorizationStatus(for: type) == .sharingAuthorized else { return 0 }
        var written = defaults.dictionary(forKey: Self.sleepKey) as? [String: String] ?? [:]
        var samples: [HKSample] = []
        var stale: [String] = []
        var changed: [String: String] = [:]
        for night in store.sleepNights() where night.end >= nowMs - Self.window {
            let spans = Self.sleepSpans(night)
            let print = Self.fingerprint(spans.map { "\($0.start)-\($0.end)-\($0.value)" }.joined(separator: ","))
            let entry = SleepEntry(count: spans.count, print: print, end: night.end).text
            let before = written[night.day].flatMap { SleepEntry($0) }
            guard written[night.day] != entry else { continue }
            for (i, span) in spans.enumerated() {
                samples.append(HKCategorySample(type: type, value: span.value, start: Self.date(span.start),
                                                end: Self.date(span.end),
                                                metadata: Self.meta("sleep.\(night.day).\(i)", version)))
            }
            if let before, before.count > spans.count {
                stale += (spans.count..<before.count).map { "tether.sleep.\(night.day).\($0)" }
            }
            changed[night.day] = entry
        }
        guard !changed.isEmpty else { return 0 }
        if !stale.isEmpty {
            // Removing samples needs the iPhone unlocked; writing them doesn't.
            guard UIApplication.shared.isProtectedDataAvailable else {
                Logbook.shared.add("apple health: sleep waits until the iPhone is unlocked")
                return 0
            }
            try await delete(type, ids: stale)
        }
        if !samples.isEmpty { try await health.save(samples) }
        written.merge(changed) { $1 }
        let oldest = nowMs - 40 * Self.day
        defaults.set(written.filter { (SleepEntry($0.value)?.end ?? 0) >= oldest }, forKey: Self.sleepKey)
        return samples.count
    }

    /// The night's stages when the band measured them (not Tether's estimate), else the night as one sleep;
    /// then the naps. Values are Apple Health's sleep values.
    nonisolated private static func sleepSpans(_ night: HealthStore.SleepNight) -> [(start: Int64, end: Int64, value: Int)] {
        let unspecified = HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue
        var spans: [(start: Int64, end: Int64, value: Int)]
        if !night.estimated, !night.blocks.isEmpty {
            spans = night.blocks.map { (start: $0.start, end: $0.end, value: sleepValue($0.kind)) }
        } else {
            spans = [(start: night.start, end: night.end, value: unspecified)]
        }
        spans += night.naps.map { (start: $0.start, end: $0.end, value: unspecified) }
        return spans.filter { $0.end > $0.start }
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

    /// Removes Tether's own samples with these sync identifiers (Apple Health lets an app remove only its own).
    private func delete(_ type: HKObjectType, ids: [String]) async throws {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ids)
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

    /// Writes the workouts of the last 30 days that aren't in Apple Health yet; the number written. One Apple
    /// Health refuses is left out for good, except while the iPhone is locked: then the rest wait for the next
    /// copy.
    private func writeWorkouts(_ store: HealthStore, nowMs: Int64, version: Int) async throws -> Int {
        guard health.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return 0 }
        let recent = store.workouts.filter { $0.end > $0.start && $0.end >= nowMs - Self.window }
        var done = Set(defaults.stringArray(forKey: Self.workoutsKey) ?? [])
        // Only the ids of workouts still within reach are kept.
        defer { defaults.set(Array(done.intersection(recent.map(\.id))), forKey: Self.workoutsKey) }
        var written = 0
        for workout in recent where !done.contains(workout.id) {
            let activity = Self.activityType(workout.kind)
            // The band swims in pools; should Apple Health want a lap length for that, the swim goes in plain.
            let locations: [HKWorkoutSwimmingLocationType] = activity == .swimming ? [.pool, .unknown] : [.unknown]
            var refusal: Error?
            for location in locations {
                do {
                    try await writeOne(workout, activity: activity, location: location, version: version)
                    refusal = nil
                    break
                } catch {
                    if (error as? HKError)?.code == .errorDatabaseInaccessible { throw error }
                    refusal = error
                }
            }
            if let refusal {
                Logbook.shared.add("apple health: left out a workout Apple Health refused (\(refusal.localizedDescription))")
            } else {
                written += 1
            }
            done.insert(workout.id)
        }
        return written
    }

    private func writeOne(_ workout: Workout, activity: HKWorkoutActivityType, location: HKWorkoutSwimmingLocationType,
                          version: Int) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity
        configuration.swimmingLocationType = location
        let builder = HKWorkoutBuilder(healthStore: health, configuration: configuration, device: nil)
        do {
            try await Self.step { builder.beginCollection(withStart: Self.date(workout.start), completion: $0) }
            try await Self.step { builder.addMetadata(Self.meta("workout.\(workout.id)", version), completion: $0) }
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

    nonisolated private static func meta(_ id: String, _ version: Int) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: "tether." + id, HKMetadataKeySyncVersion: version]
    }

    /// A short fingerprint of some text (64-bit FNV-1a), the same on every launch.
    nonisolated private static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(hash, radix: 36)
    }
}
