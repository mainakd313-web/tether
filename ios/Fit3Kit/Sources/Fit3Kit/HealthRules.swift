// Tether for iPhone. Rules behind what Today and the health screens count and say, apart from the screens so they can
// be checked: the average of a week's steps, what a day's sleep is called, each sleep stage's share, what a night can't
// tell and why, from when on the pace of the day means anything, and which days a chart of readings spans.
import Foundation

public enum HealthRules {
    // MARK: Steps

    /// Steps a day. `days` run oldest first and end with today; nil is a day the band counted nothing on. Today isn't
    /// over, nor is the day at `open`, whose rest is still on the band (`HealthStore.openDay`): they count only while
    /// there is no other day, or every morning would look like a drop. The weekly report averages the same way.
    public static func averageSteps(_ days: [Int?], open: Int? = nil) -> Int? {
        let over = days.indices.dropLast().filter { $0 != open }.compactMap { days[$0] }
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

    /// The time spent in one stage, or awake.
    public struct StageShare: Equatable, Sendable {
        /// The band's code for the stage (`HealthCodec.SleepStageKind`).
        public let kind: Int
        public let minutes: Int
        /// Its share of the time asleep: whole percents that add up to 100. Nil for the time awake, which isn't sleep.
        public let percent: Int?
    }

    /// Deep, light and REM sleep and the time awake, in that order; empty without stages. The gap between two parts of
    /// a night is time awake too, as it is in the night's efficiency and in its list of wake-ups.
    public static func stageShares(_ night: HealthStore.SleepNight) -> [StageShare] {
        typealias Kind = HealthCodec.SleepStageKind
        guard let stages = night.stages, stages.asleep + stages.awake > 0 else { return [] }
        let shares = SleepInsights.shares(stages)
        return [StageShare(kind: Kind.deep, minutes: stages.deep, percent: shares.deep),
                StageShare(kind: Kind.light, minutes: stages.light, percent: shares.light),
                StageShare(kind: Kind.rem, minutes: stages.rem, percent: shares.rem),
                StageShare(kind: Kind.awake, minutes: night.awakeMinutes ?? stages.awake, percent: nil)]
    }

    /// The line under a sleep's numbers: what its efficiency means, and that the stages are an estimate or why there
    /// are none. The band counts a night it sends no stages for as asleep from end to end, so there the efficiency is
    /// lower than the time asleep and the time in bed would give.
    public static func sleepNote(_ night: HealthStore.SleepNight) -> String? {
        if night.estimated, night.efficiency != nil, let awake = night.stages?.awake, awake > 0 {
            return "Time asleep is what your band counted. Tether estimates that you were awake for "
                + "\(SleepInsights.minutes(awake)) of it, so the efficiency is lower. It and the stages won't match your "
                + "band's screen minute for minute."
        }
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

    // MARK: Heart rate

    /// The line under a day's heart rate: what its resting heart rate is, or what one takes.
    public static func restingNote(_ day: HealthStore.HeartDay) -> String {
        switch (day.resting, day.hasNight) {
        case (nil, false): return "Resting heart rate needs a night with your band."
        case (nil, true): return "Resting heart rate needs a night of 3 hours or more with heart rate readings."
        case (_, true): return "Resting is your lowest 10-minute average while you slept."
        case (_, false):
            return "Resting is your lowest 10-minute average between 1 and 6 in the morning: Tether has no night from this "
                + "day."
        }
    }

    // MARK: Readings

    /// What the chart of the last `days` days spans, for readings taken at these times, in the order of the clock. It
    /// ends with the day and not at this moment: a chart names a day only when it shows that day to its end. After a
    /// flight the clock of a reading can lie a few hours outside these days, and the chart makes room for it.
    public static func chartSpan(_ times: [Date], days: Int, now: Date,
                                 _ calendar: Calendar) -> (start: Date, end: Date) {
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        let newest = max(now, times.last ?? now)
        return (min(start, times.first ?? start), calendar.dateInterval(of: .day, for: newest)?.end ?? newest)
    }

    // MARK: Syncing

    /// How a sync ended (`HealthSync.onStatus`), for a screen that syncs when it's pulled down and has no Sync button:
    /// "Tap Sync now to try again." becomes "Pull down to try again."
    public static func pullDown(_ text: String) -> String {
        text.replacingOccurrences(of: "Tap Sync now", with: "Pull down")
    }
}
