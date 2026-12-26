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
/// pace than the page, so it seems to sit further back (`parallax`).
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
                .foregroundStyle(Palette.quiet)
            number
            if let detail {
                Text(detail.unbroken)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .parallax(0.3)
    }
}

/// A hero number that counts up when it first shows.
struct HealthNumber: View {
    let value: Int
    var unit: String? = nil
    let tint: Color

    var body: some View {
        HealthFigure(unit: unit) {
            RollingNumber(value: value, font: nil, tint: tint)
                .numberFont(size: 56)
        }
    }
}

/// A hero number, or a length of time, with its unit beside it, or under it at the largest text sizes. One too wide
/// for the page shrinks rather than breaks.
struct HealthFigure<Number: View>: View {
    private let unit: String?
    private let number: Number
    @Environment(\.dynamicTypeSize) private var typeSize

    init(unit: String? = nil, @ViewBuilder number: () -> Number) {
        self.unit = unit
        self.number = number()
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        layout {
            number
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let unit {
                Text(unit)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .foregroundStyle(Palette.quiet)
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
            .foregroundStyle(Palette.quiet)
            .padding(.vertical, 8)
    }
}

/// ‹ Today ›: steps back through the days, or nights, the store keeps. At the largest text sizes the day stands
/// above the buttons, so that it has the whole width.
struct HealthDaySwitcher: View {
    let title: String
    let canGoBack: Bool
    let canGoForward: Bool
    var unit = "day"
    let onBack: () -> Void
    let onForward: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    name
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        back
                        Spacer(minLength: 12)
                        forward
                    }
                }
            } else {
                HStack(spacing: 12) {
                    back
                    name
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    forward
                }
            }
        }
        .sensoryFeedback(.selection, trigger: title)
    }

    private var name: some View {
        Text(title)
            .font(.headline)
            .frame(maxWidth: .infinity)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
    }

    private var back: some View {
        step("chevron.left", action: onBack)
            .disabled(!canGoBack)
            .accessibilityLabel("Previous \(unit)")
    }

    private var forward: some View {
        step("chevron.right", action: onForward)
            .disabled(!canGoForward)
            .accessibilityLabel("Next \(unit)")
    }

    private func step(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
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
                .foregroundStyle(Palette.quiet)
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
                    .foregroundStyle(Palette.quiet)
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
    /// An old reading is grey, and so is its level.
    var stale = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let head = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center))
        Card(tint: tint) {
            head {
                Text(title).font(.cardTitle)
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }
                Chip(text: level, tint: stale ? Palette.quiet : levelTint)
            }
            RangeBar(value: Double(value), scale: scale, normal: typical, tint: stale ? Palette.quiet : tint, unit: unit)
            HStack {
                Text("\(Int(scale.lowerBound))\(unit)")
                Spacer()
                Text("\(Int(scale.upperBound))\(unit)")
            }
            .font(.caption)
            .foregroundStyle(Palette.quiet)
            .accessibilityHidden(true)
            Text(advice.unbroken)
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Small values in a two-column grid, or one under another at the largest text sizes, for a screen's stats card,
/// with an optional line under them.
struct HealthStatsCard: View {
    let title: String
    let items: [HealthStat]
    var note: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let column = GridItem(.flexible(), spacing: 14, alignment: .leading)
        Card {
            Text(title).font(.cardTitle)
            LazyVGrid(columns: typeSize.isAccessibilitySize ? [column] : [column, column],
                      alignment: .leading, spacing: 14) {
                ForEach(items) { item in
                    Metric(value: item.value, label: item.label, tint: item.tint)
                }
            }
            if let note {
                Text(note.unbroken)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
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
            .foregroundStyle(Palette.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}
