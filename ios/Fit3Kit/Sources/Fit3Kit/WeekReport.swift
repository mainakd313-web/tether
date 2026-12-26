// The weekly report on the Health tab: a week of steps, sleep, resting heart rate, active time and workouts
// against the week before, its best day, and the runs of days reaching your goals. Weeks start on the first
// day of the week in the iPhone's region. The week we're in is set against the same days of the week before,
// counting only the days that are over (and last night's sleep and resting heart rate, as the night is) and the
// workouts done by the same moment, so a half-finished today never looks like a drop. The same goes for the day of the
// last sync, while the rest of it is still on the band. Worked out on the iPhone from the store: nothing is sent
// anywhere.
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
        /// The resting heart rate of the night that ended that day.
        public let resting: Int?
        /// Today, which isn't over.
        public let isToday: Bool
        /// A day still to come.
        public let isFuture: Bool
        /// The band last synced on this day, before today: the rest of its steps aren't in yet.
        public let isOpen: Bool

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
        /// The average of the nights' resting heart rates.
        public var averageResting: Int?
        /// Workouts started on the days, and their time moving.
        public var workouts = 0
        public var workoutSeconds = 0

        public init() {}
    }

    /// Days in a row reaching a goal.
    public struct Streak: Equatable, Sendable {
        /// Up to now. A day that isn't over, or that the band hasn't sent the rest of, joins the run once it reaches the
        /// goal, and doesn't break it before then.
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
    /// The days that count so far, and the same days of the week before. For the week we're in, they are the days before
    /// today, or before the last sync's when that was earlier, with the nights (sleep and resting heart rate) up to the
    /// one that day began with, and the workouts up to the last sync against those done by the same moment a week
    /// earlier; for a past week, all seven.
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
    /// The days the step goal is counted over: those with steps, and today. A day without any isn't a missed goal: the
    /// band wasn't worn, or its steps never got here.
    public var daysCounted: Int { days.filter { $0.hasSteps || $0.isToday }.count }
    /// The week has any steps, sleep, heart rate or workouts.
    public var hasData: Bool {
        !workouts.isEmpty || days.contains { $0.hasSteps || $0.sleepMinutes != nil || $0.resting != nil }
    }

    // MARK: Words

    /// What a chart's key and VoiceOver call the week.
    public var name: String { isCurrent ? "This week" : "That week" }

    /// Said in place of a number the week has none of. Only the week we're in can still get one.
    public var noData: String { isCurrent ? "No data yet" : "No data" }
    public var noSteps: String { isCurrent ? "No steps yet" : "No steps" }
    /// For a week with steps and no night. Of a past week it says only what Tether knows: the band wasn't worn to bed,
    /// or its nights never got here.
    public var noNights: String {
        isCurrent ? "No nights this week yet. Wear your band to bed and sync in the morning."
            : "Tether has no nights from that week."
    }
    /// For a week without anything.
    public var emptyTitle: String { isCurrent ? "Nothing this week" : "Nothing that week" }
    public var emptyMessage: String {
        isCurrent ? "Wear your band and let it sync to see the week here."
            : "Tether has no steps, sleep or workouts from those days."
    }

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

    /// Noon of the first day of the week `now` is in, and how many days of that week are over.
    private static func thisWeek(_ cal: Calendar, now: Date, firstWeekday: Int) -> (start: Date, over: Int) {
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        let over = (cal.component(.weekday, from: noon) - min(7, max(1, firstWeekday)) + 7) % 7
        return (cal.date(byAdding: .day, value: -over, to: noon) ?? noon, over)
    }

    /// The weeks with steps, a night or a workout in them, as weeks back from the one `now` is in, at most
    /// `maxWeeksBack`. Days after today, from a clock that ran ahead, don't count: no report shows them.
    private static func weeksWithData(_ store: HealthStore, now: Date, firstWeekday: Int) -> Set<Int> {
        let cal = store.makeCalendar(), today = store.dayKey(now)
        let start = thisWeek(cal, now: now, firstWeekday: firstWeekday).start
        let firsts = (0...maxWeeksBack).map { back in
            HealthStore.dayKey(cal.date(byAdding: .day, value: -7 * back, to: start) ?? start, cal)
        }
        var days = Set(store.daySummaries().filter(\.value.hasData).keys)
        days.formUnion(store.restDays().filter { $0.value.minutes > 0 }.keys)
        days.formUnion(store.workouts.map { store.dayKey(Date(timeIntervalSince1970: TimeInterval($0.start) / 1000)) })
        return Set(days.compactMap { day in day > today ? nil : firsts.firstIndex { $0 <= day } })
    }

    /// How many weeks back the reports go: to the oldest week with steps, a night or a workout in it. Weeks without
    /// anything on the way there have a report too, so a week the band wasn't worn doesn't hide the ones before it.
    public static func oldestWeek(_ store: HealthStore, now: Date,
                                  firstWeekday: Int = Calendar.current.firstWeekday) -> Int {
        weeksWithData(store, now: now, firstWeekday: firstWeekday).max() ?? 0
    }

    /// The week the Health tab leads with, in weeks back: the one we're in, but the last one on a week's first day,
    /// when no day of this one is over. When that week has nothing in it, the newest one that has; nil without data.
    public static func cardWeek(_ store: HealthStore, now: Date,
                                firstWeekday: Int = Calendar.current.firstWeekday) -> Int? {
        let weeks = weeksWithData(store, now: now, firstWeekday: firstWeekday)
        let isFirstDay = thisWeek(store.makeCalendar(), now: now, firstWeekday: firstWeekday).over == 0
        return isFirstDay && weeks.contains(1) ? 1 : weeks.min()
    }

    /// The report for the week `weeksBack` weeks before the one `now` is in. `firstWeekday` is 1 for Sunday
    /// and 2 for Monday, as in Calendar.
    public static func make(_ store: HealthStore, now: Date, weeksBack: Int = 0,
                            firstWeekday: Int = Calendar.current.firstWeekday,
                            goals: HealthGoals = HealthGoals()) -> WeekReport {
        let cal = store.makeCalendar()
        let back = min(maxWeeksBack, max(0, weeksBack))
        let today = store.dayKey(now)
        let (first, offset) = thisWeek(cal, now: now, firstWeekday: firstWeekday)
        let start = cal.date(byAdding: .day, value: -7 * back, to: first) ?? first
        let sleep = store.restDays().mapValues(\.minutes).filter { $0.value > 0 }
        let open = store.openDay(now: now)

        func week(from first: Date) -> [Day] {
            (0..<7).map { i in
                let date = cal.date(byAdding: .day, value: i, to: first) ?? first
                let key = HealthStore.dayKey(date, cal)
                let future = key > today
                let s = future ? HealthStore.DaySummary() : store.daySummary(key)
                return Day(day: key, date: date, steps: s.steps, activeMinutes: s.activeMinutes, distance: s.distance,
                           hasSteps: s.hasData, sleepMinutes: future ? nil : sleep[key],
                           resting: future ? nil : store.restingHeart(key), isToday: key == today, isFuture: future,
                           isOpen: key == open)
            }
        }
        let days = week(from: start)
        let previousDays = week(from: cal.date(byAdding: .day, value: -7, to: start) ?? start)
        let isCurrent = back == 0
        // For the week we're in, steps and active time count on the days before today; sleep, the resting heart rate
        // and workouts up to today's, since last night and a finished workout are over. When the band last synced
        // earlier in the week, the same goes for that day in place of today: there's nothing from the days since.
        let latest = days.firstIndex { $0.isOpen } ?? offset
        let over = isCurrent ? latest : 7
        let throughToday = isCurrent ? latest + 1 : 7
        // The band has handed over the workouts done by the last sync, so last week's count up to the same moment a
        // week before it: this evening's workout isn't missing before it's done.
        let known = store.clockDate(ms: HealthStore.ms(min(now, store.lastSync ?? now)))
        let weekEarlier = isCurrent ? cal.date(byAdding: .day, value: -7, to: known) : nil
        // Each workout on the day it began, by the clock then.
        let clock = store.localTime
        let all = store.workouts.map { (day: clock.day($0.start), workout: $0) }
        func workouts(_ list: [Day], count: Int) -> [Workout] {
            guard count > 0 else { return [] }
            let first = list[0].day, last = list[count - 1].day
            return all.filter { $0.day >= first && $0.day <= last }.map(\.workout)
        }
        return WeekReport(
            days: days, previousDays: previousDays, workouts: workouts(days, count: 7), isCurrent: isCurrent,
            summary: summarize(Array(days.prefix(over)), nights: Array(days.prefix(throughToday)),
                               workouts: workouts(days, count: throughToday)),
            previous: summarize(Array(previousDays.prefix(over)), nights: Array(previousDays.prefix(throughToday)),
                                workouts: workouts(previousDays, count: throughToday).filter { workout in
                                    weekEarlier.map { store.clockDate(ms: workout.end) <= $0 } ?? true
                                }),
            stepStreak: isCurrent ? stepStreak(store, now: now, goal: goals.steps) : nil,
            sleepStreak: isCurrent ? sleepStreak(store, now: now, goal: goals.sleepMinutes, sleep: sleep) : nil,
            goals: goals)
    }

    static func summarize(_ days: [Day], nights: [Day], workouts: [Workout]) -> Summary {
        var s = Summary()
        let stepDays = days.filter { $0.hasSteps && !$0.isOpen }
        s.stepDays = stepDays.count
        s.averageSteps = average(stepDays.map(\.steps))
        s.averageActive = average(stepDays.map(\.activeMinutes))
        let slept = nights.compactMap(\.sleepMinutes)
        s.nights = slept.count
        s.averageSleep = average(slept)
        s.averageResting = average(nights.compactMap(\.resting))
        s.workouts = workouts.count
        s.workoutSeconds = workouts.reduce(0) { $0 + $1.seconds }
        return s
    }

    static func average(_ values: [Int]) -> Int? {
        values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    /// Days in a row at the step goal, over the days Tether keeps. Today counts once it gets there, and so do the day of
    /// the last sync and those since: nothing says yet that they missed it.
    static func stepStreak(_ store: HealthStore, now: Date, goal: Int) -> Streak? {
        guard goal > 0 else { return nil }
        let days = store.recentDays(now: now, count: Int(HealthStore.keepDays))
        let open = store.openDay(now: now) ?? store.dayKey(now)
        func reached(_ day: HealthStore.DayPoint) -> Bool { day.hasData && day.steps >= goal }
        return streak(days.map(reached), pending: days.reversed().prefix { $0.day >= open && !reached($0) }.count)
    }

    /// Nights in a row at the sleep goal, over the nights Tether keeps. Until last night is in, the run counts up to the
    /// night before; until the band syncs again, up to the last it has sent.
    static func sleepStreak(_ store: HealthStore, now: Date, goal: Int, sleep: [String: Int]) -> Streak? {
        guard goal > 0 else { return nil }
        let keys = (0..<Int(HealthStore.keepDays)).reversed().map { store.dayKey(daysBack: $0, from: now) }
        let open = store.openDay(now: now) ?? store.dayKey(now)
        return streak(keys.map { (sleep[$0] ?? 0) >= goal },
                      pending: keys.reversed().prefix { $0 >= open && sleep[$0] == nil }.count)
    }

    /// `met` runs oldest first and ends with today. The current run ends before the `pending` last ones, which can still
    /// reach the goal.
    static func streak(_ met: [Bool], pending: Int) -> Streak {
        var longest = 0, run = 0
        for reached in met {
            run = reached ? run + 1 : 0
            longest = max(longest, run)
        }
        let current = met.dropLast(pending).reversed().prefix { $0 }.count
        return Streak(current: current, longest: max(longest, current))
    }
}
