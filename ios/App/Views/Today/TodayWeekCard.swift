// The week on Today: steps on each of the last 7 days against the daily goal. Opens Steps on the week.
import Charts
import SwiftUI

struct WeekStepsCard: View {
    let week: StepsPeriod
    @AppStorage("goal.steps") private var goal = 6000

    var body: some View {
        Card(tint: Palette.steps) {
            CardTitle(title: "Last 7 days", systemName: "chart.bar.fill", tint: Palette.steps, opens: true)
            VStack(alignment: .leading, spacing: 2) {
                ValueText(value: Format.number(week.average ?? 0), unit: "steps a day", tint: Palette.steps)
                Text(goalLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            WeekStepsChart(days: week.days, goal: goal)
        }
    }

    private var goalLine: String {
        guard goal > 0 else { return "No daily goal set" }
        let reached = week.daysReaching(goal)
        return reached == 0
            ? "Your goal is \(Format.number(goal)) steps a day"
            : "Goal reached on \(reached) of \(week.days.count) days"
    }
}

/// Seven bars, today's at full strength, with the goal as a dashed line. No value axis: the card's
/// numbers say it.
struct WeekStepsChart: View {
    let days: [ActivityDay]
    let goal: Int

    var body: some View {
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Steps", day.steps))
                    .cornerRadius(5)
                    .foregroundStyle(HealthStyle.stepsBars)
                    .opacity(day.day == days.last?.day ? 1 : 0.55)
            }
            if goal > 0 {
                RuleMark(y: .value("Goal", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartYScale(domain: 0...top)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    .font(.caption)
            }
        }
        .frame(height: 110)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    /// Room for the tallest bar and the goal line.
    private var top: Int {
        let highest = days.map { $0.steps }.max() ?? 0
        return Int(Double(Swift.max(highest, goal, 100)) * 1.1)
    }

    private var label: String {
        guard let best = days.max(by: { $0.steps < $1.steps }), best.steps > 0 else {
            return "Steps over the last 7 days, none yet."
        }
        return "Steps over the last 7 days, the most \(HealthWords.dayPhrase(best.date)) with \(Format.number(best.steps))."
    }
}
