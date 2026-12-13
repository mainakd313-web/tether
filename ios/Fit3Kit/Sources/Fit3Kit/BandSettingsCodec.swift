// Tether for iPhone. Band settings on SAP service 11: read what the band reports and change only the
// settings Fit3-App sends to a real band.
// Port of Fit3SettingsCodec.kt and its test from yuriyurin/Fit3-App (GPL-3.0-only). See NOTICE.md.
// SettingsCodec in SetupCodecs.swift (language packet, used at setup) stays as it is.
import Foundation

/// The band's settings as it reported them: the raw parameters (id -> value) plus named views of them.
/// A value is nil until the band has reported it. Setting a property only changes this copy (for an
/// optimistic screen); use BandSettingsCodec.request(for:) to change the band.
public struct BandSettings: Equatable, Sendable {
    public var raw: [Int: Int]

    public init(raw: [Int: Int] = [:]) {
        self.raw = raw
    }

    private typealias P = BandSettingsCodec.Param

    /// Screen brightness level, 1...10.
    public var brightness: Int? { get { raw[P.brightness] } set { raw[P.brightness] = newValue } }
    public var autoBrightness: Bool? { get { flag(P.autoBrightness) } set { setFlag(P.autoBrightness, newValue) } }
    public var alwaysOnDisplay: Bool? { get { flag(P.alwaysOnDisplay) } set { setFlag(P.alwaysOnDisplay, newValue) } }
    public var raiseToWake: Bool? { get { flag(P.raiseToWake) } set { setFlag(P.raiseToWake, newValue) } }
    public var touchToWake: Bool? { get { flag(P.touchToWake) } set { setFlag(P.touchToWake, newValue) } }
    /// Show the media controller automatically while music plays on the phone.
    public var autoMedia: Bool? { get { flag(P.autoMedia) } set { setFlag(P.autoMedia, newValue) } }
    /// Seconds. The band can report values Tether doesn't offer (60); see BandSettingsCodec.screenTimeoutChoices.
    public var screenTimeout: Int? { get { raw[P.screenTimeout] } set { raw[P.screenTimeout] = newValue } }
    /// Raw value, read only: the reference names the parameter but never decodes or writes it.
    public var showLastApp: Int? { get { raw[P.showLastApp] } set { raw[P.showLastApp] = newValue } }
    /// Raw value, read only, for the same reason.
    public var disconnectAlert: Int? { get { raw[P.disconnectAlert] } set { raw[P.disconnectAlert] = newValue } }
    /// Raw double-press action, read only: no reference has a table of the values the band accepts.
    public var doublePress: Int? { get { raw[P.doublePress] } set { raw[P.doublePress] = newValue } }
    /// Raw status-indicator value, read only: no value table exists either.
    public var statusIndicator: Int? { get { raw[P.statusIndicator] } set { raw[P.statusIndicator] = newValue } }
    /// Raw vibration value, read only: Fit3-App's setter takes a Bool but its app never sends it.
    public var vibration: Int? { get { raw[P.vibration] } set { raw[P.vibration] = newValue } }
    /// Sleep mode follows the phone's sleep mode (read only: no reference writes it).
    public var syncSleepMode: Bool? { get { flag(P.syncSleepMode) } set { setFlag(P.syncSleepMode, newValue) } }
    /// Worn on the right wrist.
    public var wristRight: Bool? { get { flag(P.wristRight) } set { setFlag(P.wristRight, newValue) } }
    /// Button on the right side.
    public var buttonRight: Bool? { get { flag(P.buttonRight) } set { setFlag(P.buttonRight, newValue) } }
    /// Sleep mode is on now (from its own read, not from the full settings).
    public var sleepModeOn: Bool? { get { flag(P.sleepModeOn) } set { setFlag(P.sleepModeOn, newValue) } }
    /// Theatre mode is on now (from its own read, not from the full settings).
    public var theatreModeOn: Bool? { get { flag(P.theatreModeOn) } set { setFlag(P.theatreModeOn, newValue) } }

    /// This copy with `params` (from a reply) laid over it.
    public func merging(_ params: [Int: Int]) -> BandSettings {
        var copy = self
        copy.raw.merge(params) { _, new in new }
        return copy
    }

    /// This copy as it should read once the band accepts `change` (Fit3-App updates its screen this way,
    /// then lets the read-back correct it). An invalid change leaves it as it is.
    public func applying(_ change: BandSettingChange) -> BandSettings {
        guard BandSettingsCodec.request(for: change) != nil else { return self }
        var copy = self
        switch change {
        case .brightness(let level): copy.brightness = level
        case .autoBrightness(let on): copy.autoBrightness = on
        case .alwaysOnDisplay(let on): copy.alwaysOnDisplay = on
        case .raiseToWake(let on): copy.raiseToWake = on
        case .touchToWake(let on): copy.touchToWake = on
        case .autoMedia(let on): copy.autoMedia = on
        case .screenTimeout(let seconds): copy.screenTimeout = seconds
        case .wristRight(let right): copy.wristRight = right
        case .buttonRight(let right): copy.buttonRight = right
        case .sleepMode(let on): copy.sleepModeOn = on
        case .theatreMode(let on): copy.theatreModeOn = on
        case .language: break
        }
        return copy
    }

    private func flag(_ id: Int) -> Bool? {
        raw[id].map { $0 != 0 }
    }

    private mutating func setFlag(_ id: Int, _ value: Bool?) {
        raw[id] = value.map { $0 ? 1 : 0 }
    }
}

/// One change Tether may write. Only setters Fit3-App sends to a real band are here: double press, status
/// indicator and vibration stay read only because no reference proves which values the band accepts.
public enum BandSettingChange: Equatable, Sendable {
    case brightness(Int)            // 1...10
    case autoBrightness(Bool)
    case alwaysOnDisplay(Bool)
    case raiseToWake(Bool)
    case touchToWake(Bool)
    case autoMedia(Bool)
    case screenTimeout(Int)         // one of BandSettingsCodec.screenTimeoutChoices
    case wristRight(Bool)
    case buttonRight(Bool)
    /// Fit3-App's changelog: switching sleep mode off "still needs verification on the affected device".
    case sleepMode(Bool)
    case theatreMode(Bool)
    case language(localeId: Int)    // one of BandLanguages.ids
}

/// Service 11 settings messages (header = format << 7 | type << 6 | id).
public enum BandSettingsCodec {
    /// Message ids Tether uses. Reset (33) and restart (43) are deliberately absent: nothing here sends them.
    public enum Message {
        public static let language = 1
        public static let vibration = 3
        public static let brightness = 5
        public static let display = 6
        public static let displayList = 7
        public static let advanced = 8
        public static let orientation = 10
        public static let sleepModeNow = 11
        public static let theatreModeNow = 13
        public static let fullSettings = 32
    }

    /// Parameter ids, the keys of BandSettings.raw.
    public enum Param {
        public static let vibration = 2
        public static let brightness = 7
        public static let autoBrightness = 8
        public static let alwaysOnDisplay = 9
        public static let raiseToWake = 10
        public static let touchToWake = 11
        public static let autoMedia = 12
        public static let screenTimeout = 14
        public static let showLastApp = 15
        public static let disconnectAlert = 16
        public static let doublePress = 17
        public static let statusIndicator = 18
        public static let syncSleepMode = 19
        public static let wristRight = 20
        public static let buttonRight = 21
        public static let sleepModeOn = 22
        public static let theatreModeOn = 27
    }

    public static let fullSettingsRequest: [UInt8] = SAParams.fixedRequest(UInt8(Message.fullSettings))
    /// Reads the screen timeout on its own (reply 47 0E <one byte>).
    public static let screenTimeoutRequest: [UInt8] = SAParams.fixedRequest(UInt8(Message.displayList))
    public static let sleepModeRequest: [UInt8] = SAParams.fixedRequest(UInt8(Message.sleepModeNow))
    public static let theatreModeRequest: [UInt8] = SAParams.fixedRequest(UInt8(Message.theatreModeNow))

    /// Fit3 brightness levels (Samsung's default is 7), not 0...100.
    public static let brightnessLevels = 1...10
    /// The screen timeouts Fit3-App offers. The band may report 60, but no reference writes it.
    public static let screenTimeoutChoices = [4, 7, 10, 15, 30]

    /// Full-settings parameters that carry a little-endian 16-bit value (Samsung's FullSettingPacketInfo).
    static let fullSettingsWide: Set<Int> = [5, 6, 14, 15, 16, 17, 18]
    /// Per reply message: the parameters it carries, each as one byte (Fit3-App's merge).
    static let replyParams: [Int: Set<Int>] = [
        Message.vibration: [Param.vibration],
        Message.brightness: [Param.brightness],
        Message.display: [Param.autoBrightness, Param.alwaysOnDisplay, Param.raiseToWake, Param.touchToWake, Param.autoMedia],
        Message.displayList: [Param.screenTimeout],
        Message.advanced: [Param.doublePress, Param.statusIndicator],
        Message.orientation: [Param.wristRight, Param.buttonRight],
        Message.sleepModeNow: [Param.sleepModeOn],
        Message.theatreModeNow: [Param.theatreModeOn],
    ]
    static let languageIds = Set(BandLanguages.ids.values)
    static let neverSent: Set<UInt8> = [33, 43]   // reset, restart

    /// The message that writes `change`, or nil when the value is out of range.
    public static func request(for change: BandSettingChange) -> [UInt8]? {
        let out: [UInt8]
        switch change {
        case .brightness(let level):
            guard brightnessLevels.contains(level) else { return nil }
            out = SAParams.fixedRequest(UInt8(Message.brightness), [UInt8(Param.brightness), UInt8(level)])
        // The display switches go through DISPLAY (6). Fit3-App found that BRIGHTNESS (5) ACKs them
        // without changing a real band.
        case .autoBrightness(let on): out = display(Param.autoBrightness, on)
        case .alwaysOnDisplay(let on): out = display(Param.alwaysOnDisplay, on)
        case .raiseToWake(let on): out = display(Param.raiseToWake, on)
        case .touchToWake(let on): out = display(Param.touchToWake, on)
        case .autoMedia(let on): out = display(Param.autoMedia, on)
        case .screenTimeout(let seconds):
            // Samsung's constructScreenTimeoutInfoPacket: message 7, parameter 14 as a SHORT
            // (the reply carries it as one byte).
            guard screenTimeoutChoices.contains(seconds) else { return nil }
            out = SAParams.fixedRequest(UInt8(Message.displayList), SAParams.shortParam(UInt8(Param.screenTimeout), UInt16(seconds)))
        case .wristRight(let right):
            out = SAParams.fixedRequest(UInt8(Message.orientation), SAParams.boolParam(UInt8(Param.wristRight), right))
        case .buttonRight(let right):
            out = SAParams.fixedRequest(UInt8(Message.orientation), SAParams.boolParam(UInt8(Param.buttonRight), right))
        case .sleepMode(let on):
            // Samsung sends mode state as a RESPONSE, not as a settings request.
            out = SAParams.fixedResponse(UInt8(Message.sleepModeNow), SAParams.boolParam(UInt8(Param.sleepModeOn), on))
        case .theatreMode(let on):
            out = SAParams.fixedResponse(UInt8(Message.theatreModeNow), SAParams.boolParam(UInt8(Param.theatreModeOn), on))
        case .language(let localeId):
            guard languageIds.contains(localeId), (0...0xffff).contains(localeId) else { return nil }
            out = SAParams.fixedRequest(UInt8(Message.language), SAParams.shortParam(4, UInt16(localeId)))
        }
        guard let header = out.first, !neverSent.contains(header & 0x3f) else { return nil }
        return out
    }

    /// What to read about 0.6 s after writing `change` to see what the band kept (Fit3-App's verify
    /// requests), or nil when there is nothing to read back (language).
    public static func readBack(after change: BandSettingChange) -> [UInt8]? {
        switch change {
        case .screenTimeout: return screenTimeoutRequest
        case .sleepMode: return sleepModeRequest
        case .theatreMode: return theatreModeRequest
        case .language: return nil
        case .brightness, .autoBrightness, .alwaysOnDisplay, .raiseToWake, .touchToWake, .autoMedia,
             .wristRight, .buttonRight:
            return fullSettingsRequest
        }
    }

    /// The full-settings reply: `60 <count>` then that many id/value pairs (parameters 5, 6 and 14-18 are
    /// little-endian 16 bits, the rest one byte). Nil unless every pair fits exactly.
    public static func parseFullSettings(_ message: [UInt8]) -> BandSettings? {
        guard let h = SAMessage.parseHeader(message), h.type == SAMessage.typeResponse,
              h.id == Message.fullSettings, message.count >= 2 else { return nil }
        let count = Int(message[1])
        guard (1...64).contains(count),
              let params = SAParams.pairs(message, from: 2, count: count, wide: fullSettingsWide) else { return nil }
        return BandSettings(raw: params)
    }

    /// The parameters in the band's reply to one settings message (brightness, display, screen timeout,
    /// advanced, orientation, vibration, sleep or theatre mode), ready for BandSettings.merging(_:).
    /// Nil for anything else, including the full-settings reply and battery.
    public static func parseChangeReply(_ message: [UInt8]) -> [Int: Int]? {
        guard let h = SAMessage.parseHeader(message), h.type == SAMessage.typeResponse,
              let accepted = replyParams[h.id] else { return nil }
        var out: [Int: Int] = [:]
        for param in SAParams.byteParams(message, accepted: accepted) { out[param.id] = param.value }
        return out.isEmpty ? nil : out
    }

    /// Reply to sleepModeRequest (`4B 16 <0/1>`): whether sleep mode is on.
    public static func parseSleepMode(_ message: [UInt8]) -> Bool? {
        guard SAMessage.parseHeader(message)?.id == Message.sleepModeNow else { return nil }
        return parseChangeReply(message)?[Param.sleepModeOn].map { $0 != 0 }
    }

    /// Reply to theatreModeRequest (`4D 1B <0/1>`): whether theatre mode is on.
    public static func parseTheatreMode(_ message: [UInt8]) -> Bool? {
        guard SAMessage.parseHeader(message)?.id == Message.theatreModeNow else { return nil }
        return parseChangeReply(message)?[Param.theatreModeOn].map { $0 != 0 }
    }

    private static func display(_ param: Int, _ on: Bool) -> [UInt8] {
        SAParams.fixedRequest(UInt8(Message.display), SAParams.boolParam(UInt8(param), on))
    }
}
