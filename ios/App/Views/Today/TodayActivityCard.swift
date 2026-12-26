// The biggest card on Today: three rings for steps, active time and calories, the step count against the
// goal, the day's numbers and its steps hour by hour.
import Charts
import SwiftUI

/// The lighter ends of the active time and calories ring gradients. Style.swift has a glow for the other
/// metrics only; these two could move into Palette.
enum ActivityPalette {
    static let activeGlow = Color(light: 0x52BFD6, dark: 0x8BE6F5)
    static let caloriesGlow = Color(light: 0xF58F75, dark: 0xFFA48D)
}

struct ActivityCard: View {
    let activity: ActivityDay
    let hours: [StepsHour]
    let currentHour: Int
    /// False until the band has synced today: the zeros are grey then, and the card says why.
    let known: Bool
    @AppStorage("goal.steps") private var stepsGoal = 6000
    @AppStorage("goal.activeMinutes") private var activeGoal = 90
    @AppStorage("goal.calories") private var caloriesGoal = 500
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Card(tint: Palette.steps) {
            CardTitle(title: "Activity", systemName: "figure.walk", tint: Palette.steps, opens: true)
            headline
            ActivityMetrics(activity: activity, known: known)
            if !known {
                Text("Nothing from today yet. It comes with the next sync.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            } else if hours.contains(where: { $0.steps > 0 }) {
                StepsHourBars(hours: hours, currentHour: currentHour)
                    .padding(.top, 2)
            }
        }
    }

    /// The step count beside the rings; one above the other at the largest text sizes.
    private var headline: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                RollingNumber(value: activity.steps, font: nil, tint: known ? Palette.steps : Palette.quiet)
                    .numberFont(size: 48)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("of \(Format.number(stepsGoal)) steps")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.quiet)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            ActivityRings(steps: Self.share(activity.steps, of: stepsGoal),
                          active: Self.share(activity.activeMinutes, of: activeGoal),
                          calories: Self.share(Int(activity.calories.rounded()), of: caloriesGoal))
                .accessibilityElement()
                .accessibilityLabel(ringsLabel)
        }
    }

    private var ringsLabel: String {
        "Steps \(Format.number(activity.steps)) of \(Format.number(stepsGoal)), "
            + "active time \(activity.activeMinutes) of \(activeGoal) minutes, "
            + "calories \(Format.number(Int(activity.calories.rounded()))) of \(Format.number(caloriesGoal))."
    }

    /// How far `value` is towards `goal`: 0 to 1, or more past the goal.
    static func share(_ value: Int, of goal: Int) -> Double {
        goal > 0 ? Double(value) / Double(goal) : 0
    }
}

/// Three rings, one inside the other: steps outside, active time in the middle, calories inside.
struct ActivityRings: View {
    /// Each is the share of its goal, 0 to 1.
    let steps: Double
    let active: Double
    let calories: Double
    var size: CGFloat = 132

    var body: some View {
        let line = size * 12 / 132
        let step = line + size * 4 / 132
        ZStack {
            ProgressRing(progress: steps, tint: Palette.steps, glow: Palette.stepsGlow, lineWidth: line)
                .frame(width: size, height: size)
            ProgressRing(progress: active, tint: Palette.active, glow: ActivityPalette.activeGlow, lineWidth: line)
                .frame(width: size - 2 * step, height: size - 2 * step)
            ProgressRing(progress: calories, tint: Palette.calories, glow: ActivityPalette.caloriesGlow,
                         lineWidth: line)
                .frame(width: size - 4 * step, height: size - 4 * step)
        }
        .frame(width: size, height: size)
    }
}

/// Distance, calories, active time and floors in a row, each as wide as its text; two by two, or one under
/// another, when that is too wide for a row.
private struct ActivityMetrics: View {
    let activity: ActivityDay
    let known: Bool

    var body: some View {
        let items = Self.items(activity)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(items) { item in
                    cell(item)
                        .fixedSize()
                    if item.id != items.last?.id {
                        Spacer(minLength: 8)
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                GridRow {
                    cell(items[0])
                    cell(items[1])
                }
                GridRow {
                    cell(items[2])
                    cell(items[3])
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    cell(item)
                }
            }
        }
    }

    private func cell(_ item: HealthStat) -> some View {
        Metric(value: item.value, label: item.label, tint: known ? item.tint : Palette.quiet)
    }

    /// Always four, in this order.
    static func items(_ activity: ActivityDay) -> [HealthStat] {
        [
            HealthStat(label: "Distance", value: Format.distance(activity.distance)),
            HealthStat(label: "Calories", value: "\(Format.number(Int(activity.calories.rounded()))) kcal",
                       tint: Palette.calories),
            HealthStat(label: "Active time", value: Format.minutes(activity.activeMinutes), tint: Palette.active),
            HealthStat(label: "Floors", value: Format.number(activity.floors)),
        ]
    }
}

/// Today's steps hour by hour, small and without axes. The hour it is now is drawn at full strength.
struct StepsHourBars: View {
    let hours: [StepsHour]
    let currentHour: Int

    var body: some View {
        Chart(hours) { hour in
            BarMark(x: .value("Hour", hour.start, unit: .hour), y: .value("Steps", hour.steps))
                .cornerRadius(3)
                .foregroundStyle(HealthStyle.stepsBars)
                .opacity(hour.hour == currentHour ? 1 : 0.55)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        guard let peak = hours.filter({ $0.steps > 0 }).max(by: { $0.steps < $1.steps }) else {
            return "Steps by hour today, none yet."
        }
        return "Steps by hour today, most at \(HealthWords.hour(peak.start))."
    }
}
