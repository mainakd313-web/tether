import Foundation

/// Plain notes on a night's sleep stages: deep and REM sleep against the shares that are usual for
/// adults and against your own recent nights, and how long you lay awake. Written by these rules, not by
/// a model, from the band's stages or Tether's estimate of them (`SleepNight.estimated`).
public enum SleepInsights {
    /// Usual shares of time asleep for adults, in percent.
    static let usualDeep = 13...23
    static let usualREM = 20...25
    /// REM outside these shares gets a note saying it was short or long.
    static let noteREM = 15...30

    /// Notes for `night`, compared with the nights before it in `nights` that have stages too. Empty
    /// without stages.
    public static func notes(for night: HealthStore.SleepNight, nights: [HealthStore.SleepNight]) -> [String] {
        guard let stages = night.stages, stages.asleep > 0 else { return [] }
        var out: [String] = []
        let shares = shares(stages), deep = shares.deep, rem = shares.rem
        // Usual for adults, not for you: your own usual range stands on a card above these notes.
        let deepUsual = "\(usualDeep.lowerBound) to \(usualDeep.upperBound)%"
        let remUsual = "\(usualREM.lowerBound) to \(usualREM.upperBound)%"

        if deep < usualDeep.lowerBound {
            out.append("Deep sleep was short: \(minutes(stages.deep)), \(deep)% of your sleep, where \(deepUsual) is usual for adults. "
                       + "Deep sleep comes mostly in the first hours of the night, so a late or broken start cuts it.")
        } else if deep > usualDeep.upperBound {
            out.append("Plenty of deep sleep: \(minutes(stages.deep)), \(deep)% of your sleep, more than the \(deepUsual) that is usual for adults. "
                       + "The body makes up deep sleep after a short night or a hard day.")
        } else {
            out.append("Deep sleep: \(minutes(stages.deep)), \(deep)% of your sleep, within the \(deepUsual) that is usual for adults.")
        }

        if rem < noteREM.lowerBound {
            out.append("REM sleep was short: \(minutes(stages.rem)), \(rem)% of your sleep, where \(remUsual) is usual for adults. "
                       + "REM sleep grows longer toward morning, so waking early or a restless last hour cuts it most.")
        } else if rem > noteREM.upperBound {
            out.append("A lot of REM sleep: \(minutes(stages.rem)), \(rem)% of your sleep, more than the \(remUsual) that is usual for adults.")
        } else {
            out.append("REM sleep: \(minutes(stages.rem)), \(rem)% of your sleep, close to the \(remUsual) that is usual for adults.")
        }

        let inBed = max(night.inBedMinutes, 1), awake = night.awakeMinutes ?? 0
        if awake * 100 >= inBed * 15 {
            let line = "You lay awake or restless for \(minutes(awake)), \(share(awake, of: inBed))% of the night"
            let longest = night.wakes.map(\.minutes).max()
            out.append(line + (longest.map { "; the longest stretch was \(minutes($0))." } ?? "."))
        }

        let earlier = nights.filter { $0.day < night.day && ($0.stages?.asleep ?? 0) > 0 }.suffix(7)
        if earlier.count >= 3 {
            let average = Int((Double(earlier.reduce(0) { $0 + ($1.stages?.deep ?? 0) }) / Double(earlier.count)).rounded())
            let difference = stages.deep - average
            if abs(difference) >= 10 {
                out.append("That's \(minutes(abs(difference))) \(difference > 0 ? "more" : "less") deep sleep than your "
                           + "average of \(minutes(average)) over the \(earlier.count) nights before.")
            }
        }
        return out
    }

    /// Each part's share of all of them together, in whole percents that add up to 100: rounded down, and the points
    /// left over go to the parts that lost the most. All 0 when there is nothing to share.
    public static func percents(_ parts: [Int]) -> [Int] {
        let parts = parts.map { max(0, $0) }, whole = parts.reduce(0, +)
        guard whole > 0 else { return parts.map { _ in 0 } }
        var out = parts.map { $0 * 100 / whole }
        let byLoss = parts.indices.sorted { (parts[$0] * 100 % whole, $1) > (parts[$1] * 100 % whole, $0) }
        for index in byLoss.prefix(100 - out.reduce(0, +)) { out[index] += 1 }
        return out
    }

    /// Each stage's share of the time asleep, in whole percents that add up to 100. The Sleep screen, its notes and Ask
    /// all take them from here, so one night never shows two shares for the same stage. Of two stages that lost as
    /// much to rounding, the first gets the point left over.
    public static func shares(_ stages: HealthStore.StageMinutes) -> (deep: Int, rem: Int, light: Int) {
        let out = percents([stages.deep, stages.rem, stages.light])
        return (out[0], out[1], out[2])
    }

    static func share(_ part: Int, of whole: Int) -> Int {
        whole > 0 ? Int((Double(part) * 100 / Double(whole)).rounded()) : 0
    }

    /// "1 h 5 min", "2 h", "45 min": how Tether writes a length of time in every text.
    public static func minutes(_ total: Int) -> String {
        guard total >= 60 else { return "\(total) min" }
        return total % 60 == 0 ? "\(total / 60) h" : "\(total / 60) h \(total % 60) min"
    }
}
