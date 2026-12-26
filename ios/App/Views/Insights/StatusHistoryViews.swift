// The last 30 days of the health status, under the ring on the profile: a bar for each day in its level's
// colour, the average, how many days reached each level and the best day. Each past day is scored the way the
// ring scores today (HealthAdvisor.statusHistory in Fit3Kit), on the iPhone.
import Charts
import Fit3Kit
import SwiftUI

struct ProfileHistoryCard: View {
    let history: HealthStatusHistory
    @State private var selected: Date?

    var body: some View {
        let picked = pickedDay
        Card(tint: history.average.map { HealthStatus.Level(score: $0).tint } ?? Palette.accent) {
            CardTitle(title: "Last 30 days", systemName: "chart.bar.fill", tint: Palette.accent)
            if let average = history.average {
                HealthChartCallout(title: callTitle(picked), value: callValue(picked, average: average))
                StatusHistoryChart(days: history.days, highlight: picked?.day, selected: $selected)
                    .accessibilityLabel(label(average: average))
                if let line = summary {
                    Text(line)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Each day is scored the way the ring scores today: that night's sleep, the steps of the day "
                     + "before and that day's resting heart rate, or what there is of them.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Each day's health status shows here once your band has synced a night's sleep or a day of steps.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sensoryFeedback(.selection, trigger: picked?.day)
    }

    /// The scored day nearest the finger.
    private var pickedDay: HealthStatusDay? {
        guard let selected else { return nil }
        return history.scored.min {
            abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected))
        }
    }

    private func callTitle(_ picked: HealthStatusDay?) -> String {
        guard let picked else { return "Average" }
        return picked.isToday ? "Today" : Format.dayTitle(picked.date)
    }

    private func callValue(_ picked: HealthStatusDay?, average: Int) -> String {
        if let picked, let score = picked.score, let level = picked.level {
            return "\(score), \(level.name.lowercased())" + (picked.basis.map { ", \($0)" } ?? "")
        }
        return "\(average), \(HealthStatus.Level(score: average).name.lowercased())"
    }

    /// "Great on 14 days and fair on 1. Best: 98, on Sat 19 Dec." With a higher bar that lacks a part, the best says
    /// that it's the best day with all three.
    private var summary: String? {
        guard let levels = history.levelsText else { return nil }
        guard let best = history.best, let score = best.score, history.scored.count > 1 else { return levels + "." }
        let title = Format.dayTitle(best.date)
        let when: String
        if best.isToday || title == "Today" {
            when = "today"
        } else if title == "Yesterday" {
            when = "yesterday"
        } else {
            when = "on " + title
        }
        let isBeaten = history.scored.contains { !$0.isWhole && ($0.score ?? 0) > score }
        return "\(levels). Best\(isBeaten ? " with sleep, steps and heart rate" : ""): \(score), \(when)."
    }

    private func label(average: Int) -> String {
        let days = history.scored.count == 1 ? "1 day" : "\(history.scored.count) days"
        return "Health status over the last 30 days, \(average) on average, from \(days) with a score."
    }
}

/// A bar for each day, coloured by its level; a day without a score leaves a gap. Pressing and dragging picks
/// a day.
private struct StatusHistoryChart: View {
    let days: [HealthStatusDay]
    /// The day drawn at full strength; nil draws them all that way.
    let highlight: String?
    @Binding var selected: Date?

    var body: some View {
        Chart {
            ForEach(days) { day in
                if let score = day.score, let level = day.level {
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Health status", score))
                        .cornerRadius(4)
                        .foregroundStyle(level.tint)
                        .opacity(highlight == nil || highlight == day.day ? 1 : 0.45)
                }
            }
        }
        .chartXSelection(value: $selected)
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 40, 60, 80, 100]) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel().font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .healthDayAxis(every: 7, format: Date.FormatStyle.dateTime.day().month(.abbreviated), in: domain)
        .frame(height: 180)
    }

    /// From the first day to the last, with half a day either side for the bars.
    private var domain: ClosedRange<Date> {
        guard let first = days.first?.date, let last = days.last?.date else { return Date()...Date() }
        return first.addingTimeInterval(-43_200)...last.addingTimeInterval(43_200)
    }
}
