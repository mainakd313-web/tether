// Tether for iPhone. On-device health history: a port of Tether's js/store.js.
// Everything stays in one file on the phone; there is no server. The band only sends records it has
// not delivered before, so the phone keeps what it received to show today and the last weeks.
// The sleep rules port Fit3Sleep from yuriyurin/Fit3-App (GPL-3.0-only).
import Foundation

public final class HealthStore {
    // MARK: Stored shapes

    public struct Reading: Codable, Equatable {
        public var value: Int
        public var min: Int?
        public var max: Int?
        public var at: Int64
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
    }

    struct Snapshot: Codable {
        var version = 1
        var bins: [Int: Bin] = [:]          // start ms -> minute
        var days: [String: DayTotal] = [:]  // "YYYY-MM-DD" -> folded totals
        var heartRate: Reading?
        var stress: Reading?
        var spo2: Reading?
        var episodes: [Episode] = []
        var stages: [Stage] = []
        var lastSync: Int64?

        init() {}

        // Every key is optional, so a file from an older version still loads.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            bins = try c.decodeIfPresent([Int: Bin].self, forKey: .bins) ?? [:]
            days = try c.decodeIfPresent([String: DayTotal].self, forKey: .days) ?? [:]
            heartRate = try c.decodeIfPresent(Reading.self, forKey: .heartRate)
            stress = try c.decodeIfPresent(Reading.self, forKey: .stress)
            spo2 = try c.decodeIfPresent(Reading.self, forKey: .spo2)
            episodes = try c.decodeIfPresent([Episode].self, forKey: .episodes) ?? []
            stages = try c.decodeIfPresent([Stage].self, forKey: .stages) ?? []
            lastSync = try c.decodeIfPresent(Int64.self, forKey: .lastSync)
        }
    }

    // MARK: Views of the data

    public struct DaySummary: Equatable {
        public var steps = 0
        public var distance = 0.0
        public var calories = 0.0
        public var activeMinutes = 0
        public var hasData = false
    }

    public struct DayPoint: Equatable, Identifiable {
        public let day: String
        public let steps: Int
        public let hasData: Bool
        public var id: String { day }
    }

    public struct StageMinutes: Equatable {
        public var deep = 0
        public var light = 0
        public var rem = 0
        public var awake = 0
    }

    public struct SleepNight: Equatable {
        public let day: String
        public let minutes: Int
        public let score: Int?
        public let stages: StageMinutes?
        public let start: Int64
        public let end: Int64
    }

    // MARK: Storage

    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000
    static let keepBinsDays: Int64 = 14   // raw one-minute bins, needed to de-duplicate replays
    static let keepDays: Int64 = 120      // folded day totals
    /// Stress and blood oxygen exist only when they're measured, so the latest one may be weeks old.
    static let keepReadingDays: Int64 = 120
    static let keepDetailNights = 30      // raw sleep sensor data, about 20 KB a night
    static let maxImportNights = 31

    /// A night's raw sleep sensor data (type 139), base64, kept in its own file.
    struct DetailEntry: Codable, Equatable {
        var sleepId: String?
        var at: Int64
        var data: String
    }

    public let fileURL: URL?
    /// Day boundaries follow this time zone; nil means the phone's current one.
    public var timeZone: TimeZone?
    private(set) var data: Snapshot
    /// Sleep detail when there is no file (previews and checks).
    private var memoryDetails: [String: DetailEntry] = [:]
    /// Where sleep detail goes: next to the main file.
    var detailURL: URL? { fileURL?.deletingLastPathComponent().appendingPathComponent("sleepdetail.json") }

    public init(fileURL: URL?, timeZone: TimeZone? = nil) {
        self.fileURL = fileURL
        self.timeZone = timeZone
        data = Snapshot()
        data = load()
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

    private func load() -> Snapshot {
        guard let url = fileURL, let raw = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: raw), snapshot.version == 1 else {
            return Snapshot()
        }
        return snapshot
    }

    public func save() {
        guard let url = fileURL, let raw = try? JSONEncoder().encode(data) else { return }
        try? raw.write(to: url, options: .atomic)
    }

    public func clear() {
        data = Snapshot()
        memoryDetails = [:]
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        if let url = detailURL { try? FileManager.default.removeItem(at: url) }
    }

    public var isEmpty: Bool {
        data.bins.isEmpty && data.days.isEmpty && data.heartRate == nil && data.episodes.isEmpty &&
            data.spo2 == nil && data.stress == nil
    }

    public var heartRate: Reading? { data.heartRate }
    public var stress: Reading? { data.stress }
    public var spo2: Reading? { data.spo2 }
    public var lastSync: Date? { data.lastSync.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } }

    public func markSynced(_ now: Date) {
        data.lastSync = Self.ms(now)
        save()
    }

    // MARK: Days

    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }

    func makeCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone ?? .current
        return cal
    }

    static func dayKey(_ date: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func dayKey(ms: Int64, _ cal: Calendar) -> String {
        dayKey(Date(timeIntervalSince1970: TimeInterval(ms) / 1000), cal)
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

    /// "2026-12-11 19:37", for the log.
    public func timeLabel(ms: Int64) -> String {
        let cal = makeCalendar()
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute],
                                   from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000))
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0)
    }

    // MARK: Steps

    /// Stores minutes of steps. A replayed minute replaces the old copy instead of counting twice.
    @discardableResult
    public func addStepBins(_ bins: [StepBin], now: Date) -> Int {
        let nowMs = Self.ms(now)
        var added = 0
        for b in bins {
            guard b.start > 946_684_800_000, b.start <= nowMs + 5 * Self.minute else { continue }
            let key = Int(b.start)
            if data.bins[key] == nil { added += 1 }
            data.bins[key] = Bin(c: b.count, w: b.walk, r: b.run,
                                 d: (b.distance * 100).rounded() / 100, k: (b.calories * 100).rounded() / 100,
                                 t: b.duration)
        }
        prune(nowMs)
        save()
        return added
    }

    func prune(_ now: Int64) {
        let cal = makeCalendar()
        let cutoff = now - Self.keepBinsDays * Self.day
        for (start, bin) in data.bins where Int64(start) < cutoff {
            let key = Self.dayKey(ms: Int64(start), cal)
            var total = data.days[key] ?? DayTotal()
            total.steps += bin.c
            total.distance += bin.d
            total.calories += bin.k
            total.active += bin.t
            data.days[key] = total
            data.bins.removeValue(forKey: start)
        }
        let dayCutoff = Self.dayKey(ms: now - Self.keepDays * Self.day, cal)
        for key in data.days.keys where key < dayCutoff { data.days.removeValue(forKey: key) }
        let sleepCutoff = now - Self.keepBinsDays * Self.day
        data.episodes = data.episodes.filter { $0.end >= sleepCutoff }
        data.stages = data.stages.filter { $0.end >= sleepCutoff }
    }

    /// Totals for every day with data, keyed "YYYY-MM-DD".
    public func daySummaries() -> [String: DaySummary] {
        let cal = makeCalendar()
        var out: [String: DaySummary] = [:]
        var activeMs: [String: Int] = [:]
        for (start, bin) in data.bins {
            let key = Self.dayKey(ms: Int64(start), cal)
            var s = out[key] ?? DaySummary()
            s.steps += bin.c
            s.distance += bin.d
            s.calories += bin.k
            s.hasData = true
            out[key] = s
            activeMs[key, default: 0] += bin.t
        }
        for (key, folded) in data.days {
            var s = out[key] ?? DaySummary()
            s.steps += folded.steps
            s.distance += folded.distance
            s.calories += folded.calories
            s.hasData = true
            out[key] = s
            activeMs[key, default: 0] += folded.active
        }
        for (key, ms) in activeMs {
            out[key]?.activeMinutes = min(1440, ms / 60_000)
        }
        return out
    }

    /// Steps, distance (m), calories (kcal) and active minutes for one local day.
    public func daySummary(_ day: String) -> DaySummary {
        daySummaries()[day] ?? DaySummary()
    }

    /// The last `count` days, oldest first.
    public func recentDays(now: Date, count: Int = 7) -> [DayPoint] {
        let all = daySummaries()
        return (0..<count).reversed().map { back in
            let key = dayKey(daysBack: back, from: now)
            let s = all[key]
            return DayPoint(day: key, steps: s?.steps ?? 0, hasData: s?.hasData ?? false)
        }
    }

    // MARK: Heart rate, stress, SpO2, sleep

    /// Merges heart rate, stress, SpO2 and sleep records, keeping the newest reading of each.
    /// Unlike Fit3-App, readings older than a day count: a real Fit3 held only six stress and
    /// blood oxygen readings, all measured by hand weeks earlier, and a 24-hour cut hid them all.
    @discardableResult
    public func addVitals(_ samples: [VitalRecord], now: Date) -> Bool {
        let nowMs = Self.ms(now)
        var changed = false
        for s in samples {
            guard let at = s.at else { continue }
            if s.type == HealthCodec.DataType.sleep {
                changed = addSleepEpisode(s, nowMs) || changed
                continue
            }
            if at < nowMs - Self.keepReadingDays * Self.day || at > nowMs + 5 * Self.minute { continue }
            switch s.type {
            case HealthCodec.DataType.heartRate:
                let ok: (Int?) -> Bool = { v in
                    guard let v else { return false }
                    return v >= 25 && v <= 250
                }
                if let value = s.value, ok(value), (data.heartRate?.at ?? Int64.min) <= at {
                    data.heartRate = Reading(value: value, min: ok(s.min) ? s.min : nil,
                                             max: ok(s.max) ? s.max : nil, at: at)
                    changed = true
                }
            case HealthCodec.DataType.stress:
                let ok: (Int?) -> Bool = { v in
                    guard let v else { return false }
                    return v >= 0 && v <= 100
                }
                if let value = s.value, ok(value), (data.stress?.at ?? Int64.min) <= at {
                    data.stress = Reading(value: value, min: ok(s.min) ? s.min : nil,
                                          max: ok(s.max) ? s.max : nil, at: at)
                    changed = true
                }
            case HealthCodec.DataType.spo2:
                if let value = s.value, value >= 50, value <= 100, (data.spo2?.at ?? Int64.min) <= at {
                    data.spo2 = Reading(value: value, min: nil, max: nil, at: at)
                    changed = true
                }
            default:
                break
            }
        }
        if changed { save() }
        return changed
    }

    private func addSleepEpisode(_ s: VitalRecord, _ now: Int64) -> Bool {
        guard let start = s.start, let end = s.end, Self.validSpan(start, end, now) else { return false }
        let id = s.uuid ?? "\(start):\(end)"
        let score = s.score.flatMap { $0 <= 100 ? $0 : nil }
        if let i = data.episodes.firstIndex(where: { $0.id == id }) {
            if let score { data.episodes[i].score = score }
            return true
        }
        data.episodes.append(Episode(id: id, start: start, end: end, score: score))
        data.episodes.sort { $0.start < $1.start }
        return true
    }

    /// Adds nights brought over from another copy of Tether, in Unix ms. Returns how many were new.
    /// The band sends each night only once, to whichever copy syncs first.
    @discardableResult
    public func importSleep(_ nights: [(start: Int64, end: Int64)], now: Date) -> Int {
        let nowMs = Self.ms(now)
        var added = 0
        for n in nights.prefix(Self.maxImportNights) {
            guard n.end >= nowMs - Int64(Self.maxImportNights) * Self.day else { continue }
            let overlaps = data.episodes.contains { $0.start < n.end && $0.end > n.start }
            let before = data.episodes.count
            if !overlaps,
               addSleepEpisode(VitalRecord(type: HealthCodec.DataType.sleep, start: n.start, end: n.end, value: nil), nowMs),
               data.episodes.count > before {
                added += 1
            }
        }
        if added > 0 { save() }
        return added
    }

    /// Keeps a night's raw sleep sensor data (type 139) exactly as the band sent it, in its own file so
    /// the main one stays small. Returns false if it couldn't be stored, in which case the batch must not
    /// be confirmed to the band.
    @discardableResult
    public func addSleepDetail(_ payload: [UInt8], info: SleepDetailInfo?, now: Date) -> Bool {
        var all = sleepDetailEntries()
        let at = info?.at ?? Self.ms(now)
        all[info?.uuid ?? "at\(at)"] = DetailEntry(sleepId: info?.sleepId, at: at,
                                                   data: Data(payload).base64EncodedString())
        let newest = all.sorted { $0.value.at > $1.value.at }.prefix(Self.keepDetailNights)
        let kept = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        guard let url = detailURL else {
            memoryDetails = kept
            return true
        }
        do {
            try JSONEncoder().encode(kept).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func sleepDetailEntries() -> [String: DetailEntry] {
        guard let url = detailURL else { return memoryDetails }
        guard let raw = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: DetailEntry].self, from: raw)) ?? [:]
    }

    /// How many nights of raw sleep detail are kept.
    public var sleepDetailCount: Int { sleepDetailEntries().count }

    /// One kept night's raw data, by the uuid of its record, for the checks and for export.
    public func sleepDetail(_ uuid: String) -> [UInt8]? {
        sleepDetailEntries()[uuid].flatMap { Data(base64Encoded: $0.data) }.map { [UInt8]($0) }
    }

    @discardableResult
    public func addSleepStages(_ stages: [SleepStageRecord], now: Date) -> Bool {
        let nowMs = Self.ms(now)
        var changed = false
        for st in stages {
            guard Self.validSpan(st.start, st.end, nowMs) else { continue }
            if data.stages.contains(where: { $0.sleepId == st.sleepId && $0.start == st.start && $0.end == st.end }) {
                continue
            }
            data.stages.append(Stage(sleepId: st.sleepId, start: st.start, end: st.end, kind: st.kind))
            changed = true
        }
        if changed {
            data.stages.sort { $0.start < $1.start }
            save()
        }
        return changed
    }

    /// The most recent night with sleep data.
    public func latestSleep() -> SleepNight? {
        guard let last = data.episodes.last else { return nil }
        let cal = makeCalendar()
        let day = Self.dayKey(ms: last.end, cal)
        let night = data.episodes.filter { Self.dayKey(ms: $0.end, cal) == day }
        let minutes = Int((Double(Self.sleepDurationMs(night, data.stages)) / 60_000).rounded())
        var stages: StageMinutes?
        if night.allSatisfy({ Self.completeStages($0, data.stages) }) {
            var deep = 0.0, light = 0.0, rem = 0.0, awake = 0.0
            for e in night {
                for st in Self.stagesFor(e, data.stages) {
                    let mins = Double(st.end - st.start) / 60_000
                    switch st.kind {
                    case HealthCodec.SleepStageKind.deep: deep += mins
                    case HealthCodec.SleepStageKind.light: light += mins
                    case HealthCodec.SleepStageKind.rem: rem += mins
                    case HealthCodec.SleepStageKind.awake: awake += mins
                    default: break
                    }
                }
            }
            stages = StageMinutes(deep: Int(deep.rounded()), light: Int(light.rounded()),
                                  rem: Int(rem.rounded()), awake: Int(awake.rounded()))
        }
        return SleepNight(day: day, minutes: minutes, score: night.last(where: { $0.score != nil })?.score,
                          stages: stages, start: night.map(\.start).min() ?? last.start,
                          end: night.map(\.end).max() ?? last.end)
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
