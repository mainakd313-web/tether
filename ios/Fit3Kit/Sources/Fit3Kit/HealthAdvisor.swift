import Foundation

/// One number from the band against your normal: the middle of your last 4 weeks and the range most of
/// those days fell in.
public struct HealthNormal: Equatable, Identifiable {
    public enum Metric: String, CaseIterable {
        case sleep, deepSleep, steps, restingHeart

        public var name: String {
            switch self {
            case .sleep: return "Sleep"
            case .deepSleep: return "Deep sleep"
            case .steps: return "Steps"
            case .restingHeart: return "Resting heart rate"
            }
        }
    }

    public enum Status: Equatable {
        case below, within, above
    }

    public let metric: Metric
    /// The latest value: last night, today so far, or today's resting heart rate.
    public let latest: Double?
    /// What the latest value is: "last night", "so far today".
    public let latestLabel: String
    /// The middle of your past days (the median), and the range 8 in 10 of them fell in.
    public let typical: Double
    public let low: Double
    public let high: Double
    /// How many past days it comes from.
    public let days: Int
    /// For steps today: what you usually have by this time of day, or by the last sync, as today's steps run up to
    /// that. Nil when it can't be compared with today: before you usually have 100 steps, and when the last sync was
    /// over an hour ago or before midnight.
    public let typicalByNow: Double?

    public var id: String { metric.rawValue }

    /// The latest value against the range (for steps today, against what's usual by now).
    public var status: Status? {
        guard let latest else { return nil }
        if metric == .steps {
            guard let typicalByNow else { return nil }
            if latest < typicalByNow * 0.6 { return .below }
            if latest > typicalByNow * 1.4 { return .above }
            return .within
        }
        return standing(latest)
    }

    /// Where any value stands against the range: a past night or day on its own screen.
    public func standing(_ value: Double) -> Status {
        if value < low { return .below }
        if value > high { return .above }
        return .within
    }

    /// The value written for people: "7 h 20 min", "8,400", "62 bpm".
    public func text(_ value: Double) -> String { HealthAdvisor.text(value, metric) }

    /// The range most days fell in: "58-64 bpm", "6,200-9,800", "6 h 50 min to 8 h 5 min".
    public var rangeText: String { HealthAdvisor.rangeText(self) }
}

/// The goals the health status measures against: the step goal Tether shows on Today and the sleep goal in
/// the profile.
public struct HealthGoals: Equatable, Sendable {
    public var steps: Int
    public var sleepMinutes: Int

    public init(steps: Int = 6000, sleepMinutes: Int = UserProfile.defaultSleepGoal) {
        self.steps = steps
        self.sleepMinutes = sleepMinutes
    }
}

/// How you're doing, from 0 to 100: last night's sleep against your sleep goal, yesterday's steps against your
/// step goal and today's resting heart rate against your normal, weighted 40, 30 and 30. A part without data
/// leaves its weight to the others. Written by Tether's rules from the band's numbers.
public struct HealthStatus: Equatable, Sendable {
    public enum Part: String, CaseIterable, Sendable {
        case sleep, activity, heart

        public var name: String {
            switch self {
            case .sleep: return "Sleep"
            case .activity: return "Activity"
            case .heart: return "Resting heart rate"
            }
        }

        /// Its share of the score.
        public var weight: Double { self == .sleep ? 0.4 : 0.3 }
    }

    public enum Level: Equatable, Sendable {
        case great, good, fair, low

        /// 80 and up great, 60 to 79 good, 40 to 59 fair, under 40 low.
        public init(score: Int) {
            switch score {
            case 80...: self = .great
            case 60..<80: self = .good
            case 40..<60: self = .fair
            default: self = .low
            }
        }

        public var name: String {
            switch self {
            case .great: return "Great"
            case .good: return "Good"
            case .fair: return "Fair"
            case .low: return "Low"
            }
        }
    }

    public struct Item: Equatable, Identifiable, Sendable {
        public let part: Part
        /// 0 to 100; nil when there is nothing to score yet.
        public let score: Int?
        /// The number: "7 h 12 min", "8,240 steps", "61 bpm"; nil without one.
        public let value: String?
        /// One line about it: what it was measured against, or how to get it.
        public let detail: String

        public var id: String { part.rawValue }
    }

    /// 0 to 100; nil when no part has data.
    public var score: Int?
    /// Sleep, activity and resting heart rate, in that order.
    public var items: [Item] = []
    /// One line about today, led by the weakest part.
    public var headline = ""

    public var level: Level? { score.map(Level.init(score:)) }

    public init() {}
}

/// What the Health tab shows, worked out by Tether's rules from the band's numbers.
public struct HealthBrief: Equatable {
    /// Your normal for each number that has at least a week of days behind it.
    public var normals: [HealthNormal] = []
    /// Today in a few lines.
    public var summary: [String] = []
    /// Numbers outside your normal that are worth a look.
    public var alerts: [String] = []
    /// Today's health status, for the ring round the profile picture.
    public var status = HealthStatus()
    /// Past days in the last 4 weeks with steps or a night's sleep: your normal needs `minNormalDays`.
    public var daysOfData = 0

    public init() {}

    public func normal(_ metric: HealthNormal.Metric) -> HealthNormal? { normals.first { $0.metric == metric } }
}

/// Reads your health from the band's numbers: your normal over the last 4 weeks, today against it, and
/// answers to plain questions. Everything here is rules over numbers the band measured; nothing is sent
/// anywhere and no model writes the words.
public enum HealthAdvisor {
    /// Days of history your normal comes from.
    public static let normalDays = 28
    /// Fewer past days than this and there's no normal yet.
    public static let minNormalDays = 7
    /// Fewer steps than this by now on a usual day, and today isn't compared yet: a few more or less say nothing.
    static let minStepsByNow: Double = 100
    /// For this long after a sync, in ms, today's steps count as up to date.
    static let freshSteps: Int64 = 3_600_000

    /// Questions to suggest.
    public static let suggestions = [
        "How did I sleep last night?",
        "How much deep sleep do I get?",
        "Am I walking more this week?",
        "What's my resting heart rate?",
        "What's normal for me?",
        "How stressed have I been?",
    ]

    // MARK: The brief

    public static func brief(_ store: HealthStore, now: Date, goals: HealthGoals = HealthGoals()) -> HealthBrief {
        let facts = Facts(store, now: now)
        var brief = HealthBrief()
        brief.normals = facts.normals
        brief.summary = summary(facts)
        brief.alerts = alerts(facts)
        brief.status = status(facts, goals: goals, flagged: !brief.alerts.isEmpty)
        brief.daysOfData = facts.daysOfData
        return brief
    }

    /// Your normal for each number, without the rest of the brief: for the screens of steps, heart rate and sleep.
    /// With the past days that have any data, and the past days or nights each number has to go on.
    public static func normals(_ store: HealthStore, now: Date)
        -> (normals: [HealthNormal], daysOfData: Int, days: [HealthNormal.Metric: Int]) {
        let facts = Facts(store, now: now)
        return (facts.normals, facts.daysOfData, facts.days)
    }

    // MARK: The health status

    /// The sleep part: a night's sleep against the sleep goal.
    static func sleepScore(minutes: Int, goal: Int) -> Int { score(Double(minutes) / Double(max(goal, 1))) }

    /// The activity part: a day's steps against the step goal.
    static func stepsScore(steps: Int, goal: Int) -> Int { score(Double(steps) / Double(max(goal, 1))) }

    /// The heart part: 10 points off for each bpm more than 1 above your usual resting heart rate.
    static func heartScore(resting: Int, usual: Int) -> Int {
        min(100, max(0, 100 - 10 * max(0, resting - usual - 1)))
    }

    /// The parts weighted 40, 30 and 30. A part without a score leaves its weight to the others; nil without any.
    static func combined(sleep: Int?, activity: Int?, heart: Int?) -> Int? {
        let parts: [(part: HealthStatus.Part, score: Int?)] = [(.sleep, sleep), (.activity, activity), (.heart, heart)]
        let scored = parts.compactMap { item in item.score.map { (weight: item.part.weight, value: Double($0)) } }
        let weight = scored.reduce(0) { $0 + $1.weight }
        guard weight > 0 else { return nil }
        return Int((scored.reduce(0) { $0 + $1.weight * $1.value } / weight).rounded())
    }

    /// `flagged`: there are alerts too, which the Health tab shows right below the status.
    static func status(_ f: Facts, goals: HealthGoals, flagged: Bool) -> HealthStatus {
        let sleepGoal = max(goals.sleepMinutes, 1)
        let stepGoal = max(goals.steps, 1)
        var items: [HealthStatus.Item] = []

        if let night = f.lastNight, night.minutes > 0 {
            let share = Double(night.minutes) / Double(sleepGoal)
            items.append(HealthStatus.Item(part: .sleep, score: sleepScore(minutes: night.minutes, goal: sleepGoal),
                                           value: minutes(night.minutes),
                                           detail: "Last night, \(percent(share)) of your \(minutes(sleepGoal)) goal"))
        } else {
            items.append(HealthStatus.Item(part: .sleep, score: nil, value: nil,
                                           detail: "Wear your band to bed and sync in the morning."))
        }

        if let day = f.pastDays.last, day.day == f.yesterday, day.hasData {
            if let asOf = f.stepsAsOf, !f.isOver(day), day.steps < stepGoal {
                items.append(HealthStatus.Item(part: .activity, score: nil, value: stepCount(day.steps),
                                               detail: "Yesterday until \(f.clock(asOf)), when your band last synced. "
                                                   + "The day counts once the rest of it is in."))
            } else {
                let share = Double(day.steps) / Double(stepGoal)
                items.append(HealthStatus.Item(part: .activity, score: stepsScore(steps: day.steps, goal: stepGoal),
                                               value: stepCount(day.steps),
                                               detail: "Yesterday, \(percent(share)) of your \(grouped(stepGoal)) step goal"))
            }
        } else {
            items.append(HealthStatus.Item(part: .activity, score: nil, value: nil,
                                           detail: "Wear your band through the day: yesterday's steps count here."))
        }

        if let resting = f.restingToday {
            if let normal = f.normal(.restingHeart) {
                let usual = Int(normal.typical.rounded())
                let over = resting - usual
                let detail: String
                if over > 1 {
                    detail = "Today, \(over) bpm above your usual \(usual) bpm"
                } else if over < -1 {
                    detail = "Today, \(-over) bpm below your usual \(usual) bpm"
                } else {
                    detail = "Today, about your usual \(usual) bpm"
                }
                items.append(HealthStatus.Item(part: .heart, score: heartScore(resting: resting, usual: usual),
                                               value: "\(resting) bpm", detail: detail))
            } else {
                items.append(HealthStatus.Item(part: .heart, score: nil, value: "\(resting) bpm",
                                               detail: "Counts once Tether knows your normal, after \(minNormalDays) nights."))
            }
        } else {
            items.append(HealthStatus.Item(part: .heart, score: nil, value: nil,
                                           detail: f.lastNight == nil ? "Wear your band to bed to measure it."
                                               : "It takes a night of 3 hours or more with heart rate readings."))
        }

        var status = HealthStatus()
        status.items = items
        func part(_ part: HealthStatus.Part) -> Int? { items.first { $0.part == part }?.score }
        status.score = combined(sleep: part(.sleep), activity: part(.activity), heart: part(.heart))
        status.headline = headline(items, score: status.score, goals: goals, flagged: flagged, f)
        return status
    }

    /// The weakest part leads; with nothing weak, a line for the day. That line says that all is well only when nothing
    /// on the screens behind the score says otherwise: no alert, no short night and no number on the wrong side of
    /// your usual range. Of a score from steps alone it says so.
    static func headline(_ items: [HealthStatus.Item], score: Int?, goals: HealthGoals, flagged: Bool,
                         _ f: Facts) -> String {
        guard let score else {
            return "Wear your band through the day and to bed, and your health status shows here."
        }
        let restingIsHigh = f.standing(.restingHeart, f.restingToday) == .above
        var weakest: (part: HealthStatus.Part, score: Int)?
        for item in items {
            guard let s = item.score else { continue }
            if weakest == nil || s < weakest!.score { weakest = (item.part, s) }
        }
        if let weakest, weakest.score < 70 {
            switch weakest.part {
            case .sleep:
                return "Short sleep is pulling your status down. Aim for \(minutes(goals.sleepMinutes)) tonight."
            case .activity:
                return f.stepsToday >= max(goals.steps, 1)
                    ? "Yesterday was quieter than your step goal, but you've already reached today's."
                    : "Yesterday was quieter than your step goal. Try to fit in a walk today."
            case .heart:
                return restingIsHigh
                    ? "Your resting heart rate is up, so take it easier today. If it stays up or you feel unwell, talk to a "
                        + "doctor."
                    : "Your resting heart rate is in the upper part of your usual range, so take it a little easier today."
            }
        }
        if flagged { return "Mostly on track, with something worth a look below." }
        if let night = f.lastNight, night.minutes > 0 {
            if SleepHabits.isShort(night.minutes, goal: goals.sleepMinutes) {
                return "Mostly on track, but last night was short."
            }
            if f.standing(.sleep, night.minutes) == .below {
                return "Mostly on track, but last night was shorter than usual."
            }
        }
        if restingIsHigh { return "Mostly on track, but your resting heart rate is above your usual range." }
        let parts = items.filter { $0.score != nil }.map(\.part)
        if parts == [.activity] { return "This comes from yesterday's steps alone: Tether has no sleep from last night." }
        return score >= 80 ? onTrack(parts) : "A steady day: nothing stands out."
    }

    /// "Sleep, steps and resting heart rate all look on track.": the parts that were scored, and no more than those.
    static func onTrack(_ parts: [HealthStatus.Part]) -> String {
        let names = parts.map { part -> String in
            switch part {
            case .sleep: return "sleep"
            case .activity: return "steps"
            case .heart: return "resting heart rate"
            }
        }
        guard let last = names.last, names.count > 1 else { return "Your \(names.first ?? "day") looks on track." }
        let list = names.dropLast().joined(separator: ", ") + " and " + last
        return list.prefix(1).uppercased() + list.dropFirst() + (names.count > 2 ? " all" : " both") + " look on track."
    }

    /// A share of a goal as 0 to 100.
    static func score(_ share: Double) -> Int {
        Int((min(max(share, 0), 1) * 100).rounded())
    }

    /// "63%". Short of the whole it's 99% at most: a goal missed by a little wasn't reached.
    static func percent(_ share: Double) -> String {
        let rounded = Int((share * 100).rounded())
        return "\(share < 1 ? min(99, rounded) : rounded)%"
    }

    static func summary(_ f: Facts) -> [String] {
        var lines: [String] = []
        if let night = f.lastNight {
            var line = "Last night you slept \(minutes(night.minutes))"
            if let normal = f.normal(.sleep) { line += compared(Double(night.minutes), normal, unit: .minutes) }
            lines.append(line + ".")
            if let stages = night.stages, stages.asleep > 0 {
                var stageLine = "Deep sleep \(minutes(stages.deep)), REM sleep \(minutes(stages.rem))"
                stageLine += night.estimated ? " (Tether's estimate)" : ""
                if let normal = f.normal(.deepSleep) {
                    stageLine += "; deep sleep is " + standing(Double(stages.deep), normal)
                }
                lines.append(stageLine + ".")
            }
        }
        if f.stepsToday > 0 || f.normal(.steps) != nil {
            var line = "\(stepCount(f.stepsToday)) so far today"
            if let usual = f.normal(.steps)?.typicalByNow {
                let ratio = Double(f.stepsToday) / usual
                if ratio < 0.8 {
                    line += ", fewer than the \(grouped(Int(usual.rounded()))) you usually have by now"
                } else if ratio > 1.2 {
                    line += ", more than the \(grouped(Int(usual.rounded()))) you usually have by now"
                } else {
                    line += ", about what you usually have by now"
                }
            }
            lines.append(line + ".")
        }
        if let resting = f.restingToday {
            var line = "Resting heart rate \(resting) bpm"
            if let normal = f.normal(.restingHeart) { line += ", " + standing(Double(resting), normal) }
            lines.append(line + ".")
        }
        if lines.isEmpty { lines.append("Wear your band and let it sync to see your day here.") }
        return lines
    }

    static func alerts(_ f: Facts) -> [String] {
        var out: [String] = []
        if let normal = f.normal(.restingHeart), let resting = f.restingToday, Double(resting) >= normal.high + 3 {
            out.append("Your resting heart rate today, \(resting) bpm, is above your normal of "
                       + "\(rangeText(normal)). It can rise with short sleep, illness, alcohol, "
                       + "a late meal or stress. If it stays up for several days or you feel unwell, talk to a doctor.")
        }
        if let normal = f.normal(.sleep) {
            // Three days in a row, up to last night or, until that one is in, up to the night before.
            let days = (f.pastDays.map(\.day) + (f.lastNight == nil ? [] : [f.today])).suffix(3)
            let recent = f.nights.filter { days.contains($0.day) }
            if recent.count == 3, recent.allSatisfy({ Double($0.minutes) < normal.low }) {
                out.append("You've slept less than usual three nights running: under \(minutes(Int(normal.low))) "
                           + "each night, where you normally get \(minutes(Int(normal.typical))).")
            }
        }
        if let normal = f.normal(.steps) {
            let lastThree = f.pastDays.suffix(3)
            if lastThree.count == 3, lastThree.allSatisfy({ $0.hasData && f.isOver($0) && Double($0.steps) < normal.low }) {
                out.append("You've walked less than usual for three days: under \(grouped(Int(normal.low))) steps a day, "
                           + "where \(grouped(Int(normal.typical))) is normal for you.")
            }
        }
        return out
    }

    // MARK: Questions

    /// The days a question names.
    enum Span: Equatable {
        case unnamed
        /// "Lately", "over the last week": the last 7 days, whichever day the week starts on.
        case sevenDays
        /// "This week" or "last week": the weekly report's, that many weeks back.
        case week(Int)
    }

    /// An answer to a plain question about your health, from the band's numbers. `firstWeekday` is the weekly report's.
    public static func answer(_ question: String, store: HealthStore, now: Date,
                              firstWeekday: Int = Calendar.current.firstWeekday) -> String {
        let f = Facts(store, now: now)
        let q = " " + String(question.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
        func has(_ words: String...) -> Bool { words.contains { q.contains(" \($0)") } }
        var span = Span.unnamed
        let against = has("than last week ", "to last week ", "with last week ", "as last week ", "against last week ",
                          "vs last week ", "versus last week ")
        if has("this week ") || against {
            span = .week(0)
        } else if has("last week "), !has("the last week ") {
            span = .week(1)
        } else if has("week", "7 days", "seven days", "lately", "recently") {
            span = .sevenDays
        }
        var report: WeekReport?
        if case .week(let back) = span {
            report = WeekReport.make(store, now: now, weeksBack: back, firstWeekday: firstWeekday)
        }

        // Words that can mean only one number come first: stress at night is a question about stress, not about the
        // night, and a heart rate on a walk one about the heart.
        if has("oxygen", "spo2", "o2", "saturation") {
            return readingsAnswer(f, f.spo2, name: "blood oxygen", unit: "%", days: 30)
        }
        if has("stress", "anxious", "calm") { return readingsAnswer(f, f.stress, name: "stress", unit: "", days: 30) }
        if has("heart", "pulse", "bpm", "resting") { return heartAnswer(f) }

        let steps = has("step", "walk", "active", "move", "moving", "exercise")
        var named: [Stage] = []
        if has("deep") { named.append(.deep) }
        if has("rem ") { named.append(.rem) }
        if has("light sleep") { named.append(.light) }
        let stages = !named.isEmpty || has("stage")
        let asleep = has("sleep", "slept", "bed", "asleep", "awake", "wake", "waking", "woke")
        let usual = has("normal", "usual", "typical", "baseline")
        if usual && !steps && !stages && !asleep { return normalsAnswer(f) }
        if stages { return stagesAnswer(f, named.count == 1 ? named.first : nil) }
        if asleep || has("night", "tired", "rest ") {
            // "When do I usually go to bed?" asks for the times you keep, "Did I sleep more than usual?" doesn't.
            let times = usual && has("bed", "asleep", "wake", "waking", "when", "what time")
            return sleepAnswer(f, span, report, habits: times ? SleepHabits.make(store, now: now) : nil)
        }
        if steps { return stepsAnswer(f, span, report, yesterday: has("yesterday")) }
        return "I can answer questions about your sleep, sleep stages, steps, heart rate, stress and blood oxygen, "
            + "from what your band measured. Try: \"How did I sleep last night?\" or \"What's normal for me?\""
    }

    /// With `habits`, the times you usually keep come first. `report` is the week's the question names.
    static func sleepAnswer(_ f: Facts, _ span: Span, _ report: WeekReport?, habits: SleepHabits?) -> String {
        guard let night = f.lastNight ?? f.nights.last else {
            return "Your band hasn't sent a night's sleep yet. Wear it tonight and Tether will have it in the morning."
        }
        var parts: [String] = []
        if let habits { parts.append(timesAnswer(habits)) }
        if let line = report.flatMap(sleepOfWeek) {
            parts.append(line)
        } else if span != .unnamed {
            let recent = f.nights.filter { $0.day > f.weekAgo }
            if let average = WeekReport.average(recent.map(\.minutes)) {
                parts.append("Over the last 7 days you slept \(minutes(average)) a night on average, across \(recent.count) "
                             + (recent.count == 1 ? "night." : "nights."))
            }
        }
        let when = night.day == f.today ? "Last night" : "On your last recorded night, ending \(f.dayName(night.day)),"
        var line = "\(when) you slept \(minutes(night.minutes)), from \(f.clock(night.start)) to \(f.clock(night.end))"
        if let normal = f.normal(.sleep) { line += compared(Double(night.minutes), normal, unit: .minutes) }
        parts.append(line + ".")
        if night.awakenings > 0 {
            parts.append("You woke up \(night.awakenings == 1 ? "once" : "\(night.awakenings) times").")
        }
        if let stages = night.stages, stages.asleep > 0 {
            parts.append("Deep sleep \(minutes(stages.deep)), REM sleep \(minutes(stages.rem)), light sleep "
                         + "\(minutes(stages.light))\(night.estimated ? ", as Tether estimates them" : "").")
        }
        return parts.joined(separator: " ")
    }

    /// The week's sleep, in the weekly report's numbers. Nil while the week we're in has no night.
    static func sleepOfWeek(_ report: WeekReport) -> String? {
        guard let average = report.summary.averageSleep else {
            return report.isCurrent ? nil : "Tether has no nights from last week."
        }
        let nights = report.summary.nights
        return (report.isCurrent ? "This week you've slept" : "Last week you slept")
            + " \(minutes(average)) a night on average, across \(nights) \(nights == 1 ? "night" : "nights")."
            + (report.sleepChange.map { " That's \($0)." } ?? "")
    }

    /// When you usually fall asleep and wake up.
    static func timesAnswer(_ habits: SleepHabits) -> String {
        guard let bedtime = habits.bedtime, let wake = habits.wake else { return habits.learning }
        // The habits count minutes after noon: written as a time on a day whose clocks don't change.
        let format = timeFormat(TimeZone(secondsFromGMT: 0) ?? .current)
        func clock(_ minutes: Int) -> String {
            Date(timeIntervalSince1970: TimeInterval(minutes + 720) * 60).formatted(format)
        }
        return "Over the last 2 weeks you usually fell asleep \(bedtime.words(clock)) and woke up \(wake.words(clock))."
    }

    /// A sleep stage a question can ask about.
    enum Stage {
        case deep, rem, light

        var name: String {
            switch self {
            case .deep: return "deep sleep"
            case .rem: return "REM sleep"
            case .light: return "light sleep"
            }
        }

        /// Its share of the time asleep that is usual for adults, in percent.
        var usual: ClosedRange<Int> {
            switch self {
            case .deep: return SleepInsights.usualDeep
            case .rem: return SleepInsights.usualREM
            case .light: return 45...60
            }
        }

        func minutes(_ stages: HealthStore.StageMinutes) -> Int {
            switch self {
            case .deep: return stages.deep
            case .rem: return stages.rem
            case .light: return stages.light
            }
        }

        /// Its share of the time asleep, as the Sleep screen shows it.
        func share(_ stages: HealthStore.StageMinutes) -> Int {
            let shares = SleepInsights.shares(stages)
            switch self {
            case .deep: return shares.deep
            case .rem: return shares.rem
            case .light: return shares.light
            }
        }
    }

    /// The stage the question named, or all three.
    static func stagesAnswer(_ f: Facts, _ stage: Stage?) -> String {
        let staged = f.nights.filter { ($0.stages?.asleep ?? 0) > 0 }
        guard let last = staged.last, let stages = last.stages else {
            return "There are no sleep stages yet. Tether works them out from your band's minute-by-minute sleep "
                + "record, which comes with each night."
        }
        let when = last.day == f.today ? "Last night" : "On your last night with stages, ending \(f.dayName(last.day)),"
        var parts: [String] = []
        if let stage {
            let value = stage.minutes(stages), usual = stage.usual
            parts.append("\(when) you got \(minutes(value)) of \(stage.name), \(stage.share(stages))% of your sleep "
                         + "(\(usual.lowerBound) to \(usual.upperBound)% is usual for adults).")
            if staged.count >= 3 {
                let values = staged.suffix(7).compactMap(\.stages).map(stage.minutes)
                let average = WeekReport.average(values) ?? value
                parts.append("Over your last \(values.count) nights with stages it averaged \(minutes(average)).")
            }
        } else {
            let all: [Stage] = [.deep, .rem, .light]
            let each = all.map { "\(minutes($0.minutes(stages))) of \($0.name) (\($0.share(stages))%)" }
            parts.append("\(when) you got \(each[0]), \(each[1]) and \(each[2]).")
        }
        if staged.contains(where: { $0.estimated }) {
            parts.append("These are Tether's estimates from your heart and movement readings, so take them as a rough guide.")
        }
        return parts.joined(separator: " ")
    }

    /// `report` is the week's the question names.
    static func stepsAnswer(_ f: Facts, _ span: Span, _ report: WeekReport?, yesterday: Bool) -> String {
        var parts = [stepsTodayAnswer(f)]
        if yesterday { parts.insert(stepsYesterdayAnswer(f), at: 0) }
        if let usual = f.normal(.steps)?.typicalByNow {
            parts.append("By this time of day you usually have about \(grouped(Int(usual.rounded()))).")
        }
        if let line = report.flatMap(stepsOfWeek) ?? stepsOfSevenDays(f, compared: span != .unnamed) { parts.append(line) }
        if let best = f.pastDays.filter({ $0.hasData }).max(by: { $0.steps < $1.steps }), best.steps > 0 {
            parts.append(f.stepsToday > best.steps ? "Today is already your best day in the last 4 weeks."
                : "Your best day in the last 4 weeks was \(f.dayName(best.day)), with \(grouped(best.steps)).")
        }
        return parts.joined(separator: " ")
    }

    /// The week's steps, in the weekly report's numbers. Nil while no day of the week we're in is over.
    static func stepsOfWeek(_ report: WeekReport) -> String? {
        guard let average = report.summary.averageSteps else {
            return report.isCurrent ? nil : "Tether has no whole day of steps from last week."
        }
        return (report.isCurrent ? "This week you've averaged \(stepCount(average)) a day so far"
            : "Last week you averaged \(stepCount(average)) a day") + (report.stepsChange.map { ", \($0)" } ?? "") + "."
    }

    /// The steps of the 7 days before today, and with `compared` against the 7 before those. By the calendar: days the
    /// band has no steps for don't bring older ones in.
    static func stepsOfSevenDays(_ f: Facts, compared: Bool) -> String? {
        let recent = f.pastDays.suffix(7).filter { $0.hasData && f.isOver($0) }
        guard let average = WeekReport.average(recent.map(\.steps)) else {
            return compared ? "Tether has no whole day of steps from the 7 days before today." : nil
        }
        var line: String
        var other = "the week before"
        switch recent.count {
        case 1:
            line = "On the one day recorded in the 7 before today you took \(stepCount(average))"
            other = "an average day the week before"
        case 7:
            line = "Over the 7 days before today you averaged \(stepCount(average)) a day"
        default:
            line = "On the \(recent.count) days recorded in the 7 before today you averaged \(stepCount(average)) a day"
        }
        let earlier = f.pastDays.dropLast(7).suffix(7).filter { $0.hasData && f.isOver($0) }
        let before = WeekReport.average(earlier.map(\.steps)) ?? 0
        if compared, before > 0 {
            let change = Int((Double(average - before) * 100 / Double(before)).rounded())
            line += change == 0 ? ", the same as \(other)"
                : ", \(abs(change))% \(change > 0 ? "more" : "fewer") than \(other) (\(grouped(before)))"
        }
        return line + "."
    }

    static func stepsYesterdayAnswer(_ f: Facts) -> String {
        guard let day = f.pastDays.last(where: { $0.day == f.yesterday && $0.hasData }) else {
            return "Tether has no steps from yesterday."
        }
        guard let asOf = f.stepsAsOf, !f.isOver(day) else { return "Yesterday you took \(stepCount(day.steps))." }
        return "Yesterday you had taken \(stepCount(day.steps)) by \(f.clock(asOf)), when your band last synced."
    }

    /// Today's steps, and as of when unless the band sent them within the hour.
    static func stepsTodayAnswer(_ f: Facts) -> String {
        guard f.knowsToday else { return "Your band hasn't sent today's steps yet." }
        guard let asOf = f.stepsAsOf else { return "You've taken \(stepCount(f.stepsToday)) so far today." }
        guard f.dayOf(asOf) == f.today else {
            return "Your band hasn't sent today's steps yet: it last synced \(f.when(asOf))."
        }
        return "You had taken \(stepCount(f.stepsToday)) today \(f.when(asOf)), when your band last sent them."
    }

    static func heartAnswer(_ f: Facts) -> String {
        var parts: [String] = []
        if let resting = f.restingToday {
            var line = "Your resting heart rate today is \(resting) bpm"
            if let normal = f.normal(.restingHeart) { line += ", " + standing(Double(resting), normal) }
            parts.append(line + ".")
        } else if let normal = f.normal(.restingHeart) {
            parts.append("Your resting heart rate is usually about \(Int(normal.typical.rounded())) bpm.")
        }
        if let latest = f.latestHeart {
            parts.append("The latest reading was \(latest.value) bpm \(f.when(latest.at)).")
        }
        if parts.isEmpty { return "Your band hasn't sent heart rate readings yet." }
        parts.append(f.restingIsEarly
            ? "Until your band has sent a night, resting heart rate here is the lowest 10-minute average between 1 and 6 in "
                + "the morning."
            : "Resting heart rate here is the lowest 10-minute average while you slept.")
        return parts.joined(separator: " ")
    }

    static func readingsAnswer(_ f: Facts, _ readings: [HealthStore.Reading], name: String, unit: String,
                               days: Int) -> String {
        guard let latest = readings.last else {
            return "Your band hasn't measured your \(name) in the last \(days) days. You can measure it on the band, "
                + "or switch on all-day measuring in the band's settings."
        }
        let values = readings.map(\.value)
        let average = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        return "Your band measured your \(name) \(values.count) \(values.count == 1 ? "time" : "times") in the last \(days) days. "
            + "The latest was \(latest.value)\(unit), \(f.when(latest.at)); the average was \(average)\(unit), "
            + "from \(values.min() ?? 0)\(unit) to \(values.max() ?? 0)\(unit)."
    }

    static func normalsAnswer(_ f: Facts) -> String {
        guard !f.normals.isEmpty else {
            return "Tether needs at least \(minNormalDays) days of your band's numbers to know what's normal for you. "
                + "Keep wearing it and this fills in."
        }
        let lines = f.normals.map { normal -> String in
            "\(normal.metric.name): usually \(normal.text(normal.typical)), most days \(rangeText(normal))"
        }
        return "Over your last \(normalDays) days: " + lines.joined(separator: "; ") + "."
    }

    // MARK: Words

    enum Unit { case minutes, count, bpm }

    /// ", about your normal of 7 h 5 min" or ", 52 min less than your normal of 7 h 38 min".
    static func compared(_ value: Double, _ normal: HealthNormal, unit: Unit) -> String {
        let difference = value - normal.typical
        let text = normal.text(normal.typical)
        if value >= normal.low && value <= normal.high && abs(difference) < 20 { return ", about your normal of \(text)" }
        let amount = unit == .minutes ? minutes(Int(abs(difference).rounded())) : grouped(Int(abs(difference).rounded()))
        return ", \(amount) \(difference > 0 ? "more" : "less") than your normal of \(text)"
    }

    /// "58-64 bpm", "6,200-9,800", "6 h 50 min to 8 h 5 min".
    static func rangeText(_ normal: HealthNormal) -> String {
        switch normal.metric {
        case .restingHeart: return "\(Int(normal.low.rounded()))-\(Int(normal.high.rounded())) bpm"
        case .steps: return "\(grouped(Int(normal.low.rounded())))-\(grouped(Int(normal.high.rounded())))"
        case .sleep, .deepSleep: return "\(normal.text(normal.low)) to \(normal.text(normal.high))"
        }
    }

    /// "within your normal of 58-64 bpm", "above your normal of ...".
    static func standing(_ value: Double, _ normal: HealthNormal) -> String {
        let range = rangeText(normal)
        if value < normal.low { return "below your normal of \(range)" }
        if value > normal.high { return "above your normal of \(range)" }
        return "within your normal of \(range)"
    }

    static func text(_ value: Double, _ metric: HealthNormal.Metric) -> String {
        switch metric {
        case .sleep, .deepSleep: return minutes(Int(value.rounded()))
        case .steps: return grouped(Int(value.rounded()))
        case .restingHeart: return "\(Int(value.rounded())) bpm"
        }
    }

    /// "1 h 5 min", "2 h", "45 min".
    static func minutes(_ total: Int) -> String { SleepInsights.minutes(total) }

    /// Writes times in the iPhone's own style, as Tether's screens do: "8:00 PM" or "20:00".
    static func timeFormat(_ zone: TimeZone, locale: Locale = .autoupdatingCurrent) -> Date.FormatStyle {
        Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone)
    }

    /// "12,480", or "12.480" and the like where the iPhone's region writes it that way, as on Tether's screens.
    public static func grouped(_ n: Int, locale: Locale = .autoupdatingCurrent) -> String {
        n.formatted(.number.locale(locale))
    }

    /// "1 step", "7,391 steps".
    public static func stepCount(_ n: Int) -> String { n == 1 ? "1 step" : "\(grouped(n)) steps" }

    /// The middle value, and the range between the 10th and 90th percentiles, widened to `minWidth` around
    /// the middle so a very steady number doesn't flag every small change. Whole numbers, as they are shown: a value that
    /// the words "most days 59-63 bpm" include is never above or below them.
    static func normal(_ values: [Double], minWidth: Double) -> (typical: Double, low: Double, high: Double)? {
        guard values.count >= minNormalDays else { return nil }
        let sorted = values.sorted()
        func at(_ p: Double) -> Double {
            let x = p * Double(sorted.count - 1)
            let i = Int(x.rounded(.down)), j = min(i + 1, sorted.count - 1)
            return sorted[i] + (sorted[j] - sorted[i]) * (x - Double(i))
        }
        let typical = at(0.5)
        return (typical.rounded(), min(at(0.1), typical - minWidth / 2).rounded(),
                max(at(0.9), typical + minWidth / 2).rounded())
    }

    // MARK: The numbers

    /// Everything the rules look at, read from the store once.
    struct Facts {
        let today: String
        let yesterday: String
        let weekAgo: String
        /// The nights still kept in full, oldest first, without the days that only had a nap.
        let nights: [HealthStore.SleepNight]
        /// The night that ended today, if there is one.
        let lastNight: HealthStore.SleepNight?
        /// The past days before today, oldest first.
        let pastDays: [HealthStore.DayPoint]
        /// The one of them the band last synced on (`HealthStore.openDay`): the rest of it isn't in yet.
        let openDay: String?
        let stepsToday: Int
        /// The band has finished a sync, or sent steps from today: before that, no steps doesn't mean you took none.
        let knowsToday: Bool
        /// The moment today's steps run up to (Unix ms), when that's over an hour ago or before midnight; nil while
        /// they are up to date.
        let stepsAsOf: Int64?
        let restingToday: Int?
        /// Today's resting heart rate is from the small hours: the band hasn't sent a night yet.
        let restingIsEarly: Bool
        let latestHeart: HealthStore.Reading?
        let stress: [HealthStore.Reading]
        let spo2: [HealthStore.Reading]
        let normals: [HealthNormal]
        /// Past days in the window with steps or a night's sleep.
        let daysOfData: Int
        /// Past days or nights in the window with each of the numbers.
        let days: [HealthNormal.Metric: Int]
        /// A past moment as the iPhone's clock showed it then, in the iPhone's own style: "8:00 PM" or "20:00".
        let clock: (Int64) -> String
        /// The local day a moment was in, "YYYY-MM-DD".
        let dayOf: (Int64) -> String
        /// "Friday 25 December".
        let dayName: (String) -> String

        /// "at 8:00 PM", with the day's name when that wasn't today: "at 8:00 PM on Friday 25 December".
        func when(_ ms: Int64) -> String {
            let day = dayOf(ms)
            return "at \(clock(ms))" + (day == today ? "" : " on \(dayName(day))")
        }

        func normal(_ metric: HealthNormal.Metric) -> HealthNormal? { normals.first { $0.metric == metric } }

        /// Where a value stands against your usual range; nil without either.
        func standing(_ metric: HealthNormal.Metric, _ value: Int?) -> HealthNormal.Status? {
            guard let value else { return nil }
            return normal(metric)?.standing(Double(value))
        }

        /// All of the day's steps are in.
        func isOver(_ day: HealthStore.DayPoint) -> Bool { day.day != openDay }

        init(_ store: HealthStore, now: Date) {
            let todayKey = store.dayKey(now)
            today = todayKey
            yesterday = store.dayKey(daysBack: 1, from: now)
            weekAgo = store.dayKey(daysBack: 7, from: now)
            let start = store.dayKey(daysBack: HealthAdvisor.normalDays, from: now)
            let allNights = store.sleepNights(now: now).filter(\.isNight)
            nights = allNights
            let last = allNights.last { $0.day == todayKey }
            lastNight = last
            let points = store.recentDays(now: now, count: HealthAdvisor.normalDays + 1)
            let past = Array(points.dropLast())
            pastDays = past
            let open = store.openDay(now: now)
            openDay = open
            let stepsNow = points.last?.steps ?? 0
            stepsToday = stepsNow
            let restingNow = store.restingHeart(todayKey)
            restingToday = restingNow
            restingIsEarly = restingNow != nil && store.restDays()[todayKey] == nil
            latestHeart = store.latestHeart(now: now)
            stress = store.stressReadings(now: now, days: 30)
            spo2 = store.spo2Readings(now: now, days: 30)
            let zone = store.timeZone ?? .autoupdatingCurrent
            let time = HealthAdvisor.timeFormat(zone)
            clock = { store.clockDate(ms: $0).formatted(time) }
            let localDay: (Int64) -> String = { store.dayKey(Date(timeIntervalSince1970: TimeInterval($0) / 1000)) }
            dayOf = localDay
            dayName = { key in
                guard let date = store.date(ofDay: key) else { return key }
                let format = DateFormatter()
                format.dateFormat = "EEEE d MMMM"
                format.timeZone = zone
                return format.string(from: date)
            }

            // Today's steps run up to the last sync, or up to the newest minute with steps when a sync still running,
            // or one that broke off, brought more.
            let nowMs = HealthStore.ms(now)
            let newest = store.span(ofDay: todayKey).flatMap { day in
                store.activityBuckets(from: day.start, to: nowMs, bucket: HealthStore.minute).last?.end
            }
            let known = store.lastSync != nil || newest != nil
            knowsToday = known
            let synced = store.lastSync.map(HealthStore.ms) ?? nowMs
            let upTo = min(nowMs, max(synced, newest ?? synced))
            let isFresh = known && nowMs - upTo < HealthAdvisor.freshSteps && localDay(upTo) == todayKey
            stepsAsOf = isFresh ? nil : upTo

            var normals: [HealthNormal] = []
            let earlier = allNights.filter { $0.day >= start && $0.day < todayKey }
            if let n = HealthAdvisor.normal(earlier.map { Double($0.minutes) }, minWidth: 40) {
                normals.append(HealthNormal(metric: .sleep, latest: last.map { Double($0.minutes) },
                                            latestLabel: "last night", typical: n.typical, low: max(0, n.low),
                                            high: n.high, days: earlier.count, typicalByNow: nil))
            }
            let staged = earlier.compactMap { $0.stages }.filter { $0.asleep > 0 }
            if let n = HealthAdvisor.normal(staged.map { Double($0.deep) }, minWidth: 15) {
                normals.append(HealthNormal(metric: .deepSleep, latest: last?.stages.map { Double($0.deep) },
                                            latestLabel: "last night", typical: n.typical, low: max(0, n.low),
                                            high: n.high, days: staged.count, typicalByNow: nil))
            }
            let stepDays = past.filter { $0.hasData && $0.day != open }
            if let n = HealthAdvisor.normal(stepDays.map { Double($0.steps) }, minWidth: 1_000) {
                // What you usually have by now: the middle of past days' steps up to the minute today's run up to.
                let moment = Date(timeIntervalSince1970: TimeInterval(upTo) / 1000)
                let byNow = isFresh ? store.steps(on: stepDays.map(\.day), upTo: moment).values.map(Double.init) : []
                let usual = HealthAdvisor.normal(byNow, minWidth: 0)?.typical ?? 0
                normals.append(HealthNormal(metric: .steps, latest: Double(stepsNow), latestLabel: "so far today",
                                            typical: n.typical, low: max(0, n.low), high: n.high, days: stepDays.count,
                                            typicalByNow: usual >= HealthAdvisor.minStepsByNow ? usual : nil))
            }
            daysOfData = Set(stepDays.map(\.day) + earlier.map(\.day)).count
            let restingDays = past.compactMap { store.restingHeart($0.day) }.map(Double.init)
            if let n = HealthAdvisor.normal(restingDays, minWidth: 4) {
                normals.append(HealthNormal(metric: .restingHeart, latest: restingNow.map(Double.init),
                                            latestLabel: "today", typical: n.typical, low: n.low, high: n.high,
                                            days: restingDays.count, typicalByNow: nil))
            }
            self.normals = normals
            days = [.sleep: earlier.count, .deepSleep: staged.count, .steps: stepDays.count, .restingHeart: restingDays.count]
        }
    }
}
