// Tether for iPhone. The app icons the band shows next to notifications: a circle in the app's colour with
// a simple white mark, drawn at the size the band asks for (52 and 112 pixels on the Fit3). No brand logos
// and no SF Symbols, only plain paths and letters, so they stay clear at 52 pixels. BandSession turns the
// pixels into the band's own format.
import CoreGraphics
import Fit3Kit
import UIKit

enum NotificationIcons {
    /// The icon for `app`, `size` pixels a side (kept within 16...256), drawn once per app and size.
    static func icon(for app: ForwardedApp, size: Int) -> NotificationIcon? {
        let side = min(256, max(16, size))
        let key = "\(app.rawValue)@\(side)"
        if let cached = cache.icon(for: key) { return cached }
        guard let icon = draw(styles[app] ?? fallback, side: side) else { return nil }
        cache.store(icon, for: key)
        return icon
    }

    // MARK: Designs

    private enum Mark {
        case bubble, envelope, camera, handset, bell
        case letters(String)
    }

    private struct Style {
        /// One colour, or several for a gradient from bottom left to top right.
        let colors: [UInt32]
        let mark: Mark
        var darkMark = false
        var ring = false
    }

    private static let fallback = Style(colors: [0x8E8E93], mark: .bell)

    private static let styles: [ForwardedApp: Style] = [
        .whatsapp: Style(colors: [0x25D366], mark: .bubble),
        .whatsappBusiness: Style(colors: [0x128C7E], mark: .bubble),
        .instagram: Style(colors: [0xF58529, 0xDD2A7B, 0x8134AF], mark: .camera),
        .facebook: Style(colors: [0x1877F2], mark: .letters("f")),
        .messenger: Style(colors: [0x0084FF, 0xA033FF], mark: .bubble),
        .snapchat: Style(colors: [0xFFFC00], mark: .camera, darkMark: true),
        .x: Style(colors: [0x000000], mark: .letters("X"), ring: true),
        .linkedin: Style(colors: [0x0A66C2], mark: .letters("in")),
        .telegram: Style(colors: [0x26A5E4], mark: .bubble),
        .signal: Style(colors: [0x3A76F0], mark: .bubble),
        .discord: Style(colors: [0x5865F2], mark: .letters("D")),
        .slack: Style(colors: [0x4A154B], mark: .letters("S")),
        .teams: Style(colors: [0x5B5FC7], mark: .letters("T")),
        .gmail: Style(colors: [0xEA4335], mark: .envelope),
        .outlook: Style(colors: [0x0078D4], mark: .envelope),
        .mail: Style(colors: [0x1E88E5], mark: .envelope),
        .messages: Style(colors: [0x34C759], mark: .bubble),
        .phone: Style(colors: [0x34C759], mark: .handset),
        .test: Style(colors: [0x1B9A69], mark: .bell),
        .other: Style(colors: [0x8E8E93], mark: .bell),
    ]

    // MARK: Drawing

    private static let cache = IconCache()

    /// Draws premultiplied (as CoreGraphics must), then hands back straight alpha.
    private static func draw(_ style: Style, side: Int) -> NotificationIcon? {
        let bytesPerRow = side * 4
        var pixels = [UInt8](repeating: 0, count: side * bytesPerRow)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            let s = CGFloat(side)
            // y grows downward, as in UIKit, so the first row in memory is the top of the icon.
            context.translateBy(x: 0, y: s)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            paint(style, in: context, side: s, space: space)
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }
        unpremultiply(&pixels)
        return NotificationIcon(size: side, rgba: pixels)
    }

    private static func paint(_ style: Style, in c: CGContext, side s: CGFloat, space: CGColorSpace) {
        let disc = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: 0.5, dy: 0.5)
        c.saveGState()
        c.addEllipse(in: disc)
        c.clip()
        let colors = style.colors.map { color($0) } as CFArray
        if style.colors.count > 1, let gradient = CGGradient(colorsSpace: space, colors: colors, locations: nil) {
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
        } else {
            c.setFillColor(color(style.colors.first ?? 0x8E8E93))
            c.fill(disc)
        }
        c.restoreGState()
        if style.ring {
            let width = max(1, s * 0.035)
            c.setStrokeColor(color(0xD9D9D9))
            c.setLineWidth(width)
            c.strokeEllipse(in: disc.insetBy(dx: width / 2 + 0.5, dy: width / 2 + 0.5))
        }
        drawMark(style.mark, in: c, side: s, ink: color(style.darkMark ? 0x1C1C1E : 0xFFFFFF))
    }

    /// The marks, laid out on the unit square and scaled to the icon.
    private static func drawMark(_ mark: Mark, in c: CGContext, side s: CGFloat, ink: CGColor) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: x * s, y: y * s, width: width * s, height: height * s)
        }
        c.setFillColor(ink)
        c.setStrokeColor(ink)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        switch mark {
        case .bubble:
            // A speech bubble with its tail at the bottom left.
            c.addEllipse(in: box(0.22, 0.25, 0.56, 0.46))
            c.fillPath()
            c.move(to: p(0.31, 0.60))
            c.addLine(to: p(0.25, 0.77))
            c.addLine(to: p(0.45, 0.68))
            c.closePath()
            c.fillPath()
        case .envelope:
            c.setLineWidth(0.055 * s)
            c.addPath(CGPath(roundedRect: box(0.25, 0.33, 0.50, 0.35), cornerWidth: 0.05 * s,
                             cornerHeight: 0.05 * s, transform: nil))
            c.strokePath()
            c.move(to: p(0.27, 0.36))
            c.addLine(to: p(0.50, 0.53))
            c.addLine(to: p(0.73, 0.36))
            c.strokePath()
        case .camera:
            // A rounded square, the lens and the flash: a camera outline.
            c.setLineWidth(0.06 * s)
            c.addPath(CGPath(roundedRect: box(0.27, 0.27, 0.46, 0.46), cornerWidth: 0.13 * s,
                             cornerHeight: 0.13 * s, transform: nil))
            c.strokePath()
            c.strokeEllipse(in: box(0.39, 0.39, 0.22, 0.22))
            c.fillEllipse(in: box(0.60, 0.345, 0.06, 0.06))
        case .handset:
            // The curved handle, then the earpiece and the mouthpiece across its ends.
            c.setLineWidth(0.10 * s)
            c.move(to: p(0.34, 0.26))
            c.addQuadCurve(to: p(0.74, 0.66), control: p(0.27, 0.73))
            c.strokePath()
            c.setLineWidth(0.14 * s)
            c.move(to: p(0.27, 0.25))
            c.addLine(to: p(0.41, 0.27))
            c.strokePath()
            c.move(to: p(0.73, 0.59))
            c.addLine(to: p(0.75, 0.73))
            c.strokePath()
        case .bell:
            c.move(to: p(0.27, 0.66))
            c.addCurve(to: p(0.50, 0.27), control1: p(0.35, 0.58), control2: p(0.31, 0.27))
            c.addCurve(to: p(0.73, 0.66), control1: p(0.69, 0.27), control2: p(0.65, 0.58))
            c.closePath()
            c.fillPath()
            c.fillEllipse(in: box(0.44, 0.66, 0.12, 0.12))
            c.fillEllipse(in: box(0.46, 0.21, 0.08, 0.08))
        case .letters(let text):
            drawLetters(text, side: s, ink: ink)
        }
    }

    /// A letter mark in the bold system font, its capitals centred in the circle.
    private static func drawLetters(_ text: String, side s: CGFloat, ink: CGColor) {
        let font = UIFont.systemFont(ofSize: s * (text.count > 1 ? 0.40 : 0.52), weight: .heavy)
        let mark = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor(cgColor: ink)])
        let width = mark.size().width
        let baseline = (s + font.capHeight) / 2
        mark.draw(at: CGPoint(x: (s - width) / 2, y: baseline - font.ascender))
    }

    private static func color(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// Premultiplied to straight alpha, rounding to the nearest value.
    private static func unpremultiply(_ pixels: inout [UInt8]) {
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[i + 3])
            if alpha == 255 { continue }
            if alpha == 0 {
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                continue
            }
            for k in 0..<3 {
                pixels[i + k] = UInt8(min(255, (Int(pixels[i + k]) * 255 + alpha / 2) / alpha))
            }
        }
    }
}

/// Icons already drawn, by app and size. Safe from any thread.
private final class IconCache: @unchecked Sendable {
    private let lock = NSLock()
    private var icons: [String: NotificationIcon] = [:]

    func icon(for key: String) -> NotificationIcon? {
        lock.lock()
        defer { lock.unlock() }
        return icons[key]
    }

    func store(_ icon: NotificationIcon, for key: String) {
        lock.lock()
        icons[key] = icon
        lock.unlock()
    }
}
