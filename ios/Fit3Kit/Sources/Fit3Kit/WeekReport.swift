// The weekly report on the Health tab: a week of steps, sleep, resting heart rate, active time and workouts
// against the week before, its best day, and the runs of days reaching your goals. Weeks start on the first
// day of the week in the iPhone's region. The week we're in is set against the same days of the week before,
// counting only the days that are over (and last night's sleep, which is), so a half-finished today never
// looks like a drop. Worked out on the iPhone from the store: nothing is sent anywhere.
import Foundation

public struct WeekReport: Equatable, Sendable {
    /// One day of the week.
    public struct Day: Equatable, Sendable, Identifiable {
        /// "YYYY-MM-DD".
        public let day: String
        /// Noon that day, for charts and labels.
        public let date: Date
        public let steps: Int
        /// Minutes the band counted as active.
        public let activeMinutes: Int
        /// Metres walked and run.
        public let distance: Double
        /// The band counted steps that day.
        public let hasSteps: Bool
        /// Minutes asleep in the night that ended that day, naps apart.
        public let sleepMinutes: Int?
        /// The day's lowest 10-minute average heart rate: close to the resting heart rate.
        public let resting: Int?
        /// Today, which isn't over.
        public let isToday: Bool
        /// A day still to come.
        public let isFuture: Bool

        public var id: String { day }
    }

    /// What some days of a week add up to.
    public struct Summary: Equatable, Sendable {
        /// Days with steps, and their average steps and active minutes.
        public var stepDays = 0
        public var averageSteps: Int?
        public var averageActive: Int?
        /// Nights with sleep, and their average.
        public var nights = 0
        public var averageSleep: Int?
        /// The average of the days' resting heart rates.
        public var averageResting: Int?
        /// Workouts started on the days, and their time moving.
        public var workouts = 0
        public var workoutSeconds = 0

        public init() {}
    }

    /// Days in a row reaching a goal.
    public struct Streak: Equatable, Sendable {
        /// Up to now. Today joins the run once it reaches the goal, and doesn't break it before then.
        public let current: Int
        /// The longest run in the days Tether keeps.
        public let longest: Int

        public init(current: Int, longest: Int) {
            self.current = current
            self.longest = longest
        }
    }

    /// The week's seven days, from its first.
    public let days: [Day]
    /// The seven days of the week before.
    public let previousDays: [Day]
    /// The week's workouts, newest first.
    public let workouts: [Workout]
    /// This is the week we're in.
    public let isCurrent: Bool
    /// The days that count so far, and the same days of the week before. For the week we're in, they are the
    /// days before today, with the nights and workouts up to today's; for a past week, all seven.
    public let summary: Summary
    public let previous: Summary
    /// Days in a row at the step goal and nights in a row at the sleep goal, up to now: only for the week
    /// we're in, and only with a goal.
    public let stepStreak: Streak?
    public let sleepStreak: Streak?
    public let goals: HealthGoals

    /// The week's first and last days, "YYYY-MM-DD".
    public var first: String { days.first?.day ?? "" }
    public var last: String { days.last?.day ?? "" }
    /// Steps so far in the week, today's included.
    public var totalSteps: Int { days.reduce(0) { $0 + $1.steps } }
    /// Metres walked and run so far, today's included.
    public var distance: Double { days.reduce(0) { $0 + $1.distance } }
    /// The day with the most steps, today's included.
    public var bestDay: Day? { days.filter { $0.steps > 0 }.max { $0.steps < $1.steps } }
    /// The longest night's sleep.
    public var longestNight: Day? {
        days.filter { ($0.sleepMinutes ?? 0) > 0 }.max { ($0.sleepMinutes ?? 0) < ($1.sleepMinutes ?? 0) }
    }
    /// Days at the step goal, today's once it gets there.
    public var stepGoalDays: Int {
        goals.steps > 0 ? days.filter { $0.hasSteps && $0.steps >= goals.steps }.count : 0
    }
    /// Nights at the sleep goal.
    public var sleepGoalNights: Int {
        goals.sleepMinutes > 0 ? days.filter { ($0.sleepMinutes ?? 0) >= goals.sleepMinutes }.count : 0
    }
    /// Days of the week so far, today's included.
    public var daysSoFar: Int { days.filter { !$0.isFuture }.count }
    /// The week has any steps, sleep, heart rate or workouts.
    public var hasData: Bool {
        !workouts.isEmpty || days.contains { $0.hasSteps || $0.sleepMinutes != nil || $0.resting != nil }
    }

    // MARK: Words

    /// "the same days last week" for the week we're in, "the week before" for a past one.
    public var comparedWith: String { isCurrent ? "the same days last week" : "the week before" }

    /// "12% more than the week before", "about the same as the week before".
    public var stepsChange: String? {
        guard let now = summary.averageSteps, let before = previous.averageSteps, before > 0 else { return nil }
        let change = Int((Double(now - before) * 100 / Double(before)).rounded())
        if abs(change) < 3 { return "about the same as \(comparedWith)" }
        return "\(abs(change))% \(change > 0 ? "more" : "fewer") than \(comparedWith)"
    }

    /// "25 min more a night than the week before".
    public var sleepChange: String? {
        guard let now = summary.averageSleep, let before = previous.averageSleep else { return nil }
        let change = now - before
        if abs(change) < 10 { return "about the same as \(comparedWith)" }
        return "\(HealthAdvisor.minutes(abs(change))) \(change > 0 ? "more" : "less") a night than \(comparedWith)"
    }

    /// "2 bpm lower than the week before".
    public var restingChange: String? {
        guard let now = summary.averageResting, let before = previous.averageResting else { return nil }
        let change = now - before
        if change == 0 { return "the same as \(comparedWith)" }
        return "\(abs(change)) bpm \(change > 0 ? "higher" : "lower") than \(comparedWith)"
    }

    /// "12 min more a day than the week before".
    public var activeChange: String? {
        guard let now = summary.averageActive, let before = previous.averageActive else { return nil }
        let change = now - before
        if abs(change) < 3 { return "about the same as \(comparedWith)" }
        return "\(HealthAdvisor.minutes(abs(change))) \(change > 0 ? "more" : "less") a day than \(comparedWith)"
    }

    /// "1 more than the week before", "as many as the week before"; nil when neither had a workout.
    public var workoutsChange: String? {
        let now = summary.workouts, before = previous.workouts
        guard now > 0 || before > 0 else { return nil }
        if now == before { return "as many as \(comparedWith)" }
        return "\(abs(now - before)) \(now > before ? "more" : "fewer") than \(comparedWith)"
    }
}

extension WeekReport {
    /// How far back the report goes: a year of weeks.
    public static let maxWeeksBack = 52

    /// The report for the week `weeksBack` weeks before the one `now` is in. `firstWeekday` is 1 for Sunday
    /// and 2 for Monday, as in Calendar.
    public static func make(_ store: HealthStore, now: Date, weeksBack: Int = 0,
                            firstWeekday: Int = Calendar.current.firstWeekday,
                            goals: HealthGoals = HealthGoals()) -> WeekReport {
        var cal = store.makeCalendar()
        cal.firstWeekday = min(7, max(1, firstWeekday))
        let back = min(maxWeeksBack, max(0, weeksBack))
        let today = store.dayKey(now)
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        let offset = (cal.component(.weekday, from: noon) - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -offset - 7 * back, to: noon) ?? noon
        var sleep: [String: Int] = [:]
        for night in store.sleepNights() where night.minutes > 0 { sleep[night.day] = night.minutes }

        func week(from first: Date) -> [Day] {
            (0..<7).map { i in
                let date = cal.date(byAdding: .day, value: i, to: first) ?? first
                let key = HealthStore.dayKey(date, cal)
                let future = key > today
                let s = future ? HealthStore.DaySummary() : store.daySummary(key)
                return Day(day: key, date: date, steps: s.steps, activeMinutes: s.activeMinutes, distance: s.distance,
                           hasSteps: s.hasData, sleepMinutes: future ? nil : sleep[key],
                           resting: future ? nil : store.heartDay(key).resting, isToday: key == today,
                           isFuture: future)
            }
        }
        let days = week(from: start)
        let previousDays = week(from: cal.date(byAdding: .day, value: -7, to: start) ?? start)
        let isCurrent = back == 0
        // For the week we're in, steps, active time and heart rate count on the days before today; sleep and
        // workouts up to today's, since last night and a finished workout are over.
        let over = isCurrent ? offset : 7
        let throughToday = isCurrent ? offset + 1 : 7
        let all = store.workouts
        func workouts(_ list: [Day], count: Int) -> [Workout] {
            guard count > 0, let from = store.span(ofDay: list[0].day)?.start,
                  let to = store.span(ofDay: list[count - 1].day)?.end else { return [] }
            return all.filter { $0.start >= from && $0.start < to }
        }
        return WeekReport(
            days: days, previousDays: previousDays, workouts: workouts(days, count: 7), isCurrent: isCurrent,
            summary: summarize(Array(days.prefix(over)), nights: Array(days.prefix(throughToday)),
                               workouts: workouts(days, count: throughToday)),
            previous: summarize(Array(previousDays.prefix(over)), nights: Array(previousDays.prefix(throughToday)),
                                workouts: workouts(previousDays, count: throughToday)),
            stepStreak: isCurrent ? stepStreak(store, now: now, goal: goals.steps) : nil,
            sleepStreak: isCurrent ? sleepStreak(store, now: now, goal: goals.sleepMinutes, sleep: sleep) : nil,
            goals: goals)
    }

    static func summarize(_ days: [Day], nights: [Day], workouts: [Workout]) -> Summary {
        var s = Summary()
        let stepDays = days.filter(\.hasSteps)
        s.stepDays = stepDays.count
        s.averageSteps = average(stepDays.map(\.steps))
        s.averageActive = average(stepDays.map(\.activeMinutes))
        let slept = nights.compactMap(\.sleepMinutes)
        s.nights = slept.count
        s.averageSleep = average(slept)
        s.averageResting = average(days.compactMap(\.resting))
        s.workouts = workouts.count
        s.workoutSeconds = workouts.reduce(0) { $0 + $1.seconds }
        return s
    }

    static func average(_ values: [Int]) -> Int? {
        values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    /// Days in a row at the step goal, over the days Tether keeps. Today counts once it gets there.
    static func stepStreak(_ store: HealthStore, now: Date, goal: Int) -> Streak? {
        guard goal > 0 else { return nil }
        let met = store.recentDays(now: now, count: Int(HealthStore.keepDays)).map { $0.hasData && $0.steps >= goal }
        return streak(met, skipToday: met.last != true)
    }

    /// Nights in a row at the sleep goal, over the nights Tether keeps. Until last night is in, the run counts
    /// up to the night before.
    static func sleepStreak(_ store: HealthStore, now: Date, goal: Int, sleep: [String: Int]) -> Streak? {
        guard goal > 0 else { return nil }
        let keys = (0...Int(HealthStore.keepHistoryDays)).reversed().map { store.dayKey(daysBack: $0, from: now) }
        return streak(keys.map { (sleep[$0] ?? 0) >= goal }, skipToday: sleep[keys.last ?? ""] == nil)
    }

    /// `met` runs oldest first and ends with today. With `skipToday`, the current run ends yesterday.
    static func streak(_ met: [Bool], skipToday: Bool) -> Streak {
        var longest = 0, run = 0
        for reached in met {
            run = reached ? run + 1 : 0
            longest = max(longest, run)
        }
        var current = 0
        var i = met.count - (skipToday ? 2 : 1)
        while i >= 0 && met[i] {
            current += 1
            i -= 1
        }
        return Streak(current: current, longest: max(longest, current))
    }
}
