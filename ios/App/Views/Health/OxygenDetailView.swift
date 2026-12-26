// Blood oxygen: the latest reading against the typical range, 95 to 100%, and the readings of the last
// 7 or 30 days over that range.
import SwiftUI

struct OxygenDetailView: View {
    @ObservedObject var model: TodayModel
    @State private var range = VitalRange.week

    var body: some View {
        let snapshot = model.snapshot
        let series = range == .week ? snapshot.oxygenWeek : snapshot.oxygenMonth
        HealthScreen(title: "Blood oxygen", tint: Palette.oxygen, glow: Palette.oxygenGlow) {
            OxygenHeader(latest: snapshot.oxygen)
        } content: {
            if let latest = snapshot.oxygen {
                OxygenRangeCard(latest: latest)
                    .scrollReveal()
            }
            if snapshot.oxygenMonth.points.isEmpty {
                HealthEmptyState(systemName: "drop.fill", title: "No recent readings",
                                 message: "Measure blood oxygen on your band to see it here.", tint: Palette.oxygen)
                    .scrollReveal()
            } else {
                VitalRangePicker(range: $range)
                    .padding(.top, 6)
                VitalReadingsCard(series: series, range: range, name: "Blood oxygen", tint: Palette.oxygen,
                                  unit: "%", bands: [VitalBand(low: 95, high: 100, opacity: 0.12)],
                                  scale: Swift.min((series.lowest ?? 90) - 2, 88)...100)
                    .scrollReveal()
                HealthStatsCard(title: range.title, items: oxygenStats(series))
                    .scrollReveal()
            }
        }
    }
}

private struct OxygenHeader: View {
    let latest: VitalLatest?

    var body: some View {
        if let latest {
            HealthHero(caption: "Latest", detail: HealthWords.measured(latest)) {
                HealthNumber(value: latest.value, unit: "%",
                             tint: HealthWords.isStale(latest.at) ? Palette.quiet : Palette.oxygen)
            }
        } else {
            HealthHero(caption: "Latest", detail: "Measure blood oxygen on your band to see it here.") {
                HealthNoNumber(text: "No reading yet")
            }
        }
    }
}

/// Where the latest reading sits against 95 to 100%.
private struct OxygenRangeCard: View {
    let latest: VitalLatest

    var body: some View {
        let level = OxygenLevel(percent: latest.value)
        HealthRangeCard(title: "Typical range", value: latest.value, scale: 80...100, typical: 95...100,
                        tint: Palette.oxygen, unit: "%", level: level.word, levelTint: level.tint,
                        advice: level.advice, stale: HealthWords.isStale(latest.at))
    }
}

/// Lowest and average, and how many readings there were.
private func oxygenStats(_ series: VitalSeries) -> [HealthStat] {
    var items: [HealthStat] = []
    if let lowest = series.lowest { items.append(HealthStat(label: "Lowest", value: "\(lowest)%")) }
    if let average = series.average {
        items.append(HealthStat(label: "Average", value: "\(average)%", tint: Palette.oxygen))
    }
    items.append(HealthStat(label: "Readings", value: Format.number(series.points.count)))
    return items
}
