// Tether for iPhone. What the copy into Apple Health writes, what it takes out again and how far back it goes.
// Worked out here from the health store, without HealthKit, so the checks can run it; AppleHealth.swift in the app
// does the writing.
//
// Every sample has a name. One written again under its name takes the earlier one's place, so sending a stretch of
// time again never counts it twice. Nothing is taken out of Apple Health only because the store doesn't have it: the
// store forgets after 30 days, after Delete health data and with a new install, and Apple Health is to keep it.
import Foundation

public enum AppleHealthPlan {
    // MARK: Turned on, wished for, allowed

    /// Whether copying is on, and whether Tether waits for an install that may copy.
    public struct Setting: Equatable, Sendable {
        /// The person turned copying on and hasn't stopped it.
        public private(set) var on: Bool
        /// Turn on Apple Health was tapped: once an install that may use Apple Health opens, Tether asks by itself.
        public var wanted: Bool
        /// This install may use Apple Health.
        public let allowed: Bool

        /// With copying on in an install that may, the wish has come true. Left over, it would turn copying on again
        /// after the person stops it.
        public init(on: Bool, wanted: Bool, allowed: Bool) {
            self.on = on
            self.wanted = wanted && !(on && allowed)
            self.allowed = allowed
        }

        /// Opening Tether brings up the page that asks for Apple Health's permission.
        public var asks: Bool { wanted && allowed && !on }
        /// Copying is on, but this install can't: nothing is copied until one that may takes its place.
        public var stopped: Bool { on && !allowed }

        public mutating func turnOn() {
            on = true
            wanted = false
        }

        public mutating func turnOff() {
            on = false
            wanted = false
        }

        /// Copying was on, but Apple Health has never been asked about this install: Tether asks when it opens.
        public mutating func askAgain() {
            on = false
            wanted = true
        }
    }

    /// True when a notification is due that copying has stopped: once for each install that can't. `install` names the
    /// one that runs, `toldFor` the one the last notification was about.
    public static func tellsStopped(_ setting: Setting, install: String, toldFor: String?) -> Bool {
        setting.stopped && install != toldFor
    }

    // MARK: Steps, heart rate and blood oxygen

    /// How far back a copy reaches: as long as the store keeps every minute.
    static let window = HealthStore.keepBinsDays * HealthStore.day
    /// A copy starts this long before the mark, because the last ten minutes weren't over then.
    static let overlap = HealthStore.hour
    static let tenMinutes = HealthStore.heartBucket

    /// The mark a copy starts from (Unix ms): what was recorded up to an hour before it is in Apple Health. Nil to
    /// begin with the last 30 days.
    ///
    /// - Parameters:
    ///   - mark: the one the last copy left.
    ///   - change: the oldest thing that came in since then (`HealthStore.takeOldestChange`). The band may send hours
    ///     that got lost on the way again long after a copy went past them.
    ///   - isFirst: Tether has just started. What came in late shortly before isn't known any more, so the copy goes
    ///     back a day.
    public static func mark(_ mark: Int64?, change: Int64?, isFirst: Bool, now: Int64) -> Int64? {
        // A mark ahead of now comes from a clock that was wrong, and would keep out everything until then.
        guard let mark, mark <= now + 5 * HealthStore.minute else { return nil }
        let changed = min(change ?? now, isFirst ? now - HealthStore.day : now)
        return min(mark, changed + overlap)
    }

    /// The first moment a copy sends.
    public static func start(mark: Int64?, now: Int64) -> Int64 {
        max((mark ?? 0) - overlap, now - window)
    }

    /// The mark a copy that worked leaves. `asked` is when Tether last asked the band for its data and got it
    /// (`HealthStore.lastAsked`). Until it has, the four weeks the band sends first are still to come.
    public static func mark(copiedFrom mark: Int64?, asked: Int64?) -> Int64? { asked ?? mark }

    /// True when Apple Health allows a kind of data it didn't at the last copy: its last 30 days are missing there.
    public static func addsKind(_ allowed: [String], to before: [String]?) -> Bool {
        !Set(allowed).isSubset(of: before ?? [])
    }

    /// One sample of steps, distance, active calories, heart rate or blood oxygen.
    public struct Reading: Equatable, Sendable {
        public enum Kind: String, CaseIterable, Sendable {
            case steps, distance, calories, heart, spo2
        }

        public let kind: Kind
        /// Steps, metres, kilocalories, beats a minute or percent.
        public let value: Double
        /// Unix ms.
        public let start: Int64
        public let end: Int64

        /// Its name in Apple Health, after "tether.".
        public var name: String { "\(kind.rawValue).\(start)" }
    }

    /// What the store holds from `from` to `now`: steps, distance and calories in stretches of ten minutes, the heart
    /// rate of ten minutes each, and single blood oxygen readings. A stretch that isn't over yet ends now; the next
    /// copy writes it again whole.
    public static func readings(in store: HealthStore, from: Int64, now: Int64) -> [Reading] {
        var out: [Reading] = []
        // Of the ten minutes in which the health data was deleted, the store holds only the end. What was copied of
        // them before stays as it is.
        let deleted = store.beganAfresh ?? .min
        func isWhole(_ start: Int64) -> Bool { deleted < start || deleted >= start + tenMinutes }
        func add(_ kind: Reading.Kind, _ value: Double, _ start: Int64, _ end: Int64) {
            out.append(Reading(kind: kind, value: value, start: start, end: max(start, min(end, now))))
        }
        for b in store.activityBuckets(from: from, to: now, bucket: tenMinutes) where isWhole(b.start) {
            add(.steps, Double(b.steps), b.start, b.end)
            if b.distance > 0 { add(.distance, b.distance, b.start, b.end) }
            if b.calories > 0 { add(.calories, b.calories, b.start, b.end) }
        }
        // The store keeps the ten minutes a heart rate was measured in, not the moment.
        for r in store.heartRates(from: from, to: now) where (25...250).contains(r.value) && isWhole(r.at) {
            add(.heart, Double(r.value), r.at, r.at + tenMinutes)
        }
        let date = Date(timeIntervalSince1970: TimeInterval(now) / 1000)
        for r in store.spo2Readings(now: date, days: 31)
        where r.at >= from && r.at <= now && (50...100).contains(r.value) {
            add(.spo2, Double(r.value), r.at, r.at)
        }
        return out
    }

    // MARK: Sleep

    /// Sleeps that ended longer ago than this are left as they are: two days before the store drops them. For one an
    /// earlier build may have written, that counts from this build's first copy.
    static let sleepWindow = 28 * HealthStore.day
    /// What was written of a sleep is remembered for this long after its end.
    static let sleepMemory = 40 * HealthStore.day
    /// Asleep, without a stage the band measured.
    public static let asleep = 0

    /// One stretch asleep or awake.
    public struct Stretch: Equatable, Sendable {
        /// Unix ms.
        public let start: Int64
        public let end: Int64
        /// A stage (`HealthCodec.SleepStageKind`), or `asleep`.
        public let kind: Int
        /// The time zone the iPhone was in when the sleep ended, such as "Asia/Kolkata".
        public let zone: String

        /// Its name in Apple Health, after "tether.": its own start, which neither a flight nor another sleep that day
        /// changes.
        public var name: String { "sleep.\(start)" }
        var key: String { String(start) }
        var entry: String { "\(end):\(kind)" }
    }

    /// A night or a nap: its stretches in time order, none over another.
    public struct Sleep: Equatable, Sendable {
        public let start: Int64
        public let end: Int64
        public let stretches: [Stretch]
    }

    /// Every sleep in the store: in the stages the band measured (never Tether's estimate), else in the parts the band
    /// recorded. The time between two parts was time awake.
    public static func sleeps(in store: HealthStore) -> [Sleep] {
        store.sleepNights().flatMap { night -> [Sleep] in
            func parts(_ start: Int64, _ end: Int64) -> [(start: Int64, end: Int64, kind: Int)] {
                store.sleepParts(from: start, to: end).map { (start: $0.start, end: $0.end, kind: asleep) }
            }
            let stages = night.estimated ? [] : night.blocks.map { (start: $0.start, end: $0.end, kind: $0.kind) }
            let all = [stages.isEmpty ? parts(night.start, night.end) : stages]
                + night.naps.map { parts($0.start, $0.end) }
            return all.compactMap { sleep($0, in: store) }
        }
    }

    private static func sleep(_ parts: [(start: Int64, end: Int64, kind: Int)], in store: HealthStore) -> Sleep? {
        guard let zone = parts.map({ $0.end }).max().map({ store.timeZoneName(at: $0) }) else { return nil }
        var out: [Stretch] = []
        for part in parts.sorted(by: { $0.start < $1.start }) {
            let reached = out.last?.end ?? part.start, start = max(part.start, reached)
            // Apple asks for samples shorter than a day.
            guard part.end > start, part.end - start < HealthStore.day else { continue }
            // A gap of 2 minutes or less is only how the band rounds its records.
            if start > reached + 2 * HealthStore.minute {
                out.append(Stretch(start: reached, end: start, kind: HealthCodec.SleepStageKind.awake, zone: zone))
            }
            out.append(Stretch(start: start, end: part.end, kind: part.kind, zone: zone))
        }
        guard let first = out.first, let last = out.last else { return nil }
        return Sleep(start: first.start, end: last.end, stretches: out)
    }

    /// What a copy does with the sleep in Apple Health.
    public struct SleepCopy: Equatable, Sendable {
        /// Stretches to write, new or changed. They go in before anything is taken out, so no night is ever missing.
        public var write: [Stretch] = []
        /// Names of stretches to take out, after "tether.": the band has corrected the times of that sleep.
        public var remove: [String] = []
        /// What builds up to 41 may have written of these sleeps, to take out.
        public var earlier: [Earlier] = []
        /// What is in Apple Health after that, to keep for the next copy: a stretch's start, then its end and kind.
        public var written: [String: String]
        /// Sleeps that wait for a later copy, because something has to be taken out for them.
        public var waiting = 0
    }

    /// Builds up to 41 named a stretch by the day its sleep ended on and its place in that day, so a flight or a nap
    /// could give it another's name. Of these names, those that share time with the sleep go.
    public struct Earlier: Equatable, Sendable {
        /// After "tether.".
        public let names: [String]
        /// Unix ms, a second inside the sleep at both ends: what only touches the sleep stays.
        public let start: Int64
        public let end: Int64
    }

    /// Makes Apple Health hold the sleeps of the last 28 days as the store has them. Something written before is taken
    /// out only when the store has a sleep at that time and it isn't part of it: the band corrected its times.
    ///
    /// - Parameters:
    ///   - written: what the copy before left in Apple Health (`SleepCopy.written`).
    ///   - namedSince: when this install began to name stretches by their start (Unix ms). An earlier build, or this
    ///     one before it was installed again, may have written a sleep that began before that, or a part of it.
    ///   - canRemove: the iPhone is unlocked. While it's locked Apple Health takes new samples but gives none back.
    public static func sleepCopy(_ sleeps: [Sleep], written: [String: String], namedSince: Int64, canRemove: Bool,
                                 now: Int64) -> SleepCopy {
        var copy = SleepCopy(written: written.filter { (writtenEnd($0.value) ?? 0) >= now - sleepMemory })
        let current = Set(sleeps.flatMap { $0.stretches.map(\.key) })
        for sleep in sleeps where sleep.end <= now {
            let isNew = sleep.start <= namedSince && sleep.stretches.allSatisfy { copy.written[$0.key] == nil }
            // When the first copy breaks off, a sleep may be there under both names, and the next copy may come hours
            // later. What the first one reached stays within reach.
            guard sleep.end >= (isNew ? min(namedSince, now) : now) - sleepWindow else { continue }
            let changed = sleep.stretches.filter { copy.written[$0.key] != $0.entry }
            let outdated = copy.written.compactMap { key, entry -> String? in
                guard !current.contains(key), let start = Int64(key), let end = writtenEnd(entry),
                      start < sleep.end, end > sleep.start else { return nil }
                return key
            }
            guard !changed.isEmpty || !outdated.isEmpty else { continue }
            guard canRemove || (outdated.isEmpty && !isNew) else {
                copy.waiting += 1
                continue
            }
            copy.write += changed
            copy.remove += outdated.sorted().map { "sleep.\($0)" }
            if isNew { copy.earlier.append(earlier(sleep)) }
            for stretch in changed { copy.written[stretch.key] = stretch.entry }
            for key in outdated { copy.written[key] = nil }
        }
        return copy
    }

    /// The same list for a copy that writes everything again. What was written stays known, so it can still be taken
    /// out.
    public static func writtenAgain(_ written: [String: String]) -> [String: String] {
        written.compactMapValues { entry in writtenEnd(entry).map { "\($0):-" } }
    }

    private static func writtenEnd(_ entry: String) -> Int64? { Int64(entry.prefix { $0 != ":" }) }

    private static func earlier(_ sleep: Sleep) -> Earlier {
        // The day a sleep ended on depends on the time zone, from 12 hours behind UTC to 14 ahead of it. The first
        // part of a night may have been a sleep of its own the evening before.
        let utc = LocalTime.calendar(TimeZone(secondsFromGMT: 0) ?? .current)
        let first = sleep.start - 12 * HealthStore.hour, last = sleep.end + 14 * HealthStore.hour
        let moments = Array(stride(from: first, to: last, by: Int(12 * HealthStore.hour))) + [last]
        let days = Set(moments.map { HealthStore.dayKey(ms: $0, utc) })
        let names = days.sorted().flatMap { day in (0..<60).map { "sleep.\(day).\($0)" } }
        return Earlier(names: names, start: sleep.start + 1_000, end: max(sleep.start + 2_000, sleep.end - 1_000))
    }

    // MARK: Workouts

    /// A workout Apple Health doesn't take is tried again for this long.
    static let workoutPatience = 3 * HealthStore.day

    /// The workouts of the last 30 days. One that ends ahead of the iPhone's clock waits until it's over: Apple Health
    /// would refuse it.
    public static func workouts(in store: HealthStore, now: Int64) -> [Workout] {
        store.workouts.filter { $0.end > $0.start && $0.end >= now - window && $0.end <= now }
    }

    /// True when Apple Health may already hold a workout that is about to go in: it was over when the last copy began
    /// (Unix ms), or this install knows of none, so an earlier one or an earlier build may have written it. While the
    /// iPhone is locked it waits, because what may be there can't be taken out.
    public static func mayBeThere(_ workout: Workout, lastCopy: Int64?) -> Bool {
        lastCopy.map { workout.end <= $0 } ?? true
    }

    /// The pause that makes a workout count for the time moving, Unix ms, or nil without one. The band says how long
    /// the pauses were in all, not when, so they go at the end as one.
    public static func pause(of workout: Workout) -> (start: Int64, end: Int64)? {
        guard workout.pausedSeconds > 0, workout.seconds > 0 else { return nil }
        return (workout.start + Int64(workout.seconds) * 1_000, workout.end)
    }

    /// True when a workout Apple Health didn't take is left out for good: at once when Apple Health calls it invalid,
    /// after 3 days when the copy failed for another reason, such as a full iPhone or a connection that broke.
    public static func leavesOut(isInvalid: Bool, failingSince: Int64?, now: Int64) -> Bool {
        isInvalid || now - (failingSince ?? now) > workoutPatience
    }

    // MARK: Words

    /// "steps", "steps and sleep", "steps, distance and sleep".
    public static func list(_ words: [String]) -> String {
        guard let last = words.last, words.count > 1 else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " and " + last
    }
}

extension HealthStore {
    /// The time zone the iPhone was in at a moment (Unix ms), such as "Asia/Kolkata".
    public func timeZoneName(at ms: Int64) -> String { calendar(at: ms).timeZone.identifier }
}
