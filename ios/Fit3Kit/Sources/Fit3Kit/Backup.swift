// Tether for iPhone. A backup of what Tether keeps on the iPhone, as one JSON file: the health data, each
// night's raw sleep detail, the profile, the goals and the profile picture. Reading one back checks the
// whole file first: its size, its kind and version, how many entries each part has, and that every time,
// day, number and text in it is one Tether could have written. A file that fails any check is refused as a
// whole, before anything on the iPhone changes. The app then makes the picture again from its pixels.
import Foundation

/// The health part of a backup: what the health file holds, and each night's raw sleep detail.
public struct HealthBackup {
    var snapshot: HealthStore.Snapshot
    var details: [String: HealthStore.DetailEntry]

    /// True when it holds no steps, readings, sleep or workouts.
    public var isEmpty: Bool {
        snapshot.bins.isEmpty && snapshot.days.isEmpty && snapshot.heart.isEmpty && snapshot.stressLog.isEmpty
            && snapshot.spo2Log.isEmpty && snapshot.episodes.isEmpty && snapshot.restDays.isEmpty
            && snapshot.workouts.isEmpty
    }

    /// Days with steps, nights with sleep and workouts, to show what a backup holds.
    public func counts(calendar: Calendar) -> (stepDays: Int, nights: Int, workouts: Int) {
        let clock = LocalTime(snapshot.zones, current: calendar.timeZone)
        var keys = HealthStore.DayKeys(clock)
        var days = Set(snapshot.days.filter { $0.value.steps > 0 }.keys)
        for (start, bin) in snapshot.bins where bin.c > 0 { days.insert(keys.key(Int64(start))) }
        var nights = Set(snapshot.restDays.keys)
        for sleep in HealthStore.sleeps(snapshot.episodes, clock) {
            guard let start = sleep.map(\.start).min(), let end = sleep.map(\.end).max(),
                  HealthStore.isNight(start: start, end: end, clock) else { continue }
            nights.insert(clock.day(end))
        }
        return (days.count, nights.count, snapshot.workouts.count)
    }
}

public struct TetherBackup {
    public static let kind = "tether-backup"
    public static let version = 1
    /// Larger files aren't read. A full backup (400 days of totals, 30 days of minutes, 120 days of
    /// readings, 30 nights of detail and 1,000 workouts) comes to a few megabytes.
    public static let maxBytes = 24 * 1024 * 1024
    /// The picture is a JPEG at most 600 pixels across, so well under this.
    public static let maxPhotoBytes = 2 * 1024 * 1024

    public var created: Date
    /// The Tether that wrote it, such as "build 33".
    public var app: String
    public var health: HealthBackup
    public var profile: UserProfile
    public var goals: ActivityGoals
    /// The profile picture as Tether saved it, a JPEG; nil without one.
    public var photo: Data?

    public init(created: Date, app: String, health: HealthBackup, profile: UserProfile, goals: ActivityGoals,
                photo: Data?) {
        self.created = created
        self.app = app
        self.health = health
        self.profile = profile
        self.goals = goals
        self.photo = photo
    }

    /// Why a file was refused.
    public enum Problem: Error, Equatable {
        case tooLarge
        case notABackup
        case newerVersion
        /// A backup with something wrong in it; the words say what, for the log.
        case damaged(String)

        /// For the person.
        public var message: String {
            switch self {
            case .tooLarge: return "This file is too large to be a Tether backup."
            case .notABackup: return "This file isn't a Tether backup."
            case .newerVersion: return "This backup is from a newer version of Tether. Update Tether, then restore it."
            case .damaged: return "This backup is damaged or was changed, so Tether didn't use it."
            }
        }
    }

    // MARK: The file

    private struct Header: Decodable {
        var kind: String?
        var version: Int?
    }

    fileprivate struct File: Codable {
        var kind: String
        var version: Int
        /// Unix ms.
        var created: Int64
        var app: String
        var health: HealthStore.Snapshot
        var sleepDetail: [String: HealthStore.DetailEntry]
        var profile: UserProfile
        var goals: ActivityGoals
        /// The JPEG, base64.
        var photo: String?
    }

    /// The file's bytes: compact JSON.
    public func encoded() throws -> Data {
        let file = File(kind: Self.kind, version: Self.version, created: HealthStore.ms(created), app: app,
                        health: health.snapshot, sleepDetail: health.details, profile: profile, goals: goals,
                        photo: photo?.base64EncodedString())
        return try JSONEncoder().encode(file)
    }

    /// Reads a backup and checks all of it. Throws a `Problem` for anything but a backup as Tether wrote it.
    public static func decode(_ raw: Data, now: Date, maxBytes: Int = TetherBackup.maxBytes) throws -> TetherBackup {
        guard raw.count <= maxBytes else { throw Problem.tooLarge }
        let blank: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
        guard raw.first(where: { !blank.contains($0) }) == UInt8(ascii: "{") else { throw Problem.notABackup }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: raw), header.kind == kind else {
            throw Problem.notABackup
        }
        guard let fileVersion = header.version, fileVersion >= 1 else { throw Problem.damaged("it has no version") }
        guard fileVersion <= version else { throw Problem.newerVersion }
        let file: File
        do {
            if let strict = HealthStore.Snapshot.strict { decoder.userInfo[strict] = true }
            file = try decoder.decode(File.self, from: raw)
        } catch {
            throw Problem.damaged(describe(error))
        }
        let check = Checker(now: now)
        try check.file(file)
        var photo: Data?
        if let text = file.photo {
            guard text.utf8.count <= (maxPhotoBytes / 3 + 1) * 4, let bytes = Data(base64Encoded: text),
                  !bytes.isEmpty, bytes.count <= maxPhotoBytes, bytes.starts(with: [0xFF, 0xD8, 0xFF]) else {
                throw Problem.damaged("the picture isn't a JPEG")
            }
            photo = bytes
        }
        return TetherBackup(created: Date(timeIntervalSince1970: TimeInterval(file.created) / 1000), app: file.app,
                            health: HealthBackup(snapshot: file.health, details: file.sleepDetail),
                            profile: file.profile.cleaned(now: now), goals: file.goals, photo: photo)
    }

    /// Where decoding stopped, for the log. Keys from the file are cut short.
    static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return "it can't be read" }
        var context: DecodingError.Context?
        if case .typeMismatch(_, let c) = error { context = c }
        else if case .valueNotFound(_, let c) = error { context = c }
        else if case .keyNotFound(_, let c) = error { context = c }
        else if case .dataCorrupted(let c) = error { context = c }
        let path = (context?.codingPath ?? []).map { $0.intValue.map(String.init) ?? $0.stringValue }
            .joined(separator: ".")
        return path.isEmpty ? "it can't be read" : "it can't be read at \(path.prefix(120))"
    }

    // MARK: File names

    /// "Tether backup 2026-12-14.json": one a day, replaced by a later one that day.
    public static func fileName(day: String) -> String { "Tether backup \(day).json" }

    /// Before a restore replaces the data, what was there goes into this file, which Tether never removes.
    public static func beforeRestoringName(day: String) -> String { "Tether backup \(day) before restoring.json" }

    /// "YYYY-MM-DD" of `date` on `calendar`.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        HealthStore.dayKey(date, calendar)
    }

    /// The day in a daily backup's name, or nil for any other file.
    public static func day(ofDailyName name: String) -> String? {
        let prefix = "Tether backup ", suffix = ".json"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix), name.count == prefix.count + 10 + suffix.count else {
            return nil
        }
        let day = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        return Checker.isDay(day) ? day : nil
    }

    /// Tether's daily backups beyond the newest `keep`, to remove. No other file counts.
    public static func outdated(_ names: [String], keep: Int) -> [String] {
        let daily = names.compactMap { name in day(ofDailyName: name).map { (name, $0) } }.sorted { $0.1 > $1.1 }
        return daily.dropFirst(max(0, keep)).map(\.0)
    }
}

// MARK: Checks

/// Every check a backup's contents must pass. The limits sit well above what Tether keeps, so a backup it
/// wrote always passes, and well inside what could make the app misbehave.
private struct Checker {
    /// 1 January 2000, as for workouts.
    static let earliest: Int64 = 946_684_800_000
    static let maxText = 200
    let latest: Int64

    init(now: Date) {
        latest = HealthStore.ms(now) + 2 * HealthStore.day
    }

    private func fail(_ why: String) -> TetherBackup.Problem { .damaged(why) }

    func time(_ t: Int64, _ what: String) throws {
        guard t >= Self.earliest, t <= latest else { throw fail("\(what) has an impossible time") }
    }

    func span(_ start: Int64, _ end: Int64, upTo longest: Int64, _ what: String) throws {
        try time(start, what)
        try time(end, what)
        guard start <= end, end - start <= longest else { throw fail("\(what) has impossible times") }
    }

    func number<T: Comparable>(_ value: T, _ range: ClosedRange<T>, _ what: String) throws {
        guard range.contains(value) else { throw fail("\(what) is out of range") }
    }

    func real(_ value: Double, _ range: ClosedRange<Double>, _ what: String) throws {
        guard value.isFinite, range.contains(value) else { throw fail("\(what) is out of range") }
    }

    func count(_ n: Int, _ limit: Int, _ what: String) throws {
        guard n <= limit else { throw fail("it has too many \(what)") }
    }

    func text(_ s: String, _ what: String) throws {
        guard s.utf8.count <= Self.maxText else { throw fail("\(what) is too long") }
    }

    /// "YYYY-MM-DD" for a real day from 2000 to 2100.
    static func isDay(_ key: String) -> Bool {
        let b = Array(key.utf8)
        guard b.count == 10, b[4] == UInt8(ascii: "-"), b[7] == UInt8(ascii: "-") else { return false }
        func digits(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                guard (48...57).contains(b[i]) else { return nil }
                value = value * 10 + Int(b[i] - 48)
            }
            return value
        }
        guard let y = digits(0..<4), let m = digits(5..<7), let d = digits(8..<10), (2000...2100).contains(y),
              (1...12).contains(m) else { return false }
        let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...lengths[m - 1]).contains(d)
    }

    func reading(_ r: HealthStore.Reading, _ what: String) throws {
        try number(r.value, 0...10_000, what)
        if let v = r.min { try number(v, 0...10_000, what) }
        if let v = r.max { try number(v, 0...10_000, what) }
        try time(r.at, what)
    }

    func file(_ f: TetherBackup.File) throws {
        try text(f.app, "the app's version")
        try time(f.created, "the backup")
        try health(f.health)
        try details(f.sleepDetail)
        guard f.goals.isValid else { throw fail("a goal is out of range") }
    }

    func health(_ s: HealthStore.Snapshot) throws {
        guard s.version <= HealthStore.Snapshot.currentVersion else { throw TetherBackup.Problem.newerVersion }
        guard s.version >= 1 else { throw fail("the health data's version is out of range") }
        try count(s.bins.count, 100_000, "minutes of steps")
        for (start, bin) in s.bins {
            try time(Int64(start), "a minute of steps")
            for v in [bin.c, bin.w, bin.r] { try number(v, 0...100_000, "a minute's steps") }
            try real(bin.d, 0...1_000_000, "a minute's distance")
            try real(bin.k, 0...100_000, "a minute's calories")
            try number(bin.t, 0...86_400_000, "a minute's active time")
        }
        try count(s.days.count, 500, "days")
        for (key, total) in s.days {
            guard Self.isDay(key) else { throw fail("a day isn't a real day") }
            try number(total.steps, 0...10_000_000, "a day's steps")
            try real(total.distance, 0...10_000_000, "a day's distance")
            try real(total.calories, 0...1_000_000, "a day's calories")
            try number(total.active, 0...1_000_000_000, "a day's active time")
            try real(total.floors, 0...100_000, "a day's floors")
        }
        try count(s.floors.count, 100_000, "floor records")
        for (at, floors) in s.floors {
            try time(Int64(at), "floors")
            try real(floors, 0...100_000, "floors")
        }
        for (log, what, limit) in [(s.heart, "heart rate readings", 10_000), (s.stressLog, "stress readings", 200_000),
                                   (s.spo2Log, "blood oxygen readings", 200_000)] {
            try count(log.count, limit, what)
            for (at, r) in log {
                try time(Int64(at), what)
                try reading(r, what)
            }
        }
        for r in [s.heartRate, s.stress, s.spo2].compactMap({ $0 }) { try reading(r, "a latest reading") }
        try count(s.episodes.count, 2_000, "sleeps")
        var sleepIds = Set<String>()
        for e in s.episodes {
            try text(e.id, "a sleep's id")
            guard sleepIds.insert(e.id).inserted else { throw fail("two sleeps have the same id") }
            try span(e.start, e.end, upTo: 2 * HealthStore.day, "a sleep")
            if let score = e.score { try number(score, 0...1_000, "a sleep score") }
        }
        try count(s.stages.count, 50_000, "sleep stages")
        for st in s.stages {
            try text(st.sleepId, "a sleep stage's night")
            try span(st.start, st.end, upTo: 2 * HealthStore.day, "a sleep stage")
            try number(st.kind, 0...10_000_000, "a sleep stage's kind")
        }
        try count(s.restDays.count, 500, "nights in numbers")
        for (key, night) in s.restDays {
            guard Self.isDay(key) else { throw fail("a night isn't on a real day") }
            try span(night.start, night.end, upTo: 3 * HealthStore.day, "a night in numbers")
            try number(night.minutes, 0...10_000, "a night's minutes")
            if let score = night.score { try number(score, 0...1_000, "a night's score") }
            if let resting = night.resting { try number(resting, 0...10_000, "a night's heart rate") }
        }
        try count(s.workouts.count, HealthStore.keepWorkouts, "workouts")
        var workoutIds = Set<String>()
        for w in s.workouts {
            guard workoutIds.insert(w.id).inserted else { throw fail("two workouts have the same id") }
            try workout(w)
        }
        if let t = s.lastSync { try time(t, "the last sync") }
        if let t = s.lastAsked { try time(t, "the last data request") }
        if let t = s.lastFullSync { try time(t, "the last full sync") }
        try count(s.zones.count, LocalTime.keep, "time zones")
        for entry in s.zones {
            try time(entry.from, "a time zone")
            guard TimeZone(identifier: entry.zone) != nil else { throw fail("a time zone isn't a real one") }
        }
        if let t = s.clearedBefore { try time(t, "the last deletion") }
    }

    func workout(_ w: Workout) throws {
        try text(w.id, "a workout's id")
        try number(w.kind, 0...10_000_000, "a workout's kind")
        try span(w.start, w.end, upTo: 48 * HealthStore.hour, "a workout")
        if let v = w.activeMs { try number(v, 0...(48 * 3_600_000), "a workout's moving time") }
        if let v = w.distance { try real(v, 0...10_000_000, "a workout's distance") }
        if let v = w.steps { try number(v, 0...10_000_000, "a workout's steps") }
        for v in [w.maxSpeed, w.meanSpeed].compactMap({ $0 }) { try real(v, 0...1_000, "a workout's speed") }
        for v in [w.maxCadence, w.meanCadence, w.maxHeart, w.minHeart].compactMap({ $0 }) {
            try number(v, 0...10_000, "a workout's cadence or heart rate")
        }
        // A sample about every 10 seconds of moving: 48 hours is 17,280.
        try count(w.at.count, 20_000, "workout samples")
        for v in w.at { try number(v, 0...1_000_000, "a workout sample's time") }
        for v in w.heart { try number(v, 0...10_000, "a workout sample's heart rate") }
        for v in w.metres { try number(v, 0...10_000_000, "a workout sample's distance") }
    }

    func details(_ all: [String: HealthStore.DetailEntry]) throws {
        try count(all.count, HealthStore.keepDetails, "nights of sleep detail")
        for (key, entry) in all {
            try text(key, "a night's detail")
            if let id = entry.sleepId { try text(id, "a night's detail") }
            try time(entry.at, "a night's detail")
            // A night is about 20 KB.
            guard entry.data.utf8.count <= 2_000_000, let bytes = Data(base64Encoded: entry.data),
                  bytes.count <= 1_500_000 else { throw fail("a night's detail can't be read") }
        }
    }
}
