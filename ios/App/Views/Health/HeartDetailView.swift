// Heart rate: the latest reading against the typical range at rest, a day's heart rate in 10-minute
// stretches, lowest to highest, with the average of each as a dot, and that day's resting heart rate
// against your usual.
import Charts
import SwiftUI

struct HeartDetailView: View {
    @ObservedObject var model: TodayModel
    /// The day shown in the chart: 0 is today.
    @State private var daysBack = 0

    var body: some View {
        let snapshot = model.snapshot
        let detail = model.heartDay(snapshot.dayKey(back: daysBack))
        HealthScreen(title: "Heart rate", tint: Palette.heart, glow: Palette.heartGlow) {
            HeartHeader(latest: snapshot.heart)
        } content: {
            if let latest = snapshot.heart {
                HeartRangeCard(bpm: latest.value)
                    .scrollReveal()
            }
            HealthDaySwitcher(title: Format.dayTitle(detail.start), canGoBack: daysBack < snapshot.maxDaysBack,
                              canGoForward: daysBack > 0,
                              onBack: { withMotion(Motion.snappy) { daysBack += 1 } },
                              onForward: { withMotion(Motion.snappy) { daysBack -= 1 } })
                .padding(.top, 6)
            if detail.points.isEmpty {
                HealthEmptyState(systemName: "heart.fill", title: "No heart rate for this day",
                                 message: "Wear your band to see your heart rate here.", tint: Palette.heart)
                    .scrollReveal()
            } else {
                HeartDayCard(detail: detail)
                    .scrollReveal()
                HealthStatsCard(title: "This day", items: heartStats(detail),
                                note: "Resting is your lowest 10-minute average of the day.")
                    .scrollReveal()
            }
            UsualRangeCard(rows: usualRows(snapshot, detail: detail), tint: Palette.heart,
                           waiting: "After a week of wearing your band, nights included, Tether learns your usual "
                               + "resting heart rate and shows where each day stands.",
                           daysOfData: snapshot.normalDays)
                .scrollReveal()
        }
    }

    /// The day's resting heart rate against your usual.
    private func usualRows(_ snapshot: TodaySnapshot, detail: HeartDayDetail) -> [UsualRow] {
        guard let normal = snapshot.normal(.restingHeart) else { return [] }
        return [UsualRow(name: "Resting heart rate", normal: normal, value: detail.resting.map(Double.init),
                         valueName: daysBack == 0 ? "Today" : "This day")]
    }
}

/// The latest reading, with a heart beating at its pace.
private struct HeartHeader: View {
    let latest: VitalLatest?

    var body: some View {
        if let latest {
            let stale = HealthWords.isStale(latest.at)
            let measured = HealthWords.measured(latest.at)
            HealthHero(caption: "Latest", detail: stale ? measured + ". Measure on your band for a new reading." : measured) {
                HStack(alignment: .center, spacing: 12) {
                    LiveHeart(bpm: stale ? nil : latest.value, size: 34)
                    HealthNumber(value: latest.value, unit: "bpm", tint: Palette.heart)
                }
            }
        } else {
            HealthHero(caption: "Latest", detail: "Wear your band to see your heart rate here.") {
                HealthNoNumber(text: "No reading yet")
            }
        }
    }
}

/// Where the latest reading sits against 60 to 100 bpm, the typical range at rest.
private struct HeartRangeCard: View {
    let bpm: Int

    var body: some View {
        let level = HeartLevel(bpm: bpm)
        HealthRangeCard(title: "Typical range", value: bpm, scale: 40...160, typical: 60...100, tint: Palette.heart,
                        unit: " bpm", level: level.word, levelTint: level.tint, advice: level.advice)
    }
}

/// A day's heart rate. Pressing and dragging picks a 10-minute stretch.
private struct HeartDayCard: View {
    let detail: HeartDayDetail
    @State private var selected: Date?

    var body: some View {
        let picked = pickedPoint
        Card(tint: Palette.heart) {
            HealthChartCallout(title: callTitle(picked), value: callValue(picked))
            HeartDayChart(detail: detail, picked: picked, selected: $selected)
                .accessibilityLabel(label)
        }
        .sensoryFeedback(.selection, trigger: picked?.at)
    }

    /// The stretch nearest the finger, if one is within half an hour.
    private var pickedPoint: HeartPoint? {
        guard let selected,
              let nearest = detail.points.min(by: {
                  abs($0.at.timeIntervalSince(selected)) < abs($1.at.timeIntervalSince(selected))
              }) else { return nil }
        return abs(nearest.at.timeIntervalSince(selected)) <= 1_800 ? nearest : nil
    }

    private func callTitle(_ picked: HeartPoint?) -> String {
        guard let picked else { return "Lowest to highest" }
        return "\(Format.clock(picked.at)), average \(picked.average) bpm"
    }

    private func callValue(_ picked: HeartPoint?) -> String {
        if let picked { return HealthWords.spread(picked.low, picked.high, unit: " bpm") }
        guard let low = detail.lowest, let high = detail.highest else { return "No readings" }
        return HealthWords.spread(low, high, unit: " bpm")
    }

    private var label: String {
        let day = HealthWords.dayPhrase(detail.start)
        guard let low = detail.lowest, let high = detail.highest else { return "Heart rate \(day), no readings." }
        return "Heart rate \(day), from \(low) to \(high) bpm."
    }
}

private struct HeartDayChart: View {
    let detail: HeartDayDetail
    let picked: HeartPoint?
    @Binding var selected: Date?

    var body: some View {
        Chart {
            RectangleMark(xStart: .value("Start", detail.start), xEnd: .value("End", detail.end),
                          yStart: .value("Typical low", 60), yEnd: .value("Typical high", 100))
                .foregroundStyle(Palette.heart.opacity(0.12))
            ForEach(detail.points) { point in
                BarMark(x: .value("Time", point.at), yStart: .value("Lowest", point.low),
                        yEnd: .value("Highest", point.high), width: .fixed(3))
                    .cornerRadius(1.5)
                    .foregroundStyle(HealthStyle.heartBars)
                    .opacity(0.45)
                PointMark(x: .value("Time", point.at), y: .value("Average", point.average))
                    .symbolSize(12)
                    .foregroundStyle(Palette.heart)
            }
            if let picked {
                RuleMark(x: .value("Chosen", picked.at))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
        }
        .chartXSelection(value: $selected)
        .chartXScale(domain: detail.start...detail.end)
        .chartYScale(domain: scale)
        .healthHourAxis(every: 6)
        .healthValueAxis()
        .frame(height: 230)
    }

    /// The day's readings and the typical range, with a little room around them.
    private var scale: ClosedRange<Int> {
        let low = Swift.min(detail.points.map { $0.low }.min() ?? 60, 60)
        let high = Swift.max(detail.points.map { $0.high }.max() ?? 100, 100)
        return (low - 10)...(high + 10)
    }
}

/// Resting, average, lowest and highest, as far as the day has them.
private func heartStats(_ detail: HeartDayDetail) -> [HealthStat] {
    var items: [HealthStat] = []
    if let resting = detail.resting {
        items.append(HealthStat(label: "Resting", value: "\(resting) bpm", tint: Palette.heart))
    }
    if let average = detail.average { items.append(HealthStat(label: "Average", value: "\(average) bpm")) }
    if let lowest = detail.lowest { items.append(HealthStat(label: "Lowest", value: "\(lowest) bpm")) }
    if let highest = detail.highest { items.append(HealthStat(label: "Highest", value: "\(highest) bpm")) }
    return items
}
