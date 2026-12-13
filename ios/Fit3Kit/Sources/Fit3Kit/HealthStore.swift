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

        public init(value: Int, min: Int? = nil, max: Int? = nil, at: Int64, fromMinutes: Bool? = nil) {
            self.value = value
            self.min = min
            self.max = max
            self.at = at
            self.fromMinutes = fromMinutes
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
        var steps = 0
        var distance = 0.0
        var calories = 0.0
        var active = 0
        var floors = 0.0

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            steps = try c.decodeIfPresent(Int.self, forKey: .steps) ?? 0
            distance = try c.decodeIfPresent(Double.self, forKey: .distance) ?? 0
            calories = try c.decodeIfPresent(Double.self, forKey: .calories) ?? 0
            active = try c.decodeIfPresent(Int.self, forKey: .active) ?? 0
            floors = try c.decodeIfPresent(Double.self, forKey: .floors) ?? 0
        }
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
        var workouts: [Workout] = []        // newest first
        var lastSync: Int64?
        /// When Tether last asked the band for its data and got it: the next sync asks only for what came
        /// after (less a margin). A sync the band starts on its own doesn't move it.
        var lastAsked: Int64?
        /// The last of those that asked for everything the band keeps, not just what's new.
        var lastFullSync: Int64?

        init() {}

        // Every key is optional, so a file from an older version still loads.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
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
            // A workout that can't be read is left out, not the rest of the file with it.
            workouts = (try? c.decodeIfPresent([Lossy<Workout>].self, forKey: .workouts))?.compactMap(\.value) ?? []
            lastSync = try c.decodeIfPresent(Int64.self, forKey: .lastSync)
            lastAsked = try c.decodeIfPresent(Int64.self, forKey: .lastAsked)
            lastFullSync = try c.decodeIfPresent(Int64.self, forKey: .lastFullSync)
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

    /// A sleep apart from the day's main one: a nap, or an evening sleep.
    public struct SleepSpan: Equatable {
        /// Unix ms.
        public let start: Int64
        public let end: Int64
        /// Minutes asleep.
        public let minutes: Int
    }

    /// One day's sleep: its longest sleep (the night, usually), with the day's other sleeps as naps.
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
        /// How many times the band saw you wake up during the night.
        public let awakenings: Int
        /// The day's other sleeps, oldest first: naps, an evening sleep.
        public let naps: [SleepSpan]
        public var id: String { day }

        /// Minutes asleep in the naps.
        public var napMinutes: Int { naps.reduce(0) { $0 + $1.minutes } }
        /// Minutes asleep that day: the night and the naps together.
        public var totalMinutes: Int { minutes + napMinutes }

        /// Minutes from falling asleep to waking up.
        public var inBedMinutes: Int { Int((Double(end - start) / 60_000).rounded()) }
        /// Time asleep as a share of time in bed, 0-100.
        public var efficiency: Int? {
            inBedMinutes > 0 ? min(100, Int((Double(minutes) * 100 / Double(inBedMinutes)).rounded())) : nil
        }
    }

    /// Heart rate across one day: the 10-minute buckets and what they add up to.
    public struct HeartDay: Equatable {
        public let buckets: [Reading]
        public var lowest: Int? { buckets.compactMap { $0.min ?? $0.value }.min() }
        public var highest: Int? { buckets.compactMap { $0.max ?? $0.value }.max() }
        public var average: Int? {
            buckets.isEmpty ? nil : Int((Double(buckets.reduce(0) { $0 + $1.value }) / Double(buckets.count)).rounded())
        }
        /// The lowest 10-minute average of the day: close to the resting heart rate.
        public var resting: Int? { buckets.map(\.value).min() }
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
    /// Heart rate in 10-minute buckets, and sleep, for the charts.
    static let keepHistoryDays: Int64 = 30
    /// Stress and blood oxygen exist only when they're measured, so the latest one may be weeks old.
    static let keepReadingDays: Int64 = 120
    static let keepDetailNights = 30      // raw sleep sensor data, about 20 KB a night
    /// Parts of sleep closer together than this are one sleep: the time between them is time awake.
    /// Further apart, they are two sleeps, such as a night and an afternoon nap.
    static let sleepGapMs: Int64 = 90 * 60_000
    /// Batches Tether couldn't read, kept as they came: the newest this many, in this many bytes of
    /// base64 (the newest one is always kept).
    static let keepUnreadBatches = 20
    static let keepUnreadBytes = 4 * 1024 * 1024
    /// Workouts are kept this long, the newest this many: about 3 KB an hour of workout.
    static let keepWorkoutDays: Int64 = 400
    static let keepWorkouts = 1_000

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
    /// Bumped whenever the sleep detail file may have changed, so the stage estimates are worked out again.
    private var detailVersion = 0
    /// Tether's stage estimates by the uuid of each night's type 16 record, with what they came from.
    private var estimateCache: (detail: Int, episodes: [String], stages: [String: [Stage]])?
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
        switch Self.read(Snapshot.self, at: url) {
        case .loaded(var snapshot):
            if snapshot.version > Snapshot.currentVersion {
                let kept = Self.moveAside(url)
                data = Snapshot()
                lastError = "the health file is from a newer version of Tether; it was kept as \(kept ?? "is")"
            } else {
                if snapshot.version < Snapshot.currentVersion { Self.migrate(&snapshot, makeCalendar()) }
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
            loadFailed = false
            lastError = "the health file couldn't be read (\(why)); it was kept as \(kept ?? "is")"
        }
        dirty = false
        changes += 1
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
    static func migrate(_ snapshot: inout Snapshot, _ cal: Calendar) {
        var keys = DayKeys(cal)
        for (start, bin) in snapshot.bins {
            let key = keys.key(Int64(start))
            guard var total = snapshot.days[key] else { continue }
            total.steps += bin.c
            total.distance += bin.d
            total.calories += bin.k
            total.active += bin.t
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

    public func clear() {
        data = Snapshot()
        memoryDetails = [:]
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        if let url = detailURL { try? FileManager.default.removeItem(at: url) }
        loadFailed = false
        lastError = nil
        dirty = false
        changes += 1
        summaryCache = nil
        detailVersion += 1
        estimateCache = nil
    }

    // MARK: Backup

    /// The health data and the kept sleep detail as they are now, for a backup.
    public func backupHealth() -> HealthBackup {
        HealthBackup(snapshot: data, details: sleepDetailEntries())
    }

    /// Replaces the health data and the sleep detail with a backup's (checked by `TetherBackup.decode`), then
    /// saves. Batches Tether couldn't read stay. False, with nothing changed, when the health file can't be
    /// opened or written.
    @discardableResult
    public func restore(_ backup: HealthBackup, now: Date) -> Bool {
        guard !loadFailed else {
            lastError = lastError ?? "the health file couldn't be opened"
            return false
        }
        var snapshot = backup.snapshot
        if snapshot.version < Snapshot.currentVersion { Self.migrate(&snapshot, makeCalendar()) }
        let previous = data, wasDirty = dirty
        data = snapshot
        prune(Self.ms(now))
        touch()
        guard save() else {
            data = previous
            dirty = wasDirty
            changes += 1
            summaryCache = nil
            return false
        }
        let newest = backup.details.sorted { $0.value.at > $1.value.at }.prefix(Self.keepDetailNights)
        let kept = Dictionary(newest.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        detailVersion += 1
        estimateCache = nil
        guard let url = detailURL else {
            memoryDetails = kept
            return true
        }
        do {
            try Self.write(try JSONEncoder().encode(kept), to: url)
        } catch {
            // The health data is back; only the raw sleep detail behind Tether's stage estimates is missing.
            lastError = Self.describe(error)
        }
        return true
    }

    public var heartRate: Reading? { data.heartRate }
    public var stress: Reading? { data.stress }
    public var spo2: Reading? { data.spo2 }
    public var lastSync: Date? { data.lastSync.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }
    public var lastAsked: Date? { data.lastAsked.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }
    public var lastFullSync: Date? { data.lastFullSync.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }

    /// Remembers when the band last finished sending its data, and saves. `asked` is when Tether asked for
    /// that data, if it did: a sync the band starts on its own says nothing about what came before it.
    /// `full`: Tether asked for everything the band keeps.
    @discardableResult
    public func markSynced(_ now: Date, asked: Date? = nil, full: Bool = false) -> Bool {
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

    func makeCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone ?? .autoupdatingCurrent
        return cal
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
        let cal: Calendar
        private var cache: [Int64: String] = [:]
        init(_ cal: Calendar) { self.cal = cal }
        mutating func key(_ ms: Int64) -> String {
            let quarter = ms >= 0 ? ms / 900_000 : (ms - 899_999) / 900_000
            if let hit = cache[quarter] { return hit }
            let key = HealthStore.dayKey(ms: quarter * 900_000, cal)
            cache[quarter] = key
            return key
        }
    }

    /// "YYYY-MM-DD" of a moment, in local time.
    public func dayKey(_ date: Date) -> String { Self.dayKey(date, makeCalendar()) }

    /// The local day `daysBack` days before `now`.
    public func dayKey(daysBack: Int, from now: Date) -> String {
        let cal = makeCalendar()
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
    public func span(ofDay key: String) -> (start: Int64, end: Int64)? {
        let cal = makeCalendar()
        guard let noon = date(ofDay: key) else { return nil }
        let start = cal.startOfDay(for: noon)
        guard let next = cal.date(byAdding: .day, value: 1, to: start) else { return nil }
        return (Self.ms(start), Self.ms(next))
    }

    /// "2026-12-11 19:37", for the log.
    public func timeLabel(ms: Int64) -> String {
        let cal = makeCalendar()
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute],
                                   from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000))
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0)
    }

    // MARK: Steps and floors

    /// The first local day whose raw minutes are still kept; older days are folded totals.
    private func binCutoffDay(_ nowMs: Int64, _ cal: Calendar) -> String {
        Self.dayKey(ms: nowMs - Self.keepBinsDays * Self.day, cal)
    }

    /// Stores minutes of steps. A replayed minute replaces the old copy instead of counting twice, and a
    /// minute from a day already folded into a total is left out. Returns how many minutes were new.
    @discardableResult
    public func addStepBins(_ bins: [StepBin], now: Date) -> Int {
        let nowMs = Self.ms(now)
        let cal = makeCalendar()
        let cutoff = binCutoffDay(nowMs, cal)
        var keys = DayKeys(cal)
        var added = 0
        var changed = false
        for b in bins {
            guard b.start > 946_684_800_000, b.start <= nowMs + 5 * Self.minute,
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
                added += 1
            }
            data.bins[key] = bin
            changed = true
        }
        if changed { touch() }
        prune(nowMs)
        return added
    }

    /// Stores floors climbed. Replays are recognised by their time.
    @discardableResult
    public func addFloors(_ floors: [FloorRecord], now: Date) -> Int {
        let nowMs = Self.ms(now)
        let cal = makeCalendar()
        let cutoff = binCutoffDay(nowMs, cal)
        var keys = DayKeys(cal)
        var added = 0
        for f in floors {
            guard f.at > 946_684_800_000, f.at <= nowMs + 5 * Self.minute, f.floors >= 0, f.floors <= 500,
                  keys.key(f.at) >= cutoff else { continue }
            let key = Int(f.at)
            if data.floors[key] == f.floors { continue }
            if data.floors[key] == nil { added += 1 }
            data.floors[key] = f.floors
            touch()
        }
        prune(nowMs)
        return added
    }

    /// Folds minutes and floors from days past the kept window into day totals, and drops what's too old.
    func prune(_ now: Int64) {
        let cal = makeCalendar()
        let cutoff = binCutoffDay(now, cal)
        var keys = DayKeys(cal)
        var folded = false
        for (start, bin) in data.bins {
            let key = keys.key(Int64(start))
            guard key < cutoff else { continue }
            var total = data.days[key] ?? DayTotal()
            total.steps += bin.c
            total.distance += bin.d
            total.calories += bin.k
            total.active += bin.t
            data.days[key] = total
            data.bins.removeValue(forKey: start)
            folded = true
        }
        for (at, count) in data.floors {
            let key = keys.key(Int64(at))
            guard key < cutoff else { continue }
            var total = data.days[key] ?? DayTotal()
            total.floors += count
            data.days[key] = total
            data.floors.removeValue(forKey: at)
            folded = true
        }
        let dayCutoff = Self.dayKey(ms: now - Self.keepDays * Self.day, cal)
        for key in data.days.keys where key < dayCutoff {
            data.days.removeValue(forKey: key)
            folded = true
        }
        let historyCutoff = now - Self.keepHistoryDays * Self.day
        let readingCutoff = now - Self.keepReadingDays * Self.day
        let before = data.heart.count + data.stressLog.count + data.spo2Log.count + data.episodes.count + data.stages.count
            + data.workouts.count
        data.heart = data.heart.filter { Int64($0.key) >= historyCutoff }
        data.stressLog = data.stressLog.filter { Int64($0.key) >= readingCutoff }
        data.spo2Log = data.spo2Log.filter { Int64($0.key) >= readingCutoff }
        data.episodes = data.episodes.filter { $0.end >= historyCutoff }
        data.stages = data.stages.filter { $0.end >= historyCutoff }
        data.workouts = data.workouts.filter { $0.end >= now - Self.keepWorkoutDays * Self.day }
        let after = data.heart.count + data.stressLog.count + data.spo2Log.count + data.episodes.count + data.stages.count
            + data.workouts.count
        if folded || before != after { touch() }
    }

    /// Totals for every day with data, keyed "YYYY-MM-DD".
    public func daySummaries() -> [String: DaySummary] {
        let cal = makeCalendar()
        let zone = "\(cal.timeZone.identifier) \(cal.timeZone.secondsFromGMT())"
        if let cache = summaryCache, cache.changes == changes, cache.zone == zone { return cache.value }
        var keys = DayKeys(cal)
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
        guard let span = span(ofDay: day) else { return nil }
        var hours = [Int](repeating: 0, count: 24)
        var any = false
        let cal = makeCalendar()
        for (start, bin) in data.bins where Int64(start) >= span.start && Int64(start) < span.end {
            let hour = cal.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(start) / 1000))
            if (0..<24).contains(hour) {
                hours[hour] += bin.c
                any = true
            }
        }
        return any ? hours : (daySummaries()[day]?.hasData == true ? nil : hours)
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
        let changesBefore = changes
        for s in samples {
            if s.type == HealthCodec.DataType.sleep {
                if addSleepEpisode(s, nowMs) { touch() }
                continue
            }
            guard let at = s.at else { continue }
            let fresh: (Int64) -> Bool = { t in t >= nowMs - Self.keepReadingDays * Self.day && t <= nowMs + 5 * Self.minute }
            switch s.type {
            case HealthCodec.DataType.heartRate:
                addHeart(s, fresh: fresh, nowMs: nowMs)
            case HealthCodec.DataType.stress:
                guard fresh(at), let value = s.value, Self.validStress(value) else { continue }
                let reading = Reading(value: value, min: Self.validStress(s.min) ? s.min : nil,
                                      max: Self.validStress(s.max) ? s.max : nil, at: at)
                if data.stressLog[Int(at)] != reading {
                    data.stressLog[Int(at)] = reading
                    touch()
                }
                if (data.stress?.at ?? Int64.min) <= at, data.stress != reading {
                    data.stress = reading
                    touch()
                }
            case HealthCodec.DataType.spo2:
                guard fresh(at), let value = s.value, value >= 50, value <= 100 else { continue }
                let reading = Reading(value: value, at: at)
                if data.spo2Log[Int(at)] != reading {
                    data.spo2Log[Int(at)] = reading
                    touch()
                }
                if (data.spo2?.at ?? Int64.min) <= at, data.spo2 != reading {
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
    /// it fills a bucket only when nothing finer is there. The newest value of either is the latest.
    private func addHeart(_ s: VitalRecord, fresh: (Int64) -> Bool, nowMs: Int64) {
        let historyCutoff = nowMs - Self.keepHistoryDays * Self.day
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
                    touch()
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
                let stored = Reading(value: value, min: reading.min, max: reading.max, at: bucket)
                if data.heart[Int(bucket)] != stored {
                    data.heart[Int(bucket)] = stored
                    touch()
                }
            }
            if at >= (latest?.at ?? Int64.min) { latest = reading }
        }
        if let latest, (data.heartRate?.at ?? Int64.min) <= latest.at, data.heartRate != latest {
            data.heartRate = latest
            touch()
        }
    }

    /// Heart rate in 10-minute buckets for one local day, in time order.
    public func heartDay(_ day: String) -> HeartDay {
        guard let span = span(ofDay: day) else { return HeartDay(buckets: []) }
        let rows = data.heart.filter { Int64($0.key) >= span.start && Int64($0.key) < span.end }
            .sorted { $0.key < $1.key }.map(\.value)
        return HeartDay(buckets: rows)
    }

    /// Heart rate in 10-minute buckets between two moments (Unix ms), in time order.
    public func heartRates(from start: Int64, to end: Int64) -> [Reading] {
        data.heart.filter { Int64($0.key) >= start && Int64($0.key) < end }.sorted { $0.key < $1.key }.map(\.value)
    }

    /// Every stress reading of the last `days` days, oldest first.
    public func stressReadings(now: Date, days: Int) -> [Reading] {
        let cutoff = Self.ms(now) - Int64(days) * Self.day
        return data.stressLog.values.filter { $0.at >= cutoff }.sorted { $0.at < $1.at }
    }

    /// Every blood oxygen reading of the last `days` days, oldest first.
    public func spo2Readings(now: Date, days: Int) -> [Reading] {
        let cutoff = Self.ms(now) - Int64(days) * Self.day
        return data.spo2Log.values.filter { $0.at >= cutoff }.sorted { $0.at < $1.at }
    }

    /// True when the episode is new or changed. The band may send a sleep again with new times or a
    /// score (the same uuid): the newest version counts.
    private func addSleepEpisode(_ s: VitalRecord, _ now: Int64) -> Bool {
        guard let start = s.start, let end = s.end, Self.validSpan(start, end, now),
              end >= now - Self.keepHistoryDays * Self.day else { return false }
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
        data.episodes.append(Episode(id: id, start: start, end: end, score: score))
        data.episodes.sort { $0.start < $1.start }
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
        end < Self.ms(now) - Self.keepHistoryDays * Self.day
    }

    /// Keeps a night's raw sleep sensor data (type 139) exactly as the band sent it, in its own file so
    /// the main one stays small. Returns false if it couldn't be stored, in which case the batch must not
    /// be confirmed to the band. A detail file that exists but can't be read is never overwritten.
    @discardableResult
    public func addSleepDetail(_ payload: [UInt8], info: SleepDetailInfo?, now: Date) -> Bool {
        guard !loadFailed else { return false }
        var all: [String: DetailEntry]
        if let url = detailURL {
            switch Self.read([String: DetailEntry].self, at: url) {
            case .loaded(let entries): all = entries
            case .missing: all = [:]
            case .unreadable: return false
            case .corrupt:
                Self.moveAside(url)
                all = [:]
            }
        } else {
            all = memoryDetails
        }
        let at = info?.at ?? Self.ms(now)
        let key = info?.uuid ?? "at\(at)"
        let entry = DetailEntry(sleepId: info?.sleepId, at: at, data: Data(payload).base64EncodedString())
        if all[key] == entry { return true }
        all[key] = entry
        let newest = all.sorted { $0.value.at > $1.value.at }.prefix(Self.keepDetailNights)
        let kept = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        detailVersion += 1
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
        let ids = data.episodes.map(\.id)
        if let cache = estimateCache, cache.detail == detailVersion, cache.episodes == ids { return cache.stages }
        let episodes = Dictionary(data.episodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [String: [Stage]] = [:]
        for entry in sleepDetailEntries().values {
            guard let bytes = Data(base64Encoded: entry.data) else { continue }
            for night in SleepEstimate.nights(in: [UInt8](bytes)) {
                guard let sleepId = night.info.sleepId, out[sleepId] == nil, let episode = episodes[sleepId],
                      let start = night.info.at else { continue }
                let stages = SleepEstimate.stretches(SleepEstimate.stages(night.minutes), sleepId: sleepId,
                                                     from: start, clippedTo: episode.start...episode.end)
                if !stages.isEmpty { out[sleepId] = stages }
            }
        }
        estimateCache = (detail: detailVersion, episodes: ids, stages: out)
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
        end < Self.ms(now) - Self.keepWorkoutDays * Self.day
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
        for w in list where workoutProblem(w, now: now) == nil && !workoutTooOld(end: w.end, now: now) {
            if let i = data.workouts.firstIndex(where: { $0.id == w.id }) {
                guard !data.workouts[i].complete && w.complete else { continue }
                data.workouts[i] = w
            } else {
                data.workouts.append(w)
            }
            added += 1
        }
        guard added > 0 else { return 0 }
        data.workouts.sort { $0.start > $1.start }
        if data.workouts.count > Self.keepWorkouts { data.workouts.removeLast(data.workouts.count - Self.keepWorkouts) }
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
        let encoded = Data(payload).base64EncodedString()
        if all.contains(where: { $0.data == encoded }) { return true }
        all.append(UnreadEntry(type: type, at: Self.ms(now), data: encoded))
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
            guard let first = batch.params.first, first.read else {
                left.append(entry)
                continue
            }
            if !batch.steps.isEmpty { addStepBins(batch.steps, now: now) }
            if !batch.floors.isEmpty { addFloors(batch.floors, now: now) }
            if !batch.vitals.isEmpty { addVitals(batch.vitals, now: now) }
            if !batch.stages.isEmpty { addSleepStages(batch.stages, now: now) }
            if !batch.workouts.isEmpty { addWorkouts(batch.workouts, now: now) }
            if batch.hasSleepDetail && !addSleepDetail(raw, info: batch.sleepDetails.first, now: now) {
                left.append(entry)
                continue
            }
            // A sleep or a workout still not read in full stays kept: what could be read is in, and a later
            // Tether may read the rest. The band sends each only once.
            if sleepIncomplete(batch, now: now) || workoutIncomplete(batch, now: now) {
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

    @discardableResult
    public func addSleepStages(_ stages: [SleepStageRecord], now: Date) -> Bool {
        let nowMs = Self.ms(now)
        var changed = false
        for st in stages {
            guard Self.validSpan(st.start, st.end, nowMs), st.end >= nowMs - Self.keepHistoryDays * Self.day else { continue }
            if data.stages.contains(where: { $0.sleepId == st.sleepId && $0.start == st.start && $0.end == st.end }) {
                continue
            }
            data.stages.append(Stage(sleepId: st.sleepId, start: st.start, end: st.end, kind: st.kind))
            changed = true
        }
        if changed {
            data.stages.sort { $0.start < $1.start }
            touch()
        }
        return changed
    }

    /// The episodes in time order, cut into sleeps wherever the gap between them is over 90 minutes.
    /// A shorter gap is time awake within one sleep (the band often splits a night where you woke up).
    static func sleeps(_ episodes: [Episode]) -> [[Episode]] {
        var out: [[Episode]] = []
        var reach: Int64 = 0
        for e in episodes.sorted(by: { $0.start < $1.start }) {
            if let last = out.indices.last, e.start <= reach + sleepGapMs {
                out[last].append(e)
                reach = max(reach, e.end)
            } else {
                out.append([e])
                reach = e.end
            }
        }
        return out
    }

    /// Each day's sleep, newest last. A sleep counts for the local day it ended on, so last night shows
    /// in the morning and a nap or an evening sleep shows as soon as it ends. The day's longest sleep is
    /// its night; its other sleeps are its naps. Like Samsung Health, nothing the band measured is left out.
    public func sleepNights() -> [SleepNight] {
        let cal = makeCalendar()
        var byDay: [String: [[Episode]]] = [:]
        for sleep in Self.sleeps(data.episodes) {
            guard let end = sleep.map(\.end).max() else { continue }
            byDay[Self.dayKey(Date(timeIntervalSince1970: TimeInterval(end) / 1000), cal), default: []].append(sleep)
        }
        return byDay.keys.sorted().compactMap { day in
            let sleeps = byDay[day] ?? []
            let asleep = sleeps.map { Self.sleepDurationMs($0, data.stages) }
            guard let main = asleep.indices.max(by: { asleep[$0] < asleep[$1] }) else { return nil }
            var naps: [SleepSpan] = []
            for (i, sleep) in sleeps.enumerated() where i != main {
                guard let start = sleep.map(\.start).min(), let end = sleep.map(\.end).max() else { continue }
                naps.append(SleepSpan(start: start, end: end, minutes: Int((Double(asleep[i]) / 60_000).rounded())))
            }
            naps.sort { $0.start < $1.start }
            return night(day, sleeps[main], naps: naps)
        }
    }

    /// The sleep that ended on a local day, if the band recorded one.
    public func sleepNight(_ day: String) -> SleepNight? {
        sleepNights().first { $0.day == day }
    }

    /// The most recent day with sleep data.
    public func latestSleep() -> SleepNight? { sleepNights().last }

    private func night(_ day: String, _ night: [Episode], naps: [SleepSpan]) -> SleepNight? {
        guard let first = night.min(by: { $0.start < $1.start }) else { return nil }
        let minutes = Int((Double(Self.sleepDurationMs(night, data.stages)) / 60_000).rounded())
        var stages: StageMinutes?
        var blocks: [StageBlock] = []
        // The band's own stages when it sent them for the whole night; else Tether's estimate, when every
        // part of the night has its minute-by-minute record.
        var source: [Stage]?
        var estimated = false
        if night.allSatisfy({ Self.completeStages($0, data.stages) }) {
            source = data.stages
        } else {
            let estimates = estimatedStages()
            if night.allSatisfy({ !(estimates[$0.id] ?? []).isEmpty }) {
                source = night.flatMap { estimates[$0.id] ?? [] }
                estimated = true
            }
        }
        if let source {
            var deep = 0.0, light = 0.0, rem = 0.0, awake = 0.0
            for e in night {
                for st in Self.stagesFor(e, source) {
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
        // it. Awake stretches and gaps that touch are one wake-up.
        let timeline: [(start: Int64, end: Int64, awake: Bool)] = stages == nil
            ? night.sorted { $0.start < $1.start }.map { ($0.start, $0.end, false) }
            : blocks.map { ($0.start, $0.end, $0.kind == HealthCodec.SleepStageKind.awake) }
        var awakenings = 0
        var sleptBefore = false
        var wokeUp = false
        var reached = Int64.min
        for part in timeline {
            // A gap of over 2 minutes is time awake; shorter ones are only how the band rounds its records.
            if sleptBefore && part.start > reached + 2 * 60_000 { wokeUp = true }
            if part.awake {
                wokeUp = wokeUp || sleptBefore
            } else {
                if wokeUp { awakenings += 1 }
                wokeUp = false
                sleptBefore = true
            }
            reached = max(reached, part.end)
        }
        let start = night.map(\.start).min() ?? first.start
        let end = night.map(\.end).max() ?? first.end
        return SleepNight(day: day, minutes: minutes, score: night.last(where: { $0.score != nil })?.score,
                          stages: stages, start: start, end: end, blocks: blocks, estimated: estimated,
                          awakenings: awakenings, naps: naps)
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

    static func sleepDurationMs(_ episodes: [Episode], _ stages: [Stage]) -> Int64 {
        var intervals: [(Int64, Int64)] = []
        for ep in episodes {
            if completeStages(ep, stages) {
                intervals += stagesFor(ep, stages)
                    .filter { $0.kind != HealthCodec.SleepStageKind.awake }
                    .map { ($0.start, $0.end) }
            } else {
                intervals.append((ep.start, ep.end))
            }
        }
        return unionMs(intervals)
    }
}
