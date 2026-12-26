// Tether for iPhone. On-device health history: steps, floors, heart rate, stress, blood oxygen, sleep and
// workouts.
// Everything stays in one file on the phone; there is no server. The band resends about four weeks of
// records on almost every new connection, so the store keeps the raw minutes for longer than that and
// treats every record as possibly seen before: a replay never counts twice and never forces a save.
// The sleep rules port Fit3Sleep from yuriyurin/Fit3-App (GPL-3.0-only).
import Foundation

public final class HealthStore {
    // MARK: Stored shapes

    public struct Reading: Codable, Equatable {
        public var value: Int
        public var min: Int?
        public var max: Int?
        /// Unix ms.
        public var at: Int64
        /// A heart-rate bucket worked out from a record's minute-by-minute data.
        public var fromMinutes: Bool?
        /// The different values of a heart-rate bucket with several readings taken one by one: `value` is their
        /// average.
        public var spots: [Int]?

        public init(value: Int, min: Int? = nil, max: Int? = nil, at: Int64, fromMinutes: Bool? = nil, spots: [Int]? = nil) {
            self.value = value
            self.min = min
            self.max = max
            self.at = at
            self.fromMinutes = fromMinutes
            self.spots = spots
        }
    }

    public struct Episode: Codable, Equatable {
        public var id: String
        public var start: Int64
        public var end: Int64
        public var score: Int?
    }

    public struct Stage: Codable, Equatable {
        public var sleepId: String
        public var start: Int64
        public var end: Int64
        public var kind: Int
    }

    /// One minute of steps: count, walk, run, distance (m), calories (kcal), active time (ms).
    struct Bin: Codable, Equatable {
        var c: Int
        var w: Int
        var r: Int
        var d: Double
        var k: Double
        var t: Int
    }

    /// A day whose minutes were folded away.
    struct DayTotal: Codable, Equatable {
        /// The most of each that a day can have, far above what anybody does. A backup may have no more either
        /// (`TetherBackup`), so one Tether wrote can always be restored.
        static let most = (steps: 10_000_000, distance: 1_000_000_000.0, calories: 100_000_000.0, active: 1_000_000_000,
                           floors: 100_000.0)

        var steps = 0
        var distance = 0.0
        var calories = 0.0
        var active = 0
        var floors = 0.0

        init() {}

        mutating func add(_ bin: Bin) {
            steps = min(steps + bin.c, Self.most.steps)
            distance = min(distance + bin.d, Self.most.distance)
            calories = min(calories + bin.k, Self.most.calories)
            active = min(active + bin.t, Self.most.active)
        }

        mutating func add(floors count: Double) { floors = min(floors + count, Self.most.floors) }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            steps = try c.decodeIfPresent(Int.self, forKey: .steps) ?? 0
            distance = try c.decodeIfPresent(Double.self, forKey: .distance) ?? 0
            calories = try c.decodeIfPresent(Double.self, forKey: .calories) ?? 0
            active = try c.decodeIfPresent(Int.self, forKey: .active) ?? 0
            floors = try c.decodeIfPresent(Double.self, forKey: .floors) ?? 0
        }
    }

    /// A day's night and its resting heart rate in a few numbers. They stay as long as the step totals, after
    /// the sleep and the heart rates they come from are dropped.
    public struct RestDay: Codable, Equatable, Sendable {
        /// Unix ms when the night started and ended.
        public var start: Int64
        public var end: Int64
        /// Minutes asleep in the night, naps apart.
        public var minutes: Int
        /// The band's sleep score, 0-100.
        public var score: Int?
        /// The lowest 10-minute average heart rate of the night; nil without heart rates in it, or when it was
        /// shorter than 3 hours: too short for the heart to settle.
        public var resting: Int?
    }

    struct Snapshot: Codable {
        static let currentVersion = 2

        var version = Snapshot.currentVersion
        var bins: [Int: Bin] = [:]          // start ms -> minute
        var days: [String: DayTotal] = [:]  // "YYYY-MM-DD" -> folded totals
        var floors: [Int: Double] = [:]     // ms -> floors climbed then
        var heart: [Int: Reading] = [:]     // 10-minute bucket start ms -> heart rate in it
        var stressLog: [Int: Reading] = [:] // ms -> reading
        var spo2Log: [Int: Reading] = [:]   // ms -> reading
        var heartRate: Reading?
        var stress: Reading?
        var spo2: Reading?
        var episodes: [Episode] = []
        var stages: [Stage] = []
        var restDays: [String: RestDay] = [:] // "YYYY-MM-DD" -> its night, once the sleep itself is dropped
        var workouts: [Workout] = []        // newest first
        var lastSync: Int64?
        /// When Tether last asked the band for its data and got it: the next sync asks only for what came
        /// after (less a margin). A sync the band starts on its own doesn't move it.
        var lastAsked: Int64?
        /// The last of those that asked for everything the band keeps, not just what's new.
        var lastFullSync: Int64?
        /// The time zones the iPhone was in, oldest first.
        var zones: [LocalTime.Entry] = []
        /// When the person deleted the health data: what the band recorded before that stays out.
        var clearedBefore: Int64?
        /// When Tether last began with an empty store because its file couldn't be used.
        var startedAfresh: Int64?

        init() {}

        /// Set in a decoder's `userInfo` to refuse a snapshot with a part missing or a workout that can't be read,
        /// instead of loading the rest. A backup is read this way: one that's damaged is refused whole.
        static let strict = CodingUserInfoKey(rawValue: "tether.strict")

        // Every key is optional, so a file from an older version still loads.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let strict = Self.strict.flatMap { decoder.userInfo[$0] as? Bool } ?? false
            if strict {
                for key: CodingKeys in [.version, .bins, .days, .floors, .heart, .stressLog, .spo2Log, .episodes, .stages,
                                        .workouts] where !c.contains(key) {
                    throw DecodingError.keyNotFound(key, .init(codingPath: c.codingPath, debugDescription: "missing"))
                }
            }
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            bins = try c.decodeIfPresent([Int: Bin].self, forKey: .bins) ?? [:]
            days = try c.decodeIfPresent([String: DayTotal].self, forKey: .days) ?? [:]
            floors = try c.decodeIfPresent([Int: Double].self, forKey: .floors) ?? [:]
            heart = try c.decodeIfPresent([Int: Reading].self, forKey: .heart) ?? [:]
            stressLog = try c.decodeIfPresent([Int: Reading].self, forKey: .stressLog) ?? [:]
            spo2Log = try c.decodeIfPresent([Int: Reading].self, forKey: .spo2Log) ?? [:]
            heartRate = try c.decodeIfPresent(Reading.self, forKey: .heartRate)
            stress = try c.decodeIfPresent(Reading.self, forKey: .stress)
            spo2 = try c.decodeIfPresent(Reading.self, forKey: .spo2)
            episodes = try c.decodeIfPresent([Episode].self, forKey: .episodes) ?? []
            stages = try c.decodeIfPresent([Stage].self, forKey: .stages) ?? []
            restDays = try c.decodeIfPresent([String: RestDay].self, forKey: .restDays) ?? [:]
            // A workout that can't be read is left out, not the rest of the file with it.
            workouts = strict ? try c.decode([Workout].self, forKey: .workouts)
                : (try? c.decodeIfPresent([Lossy<Workout>].self, forKey: .workouts))?.compactMap(\.value) ?? []
            lastSync = try c.decodeIfPresent(Int64.self, forKey: .lastSync)
            lastAsked = try c.decodeIfPresent(Int64.self, forKey: .lastAsked)
            lastFullSync = try c.decodeIfPresent(Int64.self, forKey: .lastFullSync)
            zones = try c.decodeIfPresent([LocalTime.Entry].self, forKey: .zones) ?? []
            clearedBefore = try c.decodeIfPresent(Int64.self, forKey: .clearedBefore)
            startedAfresh = try c.decodeIfPresent(Int64.self, forKey: .startedAfresh)
        }
    }

    // MARK: Views of the data

    public struct DaySummary: Equatable {
        public var steps = 0
        public var distance = 0.0
        public var calories = 0.0
        public var activeMinutes = 0
        public var floors = 0.0
        public var hasData = false

        public init() {}
    }

    public struct DayPoint: Equatable, Identifiable {
        public let day: String
        public let steps: Int
        public let distance: Double
        public let calories: Double
        public let activeMinutes: Int
        public let floors: Double
        public let hasData: Bool
        public var id: String { day }
    }

    public struct StageMinutes: Equatable {
        public var deep = 0
        public var light = 0
        public var rem = 0
        public var awake = 0

        /// Minutes asleep in all three sleep stages.
        public var asleep: Int { deep + light + rem }
    }

    /// One stretch of one sleep stage, for the night's timeline.
    public struct StageBlock: Equatable, Identifiable {
        public let start: Int64
        public let end: Int64
        public let kind: Int
        public var id: Int64 { start }
        public var minutes: Int { Int((Double(end - start) / 60_000).rounded()) }
    }

    /// A stretch awake in the middle of a night.
    public struct Wake: Equatable, Sendable {
        /// Unix ms.
        public let start: Int64
        public let end: Int64
        public var minutes: Int { max(1, Int((Double(end - start) / 60_000).rounded())) }
    }

    /// A stretch of sleep: a nap, an evening sleep, or one part of a night.
    public struct SleepSpan: Equatable {
        /// Unix ms.
        public let start: Int64
        public let end: Int64
        /// Minutes asleep.
        public let minutes: Int
    }

    /// One day's sleep: its night, or its longest nap on a day without one, with the day's other sleeps as naps.
    public struct SleepNight: Equatable, Identifiable {
        /// The local day the sleep ended on, "YYYY-MM-DD".
        public let day: String
        /// Minutes asleep in the night: the whole time in bed, less the awake stages when the band
        /// measured stages. Tether's estimated stages leave it as the band recorded it. The naps are apart
        /// (`napMinutes`, `totalMinutes`).
        public let minutes: Int
        /// The band's sleep score, 0-100.
        public let score: Int?
        public let stages: StageMinutes?
        /// Unix ms when the night started and ended.
        public let start: Int64
        public let end: Int64
        /// Every stage stretch in time order (empty without stage data).
        public let blocks: [StageBlock]
        /// The stages are Tether's estimate from the band's minute-by-minute sleep record
        /// (`SleepEstimate`), not stages the band sent.
        public let estimated: Bool
        /// The times you woke up during the night, oldest first: awake stretches and gaps between the night's
        /// parts, with sleep before and after.
        public let wakes: [Wake]
        /// How many times you woke up during the night.
        public var awakenings: Int { wakes.count }
        /// The day's other sleeps, oldest first: naps, an evening sleep.
        public let naps: [SleepSpan]
        /// A night's sleep (`HealthStore.isNight`). False on a day the band recorded no night for: this is its
        /// longest nap then.
        public let isNight: Bool
        public var id: String { day }

        /// Minutes asleep in the naps.
        public var napMinutes: Int { naps.reduce(0) { $0 + $1.minutes } }
        /// Minutes asleep that day: the night and the naps together.
        public var totalMinutes: Int { minutes + napMinutes }

        /// Minutes from falling asleep to waking up.
        public var inBedMinutes: Int { Int((Double(end - start) / 60_000).rounded()) }
        /// Minutes awake or restless from falling asleep to waking up: the awake stages, the band's or
        /// Tether's estimate of them, and the gaps between the night's parts. Nil when nothing tells.
        public var awakeMinutes: Int? {
            guard let stages else { return wakes.isEmpty ? nil : max(0, inBedMinutes - minutes) }
            return max(0, inBedMinutes - minutes + (estimated ? stages.awake : 0))
        }
        /// Time asleep as a share of time in bed, 0-100; nil when nothing tells the time awake.
        public var efficiency: Int? {
            guard let awakeMinutes, inBedMinutes > 0 else { return nil }
            return max(0, min(100, Int((Double(inBedMinutes - awakeMinutes) * 100 / Double(inBedMinutes)).rounded())))
        }
    }

    /// Heart rate across one day: the 10-minute buckets and what they add up to.
    public struct HeartDay: Equatable {
        public let buckets: [Reading]
        /// The resting heart rate (`restingHeart`): the lowest 10-minute average of the night that ended that day,
        /// so it's there once the night is, and stays the same all day. Nil on a day without a night.
        public let resting: Int?
        /// A night ended that day. Without one a resting heart rate comes from the small hours (`restingHeart`).
        public let hasNight: Bool
        public var lowest: Int? { buckets.compactMap { $0.min ?? $0.value }.min() }
        public var highest: Int? { buckets.compactMap { $0.max ?? $0.value }.max() }
        public var average: Int? {
            buckets.isEmpty ? nil : Int((Double(buckets.reduce(0) { $0 + $1.value }) / Double(buckets.count)).rounded())
        }
    }

    // MARK: Storage

    /// Decodes to nil instead of failing, so one entry that can't be read doesn't take a whole list with it.
    struct Lossy<T: Decodable>: Decodable {
        let value: T?

        init(from decoder: Decoder) throws {
            value = try? T(from: decoder)
        }
    }

    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000
    static let heartBucket: Int64 = 600_000
    /// Raw one-minute step bins and floors are kept this long. The band resends up to 28 days on a new
    /// connection, and a minute is recognised as a replay only while its bin is still here.
    static let keepBinsDays: Int64 = 30
    static let keepDays: Int64 = 400      // folded day totals
    /// Heart rate in 10-minute buckets, and sleep, for the charts. After that each night leaves a `RestDay`,
    /// kept for `keepDays`.
    static let keepHistoryDays: Int64 = 30
    /// Stress and blood oxygen exist only when they're measured, so the latest one may be weeks old.
    static let keepReadingDays: Int64 = 120
    /// Raw sleep sensor data, about 20 KB a night, is kept as long as the sleep it belongs to. The band sends a
    /// record for each part of a split night and for each nap, so there may be several for each of the 30 days.
    static let keepDetails = 120
    /// Parts of sleep closer together than this are one sleep: the time between them is time awake.
    /// Further apart, they are two sleeps, such as a night and an afternoon nap.
    static let sleepGapMs: Int64 = 90 * 60_000
    /// Lying awake for longer than that in the small hours, from midnight to 5, doesn't end the night: up to this.
    static let nightGapMs: Int64 = 3 * 3_600_000
    /// Batches Tether couldn't read, kept as they came: the newest this many, in this many bytes of
    /// base64 (the newest one is always kept).
    static let keepUnreadBatches = 20
    static let keepUnreadBytes = 4 * 1024 * 1024
    /// Workouts are kept this long, the newest this many: about 3 KB an hour of workout.
    static let keepWorkoutDays: Int64 = 400
    static let keepWorkouts = 1_000
    /// The most that one day can have of each kind of record (`DayRoom`): far above what a band records. Only a band at
    /// fault, or a device that passes itself off as one, sends more. Without a limit that would make Tether too slow to
    /// start, for a month, and its data too large for a backup. As each day has its own limit, a day that goes wrong
    /// can't push out the others.
    static let keepBinsADay = 1_900
    static let keepFloorsADay = 600
    static let keepReadingsADay = 800
    static let keepSleepsADay = 32
    static let keepStagesADay = 320
    static let keepWorkoutsADay = 48
    static let keepWorkoutSamplesADay = 40_000
    static let keepDetailsADay = 24
    /// The most of everything, the newest of it: a little above what the days above can hold together.
    static let keepBins = 60_000
    static let keepFloors = 20_000
    static let keepReadings = 100_000
    static let keepSleeps = 1_000
    static let keepStages = 10_000
    /// All workouts together: 400 days with almost 3 hours of moving on each. Older ones keep their numbers.
    static let keepWorkoutSamples = 400_000
    /// The raw sleep records: one batch, a day's and all of them, the last two in base64. A night is about 28 KB of it.
    static let keepDetailSize = 1_500_000
    static let keepDetailBytesADay = 2_000_000
    static let keepDetailBytes = 8 * 1024 * 1024

    /// A night's raw sleep sensor data (type 139), base64, kept in its own file.
    struct DetailEntry: Codable, Equatable {
        var sleepId: String?
        var at: Int64
        var data: String
    }

    /// A batch Tether couldn't read, base64, kept in its own file so a later Tether can read it.
    struct UnreadEntry: Codable, Equatable {
        var type: Int
        var at: Int64
        var data: String
    }

    public let fileURL: URL?
    /// Day boundaries follow this time zone; nil means the phone's current one, as it changes.
    public var timeZone: TimeZone? {
        didSet { summaryCache = nil }
    }
    private(set) var data: Snapshot
    /// Counts every change to the stored data, so callers can tell whether anything new arrived.
    public private(set) var changes = 0
    /// Why the last load or save failed, for the log and the status line.
    public private(set) var lastError: String?
    /// The health file exists but couldn't be read (before the first unlock after a restart, say).
    /// Nothing is saved then, so the file isn't overwritten; `reloadIfNeeded` tries again.
    public private(set) var loadFailed = false
    private var dirty = false
    /// Sleep detail when there is no file (previews and checks).
    private var memoryDetails: [String: DetailEntry] = [:]
    /// Unread batches when there is no file (previews and checks).
    private var memoryUnread: [UnreadEntry] = []
    /// The kept unread batches were read again this launch.
    private var rereadDone = false
    private var summaryCache: (changes: Int, zone: String, value: [String: DaySummary])?
    private var restCache: (changes: Int, zone: String, value: [String: RestDay])?
    private var earlyCache: (changes: Int, zone: String, value: [String: Int])?
    private var localCache: (changes: Int, zone: String, value: LocalTime)?
    /// The time of the oldest record that brought something new, until `takeOldestChange` hands it out.
    private var oldestChange: Int64?
    /// Bumped whenever the sleep detail file may have changed, so the stage estimates are worked out again.
    private var detailVersion = 0
    /// Tether's stage estimates by the uuid of each night's type 16 record, with what they came from.
    private var estimateCache: (detail: Int, episodes: [Episode], stages: [String: [Stage]])?
    /// Where sleep detail goes: next to the main file.
    var detailURL: URL? { fileURL?.deletingLastPathComponent().appendingPathComponent("sleepdetail.json") }
    /// Where unread batches go: next to the main file.
    var unreadURL: URL? { fileURL?.deletingLastPathComponent().appendingPathComponent("unread.json") }

    public init(fileURL: URL?, timeZone: TimeZone? = nil) {
        self.fileURL = fileURL
        self.timeZone = timeZone
        data = Snapshot()
        load()
    }

    /// Application Support/Tether/health.json
    public static func defaultURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("Tether", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("health.json")
    }

    // MARK: Loading and saving

    private enum FileRead<T> {
        case loaded(T)
        case missing
        case unreadable(String)
        case corrupt(String)
    }

    private static func read<T: Decodable>(_ type: T.Type, at url: URL) -> FileRead<T> {
        let raw: Data
        do {
            raw = try Data(contentsOf: url)
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable(describe(error)) : .missing
        }
        do {
            return .loaded(try JSONDecoder().decode(T.self, from: raw))
        } catch {
            return .corrupt(describe(error))
        }
    }

    private func load() {
        detailVersion += 1
        guard let url = fileURL else { return }
        /// The file couldn't be used and is out of the way, under another name.
        var beganAfresh = false
        switch Self.read(Snapshot.self, at: url) {
        case .loaded(var snapshot):
            if snapshot.version > Snapshot.currentVersion {
                let kept = Self.moveAside(url)
                data = Snapshot()
                beganAfresh = kept != nil
                lastError = "the health file is from a newer version of Tether; it was kept as \(kept ?? "is")"
            } else {
                if snapshot.version < Snapshot.currentVersion { Self.migrate(&snapshot, timeZone ?? .autoupdatingCurrent) }
                data = snapshot
                lastError = nil
            }
            loadFailed = false
        case .missing:
            data = Snapshot()
            loadFailed = false
            lastError = nil
        case .unreadable(let why):
            loadFailed = true
            lastError = why
        case .corrupt(let why):
            let kept = Self.moveAside(url)
            data = Snapshot()
            beganAfresh = kept != nil
            loadFailed = false
            lastError = "the health file couldn't be read (\(why)); it was kept as \(kept ?? "is")"
        }
        dirty = false
        changes += 1
        if beganAfresh {
            // Written at once, or a start before the next sync would take this for a new install.
            let why = lastError
            data.startedAfresh = Self.ms(Date())
            dirty = true
            if save() { lastError = why }
        }
    }

    /// Opens the health file again if it couldn't be read before. True when the store can be used.
    @discardableResult
    public func reloadIfNeeded() -> Bool {
        if loadFailed { load() }
        return !loadFailed
    }

    /// Writes the data if anything changed since the last save. True when everything is on disk.
    @discardableResult
    public func save() -> Bool {
        guard !loadFailed else {
            lastError = lastError ?? "the health file couldn't be opened"
            return false
        }
        guard dirty else { return true }
        guard let url = fileURL else {
            dirty = false
            return true
        }
        do {
            try Self.write(try JSONEncoder().encode(data), to: url)
            dirty = false
            lastError = nil
            return true
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    static func write(_ raw: Data, to url: URL) throws {
        #if os(iOS)
        // Readable after the first unlock, so background syncs work while the phone is locked.
        try raw.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try raw.write(to: url, options: .atomic)
        #endif
    }

    /// Renames an unusable file to "<name>.bad-<time>" so nothing is lost; returns the new name.
    @discardableResult
    static func moveAside(_ url: URL) -> String? {
        let name = url.lastPathComponent + ".bad-\(Int(Date().timeIntervalSince1970))"
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: url, to: target)
            return name
        } catch {
            return nil
        }
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    /// Version 1 folded minutes older than exactly 14 days, so the day at that edge is split: part of it
    /// is a folded total, the rest still minutes. Fold the rest too, so the day counts both parts once,
    /// as version 1 showed. Minutes the band resends for a day that has a total are left out
    /// (`addStepBins`), so a total is never added to a copy of itself when the day folds.
    static func migrate(_ snapshot: inout Snapshot, _ zone: TimeZone) {
        var keys = DayKeys(LocalTime(snapshot.zones, current: zone))
        for (start, bin) in snapshot.bins {
            let key = keys.key(Int64(start))
            guard var total = snapshot.days[key] else { continue }
            total.add(bin)
            snapshot.days[key] = total
            snapshot.bins.removeValue(forKey: start)
        }
        snapshot.version = Snapshot.currentVersion
    }

    private func touch() {
        dirty = true
        changes += 1
        summaryCache = nil
    }

    /// Deletes everything Tether keeps here, the copies of batches it couldn't read and of files it couldn't open
    /// among them. The band still holds about four weeks and sends them again, so what it recorded before `now`
    /// stays out from then on. False when that couldn't be saved.
    @discardableResult
    public func clear(now: Date = Date()) -> Bool {
        // What was here tells since when the iPhone has been in its time zone.
        noteClock(Self.ms(now))
        let zones = data.zones
        data = Snapshot()
        data.zones = zones
        data.clearedBefore = Self.ms(now)
        memoryDetails = [:]
        memoryUnread = []
        for url in [fileURL, detailURL, unreadURL].compactMap({ $0 }) {
            let files = FileManager.default
            try? files.removeItem(at: url)
            let folder = url.deletingLastPathComponent(), copies = url.lastPathComponent + ".bad-"
            for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(copies) {
                try? files.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        loadFailed = false
        lastError = nil
        detailVersion += 1
        estimateCache = nil
        oldestChange = nil
        touch()
        return save()
    }

    /// True for a record that ended before the person deleted the health data.
    private func wasDeleted(_ end: Int64) -> Bool { data.clearedBefore.map { end <= $0 } ?? false }

    // MARK: Backup

    /// The health data and the kept sleep detail as they are now, for a backup. What is dated more than a day ahead,
    /// recorded while the iPhone's clock was wrong, stays out: build 41 refuses a file with such a time in it, and
    /// `TetherBackup.decode` reads one without it.
    public func backupHealth(now: Date) -> HealthBackup {
        let limit = Self.ms(now) + Self.day, lastDay = localTime.day(limit)
        func past(_ ms: Int64) -> Bool { ms <= limit }
        func past(_ reading: Reading?) -> Reading? { reading.flatMap { past($0.at) ? $0 : nil } }
        func past(_ ms: Int64?) -> Int64? { ms.flatMap { past($0) ? $0 : nil } }
        var s = data
        s.bins = s.bins.filter { past(Int64($0.key)) }
        s.floors = s.floors.filter { past(Int64($0.key)) }
        s.days = s.days.filter { $0.key <= lastDay }
        s.heart = s.heart.filter { past(Int64($0.key)) }
        s.stressLog = s.stressLog.filter { past(Int64($0.key)) }
        s.spo2Log = s.spo2Log.filter { past(Int64($0.key)) }
        s.heartRate = past(s.heartRate)
        s.stress = past(s.stress)
        s.spo2 = past(s.spo2)
        s.episodes = s.episodes.filter { past($0.end) }
        s.stages = s.stages.filter { past($0.end) }
        s.restDays = s.restDays.filter { past($0.value.end) }
        s.workouts = s.workouts.filter { past($0.end) }
        s.zones = s.zones.filter { past($0.from) }
        s.lastSync = past(s.lastSync)
        s.lastAsked = past(s.lastAsked)
        s.lastFullSync = past(s.lastFullSync)
        s.clearedBefore = past(s.clearedBefore)
        s.startedAfresh = nil
        return HealthBackup(snapshot: s, details: sleepDetailEntries().filter { past($0.value.at) })
    }

    /// When the health data here last began from nothing, Unix ms: the person deleted it, or the health file couldn't
    /// be used. Nil when it never did. A backup made before that may be the only copy of what came before.
    public var beganAfresh: Int64? { [data.startedAfresh, data.clearedBefore].compactMap { $0 }.max() }

    /// When the newest sleep or workout kept ended, Unix ms. The band hands each of them over only once, so a backup
    /// made before it arrived lacks something no later sync can bring back.
    public var newestSleepOrWorkoutEnd: Int64? {
        [data.episodes.map(\.end).max(), data.workouts.map(\.end).max()].compactMap { $0 }.max()
    }

    /// The time of the oldest step minute, heart rate or blood oxygen reading that came in or changed since this was
    /// last asked, Unix ms, or nil. The band may send a lost transfer hours later, so what's copied elsewhere has to go
    /// back as far as this.
    public func takeOldestChange() -> Int64? {
        defer { oldestChange = nil }
        return oldestChange
    }

    private func changed(at ms: Int64) {
        oldestChange = min(oldestChange ?? ms, ms)
        touch()
    }

    /// Adds a backup (checked by `TetherBackup.decode`) to the health data and the sleep detail, then saves.
    /// What's here stays, because the band hands over each night and each workout only once. The next sync asks
    /// the band for everything it keeps, for the days between the two. False, with nothing changed, when the
    /// health file can't be opened or written.
    @discardableResult
    public func restore(_ backup: HealthBackup, now: Date) -> Bool {
        guard !loadFailed else {
            lastError = lastError ?? "the health file couldn't be opened"
            return false
        }
        var snapshot = backup.snapshot
        if snapshot.version < Snapshot.currentVersion { Self.migrate(&snapshot, timeZone ?? .autoupdatingCurrent) }
        let previous = data, wasDirty = dirty
        data = Self.joined(snapshot, data, current: timeZone ?? .autoupdatingCurrent)
        touch()
        prune(Self.ms(now))
        guard save() else {
            data = previous
            dirty = wasDirty
            changes += 1
            summaryCache = nil
            return false
        }
        // Without the raw sleep detail only Tether's stage estimates of the restored nights are missing.
        if let here = loadDetails() { storeDetails(backup.details.merging(here) { $1 }, now: Self.ms(now)) }
        return true
    }

    /// A backup and what's on the iPhone, put together. Where both hold the same thing, the one that synced last
    /// counts. Its next sync is a full one.
    static func joined(_ backup: Snapshot, _ here: Snapshot, current: TimeZone) -> Snapshot {
        let backupIsNewer = (backup.lastSync ?? 0) > (here.lastSync ?? 0)
        let older = backupIsNewer ? here : backup, newer = backupIsNewer ? backup : here
        var out = newer
        out.zones = LocalTime.joined(older.zones, newer.zones)

        // A day's steps are kept as minutes or as a total, never both, so nothing counts twice: the fuller copy.
        out.bins = older.bins.merging(newer.bins) { $1 }
        out.floors = older.floors.merging(newer.floors) { $1 }
        out.days = older.days.merging(newer.days) { $0.steps > $1.steps ? $0 : $1 }
        var keys = DayKeys(LocalTime(out.zones, current: current))
        var inMinutes: [String: Int] = [:]
        for (start, bin) in out.bins { inMinutes[keys.key(Int64(start)), default: 0] += bin.c }
        for (day, total) in out.days {
            if let steps = inMinutes[day], steps > total.steps {
                out.days.removeValue(forKey: day)
            }
        }
        out.bins = out.bins.filter { out.days[keys.key(Int64($0.key))] == nil }
        out.floors = out.floors.filter { out.days[keys.key(Int64($0.key))] == nil }

        out.heart = older.heart.merging(newer.heart) { $0.fromMinutes == true && $1.fromMinutes != true ? $0 : $1 }
        out.stressLog = older.stressLog.merging(newer.stressLog) { $1 }
        out.spo2Log = older.spo2Log.merging(newer.spo2Log) { $1 }
        func latest(_ part: KeyPath<Snapshot, Reading?>) -> Reading? {
            [older[keyPath: part], newer[keyPath: part]].compactMap { $0 }.max { $0.at < $1.at }
        }
        out.heartRate = latest(\.heartRate)
        out.stress = latest(\.stress)
        out.spo2 = latest(\.spo2)

        let sleeps = Set(newer.episodes.map(\.id)), staged = Set(newer.stages.map(\.sleepId))
        out.episodes = (older.episodes.filter { !sleeps.contains($0.id) } + newer.episodes).sorted { $0.start < $1.start }
        out.stages = (older.stages.filter { !staged.contains($0.sleepId) } + newer.stages).sorted { $0.start < $1.start }
        out.restDays = older.restDays.merging(newer.restDays) { $1 }

        var workouts: [String: Workout] = [:]
        for w in older.workouts + newer.workouts where w.complete || workouts[w.id]?.complete != true { workouts[w.id] = w }
        out.workouts = Array(workouts.values.sorted { $0.start > $1.start }.prefix(keepWorkouts))

        out.lastAsked = nil
        out.lastFullSync = nil
        // Data deleted after the backup was made is wanted back; what was deleted before it stays out. Another
        // backup may still hold more than this one, so when the store here was last empty isn't forgotten.
        out.clearedBefore = backup.clearedBefore
        out.startedAfresh = [here.startedAfresh, here.clearedBefore].compactMap { $0 }.max()
        return out
    }

    public var heartRate: Reading? { data.heartRate }
    public var stress: Reading? { data.stress }
    public var spo2: Reading? { data.spo2 }

    /// The latest heart rate, stress and blood oxygen at `now`. One that lies ahead of it was measured while the
    /// iPhone's date was set ahead by hand: until its time, or until a new one comes, the newest before now stands in.
    public func latestHeart(now: Date) -> Reading? { Self.latest(data.heartRate, or: data.heart, now: now) }
    public func latestStress(now: Date) -> Reading? { Self.latest(data.stress, or: data.stressLog, now: now) }
    public func latestSpo2(now: Date) -> Reading? { Self.latest(data.spo2, or: data.spo2Log, now: now) }

    private static func latest(_ kept: Reading?, or log: [Int: Reading], now: Date) -> Reading? {
        let limit = ms(now) + 5 * minute
        guard let kept, kept.at > limit else { return kept }
        return log.filter { Int64($0.key) <= limit }.max { $0.key < $1.key }?.value
    }
    public var lastSync: Date? { data.lastSync.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }
    public var lastAsked: Date? { data.lastAsked.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }
    public var lastFullSync: Date? { data.lastFullSync.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }

    /// Remembers when the band last finished sending its data, and saves. `asked` is when Tether asked for
    /// that data, if it did: a sync the band starts on its own says nothing about what came before it.
    /// `full`: Tether asked for everything the band keeps.
    @discardableResult
    public func markSynced(_ now: Date, asked: Date? = nil, full: Bool = false) -> Bool {
        noteClock(Self.ms(now))
        data.lastSync = Self.ms(now)
        if let asked {
            data.lastAsked = Self.ms(asked)
            if full { data.lastFullSync = Self.ms(asked) }
        }
        touch()
        return save()
    }

    // MARK: Days

    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }

    /// The calendar of the time zone the iPhone is in now: for labels, and to count days back from today. Past
    /// moments have their own (`calendar(at:)`).
    func makeCalendar() -> Calendar { LocalTime.calendar(timeZone ?? .autoupdatingCurrent) }

    /// The local clock over all the time zones the iPhone was in, the one it's in now among them.
    var localTime: LocalTime {
        let current = timeZone ?? .autoupdatingCurrent
        if let cache = localCache, cache.changes == changes, cache.zone == current.identifier { return cache.value }
        var zones = data.zones
        if let last = zones.last, last.zone != current.identifier {
            zones.append(LocalTime.Entry(from: newZoneStart, zone: current.identifier))
        }
        let clock = LocalTime(zones, current: current)
        localCache = (changes, current.identifier, clock)
        return clock
    }

    /// From when on a time zone the store hasn't noted yet counts: just after the newest thing the band handed over
    /// before, which was lived by the old one. After a deletion those things are gone, but it was made in the old one too.
    private var newZoneStart: Int64 {
        max(data.lastSync ?? 0, data.clearedBefore ?? 0, data.zones.last?.from ?? 0, newestRecord() ?? 0) + LocalTime.step
    }

    /// The calendar of the time zone the iPhone was in at `ms`.
    func calendar(at ms: Int64) -> Calendar { localTime.calendar(at: ms) }

    /// A past moment for a chart or a label: the time the iPhone's clock showed then, on today's clock. The same as
    /// the moment itself unless the iPhone has changed its time zone since.
    public func clockDate(ms: Int64) -> Date { localTime.shown(ms, in: timeZone ?? .autoupdatingCurrent) }

    /// Keeps up with the iPhone's clock: remembers its time zone when it changed, and brings back a deletion that lies
    /// ahead of `now`, made while the clock was ahead, or it would keep out everything until then. The same goes for
    /// when the data here began from nothing: until then every backup would keep one more file beside it.
    private func noteClock(_ now: Int64) {
        if let deleted = data.clearedBefore, deleted > now + 5 * Self.minute {
            data.clearedBefore = now
            touch()
        }
        if let began = data.startedAfresh, began > now + 5 * Self.minute {
            data.startedAfresh = now
            touch()
        }
        let zone = timeZone ?? .autoupdatingCurrent, known = data.zones
        let isNew = known.last.map { $0.zone != zone.identifier } ?? false
        guard let zones = LocalTime.adding(zone, from: isNew ? newZoneStart : now, now: now, to: known) else { return }
        data.zones = zones
        touch()
    }

    static func dayKey(_ date: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func dayKey(ms: Int64, _ cal: Calendar) -> String {
        dayKey(Date(timeIntervalSince1970: TimeInterval(ms) / 1000), cal)
    }

    /// Day keys for many moments. Every time zone is a whole number of quarter hours from UTC, so
    /// all the minutes of one quarter hour share a day: one calendar lookup per quarter hour.
    struct DayKeys {
        let clock: LocalTime
        private var cache: [Int64: String] = [:]
        init(_ clock: LocalTime) { self.clock = clock }
        mutating func key(_ ms: Int64) -> String {
            let quarter = ms >= 0 ? ms / 900_000 : (ms - 899_999) / 900_000
            if let hit = cache[quarter] { return hit }
            let key = clock.day(quarter * 900_000)
            cache[quarter] = key
            return key
        }
    }

    /// How much room each day still has for one kind of record. What a day has first stays.
    private struct DayRoom {
        let limit: Int
        private var keys: DayKeys
        private var taken: [String: Int] = [:]

        /// `times`: those of the records that are here.
        init(_ limit: Int, _ clock: LocalTime, _ times: some Sequence<Int64>) {
            self.limit = limit
            keys = DayKeys(clock)
            for at in times { taken[keys.key(at), default: 0] += 1 }
        }

        /// Takes a place on the day of `at`. False when it has none left.
        mutating func take(_ at: Int64) -> Bool {
            let day = keys.key(at)
            guard taken[day, default: 0] < limit else { return false }
            taken[day, default: 0] += 1
            return true
        }
    }

    /// "YYYY-MM-DD" of a moment, in local time.
    public func dayKey(_ date: Date) -> String { localTime.day(Self.ms(date)) }

    /// The local day `daysBack` days before `now`.
    public func dayKey(daysBack: Int, from now: Date) -> String {
        let cal = calendar(at: Self.ms(now))
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        let date = cal.date(byAdding: .day, value: -daysBack, to: noon) ?? noon
        return Self.dayKey(date, cal)
    }

    /// Noon of a "YYYY-MM-DD" key, for formatting.
    public func date(ofDay key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return makeCalendar().date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// Unix ms of the start and end of a local day.
    public func span(ofDay key: String) -> (start: Int64, end: Int64)? { localTime.span(ofDay: key) }

    /// "2026-12-11 19:37", for the log.
    public func timeLabel(ms: Int64) -> String {
        let cal = makeCalendar()
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute],
                                   from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000))
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0)
    }

    // MARK: Steps and floors

    /// The first local day whose raw minutes are still kept, counted back from `windowNow`; older days are folded
    /// totals.
    private func binCutoffDay(_ now: Int64, _ clock: LocalTime) -> String {
        clock.day(now - Self.keepBinsDays * Self.day)
    }

    /// The moment the kept days count back from: now, but at most a day after the newest record, so nothing ages out
    /// while the iPhone's clock is set far ahead. The band takes its time from the iPhone, so a day of records more
    /// than a week after all the others may come from such a clock: they don't count until more follow.
    private func windowNow(_ now: Int64) -> Int64 {
        guard var newest = newestRecord() else { return now }
        if let earlier = newestRecord(before: newest - Self.day), newest - earlier > 8 * Self.day { newest = earlier }
        return min(now, newest + Self.day)
    }

    /// When the band last recorded anything that's here, before `limit`. Unix ms.
    private func newestRecord(before limit: Int64 = .max) -> Int64? {
        func last<T>(_ log: [Int: T]) -> Int64? {
            log.keys.reduce(nil as Int64?) { newest, at in
                let at = Int64(at)
                return at < limit && at > newest ?? .min ? at : newest
            }
        }
        return [last(data.bins), last(data.floors), last(data.heart), last(data.stressLog), last(data.spo2Log),
                data.episodes.map(\.end).filter { $0 < limit }.max(), data.workouts.map(\.end).filter { $0 < limit }.max()]
            .compactMap { $0 }.max()
    }

    /// Stores minutes of steps. A replayed minute replaces the old copy instead of counting twice, and a
    /// minute from a day already folded into a total is left out. Returns how many minutes were new.
    @discardableResult
    public func addStepBins(_ bins: [StepBin], now: Date) -> Int {
        let nowMs = Self.ms(now)
        noteClock(nowMs)
        let clock = localTime
        let cutoff = binCutoffDay(windowNow(nowMs), clock)
        var keys = DayKeys(clock)
        var room = DayRoom(Self.keepBinsADay, clock, data.bins.keys.lazy.map { Int64($0) })
        var added = 0
        for b in bins {
            guard b.start > 946_684_800_000, b.start <= nowMs + 5 * Self.minute, !wasDeleted(b.start),
                  b.count >= 0, b.count <= 1_000 else { continue }
            // A day past the window, or one version 1 folded, is a total now: its minutes are in it.
            let day = keys.key(b.start)
            guard day >= cutoff, data.days[day] == nil else { continue }
            let key = Int(b.start)
            let bin = Bin(c: b.count, w: b.walk, r: b.run,
                          d: (b.distance * 100).rounded() / 100, k: (b.calories * 100).rounded() / 100,
                          t: max(0, min(b.duration, 60_000)))
            if let old = data.bins[key] {
                if old == bin { continue }
            } else {
                guard room.take(b.start) else { continue }
                added += 1
            }
            data.bins[key] = bin
            changed(at: b.start)
        }
        prune(nowMs)
        return added
    }

    /// Stores floors climbed. Replays are recognised by their time.
    @discardableResult
    public func addFloors(_ floors: [FloorRecord], now: Date) -> Int {
        let nowMs = Self.ms(now)
        noteClock(nowMs)
        let clock = localTime
        let cutoff = binCutoffDay(windowNow(nowMs), clock)
        var keys = DayKeys(clock)
        var room = DayRoom(Self.keepFloorsADay, clock, data.floors.keys.lazy.map { Int64($0) })
        var added = 0
        for f in floors {
            guard f.at > 946_684_800_000, f.at <= nowMs + 5 * Self.minute, f.floors >= 0, f.floors <= 500,
                  !wasDeleted(f.at) else { continue }
            // As for steps: the total of a folded day holds its floors.
            let day = keys.key(f.at)
            guard day >= cutoff, data.days[day] == nil else { continue }
            let key = Int(f.at)
            if data.floors[key] == f.floors { continue }
            if data.floors[key] == nil {
                guard room.take(f.at) else { continue }
                added += 1
            }
            data.floors[key] = f.floors
            touch()
        }
        prune(nowMs)
        return added
    }

    /// Folds minutes and floors from days past the kept window into day totals, and nights into a few numbers,
    /// then drops what's too old.
    func prune(_ now: Int64) {
        let now = windowNow(now)
        let clock = localTime
        let cutoff = binCutoffDay(now, clock)
        var keys = DayKeys(clock)
        var folded = false
        for (start, bin) in data.bins {
            let key = keys.key(Int64(start))
            guard key < cutoff else { continue }
            var total = data.days[key] ?? DayTotal()
            total.add(bin)
            data.days[key] = total
            data.bins.removeValue(forKey: start)
            folded = true
        }
        for (at, count) in data.floors {
            let key = keys.key(Int64(at))
            guard key < cutoff else { continue }
            var total = data.days[key] ?? DayTotal()
            total.add(floors: count)
            data.days[key] = total
            data.floors.removeValue(forKey: at)
            folded = true
        }
        if data.bins.count > Self.keepBins || data.floors.count > Self.keepFloors {
            Self.keepNewest(Self.keepBins, of: &data.bins)
            Self.keepNewest(Self.keepFloors, of: &data.floors)
            folded = true
        }
        let dayCutoff = clock.day(now - Self.keepDays * Self.day)
        for key in data.days.keys where key < dayCutoff {
            data.days.removeValue(forKey: key)
            folded = true
        }
        let firstNight = clock.day(now - Self.keepHistoryDays * Self.day)
        if foldNights(before: firstNight, clock) { folded = true }
        for day in data.restDays.keys where day < dayCutoff {
            data.restDays.removeValue(forKey: day)
            folded = true
        }
        // The first kept day's night began the evening before: its heart rates and stages stay from noon that day.
        let historyCutoff = (clock.span(ofDay: firstNight)?.start ?? now - Self.keepHistoryDays * Self.day) - 12 * Self.hour
        let readingCutoff = now - Self.keepReadingDays * Self.day
        let before = data.heart.count + data.stressLog.count + data.spo2Log.count + data.stages.count + data.workouts.count
        data.heart = data.heart.filter { Int64($0.key) >= historyCutoff }
        data.stressLog = data.stressLog.filter { Int64($0.key) >= readingCutoff }
        data.spo2Log = data.spo2Log.filter { Int64($0.key) >= readingCutoff }
        data.stages = data.stages.filter { $0.end >= historyCutoff }
        data.workouts = data.workouts.filter { $0.end >= now - Self.keepWorkoutDays * Self.day }
        Self.keepNewest(Self.keepReadings, of: &data.stressLog)
        Self.keepNewest(Self.keepReadings, of: &data.spo2Log)
        let after = data.heart.count + data.stressLog.count + data.spo2Log.count + data.stages.count + data.workouts.count
        if folded || before != after { touch() }
    }

    private static func keepNewest<Value>(_ limit: Int, of log: inout [Int: Value]) {
        guard log.count > limit else { return }
        for at in log.keys.sorted().prefix(log.count - limit) { log.removeValue(forKey: at) }
    }

    /// Drops the sleeps of the days before `day`, and keeps a few numbers of each night among them. True when
    /// there were any.
    private func foldNights(before day: String, _ clock: LocalTime) -> Bool {
        var past: Set<String> = []
        for sleep in Self.sleeps(data.episodes, clock) {
            guard let end = sleep.map(\.end).max(), clock.day(end) < day else { continue }
            past.formUnion(sleep.map(\.id))
        }
        guard !past.isEmpty else { return false }
        for (key, night) in restDays() where key < day { data.restDays[key] = night }
        data.episodes.removeAll { past.contains($0.id) }
        return true
    }

    /// Totals for every day with data, keyed "YYYY-MM-DD".
    public func daySummaries() -> [String: DaySummary] {
        let zone = (timeZone ?? .autoupdatingCurrent).identifier
        if let cache = summaryCache, cache.changes == changes, cache.zone == zone { return cache.value }
        var keys = DayKeys(localTime)
        var fromBins: [String: DaySummary] = [:]
        var activeMs: [String: Int] = [:]
        for (start, bin) in data.bins {
            let key = keys.key(Int64(start))
            var s = fromBins[key] ?? DaySummary()
            s.steps += bin.c
            s.distance += bin.d
            s.calories += bin.k
            s.hasData = true
            fromBins[key] = s
            activeMs[key, default: 0] += bin.t
        }
        for (key, ms) in activeMs { fromBins[key]?.activeMinutes = min(1440, ms / 60_000) }
        var floorsByDay: [String: Double] = [:]
        for (at, count) in data.floors { floorsByDay[keys.key(Int64(at)), default: 0] += count }

        var out = fromBins
        for (key, folded) in data.days {
            var total = DaySummary()
            total.steps = folded.steps
            total.distance = folded.distance
            total.calories = folded.calories
            total.activeMinutes = min(1440, folded.active / 60_000)
            total.floors = folded.floors
            total.hasData = true
            // A day is either kept as minutes or folded, except a day folded by version 1 that the band
            // sent again as minutes: count whichever copy is fuller, never both.
            if let minutes = out[key], minutes.steps >= total.steps {
                out[key]?.floors += total.floors
            } else {
                out[key] = total
            }
        }
        for (key, count) in floorsByDay {
            var s = out[key] ?? DaySummary()
            s.floors += count
            s.hasData = true
            out[key] = s
        }
        summaryCache = (changes, zone, out)
        return out
    }

    /// Steps, distance (m), calories (kcal), active minutes and floors for one local day.
    public func daySummary(_ day: String) -> DaySummary {
        daySummaries()[day] ?? DaySummary()
    }

    /// The day of the last sync, when that was before today and nothing later is here: the rest of that day is still on
    /// the band. Like today it isn't over, so its steps count in no average, and in a run of days only once they reach
    /// the goal. Nil when the band has synced today.
    public func openDay(now: Date) -> String? {
        guard let lastSync else { return nil }
        let day = dayKey(lastSync), today = dayKey(now)
        guard day < today, !daySummaries().contains(where: { $0.key > day && $0.key <= today && $0.value.hasData }) else {
            return nil
        }
        return day
    }

    /// The last `count` days, oldest first.
    public func recentDays(now: Date, count: Int = 7) -> [DayPoint] {
        let all = daySummaries()
        return (0..<max(1, count)).reversed().map { back in
            let key = dayKey(daysBack: back, from: now)
            let s = all[key] ?? DaySummary()
            return DayPoint(day: key, steps: s.steps, distance: s.distance, calories: s.calories,
                            activeMinutes: s.activeMinutes, floors: s.floors, hasData: s.hasData)
        }
    }

    /// Steps in each of the 24 hours of a local day (nil when the day's minutes aren't kept).
    public func hourlySteps(_ day: String) -> [Int]? {
        let clock = localTime
        guard let span = clock.span(ofDay: day) else { return nil }
        var hours = [Int](repeating: 0, count: 24)
        var any = false
        var keys = DayKeys(clock)
        for (start, bin) in data.bins where Int64(start) >= span.start && Int64(start) < span.end {
            guard keys.key(Int64(start)) == day else { continue }
            let cal = clock.calendar(at: Int64(start))
            let hour = cal.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(start) / 1000))
            if (0..<24).contains(hour) {
                hours[hour] += bin.c
                any = true
            }
        }
        return any ? hours : (daySummaries()[day]?.hasData == true ? nil : hours)
    }

    /// The steps of each of these days up to the clock time `now` shows, for comparing today with them. A day whose
    /// minutes aren't kept is left out.
    public func steps(on days: [String], upTo now: Date) -> [String: Int] {
        let clock = localTime
        let time = calendar(at: Self.ms(now)).dateComponents([.hour, .minute, .second], from: now)
        var ends: [String: Int64] = [:]
        for day in days {
            guard let span = clock.span(ofDay: day) else { continue }
            let midnight = Date(timeIntervalSince1970: TimeInterval(span.start) / 1000)
            let end = clock.calendar(at: span.start).date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                                          second: time.second ?? 0, of: midnight)
            ends[day] = end.map(Self.ms) ?? span.end
        }
        var keys = DayKeys(clock)
        var out: [String: Int] = [:]
        for (start, bin) in data.bins {
            let day = keys.key(Int64(start))
            guard let end = ends[day] else { continue }
            out[day, default: 0] += Int64(start) < end ? bin.c : 0
        }
        return out
    }

    /// Steps, metres and kilocalories in one stretch of time, for Apple Health.
    public struct ActivityBucket: Equatable, Sendable {
        public let start: Int64
        public let end: Int64
        public let steps: Int
        public let distance: Double
        public let calories: Double
    }

    /// The minutes kept one by one, summed into stretches of `bucket` ms that begin on whole multiples of it
    /// since 1970: every stretch from the one holding `start` up to `end` that has steps, oldest first. A
    /// stretch is always whole, so one sent again replaces the earlier one in full.
    public func activityBuckets(from start: Int64, to end: Int64, bucket: Int64 = 600_000) -> [ActivityBucket] {
        guard bucket > 0, end > start else { return [] }
        let first = start - ((start % bucket) + bucket) % bucket
        var sums: [Int64: (steps: Int, distance: Double, calories: Double)] = [:]
        for (minute, bin) in data.bins {
            let t = Int64(minute)
            guard t >= first, t < end else { continue }
            let key = t - ((t % bucket) + bucket) % bucket
            var sum = sums[key] ?? (0, 0, 0)
            sum.steps += bin.c
            sum.distance += bin.d
            sum.calories += bin.k
            sums[key] = sum
        }
        return sums.keys.sorted().compactMap { key in
            guard let sum = sums[key], sum.steps > 0 else { return nil }
            return ActivityBucket(start: key, end: key + bucket, steps: sum.steps, distance: sum.distance, calories: sum.calories)
        }
    }

    // MARK: Heart rate, stress, SpO2, sleep

    static func validHeart(_ v: Int?) -> Bool {
        guard let v else { return false }
        return v >= 25 && v <= 250
    }

    static func validStress(_ v: Int?) -> Bool {
        guard let v else { return false }
        return v >= 0 && v <= 100
    }

    /// Merges heart rate, stress, SpO2 and sleep records: the newest reading of each, and their history.
    /// Unlike Fit3-App, readings older than a day count: a real Fit3 held only six stress and blood
    /// oxygen readings, all measured by hand weeks earlier, and a 24-hour cut hid them all.
    @discardableResult
    public func addVitals(_ samples: [VitalRecord], now: Date) -> Bool {
        let nowMs = Self.ms(now)
        noteClock(nowMs)
        let changesBefore = changes
        let window = windowNow(nowMs)
        let fresh: (Int64) -> Bool = { t in
            t >= window - Self.keepReadingDays * Self.day && t <= nowMs + 5 * Self.minute && !self.wasDeleted(t)
        }
        // A latest reading that lies ahead of now came while the clock was ahead: any new one takes its place.
        let latest: (Int64, Reading?) -> Bool = { at, old in
            old.map { $0.at <= at || $0.at > nowMs + 5 * Self.minute } ?? true
        }
        let clock = localTime
        lazy var sleepRoom = DayRoom(Self.keepSleepsADay, clock, data.episodes.lazy.map(\.end))
        lazy var stressRoom = DayRoom(Self.keepReadingsADay, clock, data.stressLog.keys.lazy.map { Int64($0) })
        lazy var spo2Room = DayRoom(Self.keepReadingsADay, clock, data.spo2Log.keys.lazy.map { Int64($0) })
        for s in samples {
            if s.type == HealthCodec.DataType.sleep {
                if addSleepEpisode(s, nowMs, window, &sleepRoom) { touch() }
                continue
            }
            guard let at = s.at else { continue }
            switch s.type {
            case HealthCodec.DataType.heartRate:
                addHeart(s, fresh: fresh, latest: latest, since: window - Self.keepHistoryDays * Self.day)
            case HealthCodec.DataType.stress:
                guard fresh(at), let value = s.value, Self.validStress(value) else { continue }
                let reading = Reading(value: value, min: Self.validStress(s.min) ? s.min : nil,
                                      max: Self.validStress(s.max) ? s.max : nil, at: at)
                if data.stressLog[Int(at)] != reading {
                    guard data.stressLog[Int(at)] != nil || stressRoom.take(at) else { continue }
                    data.stressLog[Int(at)] = reading
                    touch()
                }
                if latest(at, data.stress), data.stress != reading {
                    data.stress = reading
                    touch()
                }
            case HealthCodec.DataType.spo2:
                guard fresh(at), let value = s.value, value >= 50, value <= 100 else { continue }
                let reading = Reading(value: value, at: at)
                if data.spo2Log[Int(at)] != reading {
                    guard data.spo2Log[Int(at)] != nil || spo2Room.take(at) else { continue }
                    data.spo2Log[Int(at)] = reading
                    changed(at: at)
                }
                if latest(at, data.spo2), data.spo2 != reading {
                    data.spo2 = reading
                    touch()
                }
            default:
                break
            }
        }
        prune(nowMs)
        return changes != changesBefore
    }

    /// Heart rate: the minute-by-minute data inside a record fills 10-minute buckets; a record without
    /// it adds to a bucket only when nothing finer is there. The newest minute or reading is the latest: the value
    /// of a record with minutes is the average over all of them.
    private func addHeart(_ s: VitalRecord, fresh: (Int64) -> Bool, latest isLatest: (Int64, Reading?) -> Bool,
                          since historyCutoff: Int64) {
        var latest: Reading?
        if !s.minutes.isEmpty {
            var buckets: [Int64: [HeartMinute]] = [:]
            for m in s.minutes where fresh(m.at) && Self.validHeart(m.average) {
                buckets[m.at - ((m.at % Self.heartBucket) + Self.heartBucket) % Self.heartBucket, default: []].append(m)
            }
            for (start, minutes) in buckets {
                let mins = minutes.map { Self.validHeart($0.min) ? $0.min : $0.average }
                let maxes = minutes.map { Self.validHeart($0.max) ? $0.max : $0.average }
                let avg = Int((Double(minutes.reduce(0) { $0 + $1.average }) / Double(minutes.count)).rounded())
                let last = minutes.map(\.at).max() ?? start
                let reading = Reading(value: avg, min: mins.min(), max: maxes.max(), at: start, fromMinutes: true)
                if start >= historyCutoff, data.heart[Int(start)] != reading {
                    data.heart[Int(start)] = reading
                    changed(at: start)
                }
                if let newest = minutes.max(by: { $0.at < $1.at }), last >= (latest?.at ?? Int64.min) {
                    latest = Reading(value: newest.average, min: Self.validHeart(newest.min) ? newest.min : nil,
                                     max: Self.validHeart(newest.max) ? newest.max : nil, at: newest.at)
                }
            }
        }
        if let at = s.at, fresh(at), let value = s.value, Self.validHeart(value) {
            let reading = Reading(value: value, min: Self.validHeart(s.min) ? s.min : nil,
                                  max: Self.validHeart(s.max) ? s.max : nil, at: at)
            let start = s.start ?? at
            let span = (s.end ?? start) - start
            let bucket = start - ((start % Self.heartBucket) + Self.heartBucket) % Self.heartBucket
            if s.minutes.isEmpty, span <= 20 * Self.minute, bucket >= historyCutoff,
               data.heart[Int(bucket)]?.fromMinutes != true {
                let stored = Self.adding(reading, to: data.heart[Int(bucket)], at: bucket)
                if data.heart[Int(bucket)] != stored {
                    data.heart[Int(bucket)] = stored
                    changed(at: bucket)
                }
            }
            if latest == nil { latest = reading }
        }
        if let latest, isLatest(latest.at, data.heartRate), data.heartRate != latest {
            data.heartRate = latest
            touch()
        }
    }

    /// A reading taken on its own, put in its 10-minute bucket. Several in one bucket average out; one the band
    /// sends again has a value that's in it already, so it changes nothing.
    static func adding(_ reading: Reading, to old: Reading?, at bucket: Int64) -> Reading {
        guard let old, old.fromMinutes != true else {
            return Reading(value: reading.value, min: reading.min, max: reading.max, at: bucket)
        }
        // Only what a heart can do: numbers from a changed backup could be too large to add up.
        var spots = (old.spots ?? [old.value]).filter { validHeart($0) }
        if !spots.contains(reading.value) { spots.append(reading.value) }
        let lowest = [old.min, reading.min].compactMap { $0 }.min(), highest = [old.max, reading.max].compactMap { $0 }.max()
        guard spots.count > 1 else { return Reading(value: spots[0], min: lowest, max: highest, at: bucket) }
        spots.sort()
        let average = Int((Double(spots.reduce(0, +)) / Double(spots.count)).rounded())
        return Reading(value: average, min: min(lowest ?? spots[0], spots[0]),
                       max: max(highest ?? spots[spots.count - 1], spots[spots.count - 1]), at: bucket, spots: spots)
    }

    /// Heart rate in 10-minute buckets for one local day, in time order, and its resting heart rate.
    public func heartDay(_ day: String) -> HeartDay {
        let clock = localTime
        guard let span = clock.span(ofDay: day) else { return HeartDay(buckets: [], resting: nil, hasNight: false) }
        var keys = DayKeys(clock)
        let rows = data.heart.filter {
            Int64($0.key) >= span.start && Int64($0.key) < span.end && keys.key(Int64($0.key)) == day
        }.sorted { $0.key < $1.key }.map(\.value)
        return HeartDay(buckets: rows, resting: restingHeart(day), hasNight: restDays()[day] != nil)
    }

    /// Heart rate in 10-minute buckets between two moments (Unix ms), in time order.
    public func heartRates(from start: Int64, to end: Int64) -> [Reading] {
        data.heart.filter { Int64($0.key) >= start && Int64($0.key) < end }.sorted { $0.key < $1.key }.map(\.value)
    }

    /// Every stress reading of the last `days` days, oldest first.
    public func stressReadings(now: Date, days: Int) -> [Reading] { Self.readings(data.stressLog.values, now: now, days: days) }

    /// Every blood oxygen reading of the last `days` days, oldest first.
    public func spo2Readings(now: Date, days: Int) -> [Reading] { Self.readings(data.spo2Log.values, now: now, days: days) }

    /// One that lies ahead of now was measured while the iPhone's date was set ahead by hand, and the band's with it. It
    /// waits for its time, or it would be the newest reading until then.
    private static func readings(_ log: some Sequence<Reading>, now: Date, days: Int) -> [Reading] {
        let ms = ms(now), kept = ms - Int64(days) * day...ms + 5 * minute
        return log.filter { kept.contains($0.at) }.sorted { $0.at < $1.at }
    }

    /// True when the episode is new or changed. The band may send a sleep again with new times or a
    /// score (the same uuid): the newest version counts.
    private func addSleepEpisode(_ s: VitalRecord, _ now: Int64, _ window: Int64, _ room: inout DayRoom) -> Bool {
        guard let start = s.start, let end = s.end, Self.validSpan(start, end, now),
              end >= window - Self.keepHistoryDays * Self.day, !wasDeleted(end) else { return false }
        let id = s.uuid ?? "\(start):\(end)"
        let score = s.score.flatMap { $0 <= 100 ? $0 : nil }
        if let i = data.episodes.firstIndex(where: { $0.id == id }) {
            var episode = data.episodes[i]
            episode.start = start
            episode.end = end
            if let score { episode.score = score }
            guard episode != data.episodes[i] else { return false }
            data.episodes[i] = episode
            data.episodes.sort { $0.start < $1.start }
            return true
        }
        guard room.take(end) else { return false }
        data.episodes.append(Episode(id: id, start: start, end: end, score: score))
        data.episodes.sort { $0.start < $1.start }
        if data.episodes.count > Self.keepSleeps { data.episodes.removeFirst(data.episodes.count - Self.keepSleeps) }
        return true
    }

    /// Why a sleep record from the band can't be kept, or nil when it can (one that ended more than 30
    /// days ago is left out on purpose, and isn't a problem). For the log, and to keep a copy of a sleep
    /// Tether couldn't use, as the band sends each one only once.
    public func sleepProblem(_ s: VitalRecord, now: Date) -> String? {
        guard let start = s.start, let end = s.end else { return "it has no start or end time" }
        guard start >= 946_684_800_000, end > start else { return "its times are out of order" }
        guard end - start <= 36 * Self.hour else { return "it is longer than 36 hours" }
        guard end <= Self.ms(now) + 5 * Self.minute else { return "it ends after the iPhone's time (\(timeLabel(ms: end)))" }
        return nil
    }

    /// True when a batch has a sleep record Tether couldn't read in full (a field it doesn't know cut it
    /// short) or can't keep. The band sends each sleep once, so a copy of such a batch is kept as it came.
    public func sleepIncomplete(_ batch: HealthCodec.SyncData, now: Date) -> Bool {
        batch.unknownFields.contains { $0.type == HealthCodec.DataType.sleep } ||
            batch.vitals.contains { $0.type == HealthCodec.DataType.sleep && sleepProblem($0, now: now) != nil }
    }

    /// True when a sleep that ended at `end` (Unix ms) is too old to keep.
    public func sleepTooOld(end: Int64, now: Date) -> Bool {
        end < windowNow(Self.ms(now)) - Self.keepHistoryDays * Self.day
    }

    /// Keeps a night's raw sleep sensor data (type 139) exactly as the band sent it, in its own file so
    /// the main one stays small. Returns false if it couldn't be stored, in which case the batch must not
    /// be confirmed to the band. A detail file that exists but can't be read is never overwritten.
    @discardableResult
    public func addSleepDetail(_ payload: [UInt8], info: SleepDetailInfo?, now: Date) -> Bool {
        guard !loadFailed else { return false }
        // No night is that long. The band may forget it.
        guard payload.count <= Self.keepDetailSize else { return true }
        guard var all = loadDetails() else { return false }
        let at = info?.at ?? Self.ms(now)
        if wasDeleted(at) { return true }
        let key = info?.uuid ?? "at\(at)"
        let entry = DetailEntry(sleepId: info?.sleepId, at: at, data: Data(payload).base64EncodedString())
        if all[key] == entry { return true }
        // As for the sleeps, a day has room for only so many.
        let clock = localTime, day = clock.day(at)
        let sameDay = all.filter { $0.key != key && clock.day($0.value.at) == day }.values
        guard sameDay.count < Self.keepDetailsADay,
              sameDay.reduce(entry.data.utf8.count, { $0 + $1.data.utf8.count }) <= Self.keepDetailBytesADay else {
            return true
        }
        all[key] = entry
        return storeDetails(all, now: Self.ms(now))
    }

    /// The kept sleep detail, or nil when its file exists but can't be read (it is never overwritten then).
    private func loadDetails() -> [String: DetailEntry]? {
        guard let url = detailURL else { return memoryDetails }
        switch Self.read([String: DetailEntry].self, at: url) {
        case .loaded(let entries): return entries
        case .missing: return [:]
        case .unreadable: return nil
        case .corrupt:
            Self.moveAside(url)
            return [:]
        }
    }

    /// Writes the records of the nights still kept, the newest `keepDetails` at most, in `keepDetailBytes` at most. One
    /// dated ahead of now, from a time when a clock was wrong, stays only while there's room beside all the others.
    @discardableResult
    private func storeDetails(_ all: [String: DetailEntry], now: Int64) -> Bool {
        let cutoff = windowNow(now) - (Self.keepHistoryDays + 1) * Self.day
        func rank(_ entry: DetailEntry) -> Int64 { entry.at <= now + 5 * Self.minute ? entry.at : .min }
        let newest = all.filter { $0.value.at >= cutoff }.sorted { rank($0.value) > rank($1.value) }.prefix(Self.keepDetails)
        var kept: [String: DetailEntry] = [:]
        var bytes = 0
        for (key, entry) in newest {
            bytes += entry.data.utf8.count
            if bytes > Self.keepDetailBytes { break }
            kept[key] = entry
        }
        detailVersion += 1
        estimateCache = nil
        guard let url = detailURL else {
            memoryDetails = kept
            return true
        }
        do {
            try Self.write(try JSONEncoder().encode(kept), to: url)
            return true
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    func sleepDetailEntries() -> [String: DetailEntry] {
        guard let url = detailURL else { return memoryDetails }
        if case .loaded(let entries) = Self.read([String: DetailEntry].self, at: url) { return entries }
        return [:]
    }

    /// How many nights of raw sleep detail are kept.
    public var sleepDetailCount: Int { sleepDetailEntries().count }

    /// Tether's estimate of the stages of each kept night that has its minute-by-minute record, by the uuid
    /// of the night's type 16 record. Worked out again only when the record file or the nights change.
    func estimatedStages() -> [String: [Stage]] {
        if let cache = estimateCache, cache.detail == detailVersion, cache.episodes == data.episodes { return cache.stages }
        let episodes = Dictionary(data.episodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [String: [Stage]] = [:]
        // The newest record first: with two of one sleep it's always the same one that counts.
        for (_, entry) in sleepDetailEntries().sorted(by: { ($0.value.at, $0.key) > ($1.value.at, $1.key) }) {
            guard let bytes = Data(base64Encoded: entry.data) else { continue }
            for night in SleepEstimate.nights(in: [UInt8](bytes)) {
                guard let sleepId = night.info.sleepId, out[sleepId] == nil, let episode = episodes[sleepId],
                      let start = night.info.at else { continue }
                let stages = SleepEstimate.stretches(SleepEstimate.stages(night.minutes), sleepId: sleepId,
                                                     from: start, clippedTo: episode.start...episode.end)
                if !stages.isEmpty { out[sleepId] = stages }
            }
        }
        estimateCache = (detail: detailVersion, episodes: data.episodes, stages: out)
        return out
    }

    /// One kept night's raw data, by the uuid of its record, for the checks and for export.
    public func sleepDetail(_ uuid: String) -> [UInt8]? {
        sleepDetailEntries()[uuid].flatMap { Data(base64Encoded: $0.data) }.map { [UInt8]($0) }
    }

    // MARK: Workouts

    /// Workouts, newest first.
    public var workouts: [Workout] { data.workouts }

    /// One workout, by its id.
    public func workout(_ id: String) -> Workout? { data.workouts.first { $0.id == id } }

    /// Why a workout can't be kept, or nil when it can.
    public func workoutProblem(_ w: Workout, now: Date) -> String? {
        guard w.start >= 946_684_800_000, w.end >= w.start else { return "its times are out of order" }
        guard w.end - w.start <= 48 * Self.hour else { return "it is longer than 48 hours" }
        guard w.end <= Self.ms(now) + 5 * Self.minute else { return "it ends after the iPhone's time (\(timeLabel(ms: w.end)))" }
        return nil
    }

    /// True when a workout that ended at `end` (Unix ms) is too old to keep.
    public func workoutTooOld(end: Int64, now: Date) -> Bool {
        end < windowNow(Self.ms(now)) - Self.keepWorkoutDays * Self.day
    }

    /// True when a batch has a workout Tether couldn't read in full or can't keep. The band sends each workout
    /// once, so a copy of such a batch is kept as it came.
    public func workoutIncomplete(_ batch: HealthCodec.SyncData, now: Date) -> Bool {
        batch.workoutsCut > 0 || batch.workouts.contains { workoutProblem($0, now: now) != nil }
    }

    /// Adds workouts, one per id. One the band sends again changes nothing, unless the kept one was cut short
    /// and this one isn't. Returns how many were new or are now complete.
    @discardableResult
    public func addWorkouts(_ list: [Workout], now: Date) -> Int {
        var added = 0
        noteClock(Self.ms(now))
        let oldest = windowNow(Self.ms(now)) - Self.keepWorkoutDays * Self.day, clock = localTime
        var room = DayRoom(Self.keepWorkoutsADay, clock, data.workouts.lazy.map(\.end))
        for w in list where workoutProblem(w, now: now) == nil && w.end >= oldest && !wasDeleted(w.end) {
            if let i = data.workouts.firstIndex(where: { $0.id == w.id }) {
                guard !data.workouts[i].complete && w.complete else { continue }
                data.workouts[i] = w
            } else {
                guard room.take(w.end) else { continue }
                data.workouts.append(w)
            }
            added += 1
        }
        guard added > 0 else { return 0 }
        data.workouts.sort { $0.start > $1.start }
        if data.workouts.count > Self.keepWorkouts { data.workouts.removeLast(data.workouts.count - Self.keepWorkouts) }
        var samples = 0, perDay: [String: Int] = [:], keys = DayKeys(clock)
        for i in data.workouts.indices {
            let count = data.workouts[i].at.count, day = keys.key(data.workouts[i].end)
            if samples + count > Self.keepWorkoutSamples
                || perDay[day, default: 0] + count > Self.keepWorkoutSamplesADay {
                data.workouts[i].dropSamples()
            } else {
                samples += count
                perDay[day, default: 0] += count
            }
        }
        touch()
        prune(Self.ms(now))
        return added
    }

    // MARK: Batches Tether couldn't read

    /// Keeps a batch Tether couldn't read exactly as the band sent it, in its own file. Then it can be
    /// confirmed, so the band moves on to newer data, without being lost: `rereadUnread` tries each one
    /// again. False if it couldn't be stored, in which case the batch must not be confirmed.
    @discardableResult
    public func addUnreadBatch(_ payload: [UInt8], type: Int, now: Date) -> Bool {
        guard !loadFailed, var all = loadUnread() else { return false }
        // The band sends some batches again at every full sync, with a new sequence number (bytes 3 and 4): one copy
        // of each is enough, or they would push out the others.
        func content(_ raw: [UInt8]) -> [UInt8] { raw.count > 5 ? Array(raw[..<3] + raw[5...]) : raw }
        let new = content(payload)
        if all.contains(where: { Data(base64Encoded: $0.data).map { content([UInt8]($0)) } == new }) { return true }
        all.append(UnreadEntry(type: type, at: Self.ms(now), data: Data(payload).base64EncodedString()))
        return storeUnread(all)
    }

    /// How many batches Tether couldn't read are kept.
    public var unreadBatchCount: Int {
        guard let url = unreadURL else { return memoryUnread.count }
        if case .loaded(let entries) = Self.read([UnreadEntry].self, at: url) { return entries.count }
        return 0
    }

    /// Reads the kept batches again and adds the ones this version of Tether can read; those leave the
    /// file once the health data is saved. Returns how many were read. Once per launch is enough: only a
    /// newer Tether reads more, and it starts afresh.
    @discardableResult
    public func rereadUnread(now: Date) -> Int {
        guard !rereadDone, !loadFailed, let all = loadUnread() else { return 0 }
        guard !all.isEmpty else {
            rereadDone = true
            return 0
        }
        let changesBefore = changes
        var left: [UnreadEntry] = []
        var read = 0
        for entry in all {
            guard let raw = Data(base64Encoded: entry.data).map({ [UInt8]($0) }) else { continue }
            let batch = HealthCodec.parseSyncData(raw)
            if !batch.steps.isEmpty { addStepBins(batch.steps, now: now) }
            if !batch.floors.isEmpty { addFloors(batch.floors, now: now) }
            if !batch.vitals.isEmpty { addVitals(batch.vitals, now: now) }
            if !batch.stages.isEmpty { addSleepStages(batch.stages, now: now) }
            if !batch.workouts.isEmpty { addWorkouts(batch.workouts, now: now) }
            if batch.hasSleepDetail && !addSleepDetail(raw, info: batch.sleepDetails.first, now: now) {
                left.append(entry)
                continue
            }
            // A batch with a part still unread, or a sleep or a workout not read in full, stays kept: what could be
            // read is in, and a later Tether may read the rest. The band sends each only once.
            let unread = batch.params.isEmpty || batch.params.contains {
                !$0.read && HealthCodec.DataType.name($0.type) != nil && $0.type != HealthCodec.DataType.sleepDetail
            }
            if unread || sleepIncomplete(batch, now: now) || workoutIncomplete(batch, now: now) {
                left.append(entry)
                continue
            }
            read += 1
        }
        guard left.count != all.count else {
            rereadDone = true
            if changes != changesBefore { save() }
            return 0
        }
        // The data first, then drop the copies: a failed save keeps them for next time.
        guard save(), storeUnread(left) else { return 0 }
        rereadDone = true
        return read
    }

    /// The kept unread batches, oldest first, or nil when their file exists but can't be read (it is
    /// never overwritten then).
    private func loadUnread() -> [UnreadEntry]? {
        guard let url = unreadURL else { return memoryUnread }
        switch Self.read([UnreadEntry].self, at: url) {
        case .loaded(let entries): return entries
        case .missing: return []
        case .unreadable(let why):
            lastError = why
            return nil
        case .corrupt:
            Self.moveAside(url)
            return []
        }
    }

    /// Writes the newest entries that fit the limits; the newest one is always kept.
    private func storeUnread(_ entries: [UnreadEntry]) -> Bool {
        var kept: [UnreadEntry] = []
        var bytes = 0
        for entry in entries.reversed() {
            let size = entry.data.utf8.count
            if !kept.isEmpty && (kept.count >= Self.keepUnreadBatches || bytes + size > Self.keepUnreadBytes) { break }
            kept.append(entry)
            bytes += size
        }
        kept.reverse()
        guard let url = unreadURL else {
            memoryUnread = kept
            return true
        }
        do {
            if kept.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try Self.write(try JSONEncoder().encode(kept), to: url)
            }
            return true
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    /// The band's own stages by the sleep they belong to, each sleep's oldest first.
    private var stagesBySleep: [String: [Stage]] { Dictionary(grouping: data.stages, by: \.sleepId) }

    @discardableResult
    public func addSleepStages(_ stages: [SleepStageRecord], now: Date) -> Bool {
        let nowMs = Self.ms(now), oldest = windowNow(nowMs) - Self.keepHistoryDays * Self.day
        var bySleep = stagesBySleep
        var room = DayRoom(Self.keepStagesADay, localTime, data.stages.lazy.map(\.end))
        var changed = false
        for st in stages {
            guard Self.validSpan(st.start, st.end, nowMs), st.end >= oldest, !wasDeleted(st.end) else { continue }
            let stage = Stage(sleepId: st.sleepId, start: st.start, end: st.end, kind: st.kind)
            if bySleep[st.sleepId]?.contains(stage) == true { continue }
            guard room.take(st.end) else { continue }
            // The band may send a sleep again with other stages: the newest version counts.
            bySleep[st.sleepId, default: []].removeAll { $0.start < st.end && $0.end > st.start }
            bySleep[st.sleepId, default: []].append(stage)
            changed = true
        }
        if changed {
            data.stages = bySleep.values.flatMap { $0 }.sorted { ($0.start, $0.end, $0.sleepId) < ($1.start, $1.end, $1.sleepId) }
            if data.stages.count > Self.keepStages { data.stages.removeFirst(data.stages.count - Self.keepStages) }
            touch()
        }
        return changed
    }

    /// The episodes in time order, cut into sleeps wherever the gap between them is over 90 minutes, or over 3
    /// hours for a gap that begins in the small hours. A shorter gap is time awake within one sleep (the band
    /// often splits a night where you woke up).
    static func sleeps(_ episodes: [Episode], _ clock: LocalTime) -> [[Episode]] {
        var out: [[Episode]] = []
        var reach: Int64 = 0
        for e in episodes.sorted(by: { $0.start < $1.start }) {
            if let last = out.indices.last,
               e.start <= reach + sleepGapMs || (e.start <= reach + nightGapMs && clockHour(reach, clock) < 5) {
                out[last].append(e)
                reach = max(reach, e.end)
            } else {
                out.append([e])
                reach = e.end
            }
        }
        return out
    }

    /// True for a night's sleep and false for a nap. A night is 4 hours or longer, whenever it is. A shorter sleep is
    /// one with half an hour or more of it between midnight and 6 in the morning, or with 2 hours or more begun
    /// before 9. That midnight is the last one before it ended: a day with a flight west in it can have two.
    static func isNight(start: Int64, end: Int64, _ clock: LocalTime) -> Bool {
        if end - start >= 4 * hour { return true }
        let ended = Date(timeIntervalSince1970: TimeInterval(end) / 1000)
        let midnight = ms(clock.calendar(at: end).startOfDay(for: ended))
        if min(end, midnight + 6 * hour) - max(start, midnight) >= 30 * minute { return true }
        return end - start >= 2 * hour && start >= midnight && start < midnight + 9 * hour
    }

    /// The hour the iPhone's clock showed at a moment, 0-23.
    static func clockHour(_ ms: Int64, _ clock: LocalTime) -> Int {
        clock.calendar(at: ms).component(.hour, from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000))
    }

    /// The sleeps that ended on one local day, before their stages are worked out.
    private struct SleepDay {
        let day: String
        /// The parts of the day's night, or of its longest nap without one, and what they add up to.
        let main: [Episode]
        let span: SleepSpan
        let isNight: Bool
        /// The other sleeps, oldest first.
        let naps: [SleepSpan]
        var score: Int? { main.last(where: { $0.score != nil })?.score }
    }

    /// Every day with sleep, oldest first. `stages` are `stagesBySleep`.
    private func sleepDays(_ stages: [String: [Stage]]) -> [SleepDay] {
        let clock = localTime
        var byDay: [String: [(parts: [Episode], span: SleepSpan, asleep: Int64)]] = [:]
        for sleep in Self.sleeps(data.episodes, clock) {
            guard let start = sleep.map(\.start).min(), let end = sleep.map(\.end).max() else { continue }
            let asleep = Self.sleepDurationMs(sleep, stages)
            let span = SleepSpan(start: start, end: end, minutes: Int((Double(asleep) / 60_000).rounded()))
            byDay[clock.day(end), default: []].append((sleep, span, asleep))
        }
        return byDay.keys.sorted().compactMap { day in
            let sleeps = byDay[day] ?? []
            let nights = sleeps.indices.filter { Self.isNight(start: sleeps[$0].span.start, end: sleeps[$0].span.end, clock) }
            let candidates = nights.isEmpty ? Array(sleeps.indices) : nights
            guard let main = candidates.max(by: { sleeps[$0].asleep < sleeps[$1].asleep }) else { return nil }
            let naps = sleeps.indices.filter { $0 != main }.map { sleeps[$0].span }.sorted { $0.start < $1.start }
            return SleepDay(day: day, main: sleeps[main].parts, span: sleeps[main].span, isNight: !nights.isEmpty, naps: naps)
        }
    }

    /// Each day's sleep, newest last. A sleep counts for the local day it ended on, so last night shows
    /// in the morning and a nap or an evening sleep shows as soon as it ends. The day's longest night's sleep is
    /// its night, or its longest nap on a day without one (`SleepNight.isNight`); its other sleeps are its naps.
    /// Like Samsung Health, nothing the band measured is left out.
    public func sleepNights() -> [SleepNight] {
        let stages = stagesBySleep
        return sleepDays(stages).map { night($0, stages) }
    }

    /// The sleeps that are over by `now`. One that ends later was recorded while the iPhone's date was set ahead by hand:
    /// it would be the newest night until that date.
    public func sleepNights(now: Date) -> [SleepNight] {
        let limit = Self.ms(now) + 5 * Self.minute
        return sleepNights().filter { $0.end <= limit }
    }

    /// The parts the band recorded of a night or a nap from `start` to `end` (Unix ms), oldest first, as one where
    /// they touch or overlap: the time between them was time awake.
    public func sleepParts(from start: Int64, to end: Int64) -> [SleepSpan] {
        var out: [SleepSpan] = []
        for part in data.episodes.sorted(by: { $0.start < $1.start }) where part.start >= start && part.end <= end {
            var from = part.start, to = part.end
            if let last = out.last, last.end >= from {
                from = last.start
                to = max(last.end, to)
                out.removeLast()
            }
            out.append(SleepSpan(start: from, end: to, minutes: Int((Double(to - from) / 60_000).rounded())))
        }
        return out
    }

    /// The night and the resting heart rate of every day that has a night, keyed "YYYY-MM-DD", for as long as
    /// the step totals go back: from the sleeps and heart rates themselves while they are kept, then from the
    /// numbers they left.
    public func restDays() -> [String: RestDay] {
        let zone = (timeZone ?? .autoupdatingCurrent).identifier
        if let cache = restCache, cache.changes == changes, cache.zone == zone { return cache.value }
        let heart = data.heart.map { (start: Int64($0.key), average: $0.value.value) }
        var out = data.restDays
        for sleep in sleepDays(stagesBySleep) where sleep.isNight {
            let from = sleep.span.start, to = sleep.span.end
            let resting = to - from < 3 * Self.hour ? nil
                : heart.filter { $0.start >= from && $0.start + Self.heartBucket <= to }.map(\.average).min()
            out[sleep.day] = RestDay(start: from, end: to, minutes: sleep.span.minutes, score: sleep.score, resting: resting)
        }
        restCache = (changes, zone, out)
        return out
    }

    /// A day's resting heart rate: the lowest 10-minute average of its night. On the days before the first night kept
    /// it's the lowest one between 1 and 6 in the morning, if the band measured through most of that time: a newly
    /// installed Tether gets four weeks of heart rate from the band, but no night the band has handed over before.
    /// Nil on any other day without a night, when it could only be a reading of you awake.
    public func restingHeart(_ day: String) -> Int? {
        let nights = restDays()
        if let night = nights[day] { return night.resting }
        if let first = nights.keys.min(), day > first { return nil }
        return earlyHeart()[day]
    }

    /// The lowest 10-minute average between 1 and 6 in the morning of each day with at least 20 of those 30.
    private func earlyHeart() -> [String: Int] {
        let zone = (timeZone ?? .autoupdatingCurrent).identifier
        if let cache = earlyCache, cache.changes == changes, cache.zone == zone { return cache.value }
        let clock = localTime
        var keys = DayKeys(clock)
        var averages: [String: [Int]] = [:]
        // By the clock shown then: a day with a flight in it doesn't begin at its midnight.
        for (start, reading) in data.heart where (1..<6).contains(Self.clockHour(Int64(start), clock)) {
            averages[keys.key(Int64(start)), default: []].append(reading.value)
        }
        let out = averages.compactMapValues { $0.count >= 20 ? $0.min() : nil }
        earlyCache = (changes, zone, out)
        return out
    }

    /// The sleep that ended on a local day, if the band recorded one.
    public func sleepNight(_ day: String) -> SleepNight? {
        sleepNights().first { $0.day == day }
    }

    /// The most recent day with sleep data.
    public func latestSleep() -> SleepNight? { sleepNights().last }

    private func night(_ sleep: SleepDay, _ bandStages: [String: [Stage]]) -> SleepNight {
        let night = sleep.main
        var stages: StageMinutes?
        var blocks: [StageBlock] = []
        // The band's own stages when it sent them for the whole night; else Tether's estimate from the
        // minute-by-minute records. A part without one, or too short to tell (a doze of 25 minutes before the
        // night), counts as light sleep, as long as such parts are no more than a quarter of the night.
        var source: [String: [Stage]]?
        var estimated = false
        if night.allSatisfy({ Self.completeStages($0, bandStages[$0.id] ?? []) }) {
            source = bandStages
        } else {
            let estimates = estimatedStages().filter { !$0.value.isEmpty }
            func length(_ parts: [Episode]) -> Int64 { parts.reduce(0) { $0 + $1.end - $1.start } }
            if length(night.filter { estimates[$0.id] == nil }) * 4 <= length(night) {
                var parts: [String: [Stage]] = [:]
                for part in night {
                    parts[part.id] = estimates[part.id] ?? [Stage(sleepId: part.id, start: part.start, end: part.end,
                                                                  kind: HealthCodec.SleepStageKind.light)]
                }
                source = parts
                estimated = true
            }
        }
        if let source {
            var deep = 0.0, light = 0.0, rem = 0.0, awake = 0.0
            for e in night {
                for st in Self.stagesFor(e, source[e.id] ?? []) {
                    let mins = Double(st.end - st.start) / 60_000
                    switch st.kind {
                    case HealthCodec.SleepStageKind.deep: deep += mins
                    case HealthCodec.SleepStageKind.light: light += mins
                    case HealthCodec.SleepStageKind.rem: rem += mins
                    case HealthCodec.SleepStageKind.awake: awake += mins
                    default: break
                    }
                    blocks.append(StageBlock(start: st.start, end: st.end, kind: st.kind))
                }
            }
            stages = StageMinutes(deep: Int(deep.rounded()), light: Int(light.rounded()),
                                  rem: Int(rem.rounded()), awake: Int(awake.rounded()))
        }
        blocks.sort { $0.start < $1.start }
        // A wake-up is awake time, or a gap between two parts of the night, with sleep before and after
        // it. Awake stretches and gaps that follow each other are one wake-up.
        let timeline: [(start: Int64, end: Int64, awake: Bool)] = stages == nil
            ? night.sorted { $0.start < $1.start }.map { ($0.start, $0.end, false) }
            : blocks.map { ($0.start, $0.end, $0.kind == HealthCodec.SleepStageKind.awake) }
        var wakes: [Wake] = []
        var awake: Wake?
        var sleptBefore = false
        var reached = Int64.min
        for part in timeline {
            // A gap of over 2 minutes is time awake; shorter ones are only how the band rounds its records.
            if sleptBefore && part.start > reached + 2 * 60_000 {
                awake = Wake(start: awake?.start ?? reached, end: part.start)
            }
            if part.awake {
                if sleptBefore { awake = Wake(start: awake?.start ?? part.start, end: max(awake?.end ?? part.end, part.end)) }
            } else {
                if let wake = awake { wakes.append(wake) }
                awake = nil
                sleptBefore = true
            }
            reached = max(reached, part.end)
        }
        return SleepNight(day: sleep.day, minutes: sleep.span.minutes, score: sleep.score,
                          stages: stages, start: sleep.span.start, end: sleep.span.end, blocks: blocks,
                          estimated: estimated, wakes: wakes, naps: sleep.naps, isNight: sleep.isNight)
    }

    // MARK: Sleep helpers (port of Fit3-App Fit3Sleep)

    static func validSpan(_ start: Int64, _ end: Int64, _ now: Int64) -> Bool {
        start >= 946_684_800_000 && end > start && end - start <= 36 * hour && end <= now + 300_000
    }

    static func stagesFor(_ ep: Episode, _ stages: [Stage]) -> [Stage] {
        stages
            .filter { $0.sleepId == ep.id && $0.start < ep.end && $0.end > ep.start }
            .map { Stage(sleepId: $0.sleepId, start: max($0.start, ep.start), end: min($0.end, ep.end), kind: $0.kind) }
    }

    static func unionMs(_ intervals: [(Int64, Int64)]) -> Int64 {
        var end = Int64.min
        var total: Int64 = 0
        for (a, b) in intervals.filter({ $0.1 > $0.0 }).sorted(by: { $0.0 < $1.0 }) {
            total += max(0, b - max(a, end))
            end = max(end, b)
        }
        return total
    }

    static func completeStages(_ ep: Episode, _ stages: [Stage]) -> Bool {
        let rows = stagesFor(ep, stages).sorted { $0.start < $1.start }
        guard !rows.isEmpty else { return false }
        var latestEnds: [Int: Int64] = [:]
        for row in rows {
            for (kind, end) in latestEnds where kind != row.kind && end > row.start { return false }
            latestEnds[row.kind] = max(latestEnds[row.kind] ?? Int64.min, row.end)
        }
        guard rows.allSatisfy({ $0.kind >= HealthCodec.SleepStageKind.awake && $0.kind <= HealthCodec.SleepStageKind.rem })
        else { return false }
        return unionMs(rows.map { ($0.start, $0.end) }) == ep.end - ep.start
    }

    static func sleepDurationMs(_ episodes: [Episode], _ stages: [String: [Stage]]) -> Int64 {
        var intervals: [(Int64, Int64)] = []
        for ep in episodes {
            let own = stages[ep.id] ?? []
            if completeStages(ep, own) {
                intervals += stagesFor(ep, own)
                    .filter { $0.kind != HealthCodec.SleepStageKind.awake }
                    .map { ($0.start, $0.end) }
            } else {
                intervals.append((ep.start, ep.end))
            }
        }
        return unionMs(intervals)
    }
}
