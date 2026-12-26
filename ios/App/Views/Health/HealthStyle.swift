// Colours and words the Today cards and the health screens share: sleep stage colours, the colour of a
// reading's level, bar gradients and the plain sentences that go with readings (ios/DESIGN.md, "Health
// words").
import Fit3Kit
import SwiftUI

extension SleepStage {
    var color: Color {
        switch self {
        case .awake: return Palette.sleepAwake
        case .rem: return Palette.sleepREM
        case .light: return Palette.sleepLight
        case .deep: return Palette.sleepDeep
        }
    }
}

extension HeartLevel {
    var tint: Color { self == .typical ? Palette.accent : .orange }
}

extension OxygenLevel {
    var tint: Color {
        switch self {
        case .typical: return Palette.accent
        case .lower: return .orange
        case .low: return .red
        }
    }
}

extension StressLevel {
    var tint: Color {
        switch self {
        case .low: return Palette.accent
        case .medium: return Palette.stress
        case .high: return .red
        }
    }
}

enum HealthStyle {
    /// Bars glow from their top: the metric's light colour fading into its main one.
    static let stepsBars = LinearGradient(colors: [Palette.stepsGlow, Palette.steps], startPoint: .top, endPoint: .bottom)
    static let heartBars = LinearGradient(colors: [Palette.heartGlow, Palette.heart], startPoint: .top, endPoint: .bottom)

    /// Sleep chart colours, in the order of `sleepLabels`.
    static let sleepLabels = ["Deep", "Light", "REM", "Awake", "Asleep"]
    static let sleepColors = [Palette.sleepDeep, Palette.sleepLight, Palette.sleepREM, Palette.sleepAwake, Palette.sleep]
    /// Hypnogram rows, top to bottom.
    static let stageRows = SleepStage.allCases.map { $0.name }
}

enum HealthWords {
    /// Two days without a new reading: time to measure again.
    static func isStale(_ date: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(date) > 2 * 86_400
    }

    /// "Measured 5 minutes ago"; an old reading also says what to do: "Measured on 21 Nov. Measure on your band for a
    /// new reading."
    static func measured(_ latest: VitalLatest, now: Date = Date()) -> String {
        let text = "Measured " + Format.when(latest.at, clock: latest.clock, now: now)
        return isStale(latest.at, now: now) ? text + ". Measure on your band for a new reading." : text
    }

    /// "11:42 PM – 7:10 AM".
    static func span(_ start: Date, _ end: Date) -> String {
        "\(Format.clock(start)) – \(Format.clock(end))"
    }

    /// "Slept through", "Woke up once", "Woke up 3 times".
    static func wakeUps(_ count: Int) -> String {
        switch count {
        case 0: return "Slept through"
        case 1: return "Woke up once"
        default: return "Woke up \(count) times"
        }
    }

    /// "Last night", or the day an older night ended: "Thu 11 Dec". A nap on a day without a night: "Nap today".
    static func nightTitle(_ night: SleepNightDetail, today: String) -> String {
        HealthRules.sleepTitle(day: night.day, isNight: night.isNight, today: today,
                               date: Format.day(night.end))
    }

    /// "Nap 4:40 PM – 6:10 PM, 1 h 30 min".
    static func nap(_ nap: SleepNap) -> String {
        "Nap \(span(nap.start, nap.end)), \(Format.minutes(nap.minutes))"
    }

    /// "8 h 45 min asleep today, with your nap.", for a day with more than its night. A day without a night:
    /// "1 h 40 min asleep today, in 2 naps."
    static func allDay(_ night: SleepNightDetail, today: String) -> String {
        let asleep = Format.minutes(night.totalMinutes) + " asleep " + (night.day == today ? "today" : "that day")
        guard night.isNight else { return asleep + ", in \(night.naps.count + 1) naps." }
        return asleep + ", with " + (night.naps.count == 1 ? "your nap." : "your \(night.naps.count) naps.")
    }

    /// "2 PM", for an hour of the day, or "14:00" where the iPhone counts to 24: "14" alone could be any number.
    static func hour(_ date: Date) -> String {
        let hour = date.formatted(.dateTime.hour())
        return hour.contains(where: \.isLetter) ? hour : Format.clock(date)
    }

    /// "today", "yesterday" or "on Mon 9 Dec", to end a sentence with.
    static func dayPhrase(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        return "on " + Format.dayTitle(date)
    }

    /// "7 hours, 20 minutes": a length of time for VoiceOver, which reads "h" and "min" poorly.
    static func spokenMinutes(_ total: Int) -> String {
        Duration.seconds(total * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    /// "94 to 99%", "58 to 112 bpm", or one value when they are the same.
    static func spread(_ low: Int, _ high: Int, unit: String) -> String {
        low == high ? "\(low)\(unit)" : "\(low) to \(high)\(unit)"
    }
}
