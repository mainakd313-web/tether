// The parts every health screen shares: the screen a Today card opens, the layout (a drifting wash of the
// metric's colour behind the header, a big number that scrolls slower than the page, cards that settle in
// as they arrive), the day switcher, the empty state and the line that Tether isn't a medical device.
import SwiftUI

/// The screen a Today card opens.
struct HealthDetailScreen: View {
    let metric: HealthMetric
    let model: TodayModel

    var body: some View {
        switch metric {
        case .steps: StepsDetailView(model: model, range: .day)
        case .stepsWeek: StepsDetailView(model: model, range: .week)
        case .heart: HeartDetailView(model: model)
        case .sleep: SleepDetailView(model: model)
        case .oxygen: OxygenDetailView(model: model)
        case .stress: StressDetailView(model: model)
        }
    }
}

/// A health screen: the header over a slowly drifting backdrop of the metric's colours, then the cards,
/// then the medical-device line.
struct HealthScreen<Header: View, Content: View>: View {
    let title: String
    let tint: Color
    let glow: Color
    private let header: Header
    private let content: Content

    init(title: String, tint: Color, glow: Color, @ViewBuilder header: () -> Header,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.tint = tint
        self.glow = glow
        self.header = header()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.cards) {
                header
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                    .background(alignment: .bottom) { HealthBackdrop(tint: tint, glow: glow) }
                content
                HealthDisclaimer()
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 32)
        }
        .tracksScrollOffset()
        .screenBackground(strength: 0.6)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The metric's colours drifting behind the header. It reaches up under the navigation bar and out to
/// the screen's edges, and stretches when the page is pulled down, so no gap ever shows above it.
private struct HealthBackdrop: View {
    let tint: Color
    let glow: Color

    var body: some View {
        AmbientBackground(tint: tint, glow: glow)
            .stretchy()
            .padding(.horizontal, -Spacing.page)
            .padding(.top, -320)
            .padding(.bottom, -36)
            .allowsHitTesting(false)
    }
}

/// The big number at the top of a health screen, with a line above and below it. It moves at a slower
/// pace than the page, so it seems to sit further back.
struct HealthHero<Number: View>: View {
    let caption: String
    var detail: String? = nil
    private let number: Number

    init(caption: String, detail: String? = nil, @ViewBuilder number: () -> Number) {
        self.caption = caption
        self.detail = detail
        self.number = number()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            number
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .parallax(0.3)
    }
}

/// A hero number that counts up when it first shows, with its unit beside it.
struct HealthNumber: View {
    let value: Int
    var unit: String? = nil
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            RollingNumber(value: value, font: nil, tint: tint)
                .numberFont(size: 56)
            if let unit {
                Text(unit)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Where a hero number goes when there is nothing to show yet.
struct HealthNoNumber: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.title, design: .rounded, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
    }
}

/// ‹ Today ›: steps back through the days, or nights, the store keeps.
struct HealthDaySwitcher: View {
    let title: String
    let canGoBack: Bool
    let canGoForward: Bool
    var unit = "day"
    let onBack: () -> Void
    let onForward: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(!canGoBack)
            .accessibilityLabel("Previous \(unit)")

            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)

            Button(action: onForward) {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .disabled(!canGoForward)
            .accessibilityLabel("Next \(unit)")
        }
        .sensoryFeedback(.selection, trigger: title)
    }
}

/// The line above a chart: the value under the finger, or a summary.
struct HealthChartCallout: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.rowNumber)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// What a screen shows before there is anything to show, and how to fill it.
struct HealthEmptyState: View {
    let systemName: String
    let title: String
    let message: String
    let tint: Color

    var body: some View {
        Card(tint: tint) {
            VStack(spacing: 10) {
                GlowIcon(systemName: systemName, tint: tint, size: 52)
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A reading's level against its typical range: the bar, the level in a chip and one plain sentence.
struct HealthRangeCard: View {
    let title: String
    let value: Int
    let scale: ClosedRange<Double>
    let typical: ClosedRange<Double>
    let tint: Color
    var unit = ""
    let level: String
    let levelTint: Color
    let advice: String

    var body: some View {
        Card(tint: tint) {
            HStack {
                Text(title).font(.cardTitle)
                Spacer(minLength: 8)
                Chip(text: level, tint: levelTint)
            }
            RangeBar(value: Double(value), scale: scale, normal: typical, tint: tint, unit: unit)
            HStack {
                Text("\(Int(scale.lowerBound))\(unit)")
                Spacer()
                Text("\(Int(scale.upperBound))\(unit)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            Text(advice)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Small values in a two-column grid, for a screen's stats card, with an optional line under them.
struct HealthStatsCard: View {
    let title: String
    let items: [HealthStat]
    var note: String? = nil

    var body: some View {
        Card {
            Text(title).font(.cardTitle)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    Metric(value: item.value, label: item.label, tint: item.tint)
                }
            }
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One value in a stats card.
struct HealthStat: Identifiable {
    let label: String
    let value: String
    var tint: Color? = nil
    var id: String { label }
}

/// The last line of every health screen.
struct HealthDisclaimer: View {
    var text = "Tether isn't a medical device. Readings come from your band and can be off."

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}
