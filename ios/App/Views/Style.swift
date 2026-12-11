// Colours, a card container and number formatting shared by Tether's screens.
// The colours match the web app's: steps green, heart red, sleep violet, oxygen blue, stress orange.
import SwiftUI
import UIKit

enum Palette {
    static let steps = Color(light: 0x1B9A69, dark: 0x2FBF86)
    static let heart = Color(light: 0xDF3F58, dark: 0xF0607A)
    static let sleep = Color(light: 0x6553E0, dark: 0x8B7CF5)
    static let oxygen = Color(light: 0x1683CC, dark: 0x3AA3EC)
    static let stress = Color(light: 0xD9811A, dark: 0xF0A040)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// A rounded panel on the grouped background.
struct Card<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A small value with its label underneath.
struct Metric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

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
}
