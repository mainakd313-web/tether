// Tether for iPhone. A summary of the band's numbers over the last two or four weeks, for a doctor: resting
// heart rate, sleep, blood oxygen, stress, steps and workouts. Worked out on the iPhone from the store; the app
// draws it as a PDF that the person shares themselves. Nothing is sent anywhere.
import Foundation

public struct DoctorReport: Equatable, Sendable {
    /// One day's number, at noon that day.
    public struct DayValue: Equatable, Sendable, Identifiable {
        /// "YYYY-MM-DD".
        public let day: String
        public let date: Date
        public let value: Int
        public var id: String { day }
    }

    /// One reading the band took.
    public struct Point: Equatable, Sendable, Identifiable {
        /// Unix ms.
        public let at: Int64
        /// The time the iPhone's clock showed then, for charts: a flight since doesn't move it to another day.
        public let date: Date
        public let value: Int
        public var id: Int64 { at }
    }

    /// One workout.
    public struct WorkoutLine: Equatable, Sendable, Identifiable {
        public let id: String
        /// When it began, as the iPhone's clock showed it then.
        public let date: Date
        public let name: String
        /// Seconds moving.
        public let seconds: Int
        /// Metres; nil when the band measured none.
        public let distance: Double?
        /// Average beats a minute while moving.
        public let heart: Int?
    }

    /// How the nights with stages divided up, in percent of the time from falling asleep to waking: together 100.
    public struct Stages: Equatable, Sendable {
        public let awake: Int
        public let light: Int
        public let deep: Int
        public let rem: Int
        public let nights: Int
        /// Tether worked the stages out from the band's minute-by-minute record; the band measured none itself.
        public let estimated: Bool
    }

    /// The lengths a report can cover, in days. Tether keeps heart rate and sleep for 30 days.
    public static let lengths = [14, 28]
    /// Nights shorter than this many minutes count as short: 6 hours.
    public static let shortNight = 360
    /// Stress readings above this are high, as Tether shows them elsewhere.
    public static let highStress = 66

    public let days: Int
    /// "YYYY-MM-DD" of the first day and the last, which is today.
    public let firstDay: String
    public let lastDay: String
    /// Noon of the first and last day, for labels.
    public let firstDate: Date
    public let lastDate: Date

    /// The resting heart rate of each night, the lowest 10-minute average while asleep, by the day it ended on,
    /// oldest first. Before the first night the band handed over, the lowest one between 1 and 6 in the morning.
    public let resting: [DayValue]
    public let restingAverage: Int?
    public let restingLowest: Int?
    public let restingHighest: Int?
    /// The lowest and highest heart rate the band measured.
    public let heartLowest: Int?
    public let heartHighest: Int?

    /// Minutes asleep each night (the day's main sleep), by the day it ended on, oldest first.
    public let sleep: [DayValue]
    public let sleepAverage: Int?
    public let shortNights: Int
    /// The middle times of falling asleep and waking up (`SleepHabits.middle`), in minutes after noon the day before
    /// (720 is midnight); nil before 3 nights.
    public let bedtime: Int?
    public let wake: Int?
    /// The same with the range most nights fell in and how far they strayed; nil before 7 nights.
    public let bedtimes: SleepHabits.Usual?
    public let wakeTimes: SleepHabits.Usual?
    public let stages: Stages?
    /// Sleeps apart from the nights.
    public let naps: Int

    public let spo2: [Point]
    public let spo2Average: Int?
    public let spo2Lowest: Int?
    public let spo2Under95: Int
    public let spo2Under90: Int

    /// Stress readings, 0 to 100.
    public let stress: [Point]
    public let stressAverage: Int?
    public let stressHigh: Int

    /// Steps each day the band counted any, oldest first, today included.
    public let steps: [DayValue]
    /// Averages over the days with steps before today, which isn't over, and how many days those are.
    public let stepsAverage: Int?
    public let activeAverage: Int?
    public let stepsDays: Int
    /// Noon of the day the band last synced on, when that was before today: the averages leave it out too, as the rest
    /// of it isn't in.
    public let openDate: Date?

    /// Newest first.
    public let workouts: [WorkoutLine]

    /// The times are too far apart for the middle ones to say much, as with shift work: the report gives the range most
    /// nights fell in instead.
    public var irregularTimes: Bool {
        bedtimes?.regularity == .irregular || wakeTimes?.regularity == .irregular
    }

    /// Some of the resting heart rates are from before the first night: the report says how those were measured.
    public var restingBeforeNights: Bool {
        let nights = Set(sleep.map(\.day))
        return resting.contains { !nights.contains($0.day) }
    }

    public var hasData: Bool {
        !resting.isEmpty || !sleep.isEmpty || !spo2.isEmpty || !stress.isEmpty || !steps.isEmpty || !workouts.isEmpty
    }

    /// The hour (0-23) and minute of a time given in minutes after noon the day before.
    public static func clock(_ offset: Int) -> (hour: Int, minute: Int) {
        let minutes = ((offset + 720) % 1440 + 1440) % 1440
        return (minutes / 60, minutes % 60)
    }
}

extension DoctorReport {
    /// The report on the `days` days up to and including today: 14 or 28, at most 30.
    public static func make(_ store: HealthStore, now: Date, days: Int) -> DoctorReport {
        let days = min(max(days, 1), Int(HealthStore.keepHistoryDays))
        let clock = store.localTime
        let today = store.dayKey(now)
        let keys = (0..<days).reversed().map { store.dayKey(daysBack: $0, from: now) }
        let firstDay = keys.first ?? today
        let nowMs = HealthStore.ms(now)
        let startMs = store.span(ofDay: firstDay)?.start ?? nowMs - Int64(days) * HealthStore.day
        func noon(_ day: String) -> Date { store.date(ofDay: day) ?? now }

        var resting: [DayValue] = []
        var lowest: Int?
        var highest: Int?
        for key in keys {
            let heart = store.heartDay(key)
            if let value = heart.resting { resting.append(DayValue(day: key, date: noon(key), value: value)) }
            if let low = heart.lowest { lowest = min(lowest ?? low, low) }
            if let high = heart.highest { highest = max(highest ?? high, high) }
        }
        let restingValues = resting.map(\.value)

        let sleeps = store.sleepNights().filter { $0.day >= firstDay && $0.day <= today && $0.minutes > 0 }
        let nights = sleeps.filter(\.isNight)
        let bedtimes = nights.map { SleepHabits.clockOffset($0.start, day: $0.day, clock) }
        let wakeTimes = nights.map { SleepHabits.clockOffset($0.end, day: $0.day, clock) }
        var stages: Stages?
        // Awake is all the time the night's efficiency counts as awake: the gaps between its parts too.
        let staged = nights.compactMap { night in
            night.stages.map { (minutes: $0, awake: night.awakeMinutes ?? $0.awake, estimated: night.estimated) }
        }.filter { $0.minutes.asleep + $0.minutes.awake > 0 }
        if !staged.isEmpty {
            let awake = staged.reduce(0) { $0 + $1.awake }
            let light = staged.reduce(0) { $0 + $1.minutes.light }
            let deep = staged.reduce(0) { $0 + $1.minutes.deep }
            let rem = staged.reduce(0) { $0 + $1.minutes.rem }
            let shares = SleepInsights.percents([awake, light, deep, rem])
            stages = Stages(awake: shares[0], light: shares[1], deep: shares[2], rem: shares[3],
                            nights: staged.count, estimated: staged.contains { $0.estimated })
        }

        let spo2 = store.spo2Readings(now: now, days: days + 1)
            .filter { $0.at >= startMs && $0.at <= nowMs && (50...100).contains($0.value) }
            .map { Point(at: $0.at, date: store.clockDate(ms: $0.at), value: $0.value) }
        let stress = store.stressReadings(now: now, days: days + 1)
            .filter { $0.at >= startMs && $0.at <= nowMs && (0...100).contains($0.value) }
            .map { Point(at: $0.at, date: store.clockDate(ms: $0.at), value: $0.value) }

        let summaries = store.daySummaries()
        let steps = keys.compactMap { key -> DayValue? in
            guard let summary = summaries[key], summary.hasData else { return nil }
            return DayValue(day: key, date: noon(key), value: summary.steps)
        }
        let open = store.openDay(now: now)
        let over = keys.filter { $0 < today && $0 != open }.compactMap { summaries[$0] }.filter(\.hasData)

        let workouts = store.workouts.filter { $0.end >= startMs && $0.start <= nowMs }
            .sorted { $0.start > $1.start }
            .map { WorkoutLine(id: $0.id, date: store.clockDate(ms: $0.start), name: Workout.kindName($0.kind),
                               seconds: $0.seconds, distance: $0.distance, heart: $0.meanHeart) }

        return DoctorReport(
            days: days, firstDay: firstDay, lastDay: today, firstDate: noon(firstDay), lastDate: noon(today),
            resting: resting, restingAverage: WeekReport.average(restingValues), restingLowest: restingValues.min(),
            restingHighest: restingValues.max(), heartLowest: lowest, heartHighest: highest,
            sleep: nights.map { DayValue(day: $0.day, date: noon($0.day), value: $0.minutes) },
            sleepAverage: WeekReport.average(nights.map(\.minutes)),
            shortNights: nights.filter { $0.minutes < shortNight }.count,
            bedtime: middle(bedtimes), wake: middle(wakeTimes), bedtimes: SleepHabits.usual(bedtimes),
            wakeTimes: SleepHabits.usual(wakeTimes),
            stages: stages, naps: sleeps.reduce(0) { $0 + $1.naps.count + ($1.isNight ? 0 : 1) },
            spo2: spo2, spo2Average: WeekReport.average(spo2.map(\.value)), spo2Lowest: spo2.map(\.value).min(),
            spo2Under95: spo2.filter { $0.value < 95 }.count, spo2Under90: spo2.filter { $0.value < 90 }.count,
            stress: stress, stressAverage: WeekReport.average(stress.map(\.value)),
            stressHigh: stress.filter { $0.value > highStress }.count,
            steps: steps, stepsAverage: WeekReport.average(over.map(\.steps)),
            activeAverage: WeekReport.average(over.map(\.activeMinutes)), stepsDays: over.count,
            openDate: open.flatMap { keys.contains($0) && summaries[$0]?.hasData == true ? noon($0) : nil },
            workouts: workouts)
    }

    /// The middle of the times, or nil with fewer than 3.
    static func middle(_ times: [Int]) -> Int? { times.count >= 3 ? SleepHabits.middle(times) : nil }
}
