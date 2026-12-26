// Steps: one day hour by hour, with the day against your usual, or the last 7 or 30 days day by day, against
// the daily goal.
import Charts
import SwiftUI

enum StepsRange: String, CaseIterable, Identifiable {
    case day = "Day"
    case week = "Week"
    case month = "Month"

    var id: String { rawValue }
}

struct StepsDetailView: View {
    @ObservedObject private var model: TodayModel
    @State private var range: StepsRange
    /// The day shown on the Day view: 0 is today.
    @State private var daysBack = 0
    @AppStorage("goal.steps") private var goal = 6000

    init(model: TodayModel, range: StepsRange) {
        _model = ObservedObject(wrappedValue: model)
        _range = State(initialValue: range)
    }

    var body: some View {
        let snapshot = model.snapshot
        let day = model.stepsDay(snapshot.dayKey(back: daysBack))
        HealthScreen(title: "Steps", tint: Palette.steps, glow: Palette.stepsGlow) {
            StepsHeader(range: $range, daysBack: $daysBack, maxBack: snapshot.maxDaysBack, day: day,
                        hero: hero(snapshot, day: day))
        } content: {
            switch range {
            case .day:
                StepsDayContent(detail: day, waiting: waiting(snapshot, day: day))
                if day.currentHour != nil || day.activity.hasData {
                    UsualRangeCard(rows: usualRows(snapshot, day: day), tint: Palette.steps,
                                   waiting: "After a week with your band, Tether learns your usual steps and shows "
                                       + "where each day stands.",
                                   daysOfData: snapshot.usualDays(.steps))
                        .scrollReveal()
                }
            case .week:
                StepsPeriodContent(period: snapshot.week, goal: goal, labelEvery: 1,
                                   labelFormat: Date.FormatStyle.dateTime.weekday(.narrow))
            case .month:
                StepsPeriodContent(period: snapshot.month, goal: goal, labelEvery: 7,
                                   labelFormat: Date.FormatStyle.dateTime.day().month(.abbreviated))
            }
        }
    }

    /// The day on screen is today, and the band hasn't synced today.
    private func waiting(_ snapshot: TodaySnapshot, day: StepsDayDetail) -> Bool {
        day.currentHour != nil && !snapshot.knowsToday
    }

    /// What the big number says for the chosen range.
    private func hero(_ snapshot: TodaySnapshot, day: StepsDayDetail) -> StepsHero {
        switch range {
        case .day:
            let steps = day.activity.steps
            if waiting(snapshot, day: day) {
                return StepsHero(caption: "Steps", value: 0, unit: goal > 0 ? "of \(Format.number(goal))" : "steps",
                                 detail: "Not synced today", tint: Palette.quiet)
            }
            var detail: String?
            if goal > 0, steps >= goal {
                detail = "Daily goal reached"
            } else if let until = day.syncedUntil {
                detail = "Until \(Format.clock(until)), when your band last synced"
            } else if goal > 0, day.currentHour != nil {
                detail = "\(Format.steps(goal - steps)) to go"
            }
            return StepsHero(caption: "Steps", value: steps,
                             unit: goal > 0 ? "of \(Format.number(goal))" : Format.stepsUnit(steps), detail: detail)
        case .week:
            return periodHero(snapshot.week)
        case .month:
            return periodHero(snapshot.month)
        }
    }

    /// The day's steps against your usual: today's against what you usually have by this time, a past day's
    /// against whole days. A day that isn't all in yet is compared with neither.
    private func usualRows(_ snapshot: TodaySnapshot, day: StepsDayDetail) -> [UsualRow] {
        guard let normal = snapshot.normal(.steps) else { return [] }
        let today = day.currentHour != nil
        return [UsualRow(name: "Steps", normal: normal,
                         value: waiting(snapshot, day: day) || day.syncedUntil != nil ? nil : Double(day.activity.steps),
                         valueName: today ? "Today so far" : "This day", byNow: today)]
    }

    private func periodHero(_ period: StepsPeriod) -> StepsHero {
        let days = period.daysCounted == 1 ? "1 day" : "\(period.daysCounted) days"
        let detail: String? = goal > 0 ? "Goal reached on \(period.daysReaching(goal)) of \(days)" : nil
        let average = period.average ?? 0
        return StepsHero(caption: "Daily average", value: average, unit: Format.stepsUnit(average), detail: detail)
    }
}

/// The big number's words.
private struct StepsHero {
    let caption: String
    let value: Int
    let unit: String
    let detail: String?
    var tint: Color = Palette.steps
}

/// Day, week or month; on the Day view, the day; then the big number.
private struct StepsHeader: View {
    @Binding var range: StepsRange
    @Binding var daysBack: Int
    let maxBack: Int
    let day: StepsDayDetail
    let hero: StepsHero

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Period", selection: $range.animation(Motion.resolve(Motion.snappy))) {
                ForEach(StepsRange.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            if range == .day {
                HealthDaySwitcher(title: Format.dayTitle(day.activity.date), canGoBack: daysBack < maxBack,
                                  canGoForward: daysBack > 0,
                                  onBack: { withMotion(Motion.snappy) { daysBack += 1 } },
                                  onForward: { withMotion(Motion.snappy) { daysBack -= 1 } })
            }
            HealthHero(caption: hero.caption, detail: hero.detail) {
                HealthNumber(value: hero.value, unit: hero.unit, tint: hero.tint)
            }
        }
    }
}

// MARK: - Day

private struct StepsDayContent: View {
    let detail: StepsDayDetail
    let waiting: Bool

    var body: some View {
        if detail.activity.steps > 0 || detail.hours.contains(where: { $0.steps > 0 }) {
            if !detail.hours.isEmpty {
                StepsHourCard(detail: detail)
                    .scrollReveal()
            }
            HealthStatsCard(title: "Totals", items: stepsTotals(distance: detail.activity.distance,
                                                               calories: detail.activity.calories,
                                                               activeMinutes: detail.activity.activeMinutes,
                                                               floors: detail.activity.floors))
                .scrollReveal()
        } else {
            HealthEmptyState(systemName: "figure.walk",
                             title: waiting ? "Nothing from today yet"
                                 : detail.currentHour == nil ? "No steps on this day" : "No steps yet today",
                             message: waiting ? "Your band hasn't synced today. Your steps show here after the next sync."
                                 : "Wear your band during the day to see your steps here.",
                             tint: Palette.steps)
                .scrollReveal()
        }
    }
}

/// The day's steps hour by hour. Pressing and dragging picks an hour.
private struct StepsHourCard: View {
    let detail: StepsDayDetail
    @State private var selected: Date?

    var body: some View {
        let picked = pickedHour
        Card(tint: Palette.steps) {
            HealthChartCallout(title: callTitle(picked), value: callValue(picked))
            StepsHourChart(hours: detail.hours, highlight: picked?.hour ?? detail.currentHour,
                           selected: $selected)
                .accessibilityLabel(label)
        }
        .sensoryFeedback(.selection, trigger: picked?.hour)
    }

    private var pickedHour: StepsHour? {
        guard let selected else { return nil }
        return detail.hours.last { $0.start <= selected }
    }

    private func callTitle(_ picked: StepsHour?) -> String {
        if let picked { return HealthWords.hour(picked.start) }
        return detail.peak == nil ? "By hour" : "Busiest hour"
    }

    private func callValue(_ picked: StepsHour?) -> String {
        if let picked { return Format.steps(picked.steps) }
        guard let peak = detail.peak else { return "No steps yet" }
        return "\(HealthWords.hour(peak.start)), \(Format.steps(peak.steps))"
    }

    private var label: String {
        let day = HealthWords.dayPhrase(detail.activity.date)
        guard let peak = detail.peak else { return "Steps by hour \(day), none counted." }
        return "Steps by hour \(day), the most at \(HealthWords.hour(peak.start))."
    }
}

private struct StepsHourChart: View {
    let hours: [StepsHour]
    /// The hour drawn at full strength; nil draws them all that way.
    let highlight: Int?
    @Binding var selected: Date?

    var body: some View {
        Chart(hours) { hour in
            BarMark(x: .value("Hour", hour.start, unit: .hour), y: .value("Steps", hour.steps))
                .cornerRadius(5)
                .foregroundStyle(HealthStyle.stepsBars)
                .opacity(highlight == nil || highlight == hour.hour ? 1 : 0.55)
        }
        .chartXSelection(value: $selected)
        .healthHourAxis(every: 6, in: span)
        .healthValueAxis()
        .frame(height: 220)
    }

    /// From the first hour to the end of the last.
    private var span: ClosedRange<Date> {
        let first = hours.first?.start ?? Date()
        return first...Swift.max(first, (hours.last?.start ?? first).addingTimeInterval(3600))
    }
}

// MARK: - Week and month

private struct StepsPeriodContent: View {
    let period: StepsPeriod
    let goal: Int
    let labelEvery: Int
    let labelFormat: Date.FormatStyle

    var body: some View {
        if period.days.contains(where: { $0.hasData }) {
            StepsDaysCard(period: period, goal: goal, labelEvery: labelEvery, labelFormat: labelFormat)
                .scrollReveal()
            HealthStatsCard(title: "Highlights", items: highlights)
                .scrollReveal()
            HealthStatsCard(title: "Totals", items: stepsTotals(distance: period.distance,
                                                               calories: period.calories,
                                                               activeMinutes: period.activeMinutes,
                                                               floors: period.floors))
                .scrollReveal()
        } else {
            HealthEmptyState(systemName: "figure.walk", title: "No steps yet",
                             message: "Wear your band and sync it to see your steps here.",
                             tint: Palette.steps)
                .scrollReveal()
        }
    }

    private var highlights: [HealthStat] {
        var items: [HealthStat] = []
        if let best = period.best {
            items.append(HealthStat(label: "Best day, \(Format.dayTitle(best.date))",
                                    value: Format.number(best.steps), tint: Palette.steps))
        }
        items.append(HealthStat(label: "Daily average", value: Format.number(period.average ?? 0)))
        if goal > 0 {
            items.append(HealthStat(label: "Days at your goal",
                                    value: "\(period.daysReaching(goal)) of \(period.daysCounted)"))
            items.append(HealthStat(label: "Daily goal", value: Format.number(goal)))
        }
        return items
    }
}

/// Steps day by day, with the goal as a dashed line. Pressing and dragging picks a day.
private struct StepsDaysCard: View {
    let period: StepsPeriod
    let goal: Int
    let labelEvery: Int
    let labelFormat: Date.FormatStyle
    @State private var selected: Date?

    var body: some View {
        let picked = pickedDay
        Card(tint: Palette.steps) {
            HealthChartCallout(title: picked.map { Format.dayTitle($0.date) } ?? "Daily average",
                               value: Format.steps(picked?.steps ?? period.average ?? 0))
            StepsDaysChart(days: period.days, goal: goal, highlight: picked?.day ?? period.days.last?.day,
                           labelEvery: labelEvery, labelFormat: labelFormat, selected: $selected)
                .accessibilityLabel(label)
            if goal > 0 {
                Text("The dashed line is your goal of \(Format.number(goal)) steps a day.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sensoryFeedback(.selection, trigger: picked?.day)
    }

    /// The day under the finger: the one whose middle is nearest.
    private var pickedDay: ActivityDay? {
        guard let selected else { return nil }
        return period.days.min {
            abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected))
        }
    }

    private var label: String {
        let span = period.days.count == 7 ? "the last 7 days" : "the last \(period.days.count) days"
        guard let average = period.average else { return "Steps over \(span), none counted." }
        return "Steps over \(span), \(Format.number(average)) a day on average."
    }
}

private struct StepsDaysChart: View {
    let days: [ActivityDay]
    let goal: Int
    /// The day drawn at full strength.
    let highlight: String?
    let labelEvery: Int
    let labelFormat: Date.FormatStyle
    @Binding var selected: Date?

    var body: some View {
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Steps", day.steps))
                    .cornerRadius(5)
                    .foregroundStyle(HealthStyle.stepsBars)
                    .opacity(day.day == highlight ? 1 : 0.55)
            }
            if goal > 0 {
                RuleMark(y: .value("Goal", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Palette.quiet)
            }
        }
        .chartXSelection(value: $selected)
        .chartYScale(domain: 0...top)
        .healthDayAxis(every: labelEvery, format: labelFormat, in: span)
        .healthValueAxis()
        .frame(height: 220)
    }

    /// From the first day to the end of the last.
    private var span: ClosedRange<Date>? {
        guard let first = days.first?.date, let last = days.last?.date, first <= last else { return nil }
        return first...last.addingTimeInterval(86_400)
    }

    /// Room for the tallest bar and the goal line.
    private var top: Int {
        let highest = days.map { $0.steps }.max() ?? 0
        return Int(Double(Swift.max(highest, goal, 100)) * 1.1)
    }
}

/// Distance, calories, active time and floors, for a stats card.
private func stepsTotals(distance: Double, calories: Double, activeMinutes: Int, floors: Int) -> [HealthStat] {
    [
        HealthStat(label: "Distance", value: Format.distance(distance)),
        HealthStat(label: "Calories", value: "\(Format.number(Int(calories.rounded()))) kcal", tint: Palette.calories),
        HealthStat(label: "Active time", value: Format.minutes(activeMinutes), tint: Palette.active),
        HealthStat(label: "Floors", value: Format.number(floors)),
    ]
}
