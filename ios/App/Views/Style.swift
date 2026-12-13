// Tether's design tokens: colours, type, shapes and number formatting. ios/DESIGN.md says how to use them.
// The look comes from the band itself: vivid colour glowing on a true-black screen. Dark mode is true black,
// like the Fit3's AMOLED; light mode is cool paper. Cards are Liquid Glass over a still glow of the data
// colours. Otherwise data colours are for data only.
import SwiftUI
import UIKit

enum Palette {
    // Data colours. The web app uses the same ones.
    static let steps = Color(light: 0x1B9A69, dark: 0x2FBF86)
    static let heart = Color(light: 0xDF3F58, dark: 0xF0607A)
    static let sleep = Color(light: 0x6553E0, dark: 0x8B7CF5)
    static let oxygen = Color(light: 0x1683CC, dark: 0x3AA3EC)
    static let stress = Color(light: 0xD9811A, dark: 0xF0A040)
    static let calories = Color(light: 0xE0583F, dark: 0xFF7A5C)
    static let active = Color(light: 0x0F93AE, dark: 0x3CCDE6)

    /// The lighter end of each data colour's gradient (rings, area fills, glows).
    static let stepsGlow = Color(light: 0x52C795, dark: 0x7BE8B8)
    static let heartGlow = Color(light: 0xFF8A9C, dark: 0xFF9DB0)
    static let sleepGlow = Color(light: 0x9C8FF5, dark: 0xB3A8FF)
    static let oxygenGlow = Color(light: 0x5CB8F0, dark: 0x7CCBFF)
    static let stressGlow = Color(light: 0xF2B062, dark: 0xFFC878)

    /// Sleep stages, the way sleep charts usually show them: awake warm, REM light blue, light sleep indigo,
    /// deep sleep the darkest violet.
    static let sleepAwake = Color(light: 0xF08C3C, dark: 0xF7A35C)
    static let sleepREM = Color(light: 0x3BB2E8, dark: 0x5CCBF5)
    static let sleepLight = Color(light: 0x6E78F0, dark: 0x8790FA)
    static let sleepDeep = Color(light: 0x4632C2, dark: 0x6A57EA)

    /// Tether's own accent: the steps green.
    static let accent = steps

    // Surfaces. Cards are Liquid Glass (`CardBackground`) over the page and its prism field.
    static let background = Color(light: 0xF2F3F7, dark: 0x000000)
    /// Opaque card colour, for a small mark that must hide what's behind it, such as the ring round a range
    /// bar's dot.
    static let surface = Color(light: 0xFFFFFF, dark: 0x121417)
    /// A block or a track inside a card. It's translucent, so the glass shows through it.
    static let surfaceRaised = Color(uiColor: .tertiarySystemFill)
    /// Grid lines and dividers. Translucent, so they take on the glass's colour.
    static let hairline = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.12)
}

extension Color {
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

/// The glass's cut edge catching the light: a hairline that runs through the spectrum where the page's light
/// strikes it (over the top-left corner, where the brighter beam of `PrismField` comes from), with a fainter
/// echo on the right, where the second beam comes in. Clear the rest of the way round. Not drawn under
/// Reduce Transparency.
struct PrismRim: View {
    var cornerRadius: CGFloat = Radius.card
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if !reduceTransparency {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Self.edge, lineWidth: 1)
                .opacity(scheme == .dark ? 0.7 : 0.45)
                .blendMode(scheme == .dark ? .plusLighter : .normal)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Round the edge from the left (180°), clockwise: the spectrum from 0.04 to 0.28 of the way, its echo
    /// at 40 % from 0.55 to 0.70.
    static let edge: AngularGradient = {
        let colors = PrismField.spectrum
        func band(_ from: Double, _ to: Double, _ alpha: Double) -> [Gradient.Stop] {
            colors.enumerated().map { i, color in
                Gradient.Stop(color: color.opacity(alpha), location: from + (to - from) * Double(i) / Double(colors.count - 1))
            }
        }
        var stops = [Gradient.Stop(color: .clear, location: 0)]
        stops += band(0.04, 0.28, 1)
        stops += [Gradient.Stop(color: .clear, location: 0.32), Gradient.Stop(color: .clear, location: 0.52)]
        stops += band(0.55, 0.70, 0.4)
        stops += [Gradient.Stop(color: .clear, location: 0.74), Gradient.Stop(color: .clear, location: 1)]
        return AngularGradient(gradient: Gradient(stops: stops), center: .center,
                               startAngle: .degrees(180), endAngle: .degrees(540))
    }()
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
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Formatting

enum Format {
    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    static func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    /// "7 h 20 min", "45 min".
    static func minutes(_ total: Int) -> String {
        total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }

    /// "7h 20m", "45m": for tight spaces such as chart labels.
    static func shortDuration(_ total: Int) -> String {
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// "12,480".
    static func number(_ value: Int) -> String { value.formatted(.number) }

    /// "5 minutes ago" within a week, "on 21 Nov" before that.
    static func when(_ ms: Int64, now: Date = Date()) -> String {
        let moment = date(ms)
        if now.timeIntervalSince(moment) < 7 * 86_400 {
            return moment.formatted(.relative(presentation: .named))
        }
        return "on " + moment.formatted(.dateTime.day().month(.abbreviated))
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
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
