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
    /// For steps today: what you usually have by this time of day.
    public let typicalByNow: Double?

    public var id: String { metric.rawValue }

    /// The latest value against the range (for steps today, against what's usual by now).
    public var status: Status? {
        guard let latest else { return nil }
        if metric == .steps {
            guard let typicalByNow, typicalByNow > 0 else { return nil }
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
        brief.status = status(facts, goals: goals)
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

    static func status(_ f: Facts, goals: HealthGoals) -> HealthStatus {
        let sleepGoal = max(goals.sleepMinutes, 1)
        let stepGoal = max(goals.steps, 1)
        var items: [HealthStatus.Item] = []

        if let night = f.lastNight, night.minutes > 0 {
            let share = Double(night.minutes) / Double(sleepGoal)
            items.append(HealthStatus.Item(part: .sleep, score: sleepScore(minutes: night.minutes, goal: sleepGoal),
                                           value: minutes(night.minutes),
                                           detail: "Last night, \(percent(share)) of your \(goalText(sleepGoal)) goal"))
        } else {
            items.append(HealthStatus.Item(part: .sleep, score: nil, value: nil,
                                           detail: "Wear your band to bed and sync in the morning."))
        }

        if let day = f.pastDays.last, day.day == f.yesterday, day.hasData {
            let share = Double(day.steps) / Double(stepGoal)
            items.append(HealthStatus.Item(part: .activity, score: stepsScore(steps: day.steps, goal: stepGoal),
                                           value: "\(grouped(day.steps)) steps",
                                           detail: "Yesterday, \(percent(share)) of your \(grouped(stepGoal)) step goal"))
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
                                               detail: "Counts once Tether knows your normal, after \(minNormalDays) days."))
            }
        } else {
            items.append(HealthStatus.Item(part: .heart, score: nil, value: nil,
                                           detail: "Wear your band to bed to measure it."))
        }

        var status = HealthStatus()
        status.items = items
        func part(_ part: HealthStatus.Part) -> Int? { items.first { $0.part == part }?.score }
        status.score = combined(sleep: part(.sleep), activity: part(.activity), heart: part(.heart))
        status.headline = headline(items, score: status.score, goals: goals)
        return status
    }

    /// The weakest part leads; with nothing weak, a line for the day.
    static func headline(_ items: [HealthStatus.Item], score: Int?, goals: HealthGoals) -> String {
        guard let score else {
            return "Wear your band through the day and to bed, and your health status shows here."
        }
        var weakest: (part: HealthStatus.Part, score: Int)?
        for item in items {
            guard let s = item.score else { continue }
            if weakest == nil || s < weakest!.score { weakest = (item.part, s) }
        }
        if let weakest, weakest.score < 70 {
            switch weakest.part {
            case .sleep:
                return "Short sleep is pulling your status down. Aim for \(goalText(goals.sleepMinutes)) tonight."
            case .activity:
                return "Yesterday was quieter than your step goal. Try to fit in a walk today."
            case .heart:
                return "Your resting heart rate is up, so take it easier today. If it stays up or you feel unwell, "
                    + "talk to a doctor."
            }
        }
        return score >= 80 ? "Everything Tether measured looks on track." : "A steady day: nothing stands out."
    }

    /// A share of a goal as 0 to 100.
    static func score(_ share: Double) -> Int {
        Int((min(max(share, 0), 1) * 100).rounded())
    }

    /// "63%".
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// "8 h", "7 h 30 min".
    static func goalText(_ total: Int) -> String {
        total >= 60 && total % 60 == 0 ? "\(total / 60) h" : minutes(total)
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
            var line = "\(grouped(f.stepsToday)) steps so far today"
            if let usual = f.normal(.steps)?.typicalByNow, usual >= 100 {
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
            let recent = f.nights.suffix(3)
            if recent.count == 3, recent.allSatisfy({ Double($0.minutes) < normal.low }),
               let last = recent.last, last.day >= f.yesterday {
                out.append("You've slept less than usual three nights running: under \(minutes(Int(normal.low))) "
                           + "each night, where you normally get \(minutes(Int(normal.typical))).")
            }
        }
        if let normal = f.normal(.steps) {
            let lastThree = f.pastDays.suffix(3)
            if lastThree.count == 3, lastThree.allSatisfy({ $0.hasData && Double($0.steps) < normal.low }) {
                out.append("You've walked less than usual for three days: under \(grouped(Int(normal.low))) steps a day, "
                           + "where \(grouped(Int(normal.typical))) is normal for you.")
            }
        }
        return out
    }

    // MARK: Questions

    /// An answer to a plain question about your health, from the band's numbers.
    public static func answer(_ question: String, store: HealthStore, now: Date) -> String {
        let f = Facts(store, now: now)
        let q = " " + String(question.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) + " "
        func has(_ words: String...) -> Bool { words.contains { q.contains(" \($0)") } }
        let week = has("week", "7 days", "seven days", "lately", "recently")

        if has("normal", "usual", "typical", "baseline") && !has("sleep", "step", "heart", "pulse", "deep") {
            return normalsAnswer(f)
        }
        if has("deep", "rem ", "stage", "light sleep") { return stagesAnswer(f, rem: has("rem ")) }
        if has("sleep", "slept", "night", "bed", "tired", "rest ") && !has("heart", "pulse") { return sleepAnswer(f, week: week) }
        if has("step", "walk", "active", "move", "moving", "exercise", "steps") { return stepsAnswer(f, week: week) }
        if has("heart", "pulse", "bpm", "resting") { return heartAnswer(f) }
        if has("stress", "anxious", "calm") { return readingsAnswer(f.stress, name: "stress", unit: "", days: 30) }
        if has("oxygen", "spo2", "o2", "saturation") { return readingsAnswer(f.spo2, name: "blood oxygen", unit: "%", days: 30) }
        return "I can answer questions about your sleep, sleep stages, steps, heart rate, stress and blood oxygen, "
            + "from what your band measured. Try: \"How did I sleep last night?\" or \"What's normal for me?\""
    }

    static func sleepAnswer(_ f: Facts, week: Bool) -> String {
        guard let night = f.lastNight ?? f.nights.last else {
            return "Your band hasn't sent a night's sleep yet. Wear it tonight and Tether will have it in the morning."
        }
        var parts: [String] = []
        if week {
            let recent = f.nights.filter { $0.day > f.weekAgo }
            if !recent.isEmpty {
                let average = recent.reduce(0) { $0 + $1.minutes } / recent.count
                parts.append("Over the last week you slept \(minutes(average)) a night on average, across \(recent.count) "
                             + (recent.count == 1 ? "night." : "nights."))
            }
        }
        let when = night.day == f.today ? "Last night" : "On your last recorded night"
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

    static func stagesAnswer(_ f: Facts, rem: Bool) -> String {
        let staged = f.nights.filter { ($0.stages?.asleep ?? 0) > 0 }
        guard let last = staged.last, let stages = last.stages else {
            return "There are no sleep stages yet. Tether works them out from your band's minute-by-minute sleep "
                + "record, which comes with each night."
        }
        let value = rem ? stages.rem : stages.deep
        let name = rem ? "REM sleep" : "deep sleep"
        let share = Int((Double(value) * 100 / Double(stages.asleep)).rounded())
        var parts = ["On your last night with stages you got \(minutes(value)) of \(name), \(share)% of your sleep"
                     + (rem ? " (20 to 25% is usual for adults)." : " (13 to 23% is usual for adults).")]
        if staged.count >= 3 {
            let values = staged.suffix(7).map { rem ? ($0.stages?.rem ?? 0) : ($0.stages?.deep ?? 0) }
            parts.append("Over your last \(values.count) nights with stages it averaged \(minutes(values.reduce(0, +) / values.count)).")
        }
        if staged.contains(where: { $0.estimated }) {
            parts.append("These are Tether's estimates from your heart and movement readings, so take them as a rough guide.")
        }
        return parts.joined(separator: " ")
    }

    static func stepsAnswer(_ f: Facts, week: Bool) -> String {
        var parts = ["You've taken \(grouped(f.stepsToday)) steps so far today."]
        if let usual = f.normal(.steps)?.typicalByNow, usual >= 100 {
            parts.append("By this time of day you usually have about \(grouped(Int(usual.rounded()))).")
        }
        let days = f.pastDays.filter { $0.hasData }
        let thisWeek = days.suffix(7)
        let lastWeek = days.dropLast(7).suffix(7)
        if !thisWeek.isEmpty {
            let average = thisWeek.reduce(0) { $0 + $1.steps } / thisWeek.count
            var line = "Over the last \(thisWeek.count) days you averaged \(grouped(average)) steps a day"
            if week, !lastWeek.isEmpty {
                let before = lastWeek.reduce(0) { $0 + $1.steps } / lastWeek.count
                let change = before > 0 ? Int((Double(average - before) * 100 / Double(before)).rounded()) : 0
                line += change == 0 ? ", the same as the week before" : ", \(abs(change))% \(change > 0 ? "more" : "fewer") than the week before (\(grouped(before)))"
            }
            parts.append(line + ".")
        }
        if let best = days.suffix(28).max(by: { $0.steps < $1.steps }), best.steps > 0 {
            parts.append("Your best day in the last 4 weeks was \(f.dayName(best.day)), with \(grouped(best.steps)).")
        }
        return parts.joined(separator: " ")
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
            parts.append("The latest reading was \(latest.value) bpm at \(f.clock(latest.at)).")
        }
        if parts.isEmpty { return "Your band hasn't sent heart rate readings yet." }
        parts.append("Resting heart rate here is the lowest 10-minute average while you slept.")
        return parts.joined(separator: " ")
    }

    static func readingsAnswer(_ readings: [HealthStore.Reading], name: String, unit: String, days: Int) -> String {
        guard let latest = readings.last else {
            return "Your band hasn't measured your \(name) in the last \(days) days. You can measure it on the band, "
                + "or switch on all-day measuring in the band's settings."
        }
        let values = readings.map(\.value)
        let average = Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        return "Your band measured your \(name) \(values.count) \(values.count == 1 ? "time" : "times") in the last \(days) days. "
            + "The latest was \(latest.value)\(unit); the average was \(average)\(unit), from \(values.min() ?? 0)\(unit) to \(values.max() ?? 0)\(unit)."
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

    /// "1 h 5 min", "45 min".
    static func minutes(_ total: Int) -> String {
        total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }

    /// 12,480.
    static func grouped(_ n: Int) -> String {
        let digits = String(abs(n))
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return (n < 0 ? "-" : "") + out
    }

    /// The middle value, and the range between the 10th and 90th percentiles, widened to `minWidth` around
    /// the middle so a very steady number doesn't flag every small change.
    static func normal(_ values: [Double], minWidth: Double) -> (typical: Double, low: Double, high: Double)? {
        guard values.count >= minNormalDays else { return nil }
        let sorted = values.sorted()
        func at(_ p: Double) -> Double {
            let x = p * Double(sorted.count - 1)
            let i = Int(x.rounded(.down)), j = min(i + 1, sorted.count - 1)
            return sorted[i] + (sorted[j] - sorted[i]) * (x - Double(i))
        }
        let typical = at(0.5)
        return (typical, min(at(0.1), typical - minWidth / 2), max(at(0.9), typical + minWidth / 2))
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
        let stepsToday: Int
        let restingToday: Int?
        let latestHeart: HealthStore.Reading?
        let stress: [HealthStore.Reading]
        let spo2: [HealthStore.Reading]
        let normals: [HealthNormal]
        /// Past days in the window with steps or a night's sleep.
        let daysOfData: Int
        /// Past days or nights in the window with each of the numbers.
        let days: [HealthNormal.Metric: Int]
        let clock: (Int64) -> String
        let dayName: (String) -> String

        func normal(_ metric: HealthNormal.Metric) -> HealthNormal? { normals.first { $0.metric == metric } }

        init(_ store: HealthStore, now: Date) {
            let todayKey = store.dayKey(now)
            today = todayKey
            yesterday = store.dayKey(daysBack: 1, from: now)
            weekAgo = store.dayKey(daysBack: 7, from: now)
            let start = store.dayKey(daysBack: HealthAdvisor.normalDays, from: now)
            let allNights = store.sleepNights().filter(\.isNight)
            nights = allNights
            let last = allNights.last { $0.day == todayKey }
            lastNight = last
            let points = store.recentDays(now: now, count: HealthAdvisor.normalDays + 1)
            let past = Array(points.dropLast())
            pastDays = past
            let stepsNow = points.last?.steps ?? 0
            stepsToday = stepsNow
            let restingNow = store.restingHeart(todayKey)
            restingToday = restingNow
            latestHeart = store.heartRate
            stress = store.stressReadings(now: now, days: 30)
            spo2 = store.spo2Readings(now: now, days: 30)
            clock = { store.timeLabel(ms: $0) }
            dayName = { key in
                guard let date = store.date(ofDay: key) else { return key }
                let format = DateFormatter()
                format.dateFormat = "EEEE d MMMM"
                format.timeZone = store.timeZone ?? .autoupdatingCurrent
                return format.string(from: date)
            }

            var normals: [HealthNormal] = []
            let earlier = allNights.filter { $0.day >= start && $0.day < todayKey }
            if let n = HealthAdvisor.normal(earlier.map { Double($0.minutes) }, minWidth: 40) {
                normals.append(HealthNormal(metric: .sleep, latest: last.map { Double($0.minutes) },
                                            latestLabel: "last night", typical: n.typical, low: n.low, high: n.high,
                                            days: earlier.count, typicalByNow: nil))
            }
            let staged = earlier.compactMap { $0.stages }.filter { $0.asleep > 0 }
            if let n = HealthAdvisor.normal(staged.map { Double($0.deep) }, minWidth: 15) {
                normals.append(HealthNormal(metric: .deepSleep, latest: last?.stages.map { Double($0.deep) },
                                            latestLabel: "last night", typical: n.typical, low: n.low, high: n.high,
                                            days: staged.count, typicalByNow: nil))
            }
            let stepDays = past.filter { $0.hasData }
            if let n = HealthAdvisor.normal(stepDays.map { Double($0.steps) }, minWidth: 1_000) {
                // What you usually have by now: the middle of past days' steps up to this time of day.
                let hour = Calendar.current.dateComponents(in: store.timeZone ?? .autoupdatingCurrent, from: now).hour ?? 12
                let byNow = stepDays.compactMap { day -> Double? in
                    guard let hours = store.hourlySteps(day.day), hours.count >= hour else { return nil }
                    return Double(hours.prefix(hour).reduce(0, +))
                }
                let usual = byNow.count >= HealthAdvisor.minNormalDays ? HealthAdvisor.normal(byNow, minWidth: 0)?.typical : nil
                normals.append(HealthNormal(metric: .steps, latest: Double(stepsNow), latestLabel: "so far today",
                                            typical: n.typical, low: n.low, high: n.high, days: stepDays.count,
                                            typicalByNow: usual))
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
