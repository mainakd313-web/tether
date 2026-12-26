import Foundation

/// The health status of one day, for the history under the ring.
public struct HealthStatusDay: Equatable, Identifiable, Sendable {
    /// "YYYY-MM-DD", in the store's time zone.
    public let day: String
    /// Noon of the day, for charts and labels.
    public let date: Date
    /// 0 to 100; nil when the day had nothing to score.
    public let score: Int?
    /// What the score comes from, in the order of `HealthStatus.Part`.
    public let parts: [HealthStatus.Part]
    public let isToday: Bool

    public var id: String { day }
    public var level: HealthStatus.Level? { score.map(HealthStatus.Level.init(score:)) }
    /// Sleep, steps and resting heart rate were all scored.
    public var isWhole: Bool { parts.count == HealthStatus.Part.allCases.count }

    /// "without sleep", "steps only": what a score that isn't whole comes from; nil for a whole one, or without a score.
    public var basis: String? {
        func name(_ part: HealthStatus.Part) -> String {
            switch part {
            case .sleep: return "sleep"
            case .activity: return "steps"
            case .heart: return "heart rate"
            }
        }
        if parts.count == 1 { return name(parts[0]) + " only" }
        let missing = HealthStatus.Part.allCases.filter { !parts.contains($0) }
        return missing.count == 1 ? "without " + name(missing[0]) : nil
    }
}

/// The health status of each of the last 30 days, oldest first and today last. Each past day is scored the
/// way the ring scores today: the night that ended that day against the sleep goal, the steps of the day
/// before against the step goal, and that day's resting heart rate against your normal of the 4 weeks before
/// it. Written by Tether's rules from the band's numbers.
public struct HealthStatusHistory: Equatable, Sendable {
    /// How many days the history covers.
    public static let span = 30

    public let days: [HealthStatusDay]

    public var scored: [HealthStatusDay] { days.filter { $0.score != nil } }

    /// The average of the days with a score, rounded; nil without any.
    public var average: Int? {
        let scores = days.compactMap { $0.score }
        guard !scores.isEmpty else { return nil }
        return Int((Double(scores.reduce(0, +)) / Double(scores.count)).rounded())
    }

    /// The day with the highest score; the latest of them when several share it. A day scored on its steps alone easily
    /// gets 100, so the best is one with all three parts, as long as there is one.
    public var best: HealthStatusDay? {
        var best: (day: HealthStatusDay, score: Int)?
        let whole = days.filter(\.isWhole)
        for day in whole.isEmpty ? days : whole {
            guard let score = day.score, score >= (best?.score ?? Int.min) else { continue }
            best = (day, score)
        }
        return best?.day
    }

    /// How many days reached `level`.
    public func count(_ level: HealthStatus.Level) -> Int { days.filter { $0.level == level }.count }

    /// "Great on 9 days, good on 12, fair on 5 and low on 1", from the highest level down, leaving out the
    /// levels no day reached; nil without a scored day.
    public var levelsText: String? {
        let levels: [HealthStatus.Level] = [.great, .good, .fair, .low]
        var parts: [String] = []
        for level in levels {
            let n = count(level)
            guard n > 0 else { continue }
            let name = level.name.lowercased()
            parts.append(parts.isEmpty ? "\(level.name) on \(n) \(n == 1 ? "day" : "days")" : "\(name) on \(n)")
        }
        guard let last = parts.popLast() else { return nil }
        return parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last
    }

    public init(days: [HealthStatusDay]) {
        self.days = days
    }
}

extension HealthAdvisor {
    /// The health status of each of the last `days` days, oldest first and today last. Today's score is the
    /// ring's own.
    public static func statusHistory(_ store: HealthStore, now: Date, days: Int = HealthStatusHistory.span,
                                     goals: HealthGoals = HealthGoals()) -> HealthStatusHistory {
        let count = max(days, 1)
        // The days shown, and the 4 weeks before the first of them for its normal.
        let points = store.recentDays(now: now, count: count + normalDays)
        let nights = store.restDays(), open = store.openDay(now: now)
        let resting = points.map { store.restingHeart($0.day) }
        var out: [HealthStatusDay] = []
        for index in (points.count - count)..<points.count {
            let point = points[index]
            var sleep: Int?
            if let night = nights[point.day], night.minutes > 0 {
                sleep = sleepScore(minutes: night.minutes, goal: goals.sleepMinutes)
            }
            var activity: Int?
            // As on the ring: the day the band last synced on counts once it's all in, or once it's at the goal.
            if index > 0, points[index - 1].hasData,
               points[index - 1].day != open || points[index - 1].steps >= max(goals.steps, 1) {
                activity = stepsScore(steps: points[index - 1].steps, goal: goals.steps)
            }
            var heart: Int?
            if let rest = resting[index] {
                let before = resting[max(0, index - normalDays)..<index].compactMap { $0 }.map(Double.init)
                if let usual = normal(before, minWidth: 4) {
                    heart = heartScore(resting: rest, usual: Int(usual.typical.rounded()))
                }
            }
            let scored: [(part: HealthStatus.Part, score: Int?)] = [(.sleep, sleep), (.activity, activity), (.heart, heart)]
            out.append(HealthStatusDay(day: point.day, date: store.date(ofDay: point.day) ?? now,
                                       score: combined(sleep: sleep, activity: activity, heart: heart),
                                       parts: scored.filter { $0.score != nil }.map(\.part),
                                       isToday: index == points.count - 1))
        }
        return HealthStatusHistory(days: out)
    }
}
