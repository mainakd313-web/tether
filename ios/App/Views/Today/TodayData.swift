// What the Today tab and the health screens show, read from the health store as plain values. This file
// uses only Foundation and Fit3Kit: the screens get finished numbers and never touch the store while they
// draw or scroll. TodayModel decides when to read.
import Fit3Kit
import Foundation

// MARK: - Activity

/// One day of activity.
struct ActivityDay: Identifiable, Equatable {
    /// "YYYY-MM-DD", local time.
    let day: String
    /// Noon of that day, for charts and labels.
    let date: Date
    let steps: Int
    /// Metres.
    let distance: Double
    /// Kilocalories.
    let calories: Double
    let activeMinutes: Int
    let floors: Int
    let hasData: Bool
    var id: String { day }

    static let empty = ActivityDay(day: "", date: Date(timeIntervalSince1970: 0), steps: 0, distance: 0,
                                   calories: 0, activeMinutes: 0, floors: 0, hasData: false)
}

/// Steps in one hour of a day.
struct StepsHour: Identifiable, Equatable {
    /// 0 to 23, local time.
    let hour: Int
    let start: Date
    let steps: Int
    var id: Int { hour }
}

/// One day on the Steps screen.
struct StepsDayDetail: Equatable {
    let activity: ActivityDay
    /// The 24 hours, or none when the day is too old for hour-by-hour steps.
    let hours: [StepsHour]
    /// The hour it is now, when the day is today.
    let currentHour: Int?
    /// The hour with the most steps.
    let peak: StepsHour?
}

/// A week or a month of steps.
struct StepsPeriod: Equatable {
    /// Oldest first, today last.
    let days: [ActivityDay]
    /// Steps a day, over the days the band counted.
    let average: Int?
    let best: ActivityDay?
    let distance: Double
    let calories: Double
    let activeMinutes: Int
    let floors: Int

    static let empty = StepsPeriod(days: [], average: nil, best: nil, distance: 0, calories: 0,
                                   activeMinutes: 0, floors: 0)

    /// How many of the days reached `goal` steps.
    func daysReaching(_ goal: Int) -> Int {
        goal > 0 ? days.filter { $0.steps >= goal }.count : 0
    }
}

// MARK: - Heart rate

/// Heart rate in one 10-minute stretch: its average, lowest and highest.
struct HeartPoint: Identifiable, Equatable {
    let at: Date
    let average: Int
    let low: Int
    let high: Int
    var id: Date { at }
}

/// One day on the Heart rate screen.
struct HeartDayDetail: Equatable {
    let day: String
    /// The day's first and last moment, for the chart.
    let start: Date
    let end: Date
    let points: [HeartPoint]
    let lowest: Int?
    let highest: Int?
    let average: Int?
    let resting: Int?
}

/// Where a heart rate sits against the typical range at rest, 60 to 100 bpm.
enum HeartLevel: Equatable {
    case lower, typical, higher

    init(bpm: Int) {
        if bpm < 60 {
            self = .lower
        } else if bpm > 100 {
            self = .higher
        } else {
            self = .typical
        }
    }

    var word: String {
        switch self {
        case .lower: return "Lower than typical"
        case .typical: return "Typical"
        case .higher: return "Higher than typical"
        }
    }

    var advice: String {
        switch self {
        case .typical: return "At rest, heart rate is typically 60 to 100 bpm."
        case .lower, .higher: return "At rest, heart rate is typically 60 to 100 bpm. If you feel unwell, talk to a doctor."
        }
    }
}

// MARK: - Blood oxygen and stress

/// The newest reading of one kind.
struct VitalLatest: Equatable {
    let value: Int
    let at: Date
}

/// One reading, for a chart.
struct VitalPoint: Identifiable, Equatable {
    let value: Int
    let at: Date
    var id: Date { at }
}

/// The readings of the last few days.
struct VitalSeries: Equatable {
    /// Oldest first.
    let points: [VitalPoint]
    /// What the chart spans.
    let start: Date
    let end: Date
    let lowest: Int?
    let highest: Int?
    let average: Int?

    static let empty = VitalSeries(points: [], start: Date(timeIntervalSince1970: 0),
                                   end: Date(timeIntervalSince1970: 0), lowest: nil, highest: nil, average: nil)
}

/// Blood oxygen against the typical range, 95 to 100%.
enum OxygenLevel: Equatable {
    case low, lower, typical

    init(percent: Int) {
        if percent < 90 {
            self = .low
        } else if percent < 95 {
            self = .lower
        } else {
            self = .typical
        }
    }

    var word: String {
        switch self {
        case .low: return "Low"
        case .lower: return "Lower than typical"
        case .typical: return "Typical"
        }
    }

    var advice: String {
        switch self {
        case .typical, .lower: return "Blood oxygen is typically 95 to 100%."
        case .low: return "Blood oxygen is typically 95 to 100%. If this repeats, talk to a doctor."
        }
    }
}

/// Stress on the band's scale of 0 to 100.
enum StressLevel: Equatable {
    case low, medium, high

    init(value: Int) {
        if value <= 33 {
            self = .low
        } else if value <= 66 {
            self = .medium
        } else {
            self = .high
        }
    }

    var word: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

// MARK: - Sleep

/// Sleep stages in the order sleep charts list them, top to bottom.
enum SleepStage: Int, CaseIterable, Identifiable {
    case awake, rem, light, deep

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .awake: return "Awake"
        case .rem: return "REM"
        case .light: return "Light"
        case .deep: return "Deep"
        }
    }

    /// From the band's stage code.
    init?(kind: Int) {
        switch kind {
        case HealthCodec.SleepStageKind.awake: self = .awake
        case HealthCodec.SleepStageKind.rem: self = .rem
        case HealthCodec.SleepStageKind.light: self = .light
        case HealthCodec.SleepStageKind.deep: self = .deep
        default: return nil
        }
    }
}

/// One stretch of one stage.
struct SleepSegment: Identifiable, Equatable {
    let id: Int
    let stage: SleepStage
    let start: Date
    let end: Date
    let minutes: Int
}

/// A time the band saw you wake up in the night.
struct SleepWake: Identifiable, Equatable {
    let at: Date
    let minutes: Int
    var id: Date { at }
}

/// The time spent in one stage over a night.
struct SleepStageShare: Identifiable, Equatable {
    let stage: SleepStage
    let minutes: Int
    /// Share of the time in bed, 0 to 100.
    let percent: Int
    var id: Int { stage.rawValue }
}

/// A nap, or any sleep apart from the day's night.
struct SleepNap: Identifiable, Equatable {
    let start: Date
    let end: Date
    let minutes: Int
    var id: Date { start }
}

/// One day's sleep, ready to show: its night (the longest sleep), and its naps.
struct SleepNightDetail: Identifiable, Equatable {
    /// The local day the sleep ended on, "YYYY-MM-DD".
    let day: String
    let start: Date
    let end: Date
    /// Asleep in the night; the naps are apart.
    let asleepMinutes: Int
    let inBedMinutes: Int
    let efficiency: Int?
    let score: Int?
    /// Times the band saw you wake up.
    let awakenings: Int
    /// Deep, light, REM and awake, in that order; empty without stages.
    let stages: [SleepStageShare]
    let segments: [SleepSegment]
    let wakes: [SleepWake]
    /// The stages are Tether's estimate from the band's minute-by-minute record, not the band's own.
    let estimated: Bool
    /// Notes on the stages, written by Tether's rules (`SleepInsights`).
    let notes: [String]
    /// The day's other sleeps, oldest first.
    let naps: [SleepNap]
    var id: String { day }

    var napMinutes: Int { naps.reduce(0) { $0 + $1.minutes } }
    /// Asleep that day, the night and the naps together.
    var totalMinutes: Int { asleepMinutes + napMinutes }
}

/// One bar of the chart of the week's nights: one stage of a night, or the whole night when the band
/// didn't measure stages. A day without a night has one empty bar, so every day keeps its place.
struct SleepBar: Identifiable, Equatable {
    let day: String
    /// Noon of the day the night ended on.
    let date: Date
    /// A stage name, or "Asleep".
    let label: String
    let minutes: Int
    var id: String { day + label }
}

// MARK: - Today

/// Everything the Today tab and its screens show, read in one go.
struct TodaySnapshot: Equatable {
    /// False until the store has been read once.
    var loaded = false
    /// Today, "YYYY-MM-DD".
    var today = ""
    /// The hour it is now, 0 to 23.
    var currentHour = 0
    /// The last 30 days, oldest first, today last: the days a screen can step back through.
    var dayKeys: [String] = []
    var activity = ActivityDay.empty
    var hours: [StepsHour] = []
    var week = StepsPeriod.empty
    var month = StepsPeriod.empty
    var heart: VitalLatest?
    var heartToday: HeartDayDetail?
    /// Every night the store keeps, newest last.
    var nights: [SleepNightDetail] = []
    /// The last 7 days of nights, for the chart.
    var sleepWeek: [SleepBar] = []
    var oxygen: VitalLatest?
    var oxygenWeek = VitalSeries.empty
    var oxygenMonth = VitalSeries.empty
    var stress: VitalLatest?
    var stressWeek = VitalSeries.empty
    var stressMonth = VitalSeries.empty
    /// Today shows the blood oxygen and stress cards only with a reading from the last 7 days.
    var oxygenIsRecent = false
    var stressIsRecent = false
    /// Your usual steps, sleep, deep sleep and resting heart rate over the last 4 weeks, for their screens.
    var normals: [HealthNormal] = []
    /// Past days with steps or a night's sleep in those 4 weeks: a usual needs a week of them.
    var normalDays = 0
    var lastSync: Date?

    var lastNight: SleepNightDetail? { nights.last }

    func normal(_ metric: HealthNormal.Metric) -> HealthNormal? { normals.first { $0.metric == metric } }

    var hasAnyData: Bool {
        month.days.contains { $0.hasData } || heart != nil || !nights.isEmpty || oxygen != nil || stress != nil
    }

    /// How many days a screen can step back from today.
    var maxDaysBack: Int { Swift.max(dayKeys.count - 1, 0) }

    /// The day `back` days before today, "YYYY-MM-DD", kept within the days the store keeps.
    func dayKey(back: Int) -> String {
        guard !dayKeys.isEmpty else { return today }
        return dayKeys[dayKeys.count - 1 - Swift.min(Swift.max(back, 0), maxDaysBack)]
    }
}

// MARK: - Reading the store

enum HealthReader {
    /// How far back the screens go: the store keeps hour-by-hour steps, heart rate and sleep this long.
    static let historyDays = 30

    static func snapshot(_ store: HealthStore, now: Date) -> TodaySnapshot {
        let cal = calendar(store)
        let today = store.dayKey(now)
        let monthDays = store.recentDays(now: now, count: historyDays).map { point in
            ActivityDay(day: point.day, date: store.date(ofDay: point.day) ?? now, steps: point.steps,
                        distance: point.distance, calories: point.calories, activeMinutes: point.activeMinutes,
                        floors: Int(point.floors.rounded()), hasData: point.hasData)
        }
        let todaySteps = stepsDay(store, day: today, now: now)
        let sleeps = store.sleepNights()
        let nights = sleeps.map { night($0, nights: sleeps) }
        let weekKeys = Array(monthDays.suffix(7)).map { $0.day }

        var s = TodaySnapshot()
        s.loaded = true
        s.today = today
        s.currentHour = cal.component(.hour, from: now)
        s.dayKeys = monthDays.map { $0.day }
        s.activity = todaySteps.activity
        s.hours = todaySteps.hours
        s.week = period(Array(monthDays.suffix(7)))
        s.month = period(monthDays)
        s.heart = store.heartRate.map { latest($0) }
        s.heartToday = heartDay(store, day: today)
        s.nights = nights
        s.sleepWeek = sleepBars(nights, keys: weekKeys, store: store, now: now)
        s.oxygen = store.spo2.map { latest($0) }
        s.oxygenWeek = series(store.spo2Readings(now: now, days: 7), now: now, days: 7)
        s.oxygenMonth = series(store.spo2Readings(now: now, days: historyDays), now: now, days: historyDays)
        s.stress = store.stress.map { latest($0) }
        s.stressWeek = series(store.stressReadings(now: now, days: 7), now: now, days: 7)
        s.stressMonth = series(store.stressReadings(now: now, days: historyDays), now: now, days: historyDays)
        s.oxygenIsRecent = isRecent(s.oxygen, now: now)
        s.stressIsRecent = isRecent(s.stress, now: now)
        let usual = HealthAdvisor.normals(store, now: now)
        s.normals = usual.normals
        s.normalDays = usual.daysOfData
        s.lastSync = store.lastSync
        return s
    }

    /// How recent a blood oxygen or stress reading must be for Today to show its card.
    static let recentDays = 7

    /// A reading taken in the last `recentDays` days.
    static func isRecent(_ reading: VitalLatest?, now: Date) -> Bool {
        guard let reading else { return false }
        return now.timeIntervalSince(reading.at) < Double(recentDays) * 86_400
    }

    /// One day's steps, hour by hour.
    static func stepsDay(_ store: HealthStore, day: String, now: Date) -> StepsDayDetail {
        let cal = calendar(store)
        let summary = store.daySummary(day)
        let activity = ActivityDay(day: day, date: store.date(ofDay: day) ?? now, steps: summary.steps,
                                   distance: summary.distance, calories: summary.calories,
                                   activeMinutes: summary.activeMinutes, floors: Int(summary.floors.rounded()),
                                   hasData: summary.hasData)
        var hours: [StepsHour] = []
        if let counts = store.hourlySteps(day), let span = store.span(ofDay: day) {
            let dayStart = moment(span.start)
            for (hour, steps) in counts.prefix(24).enumerated() {
                hours.append(StepsHour(hour: hour, start: hourStart(hour, of: dayStart, cal), steps: steps))
            }
        }
        let peak = hours.filter { $0.steps > 0 }.max { $0.steps < $1.steps }
        let isToday = day == store.dayKey(now)
        return StepsDayDetail(activity: activity, hours: hours,
                              currentHour: isToday ? cal.component(.hour, from: now) : nil, peak: peak)
    }

    /// One day's heart rate in 10-minute stretches.
    static func heartDay(_ store: HealthStore, day: String) -> HeartDayDetail {
        let span = store.span(ofDay: day)
        let noon = store.date(ofDay: day) ?? Date()
        let start = span.map { moment($0.start) } ?? noon
        let end = span.map { moment($0.end) } ?? noon
        let heart = store.heartDay(day)
        let points = heart.buckets.map { reading in
            HeartPoint(at: moment(reading.at), average: reading.value,
                       low: Swift.min(reading.min ?? reading.value, reading.value),
                       high: Swift.max(reading.max ?? reading.value, reading.value))
        }
        return HeartDayDetail(day: day, start: start, end: end, points: points, lowest: heart.lowest,
                              highest: heart.highest, average: heart.average, resting: heart.resting)
    }

    /// One day's sleep, with notes that compare it with the nights before it in `nights`.
    static func night(_ night: HealthStore.SleepNight, nights: [HealthStore.SleepNight] = []) -> SleepNightDetail {
        let blocks = night.blocks.sorted { $0.start < $1.start }
        var segments: [SleepSegment] = []
        for (index, block) in blocks.enumerated() {
            guard block.end > block.start, let stage = SleepStage(kind: block.kind) else { continue }
            segments.append(SleepSegment(id: index, stage: stage, start: moment(block.start),
                                         end: moment(block.end), minutes: block.minutes))
        }
        var shares: [SleepStageShare] = []
        if let stages = night.stages {
            let total = stages.deep + stages.light + stages.rem + stages.awake
            if total > 0 {
                let parts: [(SleepStage, Int)] = [(.deep, stages.deep), (.light, stages.light),
                                                  (.rem, stages.rem), (.awake, stages.awake)]
                for (stage, minutes) in parts {
                    let percent = Int((Double(minutes) * 100 / Double(total)).rounded())
                    shares.append(SleepStageShare(stage: stage, minutes: minutes, percent: percent))
                }
            }
        }
        let wakes = wakeTimes(blocks)
        // With stages, count the wake-ups that are listed, so the number and the list agree.
        let awakenings = blocks.isEmpty ? night.awakenings : wakes.count
        let naps = night.naps.map { SleepNap(start: moment($0.start), end: moment($0.end), minutes: $0.minutes) }
        return SleepNightDetail(day: night.day, start: moment(night.start), end: moment(night.end),
                                asleepMinutes: night.minutes, inBedMinutes: night.inBedMinutes,
                                efficiency: night.efficiency, score: night.score, awakenings: awakenings,
                                stages: shares, segments: segments, wakes: wakes, estimated: night.estimated,
                                notes: SleepInsights.notes(for: night, nights: nights), naps: naps)
    }

    /// The times the band saw you wake up: awake stretches with sleep before and after them, and gaps
    /// between the parts of a night. Stretches that touch count as one. `blocks` are in time order.
    static func wakeTimes(_ blocks: [HealthStore.StageBlock]) -> [SleepWake] {
        guard let first = blocks.first else { return [] }
        var spans: [(start: Int64, end: Int64)] = []
        var reach = first.end
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                if block.start - reach >= 60_000 { spans.append((start: reach, end: block.start)) }
                reach = Swift.max(reach, block.end)
            }
            if block.kind == HealthCodec.SleepStageKind.awake, index > 0, index < blocks.count - 1 {
                spans.append((start: block.start, end: block.end))
            }
        }
        spans.sort { $0.start < $1.start }
        var merged: [(start: Int64, end: Int64)] = []
        for span in spans {
            if let last = merged.last, span.start <= last.end + 60_000 {
                merged[merged.count - 1].end = Swift.max(last.end, span.end)
            } else {
                merged.append(span)
            }
        }
        return merged.map { span in
            SleepWake(at: moment(span.start), minutes: Swift.max(1, Int((Double(span.end - span.start) / 60_000).rounded())))
        }
    }

    /// The nights that ended on `keys`, as stacked bars by stage.
    static func sleepBars(_ nights: [SleepNightDetail], keys: [String], store: HealthStore, now: Date) -> [SleepBar] {
        var bars: [SleepBar] = []
        for key in keys {
            let date = store.date(ofDay: key) ?? now
            guard let night = nights.last(where: { $0.day == key }) else {
                bars.append(SleepBar(day: key, date: date, label: "Asleep", minutes: 0))
                continue
            }
            if night.stages.isEmpty {
                // Without stages, the bar is the day's whole sleep: the night and its naps.
                bars.append(SleepBar(day: key, date: date, label: "Asleep", minutes: night.totalMinutes))
            } else {
                for share in night.stages {
                    bars.append(SleepBar(day: key, date: date, label: share.stage.name, minutes: share.minutes))
                }
            }
        }
        return bars
    }

    static func period(_ days: [ActivityDay]) -> StepsPeriod {
        let counted = days.filter { $0.hasData }
        let total = counted.reduce(0) { $0 + $1.steps }
        let average: Int? = counted.isEmpty ? nil : Int((Double(total) / Double(counted.count)).rounded())
        let best = counted.filter { $0.steps > 0 }.max { $0.steps < $1.steps }
        return StepsPeriod(days: days, average: average, best: best,
                           distance: days.reduce(0.0) { $0 + $1.distance },
                           calories: days.reduce(0.0) { $0 + $1.calories },
                           activeMinutes: days.reduce(0) { $0 + $1.activeMinutes },
                           floors: days.reduce(0) { $0 + $1.floors })
    }

    static func series(_ readings: [HealthStore.Reading], now: Date, days: Int) -> VitalSeries {
        let points = readings.map { VitalPoint(value: $0.value, at: moment($0.at)) }
        let values = points.map { $0.value }
        let average: Int? = values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        return VitalSeries(points: points, start: now.addingTimeInterval(-Double(days) * 86_400), end: now,
                           lowest: values.min(), highest: values.max(), average: average)
    }

    static func latest(_ reading: HealthStore.Reading) -> VitalLatest {
        VitalLatest(value: reading.value, at: moment(reading.at))
    }

    /// The same calendar the store uses for its days.
    static func calendar(_ store: HealthStore) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = store.timeZone ?? .autoupdatingCurrent
        return cal
    }

    static func moment(_ ms: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }

    /// When an hour of the day starts, keeping to the clock on days the clocks change.
    static func hourStart(_ hour: Int, of dayStart: Date, _ cal: Calendar) -> Date {
        cal.date(bySettingHour: hour, minute: 0, second: 0, of: dayStart)
            ?? dayStart.addingTimeInterval(TimeInterval(hour) * 3_600)
    }
}
