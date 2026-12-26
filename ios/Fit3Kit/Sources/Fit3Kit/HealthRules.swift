// Tether for iPhone. Rules behind what Today and the health screens count and say, apart from the screens so they can
// be checked: the average of a week's steps, what a day's sleep is called, each sleep stage's share, what a night can't
// tell and why, and from when on the pace of the day means anything.
import Foundation

public enum HealthRules {
    // MARK: Steps

    /// Steps a day. `days` run oldest first and end with today; nil is a day the band counted nothing on. Today isn't
    /// over, so it counts only while it's the only day, or every morning would look like a drop. The weekly report
    /// averages the same way.
    public static func averageSteps(_ days: [Int?]) -> Int? {
        let over = days.dropLast().compactMap { $0 }
        return WeekReport.average(over.isEmpty ? days.compactMap { $0 } : over)
    }

    /// With fewer usual steps than this by now, a walk to the bathroom would decide whether you're behind or ahead.
    static let minUsualByNow = 100.0

    /// The steps you usually have by this time of day; nil while they are too few to compare today with.
    public static func usualByNow(_ normal: HealthNormal) -> Double? {
        normal.typicalByNow.flatMap { $0 >= minUsualByNow ? $0 : nil }
    }

    // MARK: Sleep

    /// What a day's sleep is called: "Last night" for the night that ended today, and its `date` ("Thu 24 Dec") for an
    /// older one. On a day without a night it's "Nap today", "Nap yesterday" or "Nap on Thu 24 Dec". Days are
    /// "YYYY-MM-DD".
    public static func sleepTitle(day: String, isNight: Bool, today: String, date: String) -> String {
        if isNight { return day == today ? "Last night" : date }
        if day == today { return "Nap today" }
        return day == dayBefore(today) ? "Nap yesterday" : "Nap on \(date)"
    }

    /// The night's name in a sentence about it: "Last night: 7 h 5 min."
    public static func nightName(day: String, today: String) -> String { day == today ? "Last night" : "This night" }

    /// The day before a day, both "YYYY-MM-DD".
    static func dayBefore(_ day: String) -> String? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let calendar = LocalTime.calendar(TimeZone(secondsFromGMT: 0) ?? .current)
        guard parts.count == 3 else { return nil }
        let noon = DateComponents(year: parts[0], month: parts[1], day: parts[2] - 1, hour: 12)
        return calendar.date(from: noon).map { HealthStore.dayKey($0, calendar) }
    }

    /// How often you woke up. Nil when nothing tells: the sleep has no stages, and the band recorded it in one piece.
    public static func awakenings(_ night: HealthStore.SleepNight) -> Int? {
        night.awakeMinutes == nil ? nil : night.awakenings
    }

    /// The time spent in one stage.
    public struct StageShare: Equatable, Sendable {
        /// The band's code for the stage (`HealthCodec.SleepStageKind`).
        public let kind: Int
        public let minutes: Int
        /// Its share of the time asleep: whole percents that add up to 100. Nil for the time awake, which isn't sleep.
        public let percent: Int?
    }

    /// Deep, light and REM sleep and the time awake, in that order; empty without stages.
    public static func stageShares(_ night: HealthStore.SleepNight) -> [StageShare] {
        typealias Kind = HealthCodec.SleepStageKind
        guard let stages = night.stages, stages.asleep + stages.awake > 0 else { return [] }
        // Deep, REM, light, as Ask shares them out: of two stages that lost as much to rounding, the first gets the
        // point left over, so this order decides.
        let percents = SleepInsights.percents([stages.deep, stages.rem, stages.light])
        return [StageShare(kind: Kind.deep, minutes: stages.deep, percent: percents[0]),
                StageShare(kind: Kind.light, minutes: stages.light, percent: percents[2]),
                StageShare(kind: Kind.rem, minutes: stages.rem, percent: percents[1]),
                StageShare(kind: Kind.awake, minutes: stages.awake, percent: nil)]
    }

    /// The line under a sleep's numbers: what its efficiency means, and that the stages are an estimate or why there
    /// are none.
    public static func sleepNote(_ night: HealthStore.SleepNight) -> String? {
        var lines: [String] = []
        if night.efficiency != nil { lines.append("Efficiency is how much of your time in bed you were asleep.") }
        if night.stages == nil {
            let missing = "the stages of this \(night.isNight ? "night" : "nap")"
                + (awakenings(night) == nil ? " or when you were awake" : "")
            lines.append("Tether can't tell \(missing): the band's minute-by-minute record of it is missing or has too "
                         + "few readings.")
        } else if night.estimated {
            lines.append("It and the stages are Tether's estimate, so they won't match your band's screen minute for "
                         + "minute.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    // MARK: Syncing

    /// How a sync ended (`HealthSync.onStatus`), for a screen that syncs when it's pulled down and has no Sync button:
    /// "Tap Sync to try again." becomes "Pull down to try again."
    public static func pullDown(_ text: String) -> String {
        text.replacingOccurrences(of: "Tap Sync", with: "Pull down")
    }
}
