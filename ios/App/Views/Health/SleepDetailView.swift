// Sleep: one night at a time, last night first. Time asleep, time in bed, efficiency, the night against your
// usual, the stages through the night (the band's, or Tether's estimate), the time in each stage, notes on
// them, when you woke up, and the last 7 nights.
import Charts
import SwiftUI

struct SleepDetailView: View {
    @ObservedObject var model: TodayModel
    /// When the chosen night started; nil means the last night.
    @State private var chosen: Date?

    var body: some View {
        let snapshot = model.snapshot
        let nights = snapshot.nights
        let index = chosenIndex(nights)
        HealthScreen(title: "Sleep", tint: Palette.sleep, glow: Palette.sleepGlow) {
            SleepHeader(nights: nights, index: index, today: snapshot.today, chosen: $chosen)
        } content: {
            if let index {
                SleepNightContent(night: nights[index], week: snapshot.sleepWeek,
                                  usual: usualRows(snapshot, night: nights[index], isLast: index == nights.count - 1),
                                  normalDays: snapshot.normalDays)
            } else {
                HealthEmptyState(systemName: "bed.double.fill", title: "No sleep yet",
                                 message: "Wear your band tonight to see your sleep here.", tint: Palette.sleep)
                    .scrollReveal()
            }
        }
    }

    /// The night's time asleep and deep sleep against your usual.
    private func usualRows(_ snapshot: TodaySnapshot, night: SleepNightDetail, isLast: Bool) -> [UsualRow] {
        let name = isLast ? "Last night" : "This night"
        var rows: [UsualRow] = []
        if let normal = snapshot.normal(.sleep) {
            rows.append(UsualRow(name: "Time asleep", normal: normal, value: Double(night.asleepMinutes), valueName: name))
        }
        if let normal = snapshot.normal(.deepSleep) {
            let deep = night.stages.first { $0.stage == .deep }.map { Double($0.minutes) }
            rows.append(UsualRow(name: "Deep sleep", normal: normal, value: deep, valueName: name))
        }
        return rows
    }

    private func chosenIndex(_ nights: [SleepNightDetail]) -> Int? {
        if let chosen, let index = nights.firstIndex(where: { $0.start == chosen }) { return index }
        return nights.isEmpty ? nil : nights.count - 1
    }
}

/// ‹ Last night ›, then the time asleep.
private struct SleepHeader: View {
    let nights: [SleepNightDetail]
    let index: Int?
    let today: String
    @Binding var chosen: Date?

    var body: some View {
        if let index {
            let night = nights[index]
            VStack(alignment: .leading, spacing: 16) {
                HealthDaySwitcher(title: HealthWords.nightTitle(night, today: today), canGoBack: index > 0,
                                  canGoForward: index < nights.count - 1, unit: "night",
                                  onBack: { pick(index - 1) }, onForward: { pick(index + 1) })
                HealthHero(caption: "Time asleep", detail: HealthWords.span(night.start, night.end)) {
                    SleepDurationText(minutes: night.asleepMinutes, hero: true)
                }
            }
        } else {
            HealthHero(caption: "Time asleep", detail: "Wear your band tonight to see your sleep here.") {
                HealthNoNumber(text: "No sleep yet")
            }
        }
    }

    private func pick(_ index: Int) {
        guard nights.indices.contains(index) else { return }
        withMotion(Motion.snappy) { chosen = nights[index].start }
    }
}

private struct SleepNightContent: View {
    let night: SleepNightDetail
    let week: [SleepBar]
    /// The night against your usual; empty before a week of nights.
    let usual: [UsualRow]
    let normalDays: Int

    var body: some View {
        HealthStatsCard(title: "Summary", items: summary, note: note)
            .scrollReveal()
        UsualRangeCard(rows: usual, tint: Palette.sleep,
                       waiting: "After a week of nights with your band, Tether learns your usual sleep and shows "
                           + "where each night stands.",
                       daysOfData: normalDays)
            .scrollReveal()
        if !night.naps.isEmpty {
            SleepNapsCard(night: night)
                .scrollReveal()
        }
        if !night.segments.isEmpty {
            SleepStagesCard(night: night)
                .scrollReveal()
        }
        if !night.stages.isEmpty {
            SleepStageListCard(stages: night.stages, estimated: night.estimated)
                .scrollReveal()
        }
        if !night.notes.isEmpty {
            SleepNotesCard(notes: night.notes, estimated: night.estimated)
                .scrollReveal()
        }
        SleepWakesCard(night: night)
            .scrollReveal()
        SleepWeekCard(bars: week, chosenDay: night.day)
            .scrollReveal()
    }

    private var summary: [HealthStat] {
        var items = [HealthStat(label: "Time in bed", value: Format.minutes(night.inBedMinutes))]
        if let efficiency = night.efficiency {
            items.append(HealthStat(label: "Efficiency", value: "\(efficiency)%", tint: Palette.sleep))
        }
        if let score = night.score {
            items.append(HealthStat(label: "Sleep score", value: "\(score)", tint: Palette.sleep))
        }
        items.append(HealthStat(label: "Times awake", value: "\(night.awakenings)"))
        return items
    }

    private var note: String? {
        var lines: [String] = []
        if night.efficiency != nil { lines.append("Efficiency is how much of your time in bed you were asleep.") }
        if night.stages.isEmpty {
            lines.append("There are no sleep stages for this night: Tether doesn't have the band's minute-by-minute record of it.")
        } else if night.estimated {
            lines.append("The stages are Tether's estimate, so they won't match your band's screen minute for minute.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

// MARK: - Stages

/// The stages through the night, one row each: awake at the top, deep at the bottom.
private struct SleepStagesCard: View {
    let night: SleepNightDetail

    var body: some View {
        Card(tint: Palette.sleep) {
            Text("Sleep stages").font(.cardTitle)
            if night.estimated {
                Text("Estimated by Tether from your band's heart and movement readings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SleepStagesChart(night: night)
                .accessibilityLabel("Sleep stages through the night, from \(Format.clock(night.start)) to \(Format.clock(night.end)).")
        }
    }
}

private struct SleepStagesChart: View {
    let night: SleepNightDetail

    var body: some View {
        Chart(night.segments) { segment in
            BarMark(xStart: .value("Start", segment.start), xEnd: .value("End", segment.end),
                    y: .value("Stage", segment.stage.name), height: .ratio(0.85))
                .cornerRadius(3)
                .foregroundStyle(by: .value("Stage", segment.stage.name))
        }
        .chartForegroundStyleScale(domain: HealthStyle.sleepLabels, range: HealthStyle.sleepColors)
        .chartYScale(domain: HealthStyle.stageRows)
        .chartXScale(domain: span)
        .chartLegend(.hidden)
        .healthHourAxis(every: 2)
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisValueLabel().font(.caption)
            }
        }
        .frame(height: 190)
    }

    /// The night, stretched to any stage that runs past its ends.
    private var span: ClosedRange<Date> {
        let start = Swift.min(night.start, night.segments.first?.start ?? night.start)
        let end = Swift.max(night.end, night.segments.map { $0.end }.max() ?? night.end)
        return start...Swift.max(end, start.addingTimeInterval(60))
    }
}

/// Minutes and share of the night in each stage.
private struct SleepStageListCard: View {
    let stages: [SleepStageShare]
    let estimated: Bool

    var body: some View {
        Card(tint: Palette.sleep) {
            Text("Time in each stage").font(.cardTitle)
            SleepStageBar(stages: stages, estimated: estimated)
            ForEach(stages) { share in
                SleepStageRow(share: share)
            }
        }
    }
}

private struct SleepStageRow: View {
    let share: SleepStageShare
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            HStack(spacing: 10) {
                Circle()
                    .fill(share.stage.color)
                    .frame(width: 10, height: 10)
                Text(share.stage.name)
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Text(verbatim: "\(Format.minutes(share.minutes)), \(share.percent)%")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.body)
        .accessibilityElement(children: .combine)
    }
}

/// Notes on the night's stages, written by Tether's rules.
private struct SleepNotesCard: View {
    let notes: [String]
    let estimated: Bool

    var body: some View {
        Card(tint: Palette.sleep) {
            Text("What your night shows").font(.cardTitle)
            ForEach(notes, id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(Palette.sleep)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(note)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(estimated
                 ? "Written by Tether's rules from its estimate of your stages, so take them as a rough guide."
                 : "Written by Tether's rules from your band's stages.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Waking up

/// How often you woke up, and when: "Awake at 2:14 AM for 6 min".
/// The day's other sleeps: an afternoon nap, an evening sleep. The band sends each one when it ends.
private struct SleepNapsCard: View {
    let night: SleepNightDetail

    var body: some View {
        Card(tint: Palette.sleep) {
            Text(night.naps.count == 1 ? "Nap" : "Naps").font(.cardTitle)
            Text("\(Format.minutes(night.totalMinutes)) asleep in all")
                .font(.headline)
            ForEach(night.naps) { nap in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(Palette.sleep)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text("\(HealthWords.span(nap.start, nap.end)), \(Format.minutes(nap.minutes))")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct SleepWakesCard: View {
    let night: SleepNightDetail

    var body: some View {
        Card(tint: Palette.sleep) {
            Text("Times awake").font(.cardTitle)
            Text(HealthWords.wakeUps(night.awakenings))
                .font(.headline)
            ForEach(night.wakes) { wake in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(Palette.sleepAwake)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text("Awake at \(Format.clock(wake.at)) for \(Format.minutes(wake.minutes))")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - The week

/// The last 7 nights as bars stacked by stage, or by time asleep when a night has no stages. The chosen
/// night is drawn at full strength.
private struct SleepWeekCard: View {
    let bars: [SleepBar]
    let chosenDay: String

    var body: some View {
        Card(tint: Palette.sleep) {
            Text("Last 7 nights").font(.cardTitle)
            SleepWeekChart(bars: bars, chosenDay: chosenDay)
                .accessibilityLabel(label)
        }
    }

    private var label: String {
        var asleep: [String: Int] = [:]
        for bar in bars where bar.label != SleepStage.awake.name {
            asleep[bar.day, default: 0] += bar.minutes
        }
        let nights = asleep.values.filter { $0 > 0 }
        guard !nights.isEmpty else { return "Sleep over the last 7 nights, none recorded." }
        let average = nights.reduce(0, +) / nights.count
        return "Sleep over the last 7 nights, \(HealthWords.spokenMinutes(average)) a night on average."
    }
}

private struct SleepWeekChart: View {
    let bars: [SleepBar]
    let chosenDay: String

    var body: some View {
        let showsChosen = bars.contains { $0.day == chosenDay }
        Chart(bars) { bar in
            BarMark(x: .value("Night", bar.date, unit: .day), y: .value("Hours", Double(bar.minutes) / 60))
                .foregroundStyle(by: .value("Stage", bar.label))
                .opacity(!showsChosen || bar.day == chosenDay ? 1 : 0.55)
        }
        .chartForegroundStyleScale(domain: HealthStyle.sleepLabels, range: HealthStyle.sleepColors)
        .chartLegend(.hidden)
        .healthDayAxis(every: 1, format: Date.FormatStyle.dateTime.weekday(.narrow))
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let hours = value.as(Double.self) {
                        Text("\(Int(hours)) h")
                    }
                }
                .font(.caption)
            }
        }
        .frame(height: 180)
    }
}
