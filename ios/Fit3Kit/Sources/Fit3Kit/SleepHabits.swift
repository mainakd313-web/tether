// Sleep habits on the Health tab: how regular your bedtime and wake-up are over the last two weeks, the sleep
// you owe your goal over the last week, your naps, and how a short night shows up in its resting heart rate and
// the next day's steps. Written by these rules from the band's nights, on the iPhone: nothing is sent
// anywhere.
import Foundation

public struct SleepHabits: Equatable, Sendable {
    /// One night. Its times are minutes after noon the day before it ended: falling asleep at 23:30 is 690
    /// and waking at 07:00 is 1140, so a night's times stay in order across midnight.
    public struct Night: Equatable, Sendable, Identifiable {
        /// The day the night ended, "YYYY-MM-DD".
        public let day: String
        /// Noon that day.
        public let date: Date
        public let bedtime: Int
        public let wake: Int
        /// Minutes asleep in the night.
        public let minutes: Int
        /// The day's naps, and their minutes asleep.
        public let naps: Int
        public let napMinutes: Int

        public var id: String { day }
    }

    /// A time you usually keep, in minutes after noon as in `Night`.
    public struct Usual: Equatable, Sendable {
        /// The middle of your nights (`SleepHabits.middle`).
        public let typical: Int
        /// Most nights fall between these: the 10th and 90th percentiles.
        public let early: Int
        public let late: Int
        /// How far nights stray from `typical`, on average, in minutes.
        public let spread: Int

        public var regularity: Regularity { Regularity(spread: spread) }

        /// "around 11:20 PM", or for irregular times "between 11:20 PM and 8:30 AM". `clock` writes one of the times.
        public func words(_ clock: (Int) -> String) -> String {
            regularity == .irregular && early < late ? "between \(clock(early)) and \(clock(late))"
                : "around \(clock(typical))"
        }
    }

    public enum Regularity: Equatable, Sendable {
        case steady, fairlySteady, irregular

        /// Within 30 minutes of the usual time on average is steady, within an hour fairly steady.
        public init(spread: Int) {
            switch spread {
            case ...30: self = .steady
            case 31...60: self = .fairlySteady
            default: self = .irregular
            }
        }

        public var name: String {
            switch self {
            case .steady: return "Steady"
            case .fairlySteady: return "Fairly steady"
            case .irregular: return "Irregular"
            }
        }
    }

    /// Short nights against the others: the resting heart rate of the night, and the steps of the day it ended.
    public struct ShortNights: Equatable, Sendable {
        public let short: Int
        public let other: Int
        public let restingAfterShort: Int?
        public let restingAfterOther: Int?
        public let stepsAfterShort: Int?
        public let stepsAfterOther: Int?
    }

    /// The nights of the last two weeks, oldest first.
    public let nights: [Night]
    /// Your usual bedtime and wake-up, once there are 7 nights.
    public let bedtime: Usual?
    public let wake: Usual?
    /// Minutes asleep less the goal, over the nights recorded in the last 7 days: below zero is sleep owed.
    public let balance: Int?
    public let balanceNights: Int
    /// Naps in the last two weeks, and their minutes asleep.
    public let naps: Int
    public let napMinutes: Int
    /// Short nights in the last 30 days against the others, once there are 3 of each.
    public let shortNights: ShortNights?
    /// The sleep goal, in minutes.
    public let goal: Int

    /// Nights with habits worked out from them: two weeks.
    public static let habitDays = 14
    /// Sleep owed counts over a week.
    public static let owedDays = 7
    /// Nights before a usual time is worked out.
    public static let minNights = HealthAdvisor.minNormalDays
    /// A short night is more than this many minutes under the goal.
    public static let shortBy = 60
    /// Days the short nights come from, and the fewest of each kind to compare.
    public static let effectDays = 30
    public static let minEach = 3

    /// Nights under this many minutes are short.
    public var shortUnder: Int { goal - Self.shortBy }

    /// Whether a night is short against the goal. No night is, against a goal of 2 hours or less.
    static func isShort(_ minutes: Int, goal: Int) -> Bool { goal > shortBy * 2 && minutes < goal - shortBy }

    // MARK: Words

    /// In place of the usual times before there are 7 nights. After a break there are too few again, although Tether
    /// has older ones, so it says which nights count.
    public var learning: String {
        "Tether works out your usual bedtime and wake-up once it has \(Self.minNights) nights from the last 2 weeks. "
            + "It has \(nights.count) so far."
    }

    /// "1 h 20 min short of your goal", "45 min over your goal", "Right on your goal".
    public var balanceText: String? {
        guard let balance else { return nil }
        if abs(balance) < 15 { return "Right on your goal" }
        return balance < 0 ? "\(HealthAdvisor.minutes(-balance)) short of your goal"
                           : "\(HealthAdvisor.minutes(balance)) over your goal"
    }

    /// "over the last 7 nights", "over the 5 nights recorded in the last 7 days".
    public var balanceSpan: String {
        if balanceNights == Self.owedDays { return "over the last 7 nights" }
        return balanceNights == 1 ? "over the one night recorded in the last 7 days"
                                  : "over the \(balanceNights) nights recorded in the last 7 days"
    }

    /// What the short nights and the days after them looked like, a sentence each. The resting heart rate is the
    /// night's own; the steps are those of the day it ended.
    public var shortNightLines: [String] {
        guard let s = shortNights else { return [] }
        let total = s.short + s.other
        var lines = ["\(s.short) of your \(total) nights in the last 30 days were short, under "
                     + "\(HealthAdvisor.minutes(shortUnder))."]
        if let after = s.restingAfterShort, let usual = s.restingAfterOther {
            lines.append("In them your resting heart rate averaged \(after) bpm, against \(usual) bpm in the others.")
        }
        if let after = s.stepsAfterShort, let usual = s.stepsAfterOther {
            lines.append("You took \(HealthAdvisor.grouped(after)) steps the next day on average, against "
                         + "\(HealthAdvisor.grouped(usual)) after the others.")
        }
        return lines
    }
}

extension SleepHabits {
    /// The habits as of `now`, against a sleep goal of `goal` minutes.
    public static func make(_ store: HealthStore, now: Date, goal: Int = UserProfile.defaultSleepGoal) -> SleepHabits {
        let clock = store.localTime
        let today = store.dayKey(now)
        let sleeps = store.sleepNights().filter { $0.day <= today && $0.minutes > 0 }
        let all = sleeps.filter(\.isNight)

        let since = store.dayKey(daysBack: habitDays - 1, from: now)
        // A day without a night has its naps too: its longest sleep is one.
        let napDays = sleeps.filter { $0.day >= since && !$0.isNight }
        let nights: [Night] = all.filter { $0.day >= since }.compactMap { night in
            guard let noon = store.date(ofDay: night.day) else { return nil }
            return Night(day: night.day, date: noon, bedtime: clockOffset(night.start, day: night.day, clock),
                         wake: clockOffset(night.end, day: night.day, clock), minutes: night.minutes, naps: night.naps.count,
                         napMinutes: night.napMinutes)
        }

        let weekStart = store.dayKey(daysBack: owedDays - 1, from: now)
        let week = all.filter { $0.day >= weekStart }
        let balance = week.isEmpty ? nil : week.reduce(0) { $0 + $1.minutes - goal }

        return SleepHabits(nights: nights, bedtime: usual(nights.map(\.bedtime)), wake: usual(nights.map(\.wake)),
                           balance: balance, balanceNights: week.count,
                           naps: nights.reduce(0) { $0 + $1.naps } + napDays.reduce(0) { $0 + 1 + $1.naps.count },
                           napMinutes: nights.reduce(0) { $0 + $1.napMinutes } + napDays.reduce(0) { $0 + $1.totalMinutes },
                           shortNights: shortNights(store, nights: all, now: now, today: today, goal: goal), goal: goal)
    }

    /// Minutes after noon the day before `day`, by the clock where the iPhone was then, so neither a flight nor a
    /// change of clocks overnight shifts the times: 720 is midnight, 1140 seven in the morning of `day`.
    static func clockOffset(_ ms: Int64, day: String, _ clock: LocalTime) -> Int {
        let cal = clock.calendar(at: ms)
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let parts = cal.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let key = HealthStore.dayKey(date, cal)
        if key == day { return minutes + 720 }
        return key < day ? minutes - 720 : minutes + 2160
    }

    /// The middle of the times. Of an even number it lies halfway between the two middle ones, unless those are more
    /// than an hour apart, as when a week of night shifts follows a week of day shifts. Then it is the later one: a
    /// time halfway between is one you never kept.
    static func middle(_ times: [Int]) -> Int? {
        guard !times.isEmpty else { return nil }
        let sorted = times.sorted(), half = sorted.count / 2
        let later = sorted[half], earlier = sorted.count % 2 == 1 ? later : sorted[half - 1]
        return later - earlier > 60 ? later : Int((Double(earlier + later) / 2).rounded())
    }

    /// The middle of the times, the range most fall in and how far they stray; nil before 7 nights.
    static func usual(_ times: [Int]) -> Usual? {
        guard let normal = HealthAdvisor.normal(times.map(Double.init), minWidth: 0), let typical = middle(times) else {
            return nil
        }
        let spread = Double(times.reduce(0) { $0 + abs($1 - typical) }) / Double(times.count)
        return Usual(typical: typical, early: Int(normal.low.rounded()), late: Int(normal.high.rounded()),
                     spread: Int(spread.rounded()))
    }

    /// Short nights and the days after them against the others, over the last 30 days with today: last night is over. The
    /// steps of a day that isn't, or whose rest is still on the band, count for neither.
    static func shortNights(_ store: HealthStore, nights: [HealthStore.SleepNight], now: Date, today: String,
                            goal: Int) -> ShortNights? {
        guard goal > shortBy * 2 else { return nil }
        let since = store.dayKey(daysBack: effectDays - 1, from: now), open = store.openDay(now: now)
        var short: [(resting: Int?, steps: Int?)] = []
        var other: [(resting: Int?, steps: Int?)] = []
        for night in nights where night.day >= since && night.day <= today {
            let day = store.daySummary(night.day), isOver = night.day < today && night.day != open
            let next = (resting: store.restingHeart(night.day), steps: day.hasData && isOver ? Optional(day.steps) : nil)
            if isShort(night.minutes, goal: goal) { short.append(next) } else { other.append(next) }
        }
        guard short.count >= minEach, other.count >= minEach else { return nil }
        func mean(_ values: [Int]) -> Int? {
            values.count >= minEach ? WeekReport.average(values) : nil
        }
        return ShortNights(short: short.count, other: other.count,
                           restingAfterShort: mean(short.compactMap { $0.resting }),
                           restingAfterOther: mean(other.compactMap { $0.resting }),
                           stepsAfterShort: mean(short.compactMap { $0.steps }), stepsAfterOther: mean(other.compactMap { $0.steps }))
    }
}
