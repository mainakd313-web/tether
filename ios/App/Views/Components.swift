// Small building blocks shared by Tether's screens: card titles, numbers, rings, the live heart, status
// marks, range bars, the prism light behind every screen and the drifting backdrop of detail screens. ios/DESIGN.md says when to use each.
import SwiftUI

extension View {
    /// The page behind a screen: true black in dark mode, cool paper in light mode, with light split by a prism
    /// across it (`PrismField`). The light stays put while the cards scroll over it, so the glass always has
    /// something to bend. Health screens pass a lower strength, so their metric's own colours lead.
    func screenBackground(strength: Double = 1) -> some View {
        background { PrismField(strength: strength) }
            .scrollContentBackground(.hidden)
    }
}

/// The one light behind every prism effect: a white lamp beyond the screen's top-left corner. The page's
/// spectrum fans out from it, and each card's glint (`PrismRim`) sits on the side of the card that faces it,
/// so they agree, as they would under one real lamp.
enum PrismLight {
    /// Where the lamp is, in points from the screen's top-left corner.
    static let source = CGPoint(x: -260, y: -60)
    /// The page's spectrum spans these directions from the lamp, in degrees clockwise from pointing right:
    /// red, bent least, along the first, and violet, bent most, along the last. Its centre crosses the middle
    /// of the screen.
    static let fanStart: Double = 33
    static let fanEnd: Double = 59

    /// How far along its path a card's glint is: 0 while the card's middle is at the bottom of the scroll
    /// view's visible part, 1 at its top, in step with the scroll. Nil outside a scroll view.
    static func glintProgress(_ proxy: GeometryProxy) -> Double? {
        guard let visible = proxy.bounds(of: .scrollView(axis: .vertical)), visible.height > 1 else { return nil }
        // `visible` is in the card's own space, so its top lies above the card's top by -minY.
        let middle = Double(proxy.size.height / 2 - visible.minY)
        return 1 - min(max(middle / Double(visible.height), 0), 1)
    }

    /// Where the glint's centre sits on a card's edge, in the card's own points. Its path runs along the top
    /// edge from near the right-hand end, round the top-left corner and down the left side, at an even speed;
    /// `reach` keeps its light from spilling round the far corners. With no progress it rests in the middle
    /// of the top-left corner.
    static func glintPoint(progress: Double?, size: CGSize, cornerRadius: CGFloat, reach: CGFloat) -> CGPoint {
        let width = Double(size.width), height = Double(size.height)
        let r = Double(max(0, min(cornerRadius, min(size.width, size.height) / 2)))
        let inset = max(r, Double(reach) * 0.6)
        let top = max(0, width - inset - r)      // along the top, from x = width - inset to x = r
        let arc = Double.pi / 2 * r              // round the corner
        let left = max(0, height - inset - r)    // down the left, from y = r to y = height - inset
        let travelled = progress.map { $0 * (top + arc + left) } ?? top + arc / 2
        if travelled <= top {
            return CGPoint(x: width - inset - travelled, y: 0)
        }
        if travelled <= top + arc, r > 0 {
            let angle = 1.5 * Double.pi - (travelled - top) / r
            return CGPoint(x: r + r * cos(angle), y: r + r * sin(angle))
        }
        return CGPoint(x: 0, y: r + min(left, travelled - top - arc))
    }

    /// For `visualEffect`: moves a glint drawn round the card's top-left corner point to its place on the
    /// edge, worked out afresh at every frame of a scroll. `shift` moves it further along its path as the phone
    /// tips (`TiltSource`).
    static func glintOffset(_ proxy: GeometryProxy, cornerRadius: CGFloat, reach: CGFloat, still: Bool,
                            shift: Double = 0) -> CGSize {
        let progress = still ? nil : glintProgress(proxy).map { min(max($0 + shift, 0), 1) }
        let point = glintPoint(progress: progress, size: proxy.size, cornerRadius: cornerRadius, reach: reach)
        return CGSize(width: point.x, height: point.y)
    }
}

/// Light split by a prism, behind every screen. The lamp (`PrismLight`) shines through a prism off screen
/// and its light crosses the page as one ordered fan of its spectrum, red bent least and violet most, fading
/// as it travels. In dark mode the colours add up as light does, and the lamp's own glow lifts the corner it
/// shines from. The lamp and the page stay put while the cards' glass slides over them, so nothing here
/// moves and it costs nothing while scrolling; only the glints on the cards' edges travel. With Reduce
/// Transparency on it is the plain page colour, as the glass turns solid too.
struct PrismField: View {
    var strength: Double = 1
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// The spectrum, from the light a prism bends least to the light it bends most.
    static let spectrum: [Color] = [
        Color(light: 0xFF3B30, dark: 0xFF453A),   // red
        Color(light: 0xFF9500, dark: 0xFF9F0A),   // orange
        Color(light: 0xFFCC00, dark: 0xFFD60A),   // yellow
        Color(light: 0x34C759, dark: 0x30D158),   // green
        Color(light: 0x5AC8FA, dark: 0x64D2FF),   // cyan
        Color(light: 0x007AFF, dark: 0x0A84FF),   // blue
        Color(light: 0xAF52DE, dark: 0xBF5AF2),   // violet
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // The lamp in this view's own space, which is the screen's unless the page sits in a sheet.
            let origin = geometry.frame(in: .global).origin
            let lampX = PrismLight.source.x - origin.x
            let lampY = PrismLight.source.y - origin.y
            let lamp = UnitPoint(x: lampX / max(size.width, 1), y: lampY / max(size.height, 1))
            let reach = CGFloat(hypot(Double(size.width - lampX), Double(size.height - lampY)))
            ZStack {
                Palette.background
                if !reduceTransparency {
                    if dark {
                        RadialGradient(colors: [.white.opacity(0.11 * strength), .clear], center: lamp,
                                       startRadius: 0, endRadius: reach * 0.55)
                    }
                    Rectangle()
                        .fill(AngularGradient(stops: Self.band((dark ? 0.5 : 0.3) * strength), center: lamp,
                                              startAngle: .degrees(PrismLight.fanStart),
                                              endAngle: .degrees(PrismLight.fanEnd)))
                        .mask {
                            RadialGradient(stops: [Gradient.Stop(color: .white, location: 0),
                                                   Gradient.Stop(color: .white.opacity(0.55), location: 0.6),
                                                   Gradient.Stop(color: .clear, location: 1)],
                                           center: lamp, startRadius: 0, endRadius: reach)
                        }
                        .blendMode(dark ? .plusLighter : .normal)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var dark: Bool { scheme == .dark }

    /// The spectrum across a fan, fading in and out at its edges.
    static func band(_ alpha: Double) -> [Gradient.Stop] {
        var stops = [Gradient.Stop(color: .clear, location: 0)]
        let last = Double(spectrum.count - 1)
        for (index, color) in spectrum.enumerated() {
            stops.append(Gradient.Stop(color: color.opacity(alpha), location: 0.14 + 0.72 * Double(index) / last))
        }
        stops.append(Gradient.Stop(color: .clear, location: 1))
        return stops
    }

}

// MARK: - Titles and icons

/// An SF Symbol on a soft tile of its colour, as at the start of a card's title. It grows with the text size, but not
/// all the way: at the largest sizes the words beside it need the room more.
struct GlowIcon: View {
    let systemName: String
    let tint: Color
    var size: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1

    var body: some View {
        let side = size * min(scale, 1.6)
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
            Text(title).font(.cardTitle).foregroundStyle(.primary).titleTextSize()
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

extension View {
    /// A title's text grows up to the third of the five accessibility sizes. Beyond that a long word such as
    /// "Notifications" is wider than the card and would break in the middle.
    func titleTextSize() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility3) }
}

/// A short status word in a capsule of its colour: "Normal", "Low", "Passed".
struct Chip: View {
    let text: String
    var systemName: String? = nil
    var tint: Color = Palette.quiet
    /// Grows with the text, or the round ends would come too close to the first and the last letter.
    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 9

    var body: some View {
        HStack(spacing: 4) {
            if let systemName { Image(systemName: systemName).imageScale(.small) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint.ink)
        .padding(.horizontal, min(max(side, 9), 18))
        .padding(.vertical, 4)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

/// A name with its value at the other end of the line. At the large accessibility text sizes the value goes below the
/// name when the line is too short for both, so neither breaks in the middle of a word.
struct NameAndValue<Name: View, Value: View>: View {
    private let alignment: VerticalAlignment
    private let spacing: CGFloat
    private let name: Name
    private let value: Value
    @Environment(\.dynamicTypeSize) private var typeSize

    init(alignment: VerticalAlignment = .firstTextBaseline, spacing: CGFloat = 12, @ViewBuilder name: () -> Name,
         @ViewBuilder value: () -> Value) {
        self.alignment = alignment
        self.spacing = spacing
        self.name = name()
        self.value = value()
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                line(limit: 1)
                VStack(alignment: .leading, spacing: 4) {
                    name.fixedSize(horizontal: false, vertical: true)
                    value.fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            line(limit: nil)
        }
    }

    private func line(limit: Int?) -> some View {
        HStack(alignment: alignment, spacing: spacing) {
            name.lineLimit(limit)
            Spacer(minLength: 0)
            value.lineLimit(limit)
        }
    }
}

// MARK: - Sentences

/// A sentence with numbers in it. A line never ends between a number and its unit, nor within "3 h 40 min": at the
/// largest text sizes only within that, where it can be too long for a line.
struct Sentence: View {
    private let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(typeSize.isAccessibilitySize ? text.unbroken : text.unbrokenDurations)
    }
}

// MARK: - Numbers

/// A number with its unit, rolling to each new value: "72 bpm". A nil font keeps the one around it. At the large
/// accessibility text sizes it shrinks to stay on one line.
struct ValueText: View {
    let value: String
    var unit: String? = nil
    var font: Font? = .cardNumber
    var tint: Color? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .fontIfAny(font)
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .contentTransition(.numericText())
            if let unit {
                Text(unit).font(.unit).foregroundStyle(Palette.quiet)
            }
        }
        .lineLimit(large ? 1 : nil)
        .minimumScaleFactor(large ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }
}

extension Text {
    /// In this font, or in the one set around it when there is none. `font(nil)` would go back to the body text's size.
    func fontIfAny(_ font: Font?) -> Text {
        guard let font else { return self }
        return self.font(font)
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
            .fontIfAny(font)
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
/// and a dot marks the value. Without a value there's no dot.
struct RangeBar: View {
    let value: Double?
    let scale: ClosedRange<Double>
    let normal: ClosedRange<Double>
    let tint: Color
    var unit = ""

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let low = position(normal.lowerBound, width)
            let high = position(normal.upperBound, width)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surfaceRaised).frame(height: 8)
                Capsule().fill(tint.opacity(0.35)).frame(width: max(high - low, 8), height: 8).offset(x: low)
                if let value {
                    Circle()
                        .fill(tint)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Palette.surface, lineWidth: 3))
                        .offset(x: min(max(position(value, width) - 8, 0), max(width - 16, 0)))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: String {
        let range = "Typical range \(Int(normal.lowerBound)) to \(Int(normal.upperBound))\(unit)."
        guard let value else { return range }
        return "\(Int(value.rounded()))\(unit). " + range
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
            // A toolbar offers a little less room than the words need: they shrink a bit instead of being cut off.
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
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
        // page's prism field, or the plain page.
        let page = Palette.background.opacity(0)
        let colors: [Color] = [
            glow.opacity(strong), tint.opacity(strong), glow.opacity(soft),
            tint.opacity(soft), glow.opacity(strong * 0.8), tint.opacity(soft * 0.8),
            page, page, page,
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }
}
