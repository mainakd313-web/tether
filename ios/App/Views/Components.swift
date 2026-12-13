// Small building blocks shared by Tether's screens: card titles, numbers, rings, the live heart, status
// marks, range bars and the drifting backdrop of detail screens. ios/DESIGN.md says when to use each.
import SwiftUI

extension View {
    /// The page behind a screen: true black in dark mode, cool paper in light mode, with soft pools of the data
    /// colours. The pools stay put while the cards scroll over them, so the glass always has light to bend.
    /// Give a health screen its metric's two colours; other screens use them all.
    func screenBackground(_ colors: [Color] = GlowField.everyMetric) -> some View {
        background { GlowField(colors: colors) }
            .scrollContentBackground(.hidden)
    }
}

/// The page colour with pools of light in it: see `screenBackground`. Nothing in it moves, so it costs nothing
/// while scrolling. With Reduce Transparency on it is the plain page colour, as the glass turns solid too.
struct GlowField: View {
    static let everyMetric = [Palette.steps, Palette.oxygen, Palette.sleep, Palette.heart]

    /// Where the pools sit, as fractions of the screen, from the top down, alternating sides.
    private static let spots = [UnitPoint(x: 0, y: 0.06), UnitPoint(x: 1, y: 0.32),
                                UnitPoint(x: 0, y: 0.62), UnitPoint(x: 1, y: 0.94)]

    private let colors: [Color]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(colors: [Color]) {
        self.colors = colors.isEmpty ? Self.everyMetric : colors
    }

    var body: some View {
        GeometryReader { geometry in
            let reach = geometry.size.width * 0.95
            let strength = scheme == .dark ? 0.32 : 0.24
            ZStack {
                Palette.background
                if !reduceTransparency {
                    ForEach(Self.spots.indices, id: \.self) { index in
                        RadialGradient(colors: [colors[index % colors.count].opacity(strength), .clear],
                                       center: Self.spots[index], startRadius: 0, endRadius: reach)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Titles and icons

/// An SF Symbol on a soft tile of its colour, as at the start of a card's title.
struct GlowIcon: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1

    var body: some View {
        let side = size * scale
        Image(systemName: systemName)
            .font(.system(size: side * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A card's heading: its icon, its name and, when the card opens a screen, a chevron.
struct CardTitle: View {
    let title: String
    let systemName: String
    let tint: Color
    var opens = false

    var body: some View {
        HStack(spacing: 10) {
            GlowIcon(systemName: systemName, tint: tint)
            Text(title).font(.cardTitle).foregroundStyle(.primary)
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A short status word in a capsule of its colour: "Normal", "Low", "Passed".
struct Chip: View {
    let text: String
    var systemName: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemName { Image(systemName: systemName).imageScale(.small) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

// MARK: - Numbers

/// A number with its unit, rolling to each new value: "72 bpm". A nil font keeps the one around it.
struct ValueText: View {
    let value: String
    var unit: String? = nil
    var font: Font? = .cardNumber
    var tint: Color? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .contentTransition(.numericText())
            if let unit {
                Text(unit).font(.unit).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A whole number that counts up from zero the first time it appears, then rolls to each new value.
/// A nil font keeps the one around it, such as `.numberFont(size: 56)`.
struct RollingNumber: View {
    let value: Int
    var font: Font? = .heroNumber
    var tint: Color? = nil
    @State private var shown: Int? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let current = shown ?? (reduceMotion ? value : 0)
        Text(Format.number(current))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(tint ?? .primary)
            .contentTransition(.numericText(value: Double(current)))
            .onAppear { roll(to: value) }
            .onChange(of: value) { _, new in roll(to: new) }
            .accessibilityLabel(Format.number(value))
    }

    private func roll(to new: Int) {
        guard shown != new else { return }
        if reduceMotion {
            shown = new
        } else {
            withAnimation(Motion.smooth.delay(shown == nil ? 0.15 : 0)) { shown = new }
        }
    }
}

// MARK: - Rings and bars

/// A ring that fills to `progress` (0 to 1; more shows a full ring) in a gradient from `glow` to `tint`,
/// sweeping round when it first appears. Give it a frame; the label sits in the middle.
struct ProgressRing<Label: View>: View {
    let progress: Double
    let tint: Color
    let glow: Color
    let lineWidth: CGFloat
    private let label: Label
    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(progress: Double, tint: Color, glow: Color, lineWidth: CGFloat = 12, @ViewBuilder label: () -> Label) {
        self.progress = progress
        self.tint = tint
        self.glow = glow
        self.lineWidth = lineWidth
        self.label = label()
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(shown, 0), 1))
                .stroke(AngularGradient(colors: [glow, tint], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            label
        }
        .padding(lineWidth / 2)
        .onAppear { fill(to: progress) }
        .onChange(of: progress) { _, new in fill(to: new) }
    }

    private func fill(to value: Double) {
        if reduceMotion {
            shown = value
        } else {
            withAnimation(Motion.bouncy.delay(0.15)) { shown = value }
        }
    }
}

extension ProgressRing where Label == EmptyView {
    init(progress: Double, tint: Color, glow: Color, lineWidth: CGFloat = 12) {
        self.init(progress: progress, tint: tint, glow: glow, lineWidth: lineWidth) { EmptyView() }
    }
}

/// Where a reading sits against its typical range: the track spans `scale`, the typical part is tinted
/// and a dot marks the value.
struct RangeBar: View {
    let value: Double
    let scale: ClosedRange<Double>
    let normal: ClosedRange<Double>
    let tint: Color
    var unit = ""

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let low = position(normal.lowerBound, width)
            let high = position(normal.upperBound, width)
            let dot = min(max(position(value, width) - 8, 0), max(width - 16, 0))
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surfaceRaised).frame(height: 8)
                Capsule().fill(tint.opacity(0.35)).frame(width: max(high - low, 8), height: 8).offset(x: low)
                Circle()
                    .fill(tint)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(Palette.surface, lineWidth: 3))
                    .offset(x: dot)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("\(Int(value.rounded()))\(unit). Typical range \(Int(normal.lowerBound)) to \(Int(normal.upperBound))\(unit).")
    }

    private func position(_ number: Double, _ width: CGFloat) -> CGFloat {
        let span = scale.upperBound - scale.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(max(number, scale.lowerBound), scale.upperBound)
        return CGFloat((clamped - scale.lowerBound) / span) * width
    }
}

// MARK: - Life

/// A heart that beats at `bpm` while it is on screen: a strong beat, then a softer one. It stays still
/// under Reduce Motion, in Low Power Mode, in the background and when there is no reading.
struct LiveHeart: View {
    let bpm: Int?
    var size: CGFloat = 20
    var tint: Color = Palette.heart
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let rate = bpm ?? 0
        let still = reduceMotion || !visible || scenePhase != .active || rate <= 0
            || ProcessInfo.processInfo.isLowPowerModeEnabled
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            Image(systemName: "heart.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .scaleEffect(still ? 1 : Self.beat(at: context.date.timeIntervalSinceReferenceDate, bpm: rate))
                .shadow(color: scheme == .dark ? tint.opacity(0.5) : .clear, radius: 6)
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityHidden(true)
    }

    /// 1 at rest, swelling twice in each beat.
    static func beat(at time: TimeInterval, bpm: Int) -> CGFloat {
        let period = 60 / Double(min(max(bpm, 30), 220))
        let phase = time.truncatingRemainder(dividingBy: period) / period
        let first = exp(-pow((phase - 0.10) / 0.055, 2))
        let second = exp(-pow((phase - 0.30) / 0.06, 2))
        return CGFloat(1 + 0.16 * first + 0.08 * second)
    }
}

/// A dot in the link's colour. While Tether is still searching or connecting, a ring ripples out of it.
struct StatusDot: View {
    let link: BandManager.Link
    var size: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(link.tint)
            .frame(width: size, height: size)
            .background {
                if link.isBusy && !reduceMotion {
                    Circle()
                        .stroke(link.tint, lineWidth: 1.5)
                        .phaseAnimator([false, true]) { ring, spread in
                            ring.scaleEffect(spread ? 2.8 : 1).opacity(spread ? 0 : 0.9)
                        } animation: { spread in
                            spread ? .easeOut(duration: 1.3) : nil
                        }
                }
            }
            .accessibilityHidden(true)
    }
}

/// The band's state in a small glass capsule, for floating over content: a dot and a few words.
struct StatusCapsule: View {
    let link: BandManager.Link
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(link: link)
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// A slowly drifting wash of a metric's colours behind a detail screen's header, fading into the page at
/// the bottom. Still under Reduce Motion and in Low Power Mode, and paused off screen.
struct AmbientBackground: View {
    let tint: Color
    let glow: Color
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let still = reduceMotion || !visible || ProcessInfo.processInfo.isLowPowerModeEnabled
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { context in
            Self.mesh(time: still ? 0 : context.date.timeIntervalSinceReferenceDate,
                      tint: tint, glow: glow, dark: scheme == .dark)
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityHidden(true)
    }

    private static func mesh(time: TimeInterval, tint: Color, glow: Color, dark: Bool) -> MeshGradient {
        // Work in Double: a Float can't hold seconds since 2001 finely enough to animate.
        let dx = Float(sin(time * 0.31) * 0.14)
        let dy = Float(cos(time * 0.23) * 0.10)
        let strong = dark ? 0.55 : 0.38
        let soft = dark ? 0.30 : 0.20
        let points: [SIMD2<Float>] = [
            SIMD2(0, 0), SIMD2(0.5, 0), SIMD2(1, 0),
            SIMD2(0, 0.5), SIMD2(0.5 + dx, 0.45 + dy), SIMD2(1, 0.5),
            SIMD2(0, 1), SIMD2(0.5, 1), SIMD2(1, 1),
        ]
        // The bottom row is the page colour made clear, so the wash fades into whatever lies below: the
        // page's glow field, or the plain page.
        let page = Palette.background.opacity(0)
        let colors: [Color] = [
            glow.opacity(strong), tint.opacity(strong), glow.opacity(soft),
            tint.opacity(soft), glow.opacity(strong * 0.8), tint.opacity(soft * 0.8),
            page, page, page,
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }
}
