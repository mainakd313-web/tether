// Tether for iPhone. One band session over the SAP link: the handshake, the four-step setup,
// battery, health sync, notifications and the call agent. A port of the protocol half of Tether's
// js/band.js, which runs against a real Galaxy Fit3 (firmware R390XXU0AZE2). The app hands it every
// notification from the band and writes the frames it produces; it knows nothing about Bluetooth.
// Timers go through `schedule`, so the checks can run a whole session on a fake clock.
import Foundation

public final class BandSession {
    public enum Phase: Equatable {
        /// Linked, waiting for the band's capability request.
        case waiting
        /// Handshake done, running the setup exchange.
        case setup
        /// Ready for data, notifications and calls.
        case ready
    }

    /// The phone's language, clock style and time zone, sent to the band during setup.
    public struct Settings {
        public var languageTag: String
        public var hour24: Bool
        public var timeZone: TimeZone

        public init(languageTag: String, hour24: Bool, timeZone: TimeZone) {
            self.languageTag = languageTag
            self.hour24 = hour24
            self.timeZone = timeZone
        }
    }

    /// Without an answer to a setup step the session carries on after this long, like the web app.
    public static let setupStallTimeout: TimeInterval = 9
    /// A notification the band hasn't confirmed by then counts as unanswered.
    public static let noteTimeout: TimeInterval = 6

    public let store: HealthStore
    public private(set) var health: HealthSync!

    public private(set) var phase: Phase = .waiting
    /// The transport MTU the band announced in its capability request; 0 before the handshake.
    public private(set) var transportMtu = 0
    public private(set) var firmware: String?
    public private(set) var battery: BatteryCodec.Reading?
    public private(set) var ringing = false
    /// Largest frame written in one GATT write. 180 is verified with a real band.
    public var maxFrame = 180

    public var onPhase: ((Phase) -> Void)?
    /// Firmware or battery changed.
    public var onInfo: (() -> Void)?
    /// A notification's sequence and whether the band showed it (nil: no answer in time).
    public var onNoteResult: ((Int32, Bool?) -> Void)?
    /// The band's call buttons: reject, silence and so on.
    public var onBandCallAction: ((CallCodec.BandAction) -> Void)?
    /// The band stopped ringing: "band", "timeout", "answered", "ended" or "user".
    public var onRingingStopped: ((String) -> Void)?

    private let clock: () -> Date
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let write: ([UInt8]) -> Void
    private let log: (String) -> Void
    private let settings: () -> Settings
    private let assembler = SapReassembler()
    private var setupStage = 0
    private var generation = 0
    private var noteSequence: Int32
    private var pendingNotes: Set<Int32> = []
    private var ringToken = 0

    public init(store: HealthStore,
                clock: @escaping () -> Date = { Date() },
                schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
                write: @escaping ([UInt8]) -> Void,
                log: @escaping (String) -> Void,
                settings: @escaping () -> Settings) {
        self.store = store
        self.clock = clock
        self.schedule = schedule
        self.write = write
        self.log = log
        self.settings = settings
        noteSequence = Int32(Int(clock().timeIntervalSince1970) % 100_000 + 1)
        health = HealthSync(store: store, clock: clock, schedule: schedule,
                            send: { [weak self] message in _ = self?.send(service: SapService.health, message: message) },
                            log: log)
    }

    /// A new link: forget everything about the previous one. Stored data stays.
    public func reset() {
        generation += 1
        phase = .waiting
        transportMtu = 0
        setupStage = 0
        assembler.reset()
        pendingNotes.removeAll()
        ringing = false
        ringToken += 1
        health.reset()
    }

    // MARK: Receiving

    /// One notification from the band's notify characteristic.
    public func receive(_ data: [UInt8]) {
        if data.count == 105 && data[0] == 104 && SapCodec.isCapabilityRequest(data) {
            transportMtu = SapCodec.negotiatedTransportMtu(data)
            log("handshake: transport MTU \(transportMtu)")
            if let reply = try? SapCodec.capabilityResponse(data) { write(reply) }
            setPhase(.setup)
            later(0.22) { me in
                me.setupStage = 1
                me.send(service: SapService.oobe, message: SapCodec.watchInfoRequest)
            }
            later(0.65) { me in me.send(service: SapService.notifications, message: NotificationCodec.iconCapabilityRequest) }
            later(Self.setupStallTimeout) { me in
                if me.phase != .ready {
                    me.log("setup stalled; continuing")
                    me.becomeReady()
                }
            }
            return
        }
        let fragment: SapCodec.Fragment
        do {
            fragment = try SapCodec.decodeFrame(data)
        } catch {
            log("RX undecodable (\(error), \(data.count) bytes) \(Array(data.prefix(40)).hex)")
            return
        }
        let message = assembler.push(fragment)
        if let dropped = assembler.dropped {
            log("RX fragment dropped: \(dropped)")
            assembler.dropped = nil
        }
        guard let message else { return }
        log("RX \(SapService.name(message.service)) \(Self.preview(message.service, message.message))\(Self.label(message.service, message.message))")
        handle(service: message.service, message: message.message)
    }

    func handle(service: Int, message: [UInt8]) {
        switch service {
        case SapService.oobe:
            onSetup(message)
        case SapService.settings:
            if let reading = BatteryCodec.parse(message) {
                battery = reading
                onInfo?()
            }
        case SapService.notifications:
            if let ack = NotificationCodec.parseAck(message), pendingNotes.remove(ack.sequence) != nil {
                onNoteResult?(ack.sequence, ack.accepted)
            }
        case SapService.call:
            if let action = CallCodec.parseBandAction(message) {
                onBandCallAction?(action)
                let stops: [CallCodec.BandAction] = [.reject, .silence, .rejectWithMessage]
                if ringing && stops.contains(action) { stopRinging(reason: "band") }
            }
        case SapService.health:
            health.handle(message)
        default:
            break
        }
    }

    private func onSetup(_ m: [UInt8]) {
        if let version = SapCodec.findSoftwareVersion(m) {
            firmware = version
            onInfo?()
        }
        guard let id = OobeCodec.responseId(m) else { return }
        switch (id, setupStage) {
        case (1, 1):
            setupStage = 2
            send(service: SapService.oobe, message: OobeCodec.deviceStatusRequest)
        case (2, 2):
            setupStage = 3
            send(service: SapService.oobe, message: initSettings())
        case (3, 3):
            setupStage = 4
            send(service: SapService.oobe, message: OobeCodec.userAgreementRequest)
        case (4, 4):
            setupStage = 5
            becomeReady()
        default:
            break
        }
    }

    private func becomeReady() {
        guard phase != .ready else { return }
        setPhase(.ready)
        later(0.3) { me in me.requestBattery() }
        health.sessionDidBecomeReady()
    }

    private func setPhase(_ p: Phase) {
        phase = p
        onPhase?(p)
    }

    // MARK: Sending

    /// Frames one message and writes it. False before the handshake or when it can't be framed.
    @discardableResult
    public func send(service: Int, message: [UInt8]) -> Bool {
        guard transportMtu > 0 else { return false }
        log("TX \(SapService.name(service)) \(Self.preview(service, message))\(Self.label(service, message))")
        do {
            for frame in try SapCodec.encodeMessage(service: service, message: message,
                                                    transportMtu: transportMtu, maxFrame: maxFrame) {
                write(frame)
            }
            return true
        } catch {
            log("could not frame a \(SapService.name(service)) message: \(error)")
            return false
        }
    }

    private func initSettings() -> [UInt8] {
        let s = settings()
        return OobeCodec.initSettingsRequest(date: clock(), timeZone: s.timeZone,
                                             localeId: BandLanguages.localeId(forLanguageTag: s.languageTag),
                                             hour24: s.hour24)
    }

    public func requestBattery() {
        send(service: SapService.settings, message: BatteryCodec.request)
    }

    /// Sets the band's clock, time zone and language from the phone.
    @discardableResult
    public func syncTime() -> Bool {
        guard phase == .ready else { return false }
        return send(service: SapService.oobe, message: initSettings())
    }

    /// Shows a notification on the band. Returns its sequence number, or nil when the band isn't ready.
    @discardableResult
    public func sendNotification(title: String, text: String, app: ForwardedApp) -> Int32? {
        guard phase == .ready else { return nil }
        noteSequence = noteSequence >= Int32.max - 1 ? 1 : noteSequence + 1
        let sequence = noteSequence
        let message = NotificationCodec.newNotification(
            sequence: sequence, title: title, text: text, appName: app.displayName,
            packageName: app.packageName, when: clock(), appId: app.appId, popup: true, category: app.category)
        guard send(service: SapService.notifications, message: message) else { return nil }
        pendingNotes.insert(sequence)
        later(Self.noteTimeout) { me in
            if me.pendingNotes.remove(sequence) != nil { me.onNoteResult?(sequence, nil) }
        }
        return sequence
    }

    // MARK: Calls (service 3). Ringing = enable -> contact -> RINGING; it lasts until IDLE or OFFHOOK.

    /// Rings the band like an incoming call, until the call is answered or ends, the band's own
    /// buttons stop it, or `timeout` passes.
    @discardableResult
    public func ring(name: String, number: String = "", timeout: TimeInterval? = nil) -> Bool {
        guard phase == .ready else { return false }
        ringing = true
        ringToken += 1
        send(service: SapService.call, message: CallCodec.enableNotification(true))
        send(service: SapService.call, message: CallCodec.contactPacket(name: name, number: number, when: clock()))
        send(service: SapService.call, message: CallCodec.state(.ringing))
        if let timeout {
            let token = ringToken
            later(timeout) { me in
                if me.ringToken == token { me.stopRinging(reason: "timeout") }
            }
        }
        return true
    }

    /// The call was answered on the phone.
    public func callAnswered() {
        guard phase == .ready else { return }
        let wasRinging = ringing
        ringing = false
        ringToken += 1
        send(service: SapService.call, message: CallCodec.state(.offhook))
        if wasRinging { onRingingStopped?("answered") }
    }

    /// The call ended. A call that was never answered also shows as missed on the band.
    public func callEnded(missed: Bool, name: String = "", number: String = "") {
        guard phase == .ready else { return }
        let wasRinging = ringing
        ringing = false
        ringToken += 1
        send(service: SapService.call, message: CallCodec.state(.idle))
        if wasRinging { onRingingStopped?("ended") }
        if missed {
            let when = clock()
            later(2) { me in
                me.send(service: SapService.call, message: CallCodec.missedCallPacket(name: name, number: number, when: when))
            }
        }
    }

    public func stopRinging(reason: String = "user") {
        guard ringing else { return }
        ringing = false
        ringToken += 1
        send(service: SapService.call, message: CallCodec.state(.idle))
        onRingingStopped?(reason)
    }

    // MARK: Helpers

    private func later(_ seconds: TimeInterval, _ work: @escaping (BandSession) -> Void) {
        let gen = generation
        schedule(seconds) { [weak self] in
            guard let self, self.generation == gen else { return }
            work(self)
        }
    }

    /// A message's bytes for the log. Notifications and calls carry message text, names and numbers, so
    /// only their first bytes and size are logged; their short acknowledgements and states in full.
    static func preview(_ service: Int, _ m: [UInt8]) -> String {
        if (service == SapService.notifications || service == SapService.call) && m.count > 12 {
            return Array(m.prefix(2)).hex + "… (\(m.count) bytes)"
        }
        return Array(m.prefix(60)).hex + (m.count > 60 ? "…" : "")
    }

    static func label(_ service: Int, _ m: [UInt8]) -> String {
        guard service == SapService.health, let text = HealthCodec.describe(m) else { return "" }
        return "  [\(text)]"
    }
}
