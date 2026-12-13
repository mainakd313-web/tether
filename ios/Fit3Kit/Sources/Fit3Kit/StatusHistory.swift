import Foundation

/// The health status of one day, for the history under the ring.
public struct HealthStatusDay: Equatable, Identifiable, Sendable {
    /// "YYYY-MM-DD", in the store's time zone.
    public let day: String
    /// Noon of the day, for charts and labels.
    public let date: Date
    /// 0 to 100; nil when the day had nothing to score.
    public let score: Int?
    public let isToday: Bool

    public var id: String { day }
    public var level: HealthStatus.Level? { score.map(HealthStatus.Level.init(score:)) }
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

    /// The day with the highest score; the latest of them when several share it.
    public var best: HealthStatusDay? {
        var best: (day: HealthStatusDay, score: Int)?
        for day in days {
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
        var nightOf: [String: HealthStore.SleepNight] = [:]
        for night in store.sleepNights() { nightOf[night.day] = night }
        let resting = points.map { store.heartDay($0.day).resting }
        var out: [HealthStatusDay] = []
        for index in (points.count - count)..<points.count {
            let point = points[index]
            var sleep: Int?
            if let night = nightOf[point.day], night.minutes > 0 {
                sleep = sleepScore(minutes: night.minutes, goal: goals.sleepMinutes)
            }
            var activity: Int?
            if index > 0, points[index - 1].hasData {
                activity = stepsScore(steps: points[index - 1].steps, goal: goals.steps)
            }
            var heart: Int?
            if let rest = resting[index] {
                let before = resting[max(0, index - normalDays)..<index].compactMap { $0 }.map(Double.init)
                if let usual = normal(before, minWidth: 4) {
                    heart = heartScore(resting: rest, usual: Int(usual.typical.rounded()))
                }
            }
            out.append(HealthStatusDay(day: point.day, date: store.date(ofDay: point.day) ?? now,
                                       score: combined(sleep: sleep, activity: activity, heart: heart),
                                       isToday: index == points.count - 1))
        }
        return HealthStatusHistory(days: out)
    }
}
