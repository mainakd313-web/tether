// Sleep: one night at a time, last night first. Time asleep, time in bed, efficiency, the night against your
// usual, the stages through the night (the band's, or Tether's estimate), the time in each stage, notes on
// them, when you woke up, and the last 7 nights. A day without a night shows its nap, which isn't compared
// with your nights.
import Charts
import Fit3Kit
import SwiftUI

struct SleepDetailView: View {
    @ObservedObject var model: TodayModel
    /// The day of the chosen night, "YYYY-MM-DD"; nil means the last night.
    @State private var chosen: String?

    var body: some View {
        let snapshot = model.snapshot
        let nights = snapshot.nights
        let index = chosenIndex(nights)
        HealthScreen(title: "Sleep", tint: Palette.sleep, glow: Palette.sleepGlow) {
            SleepHeader(nights: nights, index: index, today: snapshot.today, chosen: $chosen)
        } content: {
            if let index {
                SleepNightContent(night: nights[index], week: snapshot.sleepWeek,
                                  usual: usualRows(snapshot, night: nights[index]),
                                  usualNights: snapshot.usualDays(.sleep))
            } else {
                HealthEmptyState(systemName: "bed.double.fill", title: "No sleep yet",
                                 message: "Wear your band tonight to see your sleep here.", tint: Palette.sleep)
                    .scrollReveal()
            }
        }
    }

    /// The night's time asleep and deep sleep against your usual.
    private func usualRows(_ snapshot: TodaySnapshot, night: SleepNightDetail) -> [UsualRow] {
        let name = HealthRules.nightName(day: night.day, today: snapshot.today)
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
        if let chosen, let index = nights.firstIndex(where: { $0.day == chosen }) { return index }
        return nights.isEmpty ? nil : nights.count - 1
    }
}

/// ‹ Last night ›, then the time asleep.
private struct SleepHeader: View {
    let nights: [SleepNightDetail]
    let index: Int?
    let today: String
    @Binding var chosen: String?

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
        withMotion(Motion.snappy) { chosen = nights[index].day }
    }
}

private struct SleepNightContent: View {
    let night: SleepNightDetail
    let week: [SleepBar]
    /// The night against your usual; empty before a week of nights.
    let usual: [UsualRow]
    /// Nights with your band so far, for a usual.
    let usualNights: Int

    var body: some View {
        HealthStatsCard(title: "Summary", items: summary, note: night.note)
            .scrollReveal()
        if night.isNight {
            UsualRangeCard(rows: usual, tint: Palette.sleep,
                           waiting: "After a week of nights with your band, Tether learns your usual sleep and shows "
                               + "where each night stands.",
                           daysOfData: usualNights, unit: "nights")
                .scrollReveal()
        }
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
        if let awakenings = night.awakenings {
            SleepWakesCard(awakenings: awakenings, wakes: night.wakes)
                .scrollReveal()
        }
        if week.contains(where: { $0.minutes > 0 }) {
            SleepWeekCard(bars: week, chosenDay: night.day)
                .scrollReveal()
        }
    }

    private var summary: [HealthStat] {
        var items = [HealthStat(label: "Time in bed", value: Format.minutes(night.inBedMinutes))]
        if let efficiency = night.efficiency {
            items.append(HealthStat(label: "Efficiency", value: "\(efficiency)%", tint: Palette.sleep))
        }
        if let score = night.score {
            items.append(HealthStat(label: "Sleep score", value: "\(score)", tint: Palette.sleep))
        }
        if let awakenings = night.awakenings {
            items.append(HealthStat(label: "Times awake", value: "\(awakenings)"))
        }
        return items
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
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SleepStagesChart(night: night)
                .accessibilityLabel("Sleep stages through the \(night.isNight ? "night" : "nap"), "
                    + "from \(Format.clock(night.start)) to \(Format.clock(night.end)).")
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
        .healthHourAxis(every: labels.every, labels.unit, in: span)
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisValueLabel().font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .frame(height: 190)
    }

    /// Every second hour has its label. A short sleep can lie between two of those, so it has every hour's, and a nap
    /// of less than an hour has one every 15 minutes.
    private var labels: (every: Int, unit: Calendar.Component) {
        if night.inBedMinutes < 60 { return (15, .minute) }
        return (night.inBedMinutes < 240 ? 1 : 2, .hour)
    }

    /// The night from bedtime on, as long as it was, stretched to any stage that runs past its ends.
    private var span: ClosedRange<Date> {
        let start = Swift.min(night.start, night.segments.first?.start ?? night.start)
        let wake = night.start.addingTimeInterval(TimeInterval(night.inBedMinutes) * 60)
        let end = Swift.max(wake, night.segments.map { $0.end }.max() ?? wake)
        return start...Swift.max(end, start.addingTimeInterval(60))
    }
}

/// Minutes in each stage, and each stage's share of the time asleep.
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
            Text(verbatim: time)
                .monospacedDigit()
                .foregroundStyle(Palette.quiet)
        }
        .font(.body)
        .accessibilityElement(children: .combine)
    }

    /// "1 h 12 min, 17%"; the time awake has no share, because the shares are of the time asleep.
    private var time: String {
        let minutes = Format.minutes(share.minutes)
        return share.percent.map { "\(minutes), \($0)%" } ?? minutes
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
                    Text(note.unbroken)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(estimated
                 ? "Written by Tether's rules from its estimate of your stages, so take them as a rough guide."
                 : "Written by Tether's rules from your band's stages.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Naps

/// The day's other sleeps: an afternoon nap, an evening sleep. The band sends each one when it ends.
private struct SleepNapsCard: View {
    let night: SleepNightDetail

    var body: some View {
        Card(tint: Palette.sleep) {
            Text(title).font(.cardTitle)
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

    /// On a day without a night the longest nap is the screen's own, and these come beside it.
    private var title: String {
        if night.isNight { return night.naps.count == 1 ? "Nap" : "Naps" }
        return night.naps.count == 1 ? "Another nap" : "More naps"
    }
}

// MARK: - Waking up

/// How often you woke up, and when: "Awake at 2:14 AM for 6 min".
private struct SleepWakesCard: View {
    let awakenings: Int
    let wakes: [SleepWake]

    var body: some View {
        Card(tint: Palette.sleep) {
            Text("Times awake").font(.cardTitle)
            Text(HealthWords.wakeUps(awakenings))
                .font(.headline)
            ForEach(wakes) { wake in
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
        for bar in bars { asleep[bar.day] = bar.asleep }
        let nights = asleep.values.filter { $0 > 0 }
        guard !nights.isEmpty else { return "Sleep over the last 7 nights, none recorded." }
        let average = Int((Double(nights.reduce(0, +)) / Double(nights.count)).rounded())
        return "Sleep over the last 7 nights, \(HealthWords.spokenMinutes(average)) a night on average."
    }
}

private struct SleepWeekChart: View {
    let bars: [SleepBar]
    let chosenDay: String

    var body: some View {
        let showsChosen = bars.contains { $0.day == chosenDay && $0.minutes > 0 }
        Chart(bars) { bar in
            BarMark(x: .value("Night", bar.date, unit: .day), y: .value("Hours", Double(bar.minutes) / 60))
                .foregroundStyle(by: .value("Stage", bar.label))
                .opacity(!showsChosen || bar.day == chosenDay ? 1 : 0.55)
        }
        .chartForegroundStyleScale(domain: HealthStyle.sleepLabels, range: HealthStyle.sleepColors)
        .chartLegend(.hidden)
        .healthDayAxis(every: 1, format: Date.FormatStyle.dateTime.weekday(.narrow), in: nil)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let hours = value.as(Double.self) {
                        let minutes = Int((hours * 60).rounded())
                        Text(minutes == 0 ? "0h" : Format.shortDuration(minutes)).foregroundStyle(Palette.quiet)
                    }
                }
                .font(.caption)
            }
        }
        .frame(height: 180)
    }
}
