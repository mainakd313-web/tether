// Tether for iPhone. From Fit3Bridge by Gokul Arumugam (GPL-3.0), which ports
// yuriyurin/Fit3-App (GPL-3.0-only). See NOTICE.md.
// Port of Fit3NotificationCodec.kt from yuriyurin/Fit3-App (GPL-3.0-only): the new-notification packet
// with its app icon URL, the band's icon capability and icon requests, the icon answer, the band's delete
// and clear commands, and its app id rule (appIdForPackage).
import Foundation

/// Notification Agent (service 7) packets.
public enum NotificationCodec {
    public static let newWithPopup = 0
    public static let deleteFromMobile = 1
    public static let deleteFromBand = 2
    public static let iconRequestId = 3
    public static let showOnDevice = 4
    public static let newWithNoPopup = 5
    public static let clearAllFromMobile = 8
    public static let clearAllFromBand = 9
    public static let iconCapabilityId = 13

    /// The most UTF-8 bytes the band takes for a title, app name, category, package or icon URL.
    public static let shortTextLimit = 60
    /// The most UTF-8 bytes the band takes for a body.
    public static let bodyLimit = 100

    public enum BandCommand: Equatable {
        case delete(sequence: Int32)
        case showOnPhone(sequence: Int32)
        case clearAll
    }

    // MARK: Text

    /// Text as the band gets it, at most `maxBytes` of UTF-8. Control characters become spaces. Line
    /// breaks stay (as "\n") only when `keepNewlines` is set, as for a body; otherwise they become spaces.
    /// A cut keeps whole characters, so an emoji, a flag or a letter with its accents is never split,
    /// and it ends in "…", whose 3 bytes count towards the limit.
    public static func bandText(_ text: String, maxBytes: Int, keepNewlines: Bool = false) -> [UInt8] {
        let clean = cleaned(text, keepNewlines: keepNewlines)
        let all = Array(clean.utf8)
        if all.count <= maxBytes { return all }
        let ellipsis = Array("…".utf8)
        guard maxBytes >= ellipsis.count else { return [] }
        var kept = ""
        var used = 0
        for character in clean {
            let size = character.utf8.count
            if used + size > maxBytes - ellipsis.count { break }
            kept.append(character)
            used += size
        }
        while let last = kept.last, last.isWhitespace { kept.removeLast() }
        return Array(kept.utf8) + ellipsis
    }

    /// Replaces control characters with spaces. "\r\n", "\r", "\n" and the other line and paragraph
    /// separators become one "\n" each when `keepNewlines` is set, else one space.
    static func cleaned(_ text: String, keepNewlines: Bool) -> String {
        var out = String.UnicodeScalarView()
        var afterCarriageReturn = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v == 0x0a && afterCarriageReturn {
                afterCarriageReturn = false
                continue
            }
            afterCarriageReturn = v == 0x0d
            let lineBreak = v == 0x0a || v == 0x0b || v == 0x0c || v == 0x0d || v == 0x85 || v == 0x2028 || v == 0x2029
            if lineBreak {
                out.append(keepNewlines ? "\n" : " ")
            } else if v < 0x20 || (0x7f...0x9f).contains(v) {
                out.append(" ")
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    private static func shortText(_ id: UInt8, _ value: String) -> [UInt8] {
        let bytes = bandText(value, maxBytes: shortTextLimit)
        return [id, UInt8(bytes.count)] + bytes
    }

    private static func body(_ value: String) -> [UInt8] {
        let bytes = bandText(value, maxBytes: bodyLimit, keepNewlines: true)
        return [4, UInt8(bytes.count & 0xff), UInt8(bytes.count >> 8)] + bytes
    }

    /// A binary parameter: id, LE32 length, bytes.
    private static func binary(_ id: UInt8, _ value: [UInt8]) -> [UInt8] {
        [id] + SAMessage.le(UInt32(value.count)) + value
    }

    // MARK: New notification

    /// A new notification. Parameters, in the order of Samsung's plugin: 0 type (normal), 1 sequence,
    /// 6 app id (text), 2 time (ms), 3 title, 4 body (LE16 length), 14 app name, 15 = 1, 16 = 0, then the
    /// optional 12 category, 7 inline icon (a format-1 band), 9 icon URL and 19 "newly added" (with the
    /// URL, the first time an app is seen on a link), and 18 package last. The count byte counts the
    /// parameters. Parameter 13 (can reply) is never sent: iOS can't reply to another app's message.
    public static func newNotification(
        sequence: Int32,
        title: String,
        text: String,
        appName: String,
        packageName: String,
        when date: Date,
        appId: Int,
        popup: Bool = true,
        category: String? = nil,
        iconUrl: String? = nil,
        iconBinary: [UInt8]? = nil,
        iconNewlyAdded: Bool = false
    ) -> [UInt8] {
        precondition(sequence > 0)
        let category = category.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        let iconBinary = iconBinary.flatMap { $0.count <= 0xffff ? $0 : nil }
        let newlyAdded = iconUrl != nil && iconNewlyAdded
        let extras = (category == nil ? 0 : 1) + (iconBinary == nil ? 0 : 1) + (iconUrl == nil ? 0 : 1) + (newlyAdded ? 1 : 0)
        let millis = UInt64(max(0, (date.timeIntervalSince1970 * 1000).rounded()))
        var out: [UInt8] = []
        out.append(UInt8(0x80 | (popup ? newWithPopup : newWithNoPopup)))
        out.append(UInt8(10 + extras))
        out += [0, 1]                                                 // normal notification
        out += [1] + SAMessage.le(UInt32(bitPattern: sequence))       // sequence
        out += shortText(6, String(appId))                            // app id
        out += [2] + SAMessage.le(millis)                             // time (ms)
        out += shortText(3, title)
        out += body(text)
        out += shortText(14, appName)
        out += [15, 1]
        out += [16, 0]
        if let category { out += shortText(12, category) }
        if let iconBinary { out += binary(7, iconBinary) }
        if let iconUrl { out += shortText(9, iconUrl) }
        if newlyAdded { out += [19, 1] }
        out += shortText(18, packageName)
        return out
    }

    // MARK: App icons

    /// The band's answer to the icon capability request: its pixel format and the square sizes it asks for.
    public struct IconCapability: Equatable, Sendable {
        public let format: Int
        public let sizes: [Int]
        public init(format: Int, sizes: [Int]) {
            self.format = format
            self.sizes = sizes
        }
    }

    /// The band asking for an app's icon: the URL from the notification and the size in pixels.
    public struct IconRequest: Equatable, Sendable {
        public let url: String
        public let size: Int
        public init(url: String, size: Int) {
            self.url = url
            self.size = size
        }
        /// The app id in the URL, nil when it isn't a number.
        public var appId: Int? { NotificationCodec.appId(fromIconUrl: url) }
    }

    /// Ask the band which icon format it supports. The Android app only sends notifications after this
    /// exchange; Tether asks during setup and doesn't wait for it. The stock fixed constructor sends no
    /// parameter count.
    public static let iconCapabilityRequest: [UInt8] = [0x0d]

    /// Formats the band fetches by URL (2 = RGB565, 3 = RGBA with inverted alpha, 5 = alpha + RGB565).
    /// A format-1 band gets a small inline bitmask instead.
    public static let urlIconFormats: Set<Int> = [2, 3, 5]
    /// Size of the inline bitmask icon a format-1 band gets.
    public static let inlineIconSize = 35
    /// Sizes Tether answers; the Fit3 asks for 52 and 112, and a 112 px request must not be shrunk.
    public static let iconSizeRange = 16...112

    public static func iconUrl(appId: Int) -> String { "APP_ICON_\(appId)" }

    public static func appId(fromIconUrl url: String) -> Int? {
        guard url.hasPrefix("APP_ICON_") else { return nil }
        return Int(url.dropFirst("APP_ICON_".count))
    }

    /// The band's capability packet (id 13): parameter 5 is the image format, parameter 6 the list of sizes.
    /// The Fit3 answers `4d 08 00 01 01 01 02 01 03 01 04 01 05 03 07 01 06 02 34 70`: format 3, sizes 52, 112.
    public static func parseIconCapability(_ message: [UInt8]) -> IconCapability? {
        guard let h = SAMessage.parseHeader(message), h.id == iconCapabilityId, message.count >= 2 else { return nil }
        var i = 2
        var format = 0
        var sizes: [Int] = []
        for _ in 0..<Int(message[1]) {
            guard i + 1 < message.count else { break }
            let id = message[i], value = Int(message[i + 1])
            i += 2
            switch id {
            case 5:
                format = value
            case 6:
                let end = min(i + value, message.count)
                sizes = message[i..<end].map(Int.init)
                i = end
            default:
                break
            }
        }
        return IconCapability(format: format, sizes: sizes)
    }

    /// The band asks for an icon with fixed request 3: parameter 9 is the `APP_ICON_<id>` URL, parameter 35
    /// (0x23) the size, 35 px when it's missing. Anything else, or a size outside 16...112, is not an icon
    /// request.
    public static func parseIconRequest(_ message: [UInt8]) -> IconRequest? {
        guard let h = SAMessage.parseHeader(message), h.id == iconRequestId, h.type == SAMessage.typeRequest else { return nil }
        var i = 1
        var url: String?
        var size = 35
        for _ in 0..<2 {
            guard i < message.count else { break }
            let id = message[i]
            i += 1
            switch id {
            case 9:
                guard i < message.count else { break }
                let length = Int(message[i])
                i += 1
                if i + length <= message.count {
                    url = String(decoding: message[i..<(i + length)], as: UTF8.self)
                    i += length
                }
            case 35:
                if i < message.count {
                    size = Int(message[i])
                    i += 1
                }
            default:
                break
            }
        }
        guard let url, url.hasPrefix("APP_ICON_"), iconSizeRange.contains(size) else { return nil }
        return IconRequest(url: url, size: size)
    }

    /// Samsung's makeAdditionInfoResponse: fixed response 3 with parameter 9 the URL, 7 the pixels (LE32
    /// length) and 35 the size (LE32). An empty image tells the band there is no icon. nil when the image
    /// is over 65535 bytes.
    public static func iconResponse(url: String, image: [UInt8], size: Int) -> [UInt8]? {
        guard image.count <= 0xffff else { return nil }
        return [UInt8(0x40 | iconRequestId)] + shortText(9, url) + binary(7, image)
            + SAMessage.intParam(35, Int32(truncatingIfNeeded: size))
    }

    // MARK: Delete and clear

    /// Official makeNotiDeletedFromMobileComponent: fixed request 1, parameter 1 = sequence (LE32).
    public static func deleteFromMobileRequest(sequence: Int32) -> [UInt8] {
        SAMessage.fixedRequest(deleteFromMobile, SAMessage.intParam(1, sequence))
    }

    /// Clears every notification on the band.
    public static let clearAllFromMobileRequest: [UInt8] = SAMessage.fixedRequest(clearAllFromMobile)

    /// Band acknowledgement of a new notification: (sequence, accepted).
    public static func parseAck(_ message: [UInt8]) -> (sequence: Int32, accepted: Bool)? {
        guard message.count == 8, message[0] == 0x40, message[1] == 1, message[6] == 11,
              let seq = SAMessage.readLEInt32(message, 2) else { return nil }
        return (seq, message[7] == 1)
    }

    /// The band's own notification commands: `09` the wearer cleared all, `02 01 <seq>` deleted one,
    /// `04 ... 01 <seq>` show it on the phone.
    public static func parseBandCommand(_ message: [UInt8]) -> BandCommand? {
        guard let h = SAMessage.parseHeader(message), h.type == SAMessage.typeRequest else { return nil }
        func findSequence() -> Int32? {
            guard message.count >= 6 else { return nil }
            for i in 1...(message.count - 5) where message[i] == 1 {
                if let v = SAMessage.readLEInt32(message, i + 1), v > 0 { return v }
            }
            return nil
        }
        switch h.id {
        case deleteFromBand: return findSequence().map { .delete(sequence: $0) }
        case clearAllFromBand: return .clearAll
        case showOnDevice: return findSequence().map { .showOnPhone(sequence: $0) }
        default: return nil
        }
    }

    // MARK: App ids

    /// Samsung's predefined Telegram id, and its fallback rule for other apps:
    /// floorMod(packageName.hashCode(), 32517) + 33017, a stable id in 33017...65533.
    public static func appId(forPackage packageName: String) -> Int {
        switch packageName {
        case "org.telegram.messenger", "org.telegram.messenger.web":
            return 226
        default:
            let m = 32517
            return ((Int(javaHashCode(packageName)) % m) + m) % m + 33017
        }
    }

    /// Java's String.hashCode: s[0]*31^(n-1) + ... + s[n-1] over UTF-16 code units, wrapping like an Int32.
    static func javaHashCode(_ text: String) -> Int32 {
        var hash: Int32 = 0
        for unit in text.utf16 { hash = hash &* 31 &+ Int32(unit) }
        return hash
    }
}

/// The apps Tether forwards from iOS. Ids 20...24 are Tether's first five, in the range Samsung's plugin
/// gives wearable apps; the others follow Samsung's rule for the Android package (appId(forPackage:)).
public enum ForwardedApp: String, CaseIterable, Codable, Sendable {
    case test, phone, messages, mail, other
    case whatsapp, whatsappBusiness, instagram, facebook, messenger, snapchat, x, linkedin,
         telegram, signal, discord, slack, teams, gmail, outlook

    /// The id the band files the app's notifications and icon under. Stable across launches and links.
    public var appId: Int {
        switch self {
        case .test: return 20
        case .phone: return 21
        case .messages: return 22
        case .mail: return 23
        case .other: return 24
        default: return NotificationCodec.appId(forPackage: packageName)
        }
    }

    /// The app name the band shows.
    public var displayName: String {
        switch self {
        case .test: return "Tether"
        case .phone: return "Phone"
        case .messages: return "Messages"
        case .mail: return "Mail"
        case .other: return "iPhone"
        case .whatsapp: return "WhatsApp"
        case .whatsappBusiness: return "WhatsApp Business"
        case .instagram: return "Instagram"
        case .facebook: return "Facebook"
        case .messenger: return "Messenger"
        case .snapchat: return "Snapchat"
        case .x: return "X"
        case .linkedin: return "LinkedIn"
        case .telegram: return "Telegram"
        case .signal: return "Signal"
        case .discord: return "Discord"
        case .slack: return "Slack"
        case .teams: return "Teams"
        case .gmail: return "Gmail"
        case .outlook: return "Outlook"
        }
    }

    /// The app's Android package, which the band firmware may know.
    public var packageName: String {
        switch self {
        case .test: return "app.tether.ios"
        case .phone: return "com.samsung.android.dialer"
        case .messages: return "com.samsung.android.messaging"
        case .mail: return "com.samsung.android.email.provider"
        case .other: return "app.tether.other"
        case .whatsapp: return "com.whatsapp"
        case .whatsappBusiness: return "com.whatsapp.w4b"
        case .instagram: return "com.instagram.android"
        case .facebook: return "com.facebook.katana"
        case .messenger: return "com.facebook.orca"
        case .snapchat: return "com.snapchat.android"
        case .x: return "com.twitter.android"
        case .linkedin: return "com.linkedin.android"
        case .telegram: return "org.telegram.messenger"
        case .signal: return "org.thoughtcrime.securesms"
        case .discord: return "com.discord"
        case .slack: return "com.Slack"
        case .teams: return "com.microsoft.teams"
        case .gmail: return "com.google.android.gm"
        case .outlook: return "com.microsoft.office.outlook"
        }
    }

    /// Android Notification.CATEGORY_* values: "msg" for chat apps, "email" for mail, "call" for the
    /// phone, "social" for social feeds.
    public var category: String? {
        switch self {
        case .phone:
            return "call"
        case .messages, .whatsapp, .whatsappBusiness, .messenger, .snapchat, .telegram, .signal, .discord, .slack, .teams:
            return "msg"
        case .mail, .gmail, .outlook:
            return "email"
        case .instagram, .facebook, .x, .linkedin:
            return "social"
        case .test, .other:
            return nil
        }
    }

    private static let byAppId: [Int: ForwardedApp] =
        Dictionary(allCases.map { ($0.appId, $0) }, uniquingKeysWith: { first, _ in first })

    /// The app with this id, as the band names it in an icon request.
    public static func app(forAppId id: Int) -> ForwardedApp? { byAppId[id] }
}
