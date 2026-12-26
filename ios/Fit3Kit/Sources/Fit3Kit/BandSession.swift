// Tether for iPhone. One band session over the SAP link: the handshake, the four-step setup,
// battery, health sync, notifications with their app icons, the call agent, watch faces and the band's
// screen settings. A port of the protocol half of js/band.js in Tether's former web app (in the git
// history), which ran against a real Galaxy Fit3 (firmware R390XXU0AZE2); the icon exchange, the band's
// notification commands and the capability retries follow Fit3BleClient.kt from yuriyurin/Fit3-App
// (GPL-3.0-only). The app hands it every notification from the band and writes the
// frames it produces; it knows nothing about Bluetooth. Timers go through `schedule`, so the checks can
// run a whole session on a fake clock.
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

    /// Without an answer to a setup step the session carries on after this long, as Tether's web app did.
    public static let setupStallTimeout: TimeInterval = 9
    /// After the band's last setup answer the session waits at most this long for its icon format.
    public static let iconFormatWait: TimeInterval = 0.6
    /// A notification the band hasn't confirmed by then counts as unanswered. The band confirms one within about
    /// half a second. This is longer than iOS takes to report a lost link (10 s in the one recorded), so a
    /// notification written into a link that was gone is still waiting then, and the app can send it again.
    public static let noteTimeout: TimeInterval = 20
    /// The band has this long to confirm an icon after its last chunk went out, as in Fit3-App.
    public static let iconAckTimeout: TimeInterval = 15
    /// Time given to each frame of an icon chunk before the next chunk is handed over. The app writes
    /// frames in order, one at a time (30-90 ms each on the real band), so pacing the chunks keeps a
    /// notification or a health reply from waiting behind a whole icon: at most one chunk is ahead of it.
    public static let iconFrameInterval: TimeInterval = 0.1
    /// The band rings this long after Tether heard of a call. iOS tells an app that slept of a call's ringing and of its
    /// end in one go, once it wakes: without the wait the band would buzz for a call that is long over.
    public static let ringDelay: TimeInterval = 0.5
    /// The band rings for a call at most this long. Without a limit, a call whose end Tether never heard of (iOS had
    /// suspended it) would ring on, or ring the band at some later connection.
    public static let longestRing: TimeInterval = 60
    /// A call missed while the band was away shows once the band is back, up to this long after, like a message that
    /// waited for it.
    public static let missedCallLifetime: TimeInterval = 600

    public let store: HealthStore
    public private(set) var health: HealthSync!

    public private(set) var phase: Phase = .waiting
    /// The transport MTU the band announced in its capability request; 0 before the handshake.
    public private(set) var transportMtu = 0
    public private(set) var firmware: String?
    public private(set) var battery: BatteryCodec.Reading?
    /// When `battery` was last read: the band's reply, or its push every ~26 s while charging.
    public private(set) var batteryAt: Date?
    public private(set) var ringing = false
    /// The band's notification icon format from its capability reply (3 on the Fit3: red, green, blue,
    /// 255 - alpha); 0 until it answers.
    public private(set) var iconFormat = 0
    /// The icon sizes the band asks for, from the same reply (52 and 112 on the Fit3); [] until then.
    public private(set) var iconSizes: [Int] = []
    /// Largest frame written in one GATT write. 180 is verified with a real band.
    public var maxFrame = 180

    public var onPhase: ((Phase) -> Void)?
    /// Firmware or battery changed.
    public var onInfo: (() -> Void)?
    /// The band reported its battery: `battery` holds a fresh reading.
    public var onBattery: (() -> Void)?
    /// A notification's sequence and whether the band showed it (nil: no answer in time). Called once
    /// for every sequence sendNotification returned, unless reset() drops the link first.
    public var onNoteResult: ((Int32, Bool?) -> Void)?
    /// The wearer cleared all notifications on the band.
    public var onBandClearedNotifications: (() -> Void)?
    /// The band's call buttons: reject, silence and so on.
    public var onBandCallAction: ((CallCodec.BandAction) -> Void)?
    /// The band began to ring, for a call or to be found.
    public var onRingingStarted: (() -> Void)?
    /// The band stopped ringing: "band", "timeout", "answered", "ended", "user", or "restart" when it started over on
    /// the same link. `reset()` stops the ringing without calling this.
    public var onRingingStopped: ((String) -> Void)?
    /// The band asked for the weather: it opened its weather screen, added its current location or
    /// refreshed. Answer with `sendWeather`; the band defines no other reply.
    public var onWeatherRequest: ((WeatherCodec.Request) -> Void)?
    /// The band's music screen asked for something or a button on it was used. Answer with `sendMedia`.
    public var onMediaRequest: ((MediaCodec.Request) -> Void)?
    /// The band sent its faces, or named the face it shows now. `faces` has the result.
    public var onFaces: ((WatchFaceCodec.FacesInfo) -> Void)?
    /// How a `selectFace` ended: true when the band confirmed that face; false when it named another one,
    /// didn't answer within `faceTimeout`, or the link went away first. Called once for every true return.
    public var onFaceSelected: ((_ face: WatchFaceCodec.Face, _ confirmed: Bool) -> Void)?
    /// The band reported settings: all of them, or the ones a change touched. `bandSettings` has them merged.
    public var onSettings: ((BandSettings) -> Void)?

    /// The band's faces from its last list, with the current one moved by its later answers; nil until it
    /// answers `requestFaces`. Kept when the link goes, since it describes the band.
    public private(set) var faces: WatchFaceCodec.FacesInfo?
    /// Every setting the band has reported, merged; empty until it answers `requestSettings`.
    public private(set) var bandSettings = BandSettings()
    /// The band has this long to confirm a new face, as in Fit3-App.
    public static let faceTimeout: TimeInterval = 8
    /// A changed setting is read back this long after it was written, as Fit3-App does.
    public static let settingReadBack: TimeInterval = 0.6
    /// Draws an app's icon at the size the band asks for (52 or 112 px on the Fit3). Called when the band
    /// requests an icon. While it is nil, notifications don't offer one.
    public var iconProvider: ((_ app: ForwardedApp, _ size: Int) -> NotificationIcon?)?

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
    private struct Call: Equatable {
        let name: String
        let number: String
        /// When it began to ring, or was missed.
        let at: Date
    }
    /// The call that rings on the phone, until it is answered, ends or is stopped on the band. Kept when the link goes,
    /// so a band that gets ready in the middle of it rings too.
    private var call: Call?
    /// The call the band rang for last.
    private var rang: Call?
    /// The band rings for a call, and not to be found.
    private var ringsForCall = false
    /// Missed calls whose cards haven't gone to the band yet, oldest first. Kept when the link goes.
    private var missedCalls: [Call] = []
    private var iconCapabilityAnswered = false
    /// App ids whose icon URL went out with "newly added" on this link.
    private var iconsAnnounced: Set<Int> = []
    private let iconSender = NotificationIconSender()
    /// Bumped whenever icon packets must stop: a new batch, a reset.
    private var iconPump = 0
    /// What each icon transfer is, for its two log lines.
    private var iconLabels: [String: String] = [:]
    /// The face `selectFace` asked for, until the band answers.
    private var pendingFace: WatchFaceCodec.Face?
    private var faceToken = 0
    /// What the band is told with the time, and what makes its clock differ from the iPhone's once it changes.
    private struct ClockStyle: Equatable {
        /// Seconds from UTC, summer time included.
        let offset: Int
        let localeId: Int
        let hour24: Bool
    }
    /// The one it was told last on this link. Nil before that, and once the iPhone's time was changed.
    private var clockTold: ClockStyle?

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

    /// A new link: forget everything about the previous one. Stored data stays, and so do the phone's calls the band
    /// hasn't heard of.
    public func reset() {
        forgetLink()
    }

    private func forgetLink() {
        generation += 1
        phase = .waiting
        transportMtu = 0
        setupStage = 0
        assembler.reset()
        pendingNotes.removeAll()
        ringing = false
        ringsForCall = false
        ringToken += 1
        health.reset()
        if iconSender.count > 0 {
            log("icons: dropped \(iconSender.count) transfer(s) with the old link")
        }
        iconSender.reset()
        iconPump += 1
        iconLabels.removeAll()
        iconCapabilityAnswered = false
        iconFormat = 0
        iconSizes = []
        iconsAnnounced.removeAll()
        clockTold = nil
        faceToken += 1
        if let asked = pendingFace {
            pendingFace = nil
            onFaceSelected?(asked, false)
        }
    }

    // MARK: Receiving

    /// One notification from the band's notify characteristic.
    public func receive(_ data: [UInt8]) {
        if data.count == 105 && data[0] == 104 && SapCodec.isCapabilityRequest(data) {
            // A handshake on a link that already had one: the band started over, so the session does too.
            var unanswered: [Int32] = []
            let wasRinging = ringing
            if phase != .waiting {
                log("handshake again on the same link: starting over")
                unanswered = pendingNotes.sorted()
                forgetLink()
            }
            transportMtu = SapCodec.negotiatedTransportMtu(data)
            log("handshake: transport MTU \(transportMtu)")
            if let reply = try? SapCodec.capabilityResponse(data) { write(reply) }
            setPhase(.setup)
            later(0.22) { me in
                me.setupStage = 1
                me.send(service: SapService.oobe, message: SapCodec.watchInfoRequest)
            }
            later(0.65) { me in me.askIconCapability(attempt: 1) }
            later(Self.setupStallTimeout) { me in
                if me.phase != .ready {
                    me.log("setup stalled; continuing")
                    me.becomeReady()
                }
            }
            for sequence in unanswered { onNoteResult?(sequence, nil) }
            if wasRinging { onRingingStopped?("restart") }
            return
        }
        let fragment: SapCodec.Fragment
        do {
            fragment = try SapCodec.decodeFrame(data)
        } catch {
            let header = SapCodec.frameHeader(data, transportMtu: transportMtu)
            log("RX undecodable (\(error), \(data.count) bytes) \(header.hex)")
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
            // Battery: the reply to our request, or the band's own push while it charges, which gets no
            // answer. Settings: the full list, or the band's answer to one change.
            if let reading = BatteryCodec.parse(message) {
                battery = reading
                batteryAt = clock()
                onInfo?()
                onBattery?()
            } else if let full = BandSettingsCodec.parseFullSettings(message) {
                bandSettings = bandSettings.merging(full.raw)
                log("settings: \(full.raw.count) from the band")
                onSettings?(bandSettings)
            } else if let params = BandSettingsCodec.parseChangeReply(message) {
                bandSettings = bandSettings.merging(params)
                onSettings?(bandSettings)
            }
        case SapService.watchface:
            onFaceMessage(message)
        case SapService.notifications:
            onNotificationMessage(message)
        case SapService.call:
            if let action = CallCodec.parseBandAction(message) {
                onBandCallAction?(action)
                let stops: [CallCodec.BandAction] = [.reject, .silence, .rejectWithMessage]
                if ringing && stops.contains(action) { stopRinging(reason: "band") }
            }
        case SapService.health:
            health.handle(message)
        case SapService.weather:
            if let request = WeatherCodec.parseRequest(message) {
                log("weather: the band asked for it (\(request == .current ? "opened" : "refresh"))")
                onWeatherRequest?(request)
            }
        case SapService.media:
            if let request = MediaCodec.parse(message) {
                onMediaRequest?(request)
            }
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
            sendTime()
        case (3, 3):
            setupStage = 4
            send(service: SapService.oobe, message: OobeCodec.userAgreementRequest)
        case (4, 4):
            setupStage = 5
            // The band names its icon format a moment later (0.03 to 0.45 s in the recorded connections), and a
            // message sent before that comes without its app's icon. Wait for it, but not long.
            if iconCapabilityAnswered || iconProvider == nil {
                becomeReady()
            } else {
                later(Self.iconFormatWait) { me in me.becomeReady() }
            }
        default:
            break
        }
    }

    /// Service 7 from the band: icon answers and requests, its delete and clear commands, and
    /// notification acknowledgements. None of the commands gets a reply.
    private func onNotificationMessage(_ message: [UInt8]) {
        if message.first == 0x3e {
            dispatchIcon(iconSender.acknowledge(message))
            return
        }
        if let capability = NotificationCodec.parseIconCapability(message) {
            iconCapabilityAnswered = true
            iconFormat = capability.format
            iconSizes = capability.sizes
            let sizes = capability.sizes.isEmpty ? "none" : capability.sizes.map(String.init).joined(separator: " and ")
            log("notification icons: format \(capability.format), sizes \(sizes)")
            if setupStage == 5 { becomeReady() }
            return
        }
        if let request = NotificationCodec.parseIconRequest(message) {
            answerIconRequest(request)
            return
        }
        if let command = NotificationCodec.parseBandCommand(message) {
            switch command {
            case .clearAll:
                // The band had every note it was sent, and none will be answered now.
                log("the band's notifications were cleared on the band")
                for sequence in pendingNotes.sorted() {
                    pendingNotes.remove(sequence)
                    onNoteResult?(sequence, true)
                }
                onBandClearedNotifications?()
            case .delete(let sequence):
                if pendingNotes.remove(sequence) != nil {
                    // The wearer deleted it, so the band had it.
                    onNoteResult?(sequence, true)
                } else if let oldest = pendingNotes.min() {
                    // About half a second after each new notification the band sends 02 01 with a number of
                    // its own, one higher each time, across links and launches (band log, 2026-12-14): it
                    // took the notification. That reply was the only one ever seen, so this is the answer.
                    pendingNotes.remove(oldest)
                    onNoteResult?(oldest, true)
                }
            case .showOnPhone:
                break
            }
            return
        }
        if let ack = NotificationCodec.parseAck(message), pendingNotes.remove(ack.sequence) != nil {
            onNoteResult?(ack.sequence, ack.accepted)
        }
    }

    /// Service 6 from the band: its list of faces, or the face it shows now (also its answer to a change).
    private func onFaceMessage(_ message: [UInt8]) {
        if let info = WatchFaceCodec.parseAllFacesInfo(message) {
            faces = info
            log("faces: \(info.faces.count) on the band, \(info.faces.filter(\.selectable).count) can be picked")
            onFaces?(info)
            return
        }
        guard let reply = WatchFaceCodec.parseSelection(message) else { return }
        let known = faces?.faces ?? []
        let now = WatchFaceCodec.resolveCurrent(wireId: reply.id, sampler: reply.sampler, in: known)
        if let now, let info = faces, known.contains(where: { $0.id == now.id && $0.sampler == now.sampler }) {
            let moved = known.map {
                WatchFaceCodec.Face(id: $0.id, wireId: $0.wireId, sampler: $0.sampler, name: $0.name,
                                    current: $0.id == now.id && $0.sampler == now.sampler)
            }
            let updated = WatchFaceCodec.FacesInfo(currentId: now.id, maximum: info.maximum, faces: moved)
            faces = updated
            onFaces?(updated)
        }
        guard reply.changed, let asked = pendingFace else { return }
        pendingFace = nil
        faceToken += 1
        let confirmed = now.map { $0.id == asked.id && $0.sampler == asked.sampler } ?? false
        log(confirmed ? "faces: the band changed its face" : "faces: the band kept another face")
        onFaceSelected?(asked, confirmed)
    }

    private func becomeReady() {
        guard phase != .ready else { return }
        setPhase(.ready)
        // Summer time may have begun, or the iPhone's time been changed, since the band was told in the setup.
        syncTimeIfNeeded()
        // A call that rings on the phone rings the band too. Without one, the calls missed while it was away show.
        dropOldMissedCalls()
        if let call, isJustHeard {
            ringSoon(for: call)
        } else if !ringForCall() && !missedCalls.isEmpty {
            switchCallsOn()
            sendMissedCalls()
        }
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
        transmit(service: service, message: message, logged: true) > 0
    }

    /// Writes one message and returns how many frames it took (0 when nothing was written).
    @discardableResult
    private func transmit(service: Int, message: [UInt8], logged: Bool) -> Int {
        guard transportMtu > 0 else { return 0 }
        if logged {
            log("TX \(SapService.name(service)) \(Self.preview(service, message))\(Self.label(service, message))")
        }
        do {
            let frames = try SapCodec.encodeMessage(service: service, message: message,
                                                    transportMtu: transportMtu, maxFrame: maxFrame)
            for frame in frames { write(frame) }
            return frames.count
        } catch {
            log("could not frame a \(SapService.name(service)) message: \(error)")
            return 0
        }
    }

    private var clockStyle: ClockStyle {
        let s = settings()
        return ClockStyle(offset: s.timeZone.secondsFromGMT(for: clock()),
                          localeId: BandLanguages.localeId(forLanguageTag: s.languageTag), hour24: s.hour24)
    }

    /// Tells the band the iPhone's time, offset, language and clock style.
    @discardableResult
    private func sendTime() -> Bool {
        let style = clockStyle
        guard send(service: SapService.oobe,
                   message: OobeCodec.initSettingsRequest(date: clock(), offset: style.offset, localeId: style.localeId,
                                                          hour24: style.hour24)) else { return false }
        clockTold = style
        return true
    }

    public func requestBattery() {
        send(service: SapService.settings, message: BatteryCodec.request)
    }

    /// Asks the band for its faces. False before the band is ready. The list comes through `onFaces`.
    @discardableResult
    public func requestFaces() -> Bool {
        guard phase == .ready else { return false }
        return send(service: SapService.watchface, message: WatchFaceCodec.allFacesInfoRequest)
    }

    /// Makes `face` current on the band. Only a face from the band's own list, in a style it has, that can
    /// be picked remotely is sent, one change at a time; false otherwise, or before the band is ready. The
    /// band's answer comes through `onFaceSelected`.
    @discardableResult
    public func selectFace(_ face: WatchFaceCodec.Face) -> Bool {
        guard phase == .ready, pendingFace == nil,
              faces?.faces.contains(where: { $0.id == face.id && $0.sampler == face.sampler }) == true,
              let message = WatchFaceCodec.selectRequest(face),
              send(service: SapService.watchface, message: message) else { return false }
        pendingFace = face
        faceToken += 1
        let token = faceToken
        later(Self.faceTimeout) { me in
            guard me.faceToken == token, let asked = me.pendingFace else { return }
            me.pendingFace = nil
            me.log("faces: the band didn't confirm the new face")
            me.onFaceSelected?(asked, false)
        }
        return true
    }

    /// Asks the band for all its settings. False before the band is ready. They come through `onSettings`.
    @discardableResult
    public func requestSettings() -> Bool {
        guard phase == .ready else { return false }
        return send(service: SapService.settings, message: BandSettingsCodec.fullSettingsRequest)
    }

    /// Writes one setting, then reads back what the band kept (`onSettings`). False before the band is
    /// ready, or for a value the band doesn't take.
    @discardableResult
    public func changeSetting(_ change: BandSettingChange) -> Bool {
        guard phase == .ready, let message = BandSettingsCodec.request(for: change),
              send(service: SapService.settings, message: message) else { return false }
        if let readBack = BandSettingsCodec.readBack(after: change) {
            later(Self.settingReadBack) { me in
                guard me.phase == .ready else { return }
                me.send(service: SapService.settings, message: readBack)
            }
        }
        return true
    }

    /// Shows a forecast on the band's weather screen. False when the band isn't ready.
    @discardableResult
    public func sendWeather(_ report: WeatherReport) -> Bool {
        guard phase == .ready else { return false }
        return send(service: SapService.weather, message: WeatherCodec.packet(report))
    }

    /// Answers the band's music screen: one of MediaCodec's replies. False when the band isn't ready.
    @discardableResult
    public func sendMedia(_ message: [UInt8]) -> Bool {
        guard phase == .ready else { return false }
        return send(service: SapService.media, message: message)
    }

    /// Sets the band's clock, time zone and language from the phone. False before the band is ready: then it's done as
    /// soon as it is, since the setup may have told it the old ones already.
    @discardableResult
    public func syncTime() -> Bool {
        guard phase == .ready else {
            clockTold = nil
            return false
        }
        return sendTime()
    }

    /// Does the same if the iPhone's offset from UTC, language or clock style is another one than the band was told.
    /// iOS tells an app in the background late that summer time began or the time zone changed, or not at all.
    @discardableResult
    public func syncTimeIfNeeded() -> Bool {
        guard phase == .ready, clockTold != clockStyle else { return false }
        log("the iPhone's time isn't the one the band was told; setting the band's clock")
        return sendTime()
    }

    /// Shows a notification on the band. Returns its sequence number, or nil when the band isn't ready.
    /// Once the band has named its icon format, the notification carries the app's icon URL, marked
    /// "newly added" the first time each app is seen on a link, and the band asks for the icon itself.
    @discardableResult
    public func sendNotification(title: String, text: String, app: ForwardedApp) -> Int32? {
        guard phase == .ready else { return nil }
        noteSequence = noteSequence >= Int32.max - 1 ? 1 : noteSequence + 1
        let sequence = noteSequence
        let appId = app.appId
        var iconUrl: String?
        var newlyAdded = false
        var iconBinary: [UInt8]?
        if iconProvider != nil && NotificationCodec.urlIconFormats.contains(iconFormat) {
            iconUrl = NotificationCodec.iconUrl(appId: appId)
            newlyAdded = !iconsAnnounced.contains(appId)
        } else if iconFormat == 1, let icon = iconProvider?(app, NotificationCodec.inlineIconSize) {
            iconBinary = icon.resized(to: NotificationCodec.inlineIconSize)?.bandPixels(format: 1)
        }
        let message = NotificationCodec.newNotification(
            sequence: sequence, title: title, text: text, appName: app.displayName,
            packageName: app.packageName, when: clock(), appId: appId, popup: true, category: app.category,
            iconUrl: iconUrl, iconBinary: iconBinary, iconNewlyAdded: newlyAdded)
        guard send(service: SapService.notifications, message: message) else { return nil }
        if newlyAdded { iconsAnnounced.insert(appId) }
        pendingNotes.insert(sequence)
        later(Self.noteTimeout) { me in
            if me.pendingNotes.remove(sequence) != nil { me.onNoteResult?(sequence, nil) }
        }
        return sequence
    }

    /// Clears every notification on the band (`08`). False unless the band is ready. Like Fit3-App, the
    /// next notification of each app announces its icon again.
    @discardableResult
    public func clearBandNotifications() -> Bool {
        guard phase == .ready else { return false }
        iconsAnnounced.removeAll()
        return send(service: SapService.notifications, message: NotificationCodec.clearAllFromMobileRequest)
    }

    // MARK: Notification icons (service 7)

    /// Asks which icon format and sizes the band wants: three tries, 3 s apart, until it answers.
    private func askIconCapability(attempt: Int) {
        guard !iconCapabilityAnswered else { return }
        send(service: SapService.notifications, message: NotificationCodec.iconCapabilityRequest)
        if attempt < 3 { later(3) { me in me.askIconCapability(attempt: attempt + 1) } }
    }

    /// Answers the band's request for an icon. With no icon to give (an unknown app id, no provider, a
    /// format Tether can't draw), the answer carries an empty image, as Fit3-App's does. An answer over
    /// 980 bytes goes out in chunks, one transfer at a time.
    private func answerIconRequest(_ request: NotificationCodec.IconRequest) {
        let app = request.appId.flatMap(ForwardedApp.app(forAppId:))
        let name = app?.displayName ?? "an unknown app"
        var pixels: [UInt8] = []
        if let app, [1, 2, 3, 5].contains(iconFormat), let icon = iconProvider?(app, request.size),
           let sized = icon.resized(to: request.size), let encoded = sized.bandPixels(format: iconFormat) {
            pixels = encoded
        }
        guard let response = NotificationCodec.iconResponse(url: request.url, image: pixels, size: request.size) else { return }
        if pixels.isEmpty || response.count <= NotificationIconSender.maxPacket {
            log("icon for \(name), \(request.size) px: " + (pixels.isEmpty ? "none to give, said so" : "sent in one message"))
            transmit(service: SapService.notifications, message: response, logged: false)
            return
        }
        let key = "\(request.url)@\(request.size)"
        let label = "icon for \(name), \(request.size) px, \(NotificationIconSender.packetCount(for: response.count)) chunks"
        let update = iconSender.enqueue(key: key, payload: response)
        if update.failedKey == key {
            log("\(label): not sent, \(NotificationIconSender.maxWaiting) icons already waiting")
            return
        }
        iconLabels[key] = label
        dispatchIcon(update)
    }

    /// Logs what finished and starts the next batch (Fit3BleClient.kt dispatchNotificationIcon).
    private func dispatchIcon(_ update: NotificationIconSender.Update) {
        if let key = update.acceptedKey {
            log("\(iconLabels.removeValue(forKey: key) ?? "icon"): the band took it")
        }
        if let key = update.failedKey {
            log("\(iconLabels.removeValue(forKey: key) ?? "icon"): the band didn't take it in \(NotificationIconSender.maxAttempts) tries")
        }
        if let batch = update.batch {
            if batch.attempt == 0 { log("\(iconLabels[batch.key] ?? "icon"): sending") }
            iconPump += 1
            sendIconPacket(batch, index: 0, pump: iconPump)
        }
    }

    /// Hands over one chunk, and the next once this one's frames have had time to go out. A transfer
    /// waits to start while the band is sending a chunked health transfer. After the last chunk the band
    /// has `iconAckTimeout` to answer.
    private func sendIconPacket(_ batch: NotificationIconSender.Batch, index: Int, pump: Int) {
        guard pump == iconPump, iconSender.isCurrent(batch.version) else { return }
        if index == batch.packets.count {
            later(Self.iconAckTimeout) { me in
                guard pump == me.iconPump else { return }
                me.dispatchIcon(me.iconSender.timeout(batch.version))
            }
            return
        }
        if index == 0 && health.isTransferring {
            later(1) { me in me.sendIconPacket(batch, index: 0, pump: pump) }
            return
        }
        let frames = transmit(service: SapService.notifications, message: batch.packets[index], logged: false)
        if frames == 0 {
            later(0) { me in
                guard pump == me.iconPump else { return }
                me.dispatchIcon(me.iconSender.timeout(batch.version))
            }
            return
        }
        later(Double(frames) * Self.iconFrameInterval) { me in me.sendIconPacket(batch, index: index + 1, pump: pump) }
    }

    // MARK: Calls (service 3). Ringing = enable -> contact -> RINGING; it lasts until IDLE or OFFHOOK.

    /// An incoming call. Rings the band after `ringDelay`, until the call is answered or ends, the band's own buttons
    /// stop it, or `longestRing` is over. When the band isn't ready the call is remembered, and rings for the rest of
    /// that time once it is. True when the band is ready to ring.
    @discardableResult
    public func callRinging(name: String, number: String = "") -> Bool {
        let new = Call(name: name, number: number, at: clock())
        call = new
        ringSoon(for: new)
        return phase == .ready
    }

    private func ringSoon(for new: Call) {
        later(Self.ringDelay) { me in
            if me.call == new && me.rang != new { me.ringForCall() }
        }
    }

    /// Tether heard of the call only just now, so the band hasn't rung for it yet.
    private var isJustHeard: Bool {
        guard let call, call != rang else { return false }
        return abs(clock().timeIntervalSince(call.at)) < Self.ringDelay
    }

    /// Rings the band for the call on the phone. False without one, when it began too long ago (or in the future:
    /// the phone's clock was set back), or when the band isn't ready.
    @discardableResult
    private func ringForCall() -> Bool {
        guard let call else { return false }
        let age = clock().timeIntervalSince(call.at)
        guard abs(age) < Self.longestRing,
              ring(name: call.name, number: call.number, timeout: Self.longestRing - max(0, age)) else { return false }
        rang = call
        ringsForCall = true
        return true
    }

    /// Rings the band the way an incoming call does, to find it: until its own buttons or `stopRinging` stop it, or
    /// `timeout` passes. Calls ring through `callRinging`.
    @discardableResult
    public func ring(name: String, number: String = "", timeout: TimeInterval? = nil) -> Bool {
        guard phase == .ready else { return false }
        ringing = true
        ringsForCall = false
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
        onRingingStarted?()
        return true
    }

    /// The call was answered on the phone. The band is quiet from then on, whichever call it rang for.
    public func callAnswered() {
        let unheard = isJustHeard
        call = nil
        guard phase == .ready, !unheard || (ringing && ringsForCall) else { return }
        let wasRinging = ringing
        ringing = false
        ringToken += 1
        send(service: SapService.call, message: CallCodec.state(.offhook))
        if wasRinging { onRingingStopped?("answered") }
    }

    /// The call ended. A call that was never answered also shows as missed on the band, or once the band is ready: as
    /// `lateName` when Tether heard of all of it only now, because then nobody knows when it was. `at` is when it was,
    /// when that isn't now.
    public func callEnded(missed: Bool, name: String = "", lateName: String? = nil, number: String = "",
                          at time: Date? = nil) {
        let unheard = isJustHeard
        call = nil
        if phase != .ready { dropOldMissedCalls() }
        if missed {
            missedCalls.append(Call(name: unheard ? lateName ?? name : name, number: number, at: time ?? clock()))
        }
        guard phase == .ready else { return }
        if unheard || (ringing && !ringsForCall) {
            // The band didn't ring for this one: what it rings for, or to be found, goes on.
            if missed && !ringing { switchCallsOn() }
        } else {
            let wasRinging = ringing
            ringing = false
            ringToken += 1
            send(service: SapService.call, message: CallCodec.state(.idle))
            if wasRinging { onRingingStopped?("ended") }
        }
        sendMissedCalls()
    }

    /// What the band has to hear before a missed call's card when it didn't ring.
    private func switchCallsOn() {
        send(service: SapService.call, message: CallCodec.enableNotification(true))
        send(service: SapService.call, message: CallCodec.state(.idle))
    }

    /// Sends the cards of the missed calls 2 s after IDLE, each with its own time; when the band rings by then, once
    /// that is over. A card stays in `missedCalls` until it goes out, so a link that drops before that loses none.
    private func sendMissedCalls() {
        let due = missedCalls
        guard !due.isEmpty else { return }
        later(2) { me in
            guard !me.ringing else { return }
            for missed in due {
                guard let index = me.missedCalls.firstIndex(of: missed) else { continue }
                me.missedCalls.remove(at: index)
                me.send(service: SapService.call,
                        message: CallCodec.missedCallPacket(name: missed.name, number: missed.number, when: missed.at))
            }
        }
    }

    private func dropOldMissedCalls() {
        let now = clock()
        missedCalls.removeAll { abs(now.timeIntervalSince($0.at)) >= Self.missedCallLifetime }
    }

    public func stopRinging(reason: String = "user") {
        guard ringing else { return }
        call = nil   // silenced on the band, or rung out: the next link doesn't ring for it again
        ringing = false
        ringToken += 1
        send(service: SapService.call, message: CallCodec.state(.idle))
        onRingingStopped?(reason)
        sendMissedCalls()
    }

    // MARK: Helpers

    private func later(_ seconds: TimeInterval, _ work: @escaping (BandSession) -> Void) {
        let gen = generation
        schedule(seconds) { [weak self] in
            guard let self, self.generation == gen else { return }
            work(self)
        }
    }

    /// A message's bytes for the log. Notifications and calls carry message text, names and numbers, the
    /// forecast names the place and the music screen gets the song, so only their first bytes and size are
    /// logged; their short acknowledgements, states and requests in full. Health data and the daily goals are
    /// logged up to where their values start, and the band's answer about itself up to its serial number.
    static func preview(_ service: Int, _ m: [UInt8]) -> String {
        let personal = [SapService.notifications, SapService.call, SapService.weather, SapService.media]
        if personal.contains(service) && m.count > 12 {
            return Array(m.prefix(2)).hex + "… (\(m.count) bytes)"
        }
        let start: Int? = service == SapService.health ? HealthCodec.lengthBeforeReadings(m)
            : service == SapService.oobe ? OobeCodec.lengthBeforeSerial(m) : nil
        if let start, m.count > start {
            return Array(m.prefix(start)).hex + "… (\(m.count) bytes)"
        }
        return Array(m.prefix(60)).hex + (m.count > 60 ? "…" : "")
    }

    /// A log from an earlier build without what the band measured and without its serial number. Those builds logged
    /// the first 60 bytes of such a message, and 40 of a frame they couldn't read: these are cut where the readings or
    /// the serial number start, as `preview` and `receive` do. Every other line stays as it is, and so does a line
    /// that is cut already.
    public static func withoutReadings(_ log: String) -> String {
        log.split(separator: "\n", omittingEmptySubsequences: false).map(cutReadings).joined(separator: "\n")
    }

    private static func cutReadings(_ line: Substring) -> String {
        // The bytes follow the message's name, or the reason in brackets why the frame couldn't be read.
        let health = line.range(of: "RX HEALTH ") ?? line.range(of: "TX HEALTH ")
        let setup = line.range(of: "RX OOBE ")
        let unread = line.contains("RX undecodable (") ? line.range(of: ") ", options: .backwards) : nil
        guard let start = (health ?? setup ?? unread)?.upperBound else { return String(line) }
        let hex = line[start...].prefix { $0.isHexDigit }
        // The first 12 bytes, and whether more follow, say where the readings or the serial number start.
        guard let bytes = parseHexBytes(String(hex.prefix(min(26, hex.count / 2 * 2)))) else { return String(line) }
        let length: Int? = health != nil ? HealthCodec.lengthBeforeReadings(bytes)
            : setup != nil ? OobeCodec.lengthBeforeSerial(bytes)
            : SapCodec.frameHeader(bytes, transportMtu: 500).count
        guard let kept = length, hex.count / 2 > kept else { return String(line) }
        let rest = line[hex.endIndex...].drop { $0 == "…" }
        return "\(line[..<start])\(hex.prefix(kept * 2))…\(rest)"
    }

    static func label(_ service: Int, _ m: [UInt8]) -> String {
        let text: String?
        switch service {
        case SapService.health: text = HealthCodec.describe(m)
        case SapService.media: text = MediaCodec.describe(m)
        default: text = nil
        }
        return text.map { "  [\($0)]" } ?? ""
    }
}
