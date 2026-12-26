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
    /// When the band last synced, on a past day whose rest it still has to send (`HealthStore.openDay`).
    var syncedUntil: Date?
}

/// A week or a month of steps.
struct StepsPeriod: Equatable {
    /// Oldest first, today last.
    let days: [ActivityDay]
    /// Steps a day, over the days the band counted. Today isn't over, nor is a last sync's day that isn't all in: they
    /// count only while there is no other day.
    let average: Int?
    let best: ActivityDay?
    let distance: Double
    let calories: Double
    let activeMinutes: Int
    let floors: Int

    static let empty = StepsPeriod(days: [], average: nil, best: nil, distance: 0, calories: 0,
                                   activeMinutes: 0, floors: 0)

    /// The days the goal is counted over: those with data, and today. A day without any isn't a missed goal: the band
    /// wasn't worn, or its steps never got here.
    var daysCounted: Int { days.dropLast().filter(\.hasData).count + (days.isEmpty ? 0 : 1) }

    /// How many of the days reached `goal` steps.
    func daysReaching(_ goal: Int) -> Int {
        goal > 0 ? days.filter { $0.steps >= goal }.count : 0
    }
}

// MARK: - Heart rate

/// Heart rate in one 10-minute stretch: its average, lowest and highest.
struct HeartPoint: Identifiable, Equatable {
    /// The moment it began, in Unix ms: on a day with a flight west the clock shows some times twice.
    let id: Int64
    /// When it began, by the clock you lived by then.
    let at: Date
    let average: Int
    let low: Int
    let high: Int
}

/// One day on the Heart rate screen.
struct HeartDayDetail: Equatable {
    let day: String
    /// The day's first and last moment, for the chart.
    let start: Date
    let end: Date
    /// In the order of the clock.
    let points: [HeartPoint]
    let lowest: Int?
    let highest: Int?
    let average: Int?
    /// The lowest 10-minute average of the night that ended that day; nil without a night.
    let resting: Int?
    /// What that is, or what it takes.
    let restingNote: String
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
    /// The moment it was measured, to tell how long ago that is.
    let at: Date
    /// The same by the clock you lived by then, to tell the day.
    let clock: Date
}

/// One reading, for a chart.
struct VitalPoint: Identifiable, Equatable {
    /// The moment it was measured, in Unix ms.
    let id: Int64
    let value: Int
    /// The same by the clock you lived by then.
    let at: Date
}

/// The readings of the last few days.
struct VitalSeries: Equatable {
    /// In the order of the clock.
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
    /// The moment you woke up, in Unix ms.
    let id: Int64
    /// The same by the clock you lived by then.
    let at: Date
    let minutes: Int
}

/// The time spent in one stage over a night.
struct SleepStageShare: Identifiable, Equatable {
    let stage: SleepStage
    let minutes: Int
    /// Share of the time asleep: whole percents that add up to 100. Nil for the time awake.
    let percent: Int?
    var id: Int { stage.rawValue }
}

/// A nap, or any sleep apart from the day's night.
struct SleepNap: Identifiable, Equatable {
    /// The moment it began, in Unix ms.
    let id: Int64
    /// When it began and ended, by the clock you lived by then.
    let start: Date
    let end: Date
    let minutes: Int
}

/// One day's sleep, ready to show: its night, or its longest nap on a day without one, and its other sleeps.
struct SleepNightDetail: Identifiable, Equatable {
    /// The local day the sleep ended on, "YYYY-MM-DD".
    let day: String
    /// False on a day without a night: this is a nap then.
    let isNight: Bool
    /// When you fell asleep and woke up, by the clock you lived by then.
    let start: Date
    let end: Date
    /// The moment the sleep ended, to tell how long ago that is.
    let ended: Date
    /// Asleep in the night; the naps are apart.
    let asleepMinutes: Int
    let inBedMinutes: Int
    /// Nil when nothing tells the time awake.
    let efficiency: Int?
    let score: Int?
    /// Times the band saw you wake up; nil when nothing tells.
    let awakenings: Int?
    /// What the efficiency means, and that the stages are an estimate or why there are none.
    let note: String?
    /// Deep, light, REM and awake, in that order; empty without stages.
    let stages: [SleepStageShare]
    let segments: [SleepSegment]
    let wakes: [SleepWake]
    /// The stages are Tether's estimate from the band's minute-by-minute record, not the band's own.
    let estimated: Bool
    /// Notes on a night's stages, written by Tether's rules (`SleepInsights`); none for a nap.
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
    /// Asleep in the whole night, the same on each of its bars.
    let asleep: Int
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
    /// Every day of sleep the store keeps, newest last: its night, or its nap on a day without one.
    var nights: [SleepNightDetail] = []
    /// The last 7 days of nights, for the chart.
    var sleepWeek: [SleepBar] = []
    var oxygen: VitalLatest?
    var oxygenWeek = VitalSeries.empty
    var oxygenMonth = VitalSeries.empty
    var stress: VitalLatest?
    var stressWeek = VitalSeries.empty
    var stressMonth = VitalSeries.empty
    /// Your usual steps, sleep, deep sleep and resting heart rate over the last 4 weeks, for their screens.
    var normals: [HealthNormal] = []
    /// How many past days or nights of those 4 weeks have each number: a usual needs a week of them.
    var usualDays: [HealthNormal.Metric: Int] = [:]
    var lastSync: Date?
    /// The band has synced today, or something from today is here. Before that a 0 isn't measured, only not known yet.
    var knowsToday = false

    /// The newest sleep: last night's, an older one, or a nap on a day without a night.
    var lastNight: SleepNightDetail? { nights.last }

    func normal(_ metric: HealthNormal.Metric) -> HealthNormal? { normals.first { $0.metric == metric } }

    func usualDays(_ metric: HealthNormal.Metric) -> Int { usualDays[metric] ?? 0 }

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
        let sleeps = store.sleepNights(now: now)
        let realNights = sleeps.filter { $0.isNight }
        let nights = sleeps.map { night($0, store: store, nights: realNights) }
        let weekKeys = Array(monthDays.suffix(7)).map { $0.day }

        var s = TodaySnapshot()
        s.loaded = true
        s.today = today
        s.currentHour = cal.component(.hour, from: now)
        s.dayKeys = monthDays.map { $0.day }
        s.activity = todaySteps.activity
        s.hours = todaySteps.hours
        let open = store.openDay(now: now)
        s.week = period(Array(monthDays.suffix(7)), open: open)
        s.month = period(monthDays, open: open)
        s.heart = store.latestHeart(now: now).map { latest($0, store: store) }
        s.heartToday = heartDay(store, day: today)
        s.nights = nights
        s.sleepWeek = sleepBars(nights, keys: weekKeys, store: store, now: now)
        s.oxygen = store.latestSpo2(now: now).map { latest($0, store: store) }
        s.oxygenWeek = series(store.spo2Readings(now: now, days: 7), store: store, now: now, days: 7)
        s.oxygenMonth = series(store.spo2Readings(now: now, days: historyDays), store: store, now: now,
                               days: historyDays)
        s.stress = store.latestStress(now: now).map { latest($0, store: store) }
        s.stressWeek = series(store.stressReadings(now: now, days: 7), store: store, now: now, days: 7)
        s.stressMonth = series(store.stressReadings(now: now, days: historyDays), store: store, now: now,
                               days: historyDays)
        let usual = HealthAdvisor.normals(store, now: now)
        s.normals = usual.normals
        s.usualDays = usual.days
        s.lastSync = store.lastSync
        s.knowsToday = s.activity.hasData || store.lastSync.map { store.dayKey($0) == today } ?? false
        return s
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
        if let counts = store.hourlySteps(day), let span = clockDay(store, day) {
            for (hour, steps) in counts.prefix(24).enumerated() {
                hours.append(StepsHour(hour: hour, start: hourStart(hour, of: span.start, cal), steps: steps))
            }
        }
        let peak = hours.filter { $0.steps > 0 }.max { $0.steps < $1.steps }
        let isToday = day == store.dayKey(now)
        let synced = day == store.openDay(now: now) ? store.lastSync : nil
        return StepsDayDetail(activity: activity, hours: hours,
                              currentHour: isToday ? cal.component(.hour, from: now) : nil, peak: peak,
                              syncedUntil: synced.map { store.clockDate(ms: Int64($0.timeIntervalSince1970 * 1000)) })
    }

    /// One day's heart rate in 10-minute stretches.
    static func heartDay(_ store: HealthStore, day: String) -> HeartDayDetail {
        let noon = store.date(ofDay: day) ?? Date()
        let span = clockDay(store, day)
        let heart = store.heartDay(day)
        let points = heart.buckets.map { reading in
            HeartPoint(id: reading.at, at: store.clockDate(ms: reading.at), average: reading.value,
                       low: Swift.min(reading.min ?? reading.value, reading.value),
                       high: Swift.max(reading.max ?? reading.value, reading.value))
        }.sorted { $0.at < $1.at }
        return HeartDayDetail(day: day, start: span?.start ?? noon, end: span?.end ?? noon, points: points,
                              lowest: heart.lowest, highest: heart.highest, average: heart.average,
                              resting: heart.resting, restingNote: HealthRules.restingNote(heart))
    }

    /// One day's sleep, with notes that compare a night with the ones before it in `nights`.
    static func night(_ night: HealthStore.SleepNight, store: HealthStore,
                      nights: [HealthStore.SleepNight]) -> SleepNightDetail {
        let bedtime = store.clockDate(ms: night.start)
        // The stages run on from bedtime by its clock, so they stay in order when the clock changed in the night.
        func since(_ ms: Int64) -> Date { bedtime.addingTimeInterval(TimeInterval(ms - night.start) / 1000) }
        var segments: [SleepSegment] = []
        for (index, block) in night.blocks.enumerated() {
            guard block.end > block.start, let stage = SleepStage(kind: block.kind) else { continue }
            segments.append(SleepSegment(id: index, stage: stage, start: since(block.start), end: since(block.end),
                                         minutes: block.minutes))
        }
        var shares: [SleepStageShare] = []
        for share in HealthRules.stageShares(night) {
            guard let stage = SleepStage(kind: share.kind) else { continue }
            shares.append(SleepStageShare(stage: stage, minutes: share.minutes, percent: share.percent))
        }
        let wakes = night.wakes.map {
            SleepWake(id: $0.start, at: store.clockDate(ms: $0.start), minutes: $0.minutes)
        }
        let naps = night.naps.map {
            SleepNap(id: $0.start, start: store.clockDate(ms: $0.start), end: store.clockDate(ms: $0.end),
                     minutes: $0.minutes)
        }
        return SleepNightDetail(day: night.day, isNight: night.isNight, start: bedtime,
                                end: store.clockDate(ms: night.end), ended: moment(night.end),
                                asleepMinutes: night.minutes, inBedMinutes: night.inBedMinutes,
                                efficiency: night.efficiency, score: night.score,
                                awakenings: HealthRules.awakenings(night), note: HealthRules.sleepNote(night),
                                stages: shares, segments: segments, wakes: wakes, estimated: night.estimated,
                                notes: night.isNight ? SleepInsights.notes(for: night, nights: nights) : [],
                                naps: naps)
    }

    /// The nights that ended on `keys`, as stacked bars by stage.
    static func sleepBars(_ nights: [SleepNightDetail], keys: [String], store: HealthStore, now: Date) -> [SleepBar] {
        var bars: [SleepBar] = []
        for key in keys {
            let date = store.date(ofDay: key) ?? now
            guard let night = nights.last(where: { $0.day == key && $0.isNight }) else {
                bars.append(SleepBar(day: key, date: date, label: "Asleep", minutes: 0, asleep: 0))
                continue
            }
            if night.stages.isEmpty {
                bars.append(SleepBar(day: key, date: date, label: "Asleep", minutes: night.asleepMinutes,
                                     asleep: night.asleepMinutes))
            } else {
                for share in night.stages {
                    bars.append(SleepBar(day: key, date: date, label: share.stage.name, minutes: share.minutes,
                                         asleep: night.asleepMinutes))
                }
            }
        }
        return bars
    }

    /// `open` is the day whose steps aren't all in yet.
    static func period(_ days: [ActivityDay], open: String?) -> StepsPeriod {
        let average = HealthRules.averageSteps(days.map { $0.hasData ? $0.steps : nil },
                                               open: days.firstIndex { $0.day == open })
        let best = days.filter { $0.hasData && $0.steps > 0 }.max { $0.steps < $1.steps }
        return StepsPeriod(days: days, average: average, best: best,
                           distance: days.reduce(0.0) { $0 + $1.distance },
                           calories: days.reduce(0.0) { $0 + $1.calories },
                           activeMinutes: days.reduce(0) { $0 + $1.activeMinutes },
                           floors: days.reduce(0) { $0 + $1.floors })
    }

    static func series(_ readings: [HealthStore.Reading], store: HealthStore, now: Date, days: Int) -> VitalSeries {
        let points = readings.map { VitalPoint(id: $0.at, value: $0.value, at: store.clockDate(ms: $0.at)) }
            .sorted { $0.at < $1.at }
        let values = points.map { $0.value }
        let average: Int? = values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        let span = HealthRules.chartSpan(points.map { $0.at }, days: days, now: now, calendar(store))
        return VitalSeries(points: points, start: span.start, end: span.end, lowest: values.min(),
                           highest: values.max(), average: average)
    }

    static func latest(_ reading: HealthStore.Reading, store: HealthStore) -> VitalLatest {
        VitalLatest(value: reading.value, at: moment(reading.at), clock: store.clockDate(ms: reading.at))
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

    /// The midnights a day lies between, on the clock the iPhone shows today: the charts of a day place its hours by
    /// the clock you lived by, also when you have flown to another time zone since.
    static func clockDay(_ store: HealthStore, _ day: String) -> (start: Date, end: Date)? {
        guard let noon = store.date(ofDay: day) else { return nil }
        let cal = calendar(store), start = cal.startOfDay(for: noon)
        guard let next = cal.date(byAdding: .day, value: 1, to: noon) else { return nil }
        return (start, cal.startOfDay(for: next))
    }

    /// When an hour of the day starts, keeping to the clock on days the clocks change.
    static func hourStart(_ hour: Int, of dayStart: Date, _ cal: Calendar) -> Date {
        cal.date(bySettingHour: hour, minute: 0, second: 0, of: dayStart)
            ?? dayStart.addingTimeInterval(TimeInterval(hour) * 3_600)
    }
}
