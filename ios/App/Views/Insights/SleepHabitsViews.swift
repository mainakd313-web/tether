// Sleep habits: the Health tab's card and its screen. Your usual bedtime and wake-up over the last two weeks
// and how steady they are, each night drawn from falling asleep to waking, the sleep you owe your goal over
// the last week, your naps, and what short nights and the days after them looked like. All of it comes from
// SleepHabits in Fit3Kit and is worked out on the iPhone.
import Charts
import Fit3Kit
import SwiftUI

// MARK: - Words

enum HabitWords {
    /// Noon on a day in January: a night's times, in minutes after noon the day before, are drawn from it. No country
    /// changes its clocks on that night, so every time reads as the clock showed it; drawn from yesterday's noon, all
    /// of them would be an hour off on the day the clocks change.
    static func base() -> Date {
        let day = DateComponents(year: 2026, month: 1, day: 10, hour: 12)
        return Calendar(identifier: .gregorian).date(from: day) ?? Date()
    }

    /// The moment `minutes` after noon the day before, on the reference night from `base`.
    static func moment(_ minutes: Int, from base: Date) -> Date {
        base.addingTimeInterval(TimeInterval(minutes) * 60)
    }

    /// "11:20 PM", from minutes after noon the day before.
    static func clock(_ minutes: Int) -> String { Format.clock(moment(minutes, from: base())) }

    /// "Most nights 11:00 PM to 11:40 PM", or one time when they're all the same.
    static func range(_ usual: SleepHabits.Usual) -> String {
        let early = clock(usual.early), late = clock(usual.late)
        return early == late ? "Every night at about \(early)" : "Most nights \(early) to \(late)"
    }

    /// "Steady. Most nights 11:00 PM to 11:40 PM."
    static func detail(_ usual: SleepHabits.Usual) -> String {
        "\(usual.regularity.name). \(range(usual))."
    }

    /// "2 h short of your goal over the last 7 nights."
    static func balance(_ habits: SleepHabits) -> String? {
        habits.balanceText.map { WeekWords.sentence("\($0) \(habits.balanceSpan).") }
    }

    /// "1 nap in the last 2 weeks, 45 min asleep."
    static func naps(_ habits: SleepHabits) -> String? {
        guard habits.naps > 0 else { return nil }
        let count = habits.naps == 1 ? "1 nap" : "\(habits.naps) naps"
        return "\(count) in the last 2 weeks, \(Format.minutes(habits.napMinutes)) asleep."
    }
}

// MARK: - The Health tab's card

/// The sleep habits card: the usual bedtime and wake-up with how steady they are, the sleep owed this week
/// and the naps. It opens the habits screen.
struct SleepHabitsCard: View {
    let habits: SleepHabits

    var body: some View {
        Card(tint: Palette.sleep) {
            CardTitle(title: "Sleep habits", systemName: "moon.zzz.fill", tint: Palette.sleep, opens: true)
            VStack(spacing: 14) {
                if let bedtime = habits.bedtime, let wake = habits.wake {
                    HabitRow(systemName: "bed.double.fill", tint: Palette.sleep, title: "Bedtime",
                             value: HabitWords.clock(bedtime.typical), detail: HabitWords.detail(bedtime))
                    HabitRow(systemName: "sunrise.fill", tint: Palette.sleep, title: "Wake-up",
                             value: HabitWords.clock(wake.typical), detail: HabitWords.detail(wake))
                } else {
                    Text(habits.learning)
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let balance = habits.balance {
                    HabitRow(systemName: "hourglass", tint: Palette.sleep, title: "Sleep owed",
                             value: balance <= -15 ? Format.minutes(-balance) : "None",
                             detail: HabitWords.balance(habits))
                }
            }
            if let naps = HabitWords.naps(habits) {
                Text(naps)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One habit: its icon, its name and value, and a line about it.
private struct HabitRow: View {
    let systemName: String
    let tint: Color
    let title: String
    let value: String
    let detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GlowIcon(systemName: systemName, tint: tint, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                NameAndValue {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                } value: {
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The screen

/// Sleep habits: the sleep owed as the big number, each night of the last two weeks from falling asleep to
/// waking, the naps and the short nights.
struct SleepHabitsView: View {
    @ObservedObject var model: HealthTabModel

    var body: some View {
        HealthScreen(title: "Sleep habits", tint: Palette.sleep, glow: Palette.sleepGlow) {
            HabitsHeader(habits: model.habits)
        } content: {
            if let habits = model.habits, !habits.nights.isEmpty {
                HabitScheduleCard(habits: habits)
                    .scrollReveal()
                if habits.naps > 0 {
                    HealthStatsCard(title: "Naps in the last 2 weeks", items: napStats(habits))
                        .scrollReveal()
                }
                if !habits.shortNightLines.isEmpty {
                    HabitShortNightsCard(habits: habits)
                        .scrollReveal()
                }
            } else {
                HealthEmptyState(systemName: "moon.zzz.fill", title: "No recent nights",
                                 message: "Wear your band to bed and sync in the morning to see your sleep habits.",
                                 tint: Palette.sleep)
                    .scrollReveal()
            }
        }
    }

    private func napStats(_ habits: SleepHabits) -> [HealthStat] {
        let average = habits.napMinutes / Swift.max(1, habits.naps)
        return [
            HealthStat(label: "Naps", value: "\(habits.naps)", tint: Palette.sleep),
            HealthStat(label: "Asleep in all", value: Format.minutes(habits.napMinutes)),
            HealthStat(label: "Average nap", value: Format.minutes(average)),
        ]
    }
}

/// The sleep owed over the last week, big, or how far over the goal you are. After a week without the band there is
/// none, although the nights before it still show below.
private struct HabitsHeader: View {
    let habits: SleepHabits?

    var body: some View {
        if let habits, let balance = habits.balance {
            HealthHero(caption: "Sleep owed, last 7 days", detail: HabitWords.balance(habits)) {
                HealthFigure(unit: balance <= -15 ? "short" : nil) {
                    Text(balance <= -15 ? Format.minutes(-balance) : "None")
                        .numberFont(size: 48)
                        .monospacedDigit()
                        .foregroundStyle(Palette.sleep)
                }
            }
        } else {
            HealthHero(caption: "Sleep owed, last 7 days", detail: "Counts once Tether has a night from those days.") {
                HealthNoNumber(text: "No recent nights")
            }
        }
    }
}

/// One night on the schedule: its row's name and when it started and ended, on the night from `HabitWords.base`.
private struct HabitScheduleNight: Identifiable {
    let id: String
    let label: String
    let start: Date
    let end: Date
}

/// Each night of the last two weeks from falling asleep to waking, with the usual times as dashed lines.
private struct HabitScheduleCard: View {
    let habits: SleepHabits

    var body: some View {
        let base = HabitWords.base()
        Card(tint: Palette.sleep) {
            CardTitle(title: "Your schedule", systemName: "calendar", tint: Palette.sleep)
            HabitScheduleChart(nights: nights(base), bounds: bounds(base),
                               bedtime: habits.bedtime.map { HabitWords.moment($0.typical, from: base) },
                               wake: habits.wake.map { HabitWords.moment($0.typical, from: base) })
                .accessibilityLabel(spoken)
            VStack(spacing: 10) {
                if let bedtime = habits.bedtime {
                    HabitLine(label: "Usual bedtime", value: HabitWords.clock(bedtime.typical),
                              detail: HabitWords.detail(bedtime))
                }
                if let wake = habits.wake {
                    HabitLine(label: "Usual wake-up", value: HabitWords.clock(wake.typical), detail: HabitWords.detail(wake))
                }
            }
            .padding(.top, 4)
            Text(note)
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func nights(_ base: Date) -> [HabitScheduleNight] {
        habits.nights.map { night in
            HabitScheduleNight(id: night.day, label: night.date.formatted(.dateTime.weekday(.abbreviated).day()),
                               start: HabitWords.moment(night.bedtime, from: base),
                               end: HabitWords.moment(night.wake, from: base))
        }
    }

    /// From the hour before the earliest bedtime to the hour after the latest wake-up.
    private func bounds(_ base: Date) -> ClosedRange<Date> {
        let earliest = habits.nights.map(\.bedtime).min() ?? 600
        let latest = habits.nights.map(\.wake).max() ?? 1140
        let lower = Int((Double(earliest) / 60).rounded(.down)) * 60 - 60
        let upper = Swift.max(lower + 360, Int((Double(latest) / 60).rounded(.up)) * 60 + 60)
        return HabitWords.moment(lower, from: base)...HabitWords.moment(upper, from: base)
    }

    private var note: String {
        let steady = "Each bar is a night, from falling asleep to waking up; the dashed lines are your usual times."
        let irregular = habits.bedtime?.regularity == .irregular || habits.wake?.regularity == .irregular
        guard irregular else { return steady }
        return steady + " Going to bed and getting up at about the same times every day, weekends too, helps your "
            + "body clock."
    }

    private var spoken: String {
        guard let bedtime = habits.bedtime, let wake = habits.wake else {
            return "Your nights over the last two weeks, from falling asleep to waking up."
        }
        return "Your nights over the last two weeks. Usually asleep at \(HabitWords.clock(bedtime.typical)) "
            + "and up at \(HabitWords.clock(wake.typical))."
    }
}

private struct HabitScheduleChart: View {
    let nights: [HabitScheduleNight]
    let bounds: ClosedRange<Date>
    let bedtime: Date?
    let wake: Date?
    /// A night's row grows with its label, as far as a chart's labels do.
    @ScaledMetric(relativeTo: .caption) private var row: CGFloat = 20

    var body: some View {
        Chart {
            ForEach(nights) { night in
                BarMark(xStart: .value("Asleep", night.start), xEnd: .value("Awake", night.end),
                        y: .value("Night", place(of: night)), height: .fixed(10))
                    .cornerRadius(5)
                    .foregroundStyle(Palette.sleep.gradient)
                    .accessibilityLabel(night.label)
                    .accessibilityValue(Text("\(Format.clock(night.start)) to \(Format.clock(night.end))"))
            }
            if let bedtime {
                RuleMark(x: .value("Usual bedtime", bedtime))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Palette.quiet)
            }
            if let wake {
                RuleMark(x: .value("Usual wake-up", wake))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Palette.quiet)
            }
        }
        .chartXScale(domain: bounds)
        .chartYScale(domain: -0.5...(Double(nights.count) - 0.5))
        .healthHourAxis(every: 3, in: bounds)
        .chartYAxis {
            AxisMarks(position: .leading, values: nights.map { place(of: $0) }) { value in
                AxisValueLabel {
                    if let name = name(at: value.as(Double.self)) {
                        Text(name).foregroundStyle(Palette.quiet)
                    }
                }
                .font(.caption)
            }
        }
        .frame(height: CGFloat(nights.count) * min(row, 27) + 36)
    }

    /// The rows have numbers, the first night's the highest. Named rows would carry their names above their bars, inside
    /// the chart, where there is no room for them.
    private func place(of night: HabitScheduleNight) -> Double {
        Double(nights.count - 1 - (nights.firstIndex { $0.id == night.id } ?? 0))
    }

    private func name(at place: Double?) -> String? {
        guard let place else { return nil }
        let index = nights.count - 1 - Int(place.rounded())
        return nights.indices.contains(index) ? nights[index].label : nil
    }
}

/// A habit under the chart: its name and time, and how steady it is.
private struct HabitLine: View {
    let label: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            NameAndValue {
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
            } value: {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            Text(detail)
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the short nights and the days after them looked like, against the others.
private struct HabitShortNightsCard: View {
    let habits: SleepHabits

    var body: some View {
        Card(tint: Palette.sleep) {
            CardTitle(title: "Short nights", systemName: "moon.haze.fill", tint: Palette.sleep)
            ForEach(habits.shortNightLines, id: \.self) { line in
                Sentence(line)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Sentence("A short night is more than an hour under your goal of \(Format.minutes(habits.goal)). Averages from "
                     + "your band's numbers, not a medical finding.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
