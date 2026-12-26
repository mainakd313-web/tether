// Stress: the latest reading and its level on the band's 0 to 100 scale, and the readings of the last
// 7 or 30 days over three faint bands for low, medium and high.
import SwiftUI

struct StressDetailView: View {
    @ObservedObject var model: TodayModel
    @State private var range = VitalRange.week

    var body: some View {
        let snapshot = model.snapshot
        let series = range == .week ? snapshot.stressWeek : snapshot.stressMonth
        HealthScreen(title: "Stress", tint: Palette.stress, glow: Palette.stressGlow) {
            StressHeader(latest: snapshot.stress)
        } content: {
            if snapshot.stressMonth.points.isEmpty {
                HealthEmptyState(systemName: "brain.head.profile", title: "No recent readings",
                                 message: "Measure stress on your band to see it here.", tint: Palette.stress)
                    .scrollReveal()
            } else {
                VitalRangePicker(range: $range)
                VitalReadingsCard(series: series, range: range, name: "Stress", tint: Palette.stress, unit: "",
                                  bands: StressLevels.bands, scale: 0...100)
                    .scrollReveal()
                HealthStatsCard(title: range.title, items: stressStats(series))
                    .scrollReveal()
            }
            StressLevelsCard()
                .scrollReveal()
        }
    }
}

private struct StressHeader: View {
    let latest: VitalLatest?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let latest {
            let level = StressLevel(value: latest.value)
            let stale = HealthWords.isStale(latest.at)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            HealthHero(caption: "Latest", detail: HealthWords.measured(latest)) {
                layout {
                    HealthNumber(value: latest.value, tint: stale ? Palette.quiet : Palette.stress)
                    Chip(text: level.word, tint: stale ? Palette.quiet : level.tint)
                }
            }
        } else {
            HealthHero(caption: "Latest", detail: "Measure stress on your band to see it here.") {
                HealthNoNumber(text: "No reading yet")
            }
        }
    }
}

/// The band's three levels, as faint bands behind the readings.
private enum StressLevels {
    static let bands = [
        VitalBand(low: 0, high: 33, opacity: 0.05),
        VitalBand(low: 33, high: 66, opacity: 0.10),
        VitalBand(low: 66, high: 100, opacity: 0.16),
    ]
}

/// What the levels mean and where stress readings come from.
private struct StressLevelsCard: View {
    var body: some View {
        Card(tint: Palette.stress) {
            Text("Stress levels").font(.cardTitle)
            StressLevelRow(level: .low, range: "0 to 33")
            StressLevelRow(level: .medium, range: "34 to 66")
            StressLevelRow(level: .high, range: "67 to 100")
            Text("Stress is measured by your band from your heart rate. Measure it on the band any time.")
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StressLevelRow: View {
    let level: StressLevel
    let range: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center))
        layout {
            Chip(text: level.word, tint: level.tint)
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Text(range)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Palette.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Average and highest, and how many readings there were.
private func stressStats(_ series: VitalSeries) -> [HealthStat] {
    var items: [HealthStat] = []
    if let average = series.average {
        items.append(HealthStat(label: "Average", value: "\(average)", tint: Palette.stress))
    }
    if let highest = series.highest { items.append(HealthStat(label: "Highest", value: "\(highest)")) }
    items.append(HealthStat(label: "Readings", value: Format.number(series.points.count)))
    return items
}
