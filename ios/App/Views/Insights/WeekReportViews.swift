// The weekly report: the Health tab's card for this week (last week on a week's first day, and the newest week with
// data when there's none since) and the report's own screen, a week at a time against the one before: steps, sleep
// and resting heart rate day by day, active time and workouts, the best day and the streaks of days reaching your
// goals. All of it comes from WeekReport in Fit3Kit and is worked out on the iPhone.
import Charts
import Fit3Kit
import SwiftUI

// MARK: - Words

enum WeekWords {
    /// The week's dates, as the iPhone's region writes a span: "14–20 Dec 2026".
    static func span(_ report: WeekReport) -> String {
        guard let first = report.days.first?.date, let last = report.days.last?.date, first < last else { return "" }
        return (first..<last).formatted(date: .abbreviated, time: .omitted)
    }

    /// "This week", "Last week", or the week's dates.
    static func title(_ report: WeekReport, weeksBack: Int) -> String {
        switch weeksBack {
        case 0: return "This week"
        case 1: return "Last week"
        default: return span(report)
        }
    }

    /// The dates, and for the week we're in that it isn't over.
    static func caption(_ report: WeekReport) -> String {
        report.isCurrent ? span(report) + ", so far" : span(report)
    }

    /// "Tuesday".
    static func weekday(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide)) }

    /// "Tue", for a chart's columns.
    static func shortWeekday(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated)) }

    /// The first letter made a capital: the report's words start lower case to sit inside sentences.
    static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        return (first.uppercased() + String(text.dropFirst())).unbroken
    }

    /// "6 days in a row", "1 night", "Not right now".
    static func streak(_ count: Int, unit: String) -> String {
        switch count {
        case 0: return "Not right now"
        case 1: return "1 \(unit)"
        default: return "\(count) \(unit)s in a row"
        }
    }
}

// MARK: - The Health tab's card

/// The weekly card: steps, sleep and resting heart rate against the same days last week (all of the week before,
/// for a past week), then the best day and the step streak. It opens the report.
struct WeekCard: View {
    let report: WeekReport
    let weeksBack: Int

    var body: some View {
        Card(tint: Palette.steps) {
            CardTitle(title: WeekWords.title(report, weeksBack: weeksBack), systemName: "calendar",
                      tint: Palette.steps, opens: true)
            Text(WeekWords.caption(report))
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
            VStack(spacing: 14) {
                WeekMetricRow(systemName: "figure.walk", tint: Palette.steps, title: "Steps", value: steps,
                              noValue: report.noData, change: report.stepsChange)
                WeekMetricRow(systemName: "bed.double.fill", tint: Palette.sleep, title: "Sleep",
                              value: report.summary.averageSleep.map { "\(Format.minutes($0)) a night" },
                              noValue: report.noData, change: report.sleepChange)
                WeekMetricRow(systemName: "heart.fill", tint: Palette.heart, title: "Resting heart rate",
                              value: report.summary.averageResting.map { "\($0) bpm" },
                              noValue: report.noData, change: report.restingChange)
            }
            .padding(.top, 2)
            if let highlight {
                Text(highlight)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The average day's steps, or the steps so far while no day of the week with steps is over.
    private var steps: String? {
        if let average = report.summary.averageSteps { return "\(Format.number(average)) a day" }
        return report.totalSteps > 0 ? "\(Format.number(report.totalSteps)) so far" : nil
    }

    /// The best day, and the step streak once it's two days or more.
    private var highlight: String? {
        var parts: [String] = []
        if let best = report.bestDay {
            parts.append("Best day \(WeekWords.weekday(best.date)), with \(Format.steps(best.steps)).")
        }
        if let streak = report.stepStreak, streak.current >= 2 {
            parts.append("Step goal reached \(streak.current) days in a row.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// One number of the week: its icon, its name and value, and how it compares with the week before.
private struct WeekMetricRow: View {
    let systemName: String
    let tint: Color
    let title: String
    let value: String?
    /// Said when there's no value.
    let noValue: String
    let change: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GlowIcon(systemName: systemName, tint: tint, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                NameAndValue {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                } value: {
                    Text(value ?? noValue)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(value == nil ? Palette.quiet : Color.primary)
                }
                if let change {
                    Sentence(WeekWords.sentence(change))
                        .font(.footnote)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The report's screen

/// The weekly report, a week at a time against the one before. The arrows go back through the weeks to the oldest
/// with data, past the ones without.
struct WeekReportView: View {
    @ObservedObject private var model: HealthTabModel
    @State private var weeksBack: Int

    init(model: HealthTabModel, weeksBack: Int) {
        _model = ObservedObject(wrappedValue: model)
        _weeksBack = State(initialValue: weeksBack)
    }

    var body: some View {
        let report = model.weekReport(weeksBack: weeksBack)
        HealthScreen(title: "Weekly report", tint: Palette.steps, glow: Palette.stepsGlow) {
            WeekHeader(report: report, weeksBack: $weeksBack, canGoBack: weeksBack < model.oldestWeek)
        } content: {
            if let report, report.hasData {
                ReportStepsCard(report: report)
                    .scrollReveal()
                ReportSleepCard(report: report)
                    .scrollReveal()
                if report.days.contains(where: { $0.resting != nil }) {
                    ReportHeartCard(report: report)
                        .scrollReveal()
                }
                HealthStatsCard(title: "Activity", items: activity(report), note: activityNote(report))
                    .scrollReveal()
                if report.stepStreak != nil || report.sleepStreak != nil {
                    ReportStreaksCard(report: report)
                        .scrollReveal()
                }
            } else {
                HealthEmptyState(systemName: "calendar", title: report?.emptyTitle ?? "Nothing this week",
                                 message: report?.emptyMessage
                                     ?? "Wear your band and let it sync to see the week here.",
                                 tint: Palette.steps)
                    .scrollReveal()
            }
        }
    }

    /// Active time, distance and workouts.
    private func activity(_ report: WeekReport) -> [HealthStat] {
        var items: [HealthStat] = []
        if let active = report.summary.averageActive {
            items.append(HealthStat(label: "Active time a day", value: Format.minutes(active), tint: Palette.active))
        }
        items.append(HealthStat(label: report.isCurrent ? "Distance so far" : "Distance",
                                value: Format.distance(report.distance)))
        items.append(HealthStat(label: "Workouts", value: "\(report.workouts.count)"))
        let seconds = report.workouts.reduce(0) { $0 + $1.seconds }
        if seconds > 0 {
            items.append(HealthStat(label: "Time working out", value: Format.minutes(Workout.minutes(seconds))))
        }
        return items
    }

    /// How active time and workouts compare with the week before.
    private func activityNote(_ report: WeekReport) -> String? {
        var parts: [String] = []
        if let change = report.activeChange { parts.append("Active time: \(change).") }
        if let change = report.workoutsChange { parts.append("Workouts: \(change).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// The week switcher, then the week's average steps, big, and how they compare. While no day with steps is over,
/// the steps so far.
private struct WeekHeader: View {
    let report: WeekReport?
    @Binding var weeksBack: Int
    let canGoBack: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HealthDaySwitcher(title: report.map { WeekWords.title($0, weeksBack: weeksBack) } ?? "This week",
                              canGoBack: canGoBack, canGoForward: weeksBack > 0, unit: "week",
                              onBack: { withMotion(Motion.snappy) { weeksBack += 1 } },
                              onForward: { withMotion(Motion.snappy) { weeksBack -= 1 } })
            if let report, let steps = report.summary.averageSteps {
                HealthHero(caption: WeekWords.caption(report), detail: report.stepsChange.map(WeekWords.sentence)) {
                    HealthNumber(value: steps, unit: Format.stepsUnit(steps) + " a day", tint: Palette.steps)
                }
            } else if let report, report.totalSteps > 0 {
                HealthHero(caption: WeekWords.caption(report), detail: fillsIn) {
                    HealthNumber(value: report.totalSteps, unit: Format.stepsUnit(report.totalSteps) + " so far",
                                 tint: Palette.steps)
                }
            } else {
                HealthHero(caption: report.map(WeekWords.caption) ?? "",
                           detail: report?.isCurrent == true ? fillsIn : nil) {
                    HealthNoNumber(text: report?.noSteps ?? "No steps yet")
                }
            }
        }
    }

    private var fillsIn: String { "The week's numbers fill in as its days end." }
}

// MARK: - Charts

/// One bar of a week chart: a day's value in the report's week, or the same day the week before.
private struct WeekBar: Identifiable {
    let id: String
    let weekday: String
    let series: String
    let value: Double
    let current: Bool
}

/// Each day of the week beside the same day of the week before, in the week's order.
private func weekBars(_ report: WeekReport, value: (WeekReport.Day) -> Double?) -> [WeekBar] {
    var bars: [WeekBar] = []
    for index in 0..<min(report.days.count, report.previousDays.count) {
        let day = report.days[index]
        let before = report.previousDays[index]
        let name = WeekWords.shortWeekday(day.date)
        bars.append(WeekBar(id: "before\(index)", weekday: name, series: "The week before",
                            value: value(before) ?? 0, current: false))
        bars.append(WeekBar(id: "this\(index)", weekday: name, series: report.name, value: value(day) ?? 0,
                            current: true))
    }
    return bars
}

/// Bars for the week beside the week before's in grey, with the goal as a dashed line.
private struct WeekBarsChart: View {
    let bars: [WeekBar]
    let goal: Double?
    let style: AnyShapeStyle
    /// Hours on the value axis instead of plain numbers.
    var hours = false

    var body: some View {
        Chart {
            ForEach(bars) { bar in
                BarMark(x: .value("Day", bar.weekday), y: .value("Value", bar.value))
                    .position(by: .value("Week", bar.series))
                    .cornerRadius(4)
                    .foregroundStyle(bar.current ? style : AnyShapeStyle(Color.secondary.opacity(0.3)))
            }
            if let goal {
                RuleMark(y: .value("Goal", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Palette.quiet)
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel().font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(label(number)).font(.caption).foregroundStyle(Palette.quiet)
                    }
                }
            }
        }
        .chartTextSize()
        .frame(height: 200)
    }

    /// Room for the tallest bar and the goal line.
    private var top: Double {
        let highest = bars.map(\.value).max() ?? 0
        let least: Double = hours ? 1 : 100
        return Swift.max(highest, goal ?? 0, least) * 1.1
    }

    /// "7h 30m" where the chart draws a line between two hours.
    private func label(_ number: Double) -> String {
        guard hours, number > 0 else { return hours ? "0h" : Format.number(Int(number.rounded())) }
        return Format.shortDuration(Int((number * 60).rounded()))
    }
}

/// The colours of a week chart: the report's week and, when the chart has anything from it, the week before.
private struct WeekLegend: View {
    let tint: Color
    /// What the report's week is called (`WeekReport.name`).
    let week: String
    let before: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            item(tint, week)
            if before { item(Color.secondary.opacity(0.3), "The week before") }
        }
        .font(.caption)
        .foregroundStyle(Palette.quiet)
        .accessibilityHidden(true)
    }

    private func item(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(text)
        }
    }
}

/// A line of numbers under a chart: its name and its value.
private struct WeekLine: View {
    let label: String
    let value: String

    var body: some View {
        NameAndValue {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
        } value: {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Cards

private struct ReportStepsCard: View {
    let report: WeekReport

    var body: some View {
        let goal = report.goals.steps
        Card(tint: Palette.steps) {
            CardTitle(title: "Steps", systemName: "figure.walk", tint: Palette.steps)
            WeekBarsChart(bars: weekBars(report) { $0.hasSteps ? Double($0.steps) : nil },
                          goal: goal > 0 ? Double(goal) : nil, style: AnyShapeStyle(HealthStyle.stepsBars))
                .accessibilityLabel(spoken)
            WeekLegend(tint: Palette.steps, week: report.name, before: report.previousDays.contains(where: \.hasSteps))
            VStack(spacing: 10) {
                WeekLine(label: report.isCurrent ? "Steps so far" : "Steps in all", value: Format.number(report.totalSteps))
                if goal > 0 {
                    WeekLine(label: "Days at your goal of \(Format.number(goal))",
                             value: "\(report.stepGoalDays) of \(report.daysCounted)")
                }
                if let best = report.bestDay {
                    WeekLine(label: "Best day", value: "\(WeekWords.weekday(best.date)), \(Format.number(best.steps))")
                }
            }
            .padding(.top, 4)
        }
    }

    private var spoken: String {
        guard let average = report.summary.averageSteps else {
            if report.totalSteps > 0 { return "Steps day by day, \(Format.number(report.totalSteps)) so far." }
            return report.isCurrent ? "Steps this week, none counted yet." : "Steps that week, none counted."
        }
        let change = report.stepsChange.map { ", \($0)" } ?? ""
        return "Steps day by day, \(Format.number(average)) a day on average\(change)."
    }
}

private struct ReportSleepCard: View {
    let report: WeekReport

    var body: some View {
        let goal = report.goals.sleepMinutes
        let nights = report.days.filter { $0.sleepMinutes != nil }.count
        Card(tint: Palette.sleep) {
            CardTitle(title: "Sleep", systemName: "bed.double.fill", tint: Palette.sleep)
            if nights > 0 {
                WeekBarsChart(bars: weekBars(report) { $0.sleepMinutes.map { Double($0) / 60 } },
                              goal: goal > 0 ? Double(goal) / 60 : nil,
                              style: AnyShapeStyle(Palette.sleep.gradient), hours: true)
                    .accessibilityLabel(spoken)
                WeekLegend(tint: Palette.sleep, week: report.name,
                           before: report.previousDays.contains { $0.sleepMinutes != nil })
                VStack(spacing: 10) {
                    if let average = report.summary.averageSleep {
                        WeekLine(label: "Average night", value: Format.minutes(average))
                    }
                    if goal > 0 {
                        WeekLine(label: "Nights at your goal of \(Format.minutes(goal))",
                                 value: "\(report.sleepGoalNights) of \(nights)")
                    }
                    if let night = report.longestNight, let minutes = night.sleepMinutes {
                        WeekLine(label: "Longest night", value: "\(WeekWords.weekday(night.date)), \(Format.minutes(minutes))")
                    }
                }
                .padding(.top, 4)
                if let change = report.sleepChange {
                    Sentence(WeekWords.sentence(change) + ".")
                        .font(.footnote)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(report.noNights)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var spoken: String {
        guard let average = report.summary.averageSleep else { return "Sleep night by night." }
        return "Sleep night by night, \(Format.minutes(average)) a night on average."
    }
}

/// One day's resting heart rate on the week's line, or the week before's.
private struct WeekHeartPoint: Identifiable {
    let id: String
    let weekday: String
    let series: String
    let bpm: Int
    let current: Bool
}

private struct ReportHeartCard: View {
    let report: WeekReport

    var body: some View {
        let points = heartPoints
        Card(tint: Palette.heart) {
            CardTitle(title: "Resting heart rate", systemName: "heart.fill", tint: Palette.heart)
            WeekHeartChart(points: points, weekdays: report.days.map { WeekWords.shortWeekday($0.date) })
                .accessibilityLabel(spoken)
                // One week's line fades into the other's: a line with a day more or less has no shape in between.
                .id(report.days.first?.date)
                .transition(.opacity)
            WeekLegend(tint: Palette.heart, week: report.name, before: points.contains { !$0.current })
            if let average = report.summary.averageResting {
                WeekLine(label: "Average", value: "\(average) bpm")
                    .padding(.top, 4)
            }
            Text(note)
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var heartPoints: [WeekHeartPoint] {
        var points: [WeekHeartPoint] = []
        for index in 0..<min(report.days.count, report.previousDays.count) {
            let name = WeekWords.shortWeekday(report.days[index].date)
            if let bpm = report.previousDays[index].resting {
                points.append(WeekHeartPoint(id: "before\(index)", weekday: name, series: "The week before", bpm: bpm,
                                             current: false))
            }
            if let bpm = report.days[index].resting {
                points.append(WeekHeartPoint(id: "this\(index)", weekday: name, series: report.name, bpm: bpm,
                                             current: true))
            }
        }
        return points
    }

    private var note: String {
        var text = "Each night's lowest 10-minute average while you slept, which is close to your resting heart rate."
        if (report.days + report.previousDays).contains(where: { $0.resting != nil && $0.sleepMinutes == nil }) {
            text += " On days before your band's first night, the lowest one between 1 and 6 in the morning."
        }
        guard let change = report.restingChange else { return text }
        return text + " " + WeekWords.sentence(change) + "."
    }

    private var spoken: String {
        guard let average = report.summary.averageResting else { return "Resting heart rate day by day." }
        return "Resting heart rate day by day, \(average) bpm on average."
    }
}

private struct WeekHeartChart: View {
    let points: [WeekHeartPoint]
    /// The week's columns in order, so days without a reading keep their place.
    let weekdays: [String]

    var body: some View {
        let low = (points.map(\.bpm).min() ?? 50) - 5
        let high = (points.map(\.bpm).max() ?? 80) + 5
        Chart {
            ForEach(points) { point in
                LineMark(x: .value("Day", point.weekday), y: .value("Resting heart rate", point.bpm),
                         series: .value("Week", point.series))
                    .interpolationMethod(.monotone)
                    .lineStyle(point.current ? StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                                             : StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    .foregroundStyle(point.current ? Palette.heart : Color.secondary.opacity(0.6))
                    .symbol(.circle)
                    .symbolSize(point.current ? 36 : 16)
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: weekdays)
        .chartYScale(domain: low...high)
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel().font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .healthValueAxis()
        .frame(height: 180)
    }
}

/// Days in a row at the step goal and nights in a row at the sleep goal.
private struct ReportStreaksCard: View {
    let report: WeekReport

    var body: some View {
        Card(tint: Palette.accent) {
            CardTitle(title: "Streaks", systemName: "flame.fill", tint: Palette.accent)
            VStack(spacing: 14) {
                if let streak = report.stepStreak {
                    WeekStreakRow(systemName: "figure.walk", tint: Palette.steps, title: "Step goal",
                                  goal: "\(Format.number(report.goals.steps)) steps a day", streak: streak, unit: "day")
                }
                if let streak = report.sleepStreak {
                    WeekStreakRow(systemName: "bed.double.fill", tint: Palette.sleep, title: "Sleep goal",
                                  goal: "\(Format.minutes(report.goals.sleepMinutes)) a night", streak: streak,
                                  unit: "night")
                }
            }
            Text("Today joins a streak once it reaches the goal. Change your goals in your profile.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WeekStreakRow: View {
    let systemName: String
    let tint: Color
    let title: String
    let goal: String
    let streak: WeekReport.Streak
    let unit: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GlowIcon(systemName: systemName, tint: tint, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                NameAndValue {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                } value: {
                    Text(WeekWords.streak(streak.current, unit: unit))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(streak.current > 0 ? Color.primary : Palette.quiet)
                }
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "6,000 steps a day, longest run 9 days".
    private var detail: String {
        guard streak.longest > 0 else { return goal }
        let units = streak.longest == 1 ? unit : unit + "s"
        return "\(goal), longest run \(streak.longest) \(units)"
    }
}
