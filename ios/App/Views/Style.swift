// Tether's design tokens: colours, type, shapes and number formatting. ios/DESIGN.md says how to use them.
// The look comes from the band itself: vivid colour glowing on a true-black screen. Dark mode is true black,
// like the Fit3's AMOLED; light mode is cool paper. Cards are Liquid Glass over a still glow of the data
// colours. Otherwise data colours are for data only.
import Fit3Kit
import SwiftUI
import UIKit

enum Palette {
    // Data colours. Tether's web page uses the same steps green.
    static let steps = Color(light: 0x1B9A69, dark: 0x2FBF86)
    static let heart = Color(light: 0xDF3F58, dark: 0xF0607A)
    static let sleep = Color(light: 0x6553E0, dark: 0x8B7CF5)
    static let oxygen = Color(light: 0x1683CC, dark: 0x3AA3EC)
    static let stress = Color(light: 0xC87310, dark: 0xF0A040)
    static let calories = Color(light: 0xE0583F, dark: 0xFF7A5C)
    static let active = Color(light: 0x0F93AE, dark: 0x3CCDE6)

    /// The lighter end of each data colour's gradient (rings, area fills, glows).
    static let stepsGlow = Color(light: 0x52C795, dark: 0x7BE8B8)
    static let heartGlow = Color(light: 0xFF8A9C, dark: 0xFF9DB0)
    static let sleepGlow = Color(light: 0x9C8FF5, dark: 0xB3A8FF)
    static let oxygenGlow = Color(light: 0x5CB8F0, dark: 0x7CCBFF)
    static let stressGlow = Color(light: 0xF2B062, dark: 0xFFC878)
    static let activeGlow = Color(light: 0x5CC6DC, dark: 0x86E6F4)

    /// Sleep stages, the way sleep charts usually show them: awake warm, REM light blue, light sleep indigo,
    /// deep sleep the darkest violet.
    static let sleepAwake = Color(light: 0xF08C3C, dark: 0xF7A35C)
    static let sleepREM = Color(light: 0x3BB2E8, dark: 0x5CCBF5)
    static let sleepLight = Color(light: 0x6E78F0, dark: 0x8790FA)
    static let sleepDeep = Color(light: 0x4632C2, dark: 0x6A57EA)

    /// Tether's own accent: the steps green.
    static let accent = steps

    /// Health status levels, for the ring round the profile picture, its level word and the Worth a look
    /// card, nowhere else: green when things look good (Tether's own green), amber for fair, red for low.
    static let statusGood = steps
    static let statusGoodGlow = stepsGlow
    static let statusFair = Color(light: 0xB67C00, dark: 0xF5B83D)
    static let statusFairGlow = Color(light: 0xF0C045, dark: 0xFFD47A)
    static let statusLow = Color(light: 0xD8433B, dark: 0xFF6259)
    static let statusLowGlow = Color(light: 0xF2837C, dark: 0xFF9690)

    // Surfaces. Cards are Liquid Glass (`CardBackground`) over the page and its prism field.
    static let background = Color(light: 0xF2F3F7, dark: 0x000000)
    /// Opaque card colour, for a small mark that must hide what's behind it, such as the ring round a range
    /// bar's dot.
    static let surface = Color(light: 0xFFFFFF, dark: 0x121417)
    /// A block or a track inside a card. It's translucent, so the glass shows through it.
    static let surfaceRaised = Color(uiColor: .tertiarySystemFill)
    /// Grid lines and dividers. Translucent, so they take on the glass's colour.
    static let hairline = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.12)

    /// The grey of labels, units, times and notes. The system's own has a contrast of only 3.3 to 1 on the light cards,
    /// too little for small text; this one has 5 to 1. In the dark it's the system's, which has 6 to 1 there.
    static let quiet = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.secondaryLabel.resolvedColor(with: traits)
            : UIColor(hex: 0x3C3C43).withAlphaComponent(traits.accessibilityContrast == .high ? 0.92 : 0.76)
    })
}

/// A colour for a small word, as on a chip or in a line about a problem. The colours themselves are too pale for that on
/// the light cards (2 to 3 to 1), so there two fifths of black go in, which makes it 4.5 to 1 or more.
struct Ink: ShapeStyle {
    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        var ink = color.resolve(in: environment)
        guard environment.colorScheme == .light else { return Color(ink) }
        ink.red *= 0.6
        ink.green *= 0.6
        ink.blue *= 0.6
        return Color(ink)
    }
}

extension Color {
    /// This colour for a small word.
    var ink: Ink { Ink(color: self) }

    init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark).withAlphaComponent(darkAlpha)
                : UIColor(hex: light).withAlphaComponent(lightAlpha)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// The link's colour and symbol, for status dots, the band's halo and the status capsule.
extension BandManager.Link {
    var tint: Color {
        switch self {
        case .ready: return Palette.steps
        case .failed: return .red
        case .bluetoothOff, .noBand: return .gray
        default: return .orange       // on its way: searching, connecting, setting up, out of reach
        }
    }

    var symbol: String {
        switch self {
        case .ready: return "checkmark.circle.fill"
        case .waiting: return "wave.3.right"
        case .failed: return "exclamationmark.triangle.fill"
        case .bluetoothOff: return "bolt.horizontal.circle"
        case .noBand: return "plus.circle"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    /// True while Tether is still working towards a link: the status dot pulses.
    var isBusy: Bool {
        switch self {
        case .searching, .connecting, .settingUp: return true
        default: return false
        }
    }
}

// MARK: - Type

extension Font {
    /// 34 pt at the standard text size: a screen's main number.
    static let heroNumber = Font.system(.largeTitle, design: .rounded, weight: .bold)
    /// 28 pt: a card's number.
    static let cardNumber = Font.system(.title, design: .rounded, weight: .bold)
    /// 20 pt: numbers in a row of metrics.
    static let rowNumber = Font.system(.title3, design: .rounded, weight: .semibold)
    /// Units and short words next to a number.
    static let unit = Font.system(.subheadline, design: .rounded, weight: .semibold)
    /// A card's title, next to its icon.
    static let cardTitle = Font.system(.subheadline, weight: .semibold)
}

/// Big rounded numerals that still follow Dynamic Type: `.numberFont(size: 56)`.
private struct NumberFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: .rounded))
    }
}

extension View {
    func numberFont(size: CGFloat, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle = .largeTitle) -> some View {
        modifier(NumberFont(size: size, weight: weight, relativeTo: style))
    }
}

// MARK: - Shapes and spacing

enum Radius {
    static let card: CGFloat = 26
    static let inner: CGFloat = 16
    static let chip: CGFloat = 12
}

enum Spacing {
    /// Side margins of a scrolling page.
    static let page: CGFloat = 16
    /// Between cards.
    static let cards: CGFloat = 14
    /// Inside a card.
    static let inCard: CGFloat = 12
}

// MARK: - Cards

/// A rounded pane of Liquid Glass. With a tint, a soft glow of that colour rises from its top corner, like light
/// from the band's screen. The glass bends the page's prism field behind it (see `screenBackground`).
struct Card<Content: View>: View {
    private let spacing: CGFloat
    private let padding: CGFloat
    private let tint: Color?
    private let content: Content

    init(spacing: CGFloat = Spacing.inCard, padding: CGFloat = 18, tint: Color? = nil,
         @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.padding = padding
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background { CardBackground(tint: tint) }
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// The card's glass, also usable on its own behind a custom layout that sits straight on the page. Blocks inside
/// a card use `Palette.surfaceRaised` instead. Only controls, such as glass buttons, go glass on glass.
struct CardBackground: View {
    var tint: Color?
    var cornerRadius: CGFloat = Radius.card
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(RadialGradient(colors: [(tint ?? .clear).opacity(scheme == .dark ? 0.24 : 0.13), .clear],
                                 center: .topLeading, startRadius: 0, endRadius: 280))
            .glassEffect(.regular, in: shape)
            .overlay { PrismRim(cornerRadius: cornerRadius) }
    }
}

/// The glass's cut edge catching the lamp's light (`PrismLight`): a short stretch of the edge lights up,
/// white where the light is strongest and fringed with the spectrum either side, as light refracted at a
/// glass bevel is, and the edge is clear the rest of the way round. The glint travels with the scroll
/// (`PrismLight.glintPoint`): on the top edge towards the right while the card is low on the screen, then
/// leftwards along the top, round the top-left corner and down the left side as the card rises, and back
/// again when the page scrolls back. Tipping the phone moves it along the same path (`TiltSource`), as if the
/// lamp stayed put in the room. It rests in the corner under Reduce Motion and isn't drawn under Reduce
/// Transparency.
struct PrismRim: View {
    var cornerRadius: CGFloat = Radius.card
    @ObservedObject private var tilt = TiltSource.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far the glint's light spreads each way along the edge, in points.
    static let reach: CGFloat = 64

    var body: some View {
        if !reduceTransparency {
            let dark = scheme == .dark
            let still = reduceMotion
            let radius = cornerRadius
            let reach = Self.reach
            let shift = tilt.shift
            Color.clear
                .overlay(alignment: .topLeading) {
                    // Drawn round the card's top-left corner point, then moved to its place on the edge.
                    Self.glint(dark: dark)
                        .frame(width: reach * 2, height: reach * 2)
                        .offset(x: -reach, y: -reach)
                }
                .visualEffect { effect, proxy in
                    effect.offset(PrismLight.glintOffset(proxy, cornerRadius: radius, reach: reach, still: still,
                                                         shift: shift))
                }
                .mask {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(lineWidth: 1.25)
                }
                .opacity(dark ? 0.9 : 0.6)
                .blendMode(dark ? .plusLighter : .normal)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear { tilt.retain() }
                .onDisappear { tilt.release() }
        }
    }

    /// The glint's light round its centre: white at the heart in dark mode (violet on paper, where white
    /// can't show), then the spectrum outwards from violet to red, fading to nothing at `reach`.
    static func glint(dark: Bool) -> RadialGradient {
        let colors = PrismField.spectrum
        var stops = [Gradient.Stop(color: dark ? .white : colors[colors.count - 1], location: 0)]
        let last = Double(colors.count - 1)
        for (index, color) in colors.reversed().enumerated() {
            let location = 0.14 + 0.7 * Double(index) / last
            stops.append(Gradient.Stop(color: color.opacity(1 - 0.4 * location), location: location))
        }
        stops.append(Gradient.Stop(color: .clear, location: 1))
        return RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: reach)
    }
}

/// A small value with its label underneath.
struct Metric: View {
    let value: String
    let label: String
    var tint: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.rowNumber)
                .monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(Palette.quiet)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Formatting

extension String {
    /// With a space that doesn't break between a number and its unit: a line never ends in "your usual 48" with "bpm"
    /// alone on the next.
    var unbroken: String {
        let units: Set<String> = ["h", "min", "bpm", "kcal", "km", "mi", "m", "cm", "kg"]
        var text = ""
        var afterNumber = false
        for (index, word) in split(separator: " ", omittingEmptySubsequences: false).enumerated() {
            if index > 0 {
                let unit = afterNumber && units.contains(String(word.prefix { $0.isLetter }))
                text += unit ? "\u{00A0}" : " "
            }
            text += word
            afterNumber = word.last?.isNumber ?? false
        }
        return text
    }

    /// `unbroken`, with "3 h 40 min" in one piece too.
    var unbrokenDurations: String {
        unbroken.replacingOccurrences(of: "([0-9]\u{00A0}h) ([0-9]+\u{00A0}min)", with: "$1\u{00A0}$2",
                                      options: .regularExpression)
    }
}

enum Format {
    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// "850 m", "12.4 km", or "0.46 mi", "3.2 mi" where the iPhone's region has miles.
    static func distance(_ metres: Double) -> String {
        let miles = WorkoutUnits.miles
        if !miles, metres.rounded() < 1000 { return "\(number(Int(metres.rounded()))) m" }
        let value = miles ? metres / 1609.344 : metres / 1000
        return value.formatted(.number.precision(.fractionLength(0...(miles && value < 1 ? 2 : 1)))) + (miles ? " mi" : " km")
    }

    /// "7 h 20 min", "8 h", "45 min".
    static func minutes(_ total: Int) -> String { SleepInsights.minutes(total).unbroken }

    /// "7h 20m", "45m": for tight spaces such as chart labels.
    static func shortDuration(_ total: Int) -> String {
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// "12,480".
    static func number(_ value: Int) -> String { value.formatted(.number) }

    /// "1 step", "12,480 steps".
    static func steps(_ count: Int) -> String { HealthAdvisor.stepCount(count) }

    /// The unit beside a big number of steps.
    static func stepsUnit(_ count: Int) -> String { count == 1 ? "step" : "steps" }

    /// "5 minutes ago" within a week, "on 21 Nov" before that, a day by the clock you lived by then (`clock`). A band's
    /// clock can be a little ahead of the iPhone's: what it measured this moment is "now", never "in 20 seconds".
    static func when(_ moment: Date, clock: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(moment) < 7 * 86_400 {
            return Swift.min(moment, Date()).formatted(.relative(presentation: .named))
        }
        return "on " + together(clock.formatted(.dateTime.day().month(.abbreviated)))
    }

    static func time(_ ms: Int64) -> String {
        date(ms).formatted(date: .omitted, time: .shortened)
    }

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "Today", "Yesterday", "Mon 9 Dec".
    static func dayTitle(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return day(date)
    }

    /// "Mon 9 Dec".
    static func day(_ date: Date) -> String {
        together(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
    }

    /// A date with its day and month on one line: a line never ends in "Dec" with "22" on the next.
    private static func together(_ date: String) -> String {
        guard let space = date.lastIndex(of: " ") else { return date }
        return date.replacingCharacters(in: space...space, with: "\u{00A0}")
    }
}
