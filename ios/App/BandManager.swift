// Tether for iPhone. The Bluetooth half of the band connection: finds the band, keeps a link to it that
// survives Tether going to the background (iOS reconnects on its own and wakes the app), writes the
// frames the session produces and hands it every notification. The protocol is Fit3Kit's BandSession.
// It also shows messages and notifications on the band: what the Shortcuts action hands over goes out at
// once when the band is connected, or waits in the Outbox until the band is back.
import CoreBluetooth
import Fit3Kit
import SwiftUI
import UIKit

/// The Galaxy Fit3's SAP service and its two characteristics.
enum BandGATT {
    static let service = CBUUID(string: "1A1A")
    static let notify = CBUUID(string: "797AE4E9-2E58-4FE8-B48D-B5C79599FB9B")   // band -> phone
    static let write = CBUUID(string: "63E30BAD-4206-4596-839F-E47CBF7A4B5D")    // phone -> band
}

/// A band found while searching.
struct FoundBand: Identifiable, Equatable {
    let id: UUID
    let name: String
}

final class BandManager: NSObject, ObservableObject {
    static let shared = BandManager()

    enum Link: Equatable {
        case bluetoothOff   // also not allowed or not supported; statusText says which
        case noBand         // none chosen yet
        case searching
        case connecting
        case settingUp
        case ready
        case waiting        // out of reach: iOS links up again by itself when the band is back
        case failed         // statusText says what to do
    }

    /// What became of the last message for the band.
    struct Delivery: Equatable {
        let at: Date
        let state: DeliveryState
        /// The self-test's own message.
        let isTest: Bool
    }

    @Published private(set) var link: Link = .noBand
    @Published private(set) var statusText = "Choose your band to connect it."
    @Published private(set) var bandName: String?
    @Published private(set) var battery: BatteryCodec.Reading?
    /// When the band last reported its battery.
    @Published private(set) var batteryAt: Date?
    @Published private(set) var firmware: String?
    @Published private(set) var syncText: String?
    @Published private(set) var syncing = false
    @Published private(set) var found: [FoundBand] = []
    @Published private(set) var revision = 0          // the stored health data changed
    @Published private(set) var findingBand = false
    @Published private(set) var lastDelivery: Delivery?
    /// Messages waiting for the band. Each shows if the band is back within 10 minutes.
    @Published private(set) var queuedMessages = 0
    /// Saved as JSON in "relay.status".
    @Published private(set) var relay = RelayStatus()
    @Published private(set) var relayTest: RelayTest = .idle
    /// The band's watch faces from its last list, kept between launches so the Today card shows the face
    /// before the band answers. Nil until a band has sent one.
    @Published private(set) var faces: WatchFaceCodec.FacesInfo?
    /// The face Tether asked the band to show, until the band answers.
    @Published private(set) var switchingFace: WatchFaceCodec.Face?
    /// Why the last face change didn't happen; nil after one that did.
    @Published private(set) var faceProblem: String?
    /// The band's screen settings as it last reported them on this launch; nil until it has.
    @Published private(set) var bandSettings: BandSettings?
    @Published var notice: String?                    // a short note for the screen

    let store: HealthStore
    private(set) var session: BandSession!

    /// How one message ended.
    private enum NoteOutcome {
        case shown, refused, unanswered   // the band's answer, or none within BandSession.noteTimeout
        case dropped                      // the link went away first
        case timedOut, cancelled          // the caller stopped waiting
    }

    private enum SyncResult { case completed, failed, timedOut }

    /// Why Tether asks iOS for time in the background. Each reason has its own request.
    private enum Hold: String { case link, sync, message, ring }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var restored: CBPeripheral?
    private var seen: [UUID: CBPeripheral] = [:]
    private var writeChar: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withResponse
    private var queue: [[UInt8]] = []
    private var writing = false
    private var linkGeneration = 0
    private var userDisconnected = false
    private var refreshing = false
    private var subscribeAttempts = 0
    private var handshakeAttempts = 0
    private var connectFailures: [Date] = []
    private var pendingSearch = false
    private var lastSyncAttempt = Date.distantPast
    /// When the link came up, and when the session on it was ready.
    private var linkedAt = Date.distantPast
    private var readyAt = Date.distantPast
    /// The once-a-minute look at whether a regular sync is due.
    private var regularCheck: DispatchWorkItem?
    /// While Tether runs, it asks the band for new data at least this often.
    static let regularSyncMinutes: Double = 20
    private var noteWaiters: [Int32: (NoteOutcome) -> Void] = [:]
    private var syncWaiters: [UUID: (HealthSync.Outcome) -> Void] = [:]
    private var outbox = Outbox()
    private var outboxTimer: DispatchWorkItem?
    private var recentMessages = RecentMessages()
    private var sendTimeOverride: Date?
    private var messagesInFlight = 0
    private var holds: [Hold: UIBackgroundTaskIdentifier] = [:]
    private var ringHoldEnd: DispatchWorkItem?
    private var lastKeepAliveCheck = Date.distantPast
    private var testCode: String?
    private var testStartedAt: Date?
    private var searchStop: DispatchWorkItem?
    private var handshakeTimer: DispatchWorkItem?
    private var waitingTimer: DispatchWorkItem?
    private var retryTimer: DispatchWorkItem?
    private var pendingSyncText: String?
    private var syncTextScheduled = false

    private let defaults = UserDefaults.standard
    private static let bandIdKey = "band.id"
    private static let bandNameKey = "band.name"
    private static let relayKey = "relay.status"
    private static let testKey = "relay.test"
    private static let facesKey = "band.faces"
    /// The face list is asked for again after a sync, at most this often, since the face can be changed on
    /// the band itself; the face screen asks whenever it opens.
    private static let facesRefresh: TimeInterval = 15 * 60
    private var facesAskedAt = Date.distantPast
    private static let restoreId = "app.tether.fit3.central"
    private static let testNotificationId = "app.tether.fit3.self-test"
    /// How long the self-test waits for its notification to come back.
    private static let testWindow: TimeInterval = 60
    /// A test notification that comes back later than that still passes, up to this long after.
    private static let lateTestWindow: TimeInterval = 10 * 60
    /// The longest a message waits for the band to be ready before it goes to the Outbox.
    private static let readyWait: TimeInterval = 10
    /// Shortcuts gives its action 15 seconds in all.
    private static let deliveryBudget: TimeInterval = 14
    /// How long Find my band rings. The band only stops when Tether tells it to, and in the background iOS gives
    /// Tether about 30 seconds.
    private static let findTime: TimeInterval = 25
    /// Try again leaves a link alone that came up less than this long ago.
    private static let setupGrace: TimeInterval = 10
    private static let forgetHelp = "Couldn't connect. On your iPhone, open Settings, then Bluetooth. If Galaxy Fit3 is listed, tap the info button next to it and choose Forget This Device. Then wake the band's screen and tap Try again."

    private override init() {
        store = HealthStore(fileURL: HealthStore.defaultURL())
        super.init()
        bandName = defaults.string(forKey: Self.bandNameKey)
        if bandName != nil { statusText = "Starting Bluetooth…" }
        relay = Self.loadRelay(from: defaults)
        faces = Self.loadFaces(from: defaults)
        session = BandSession(
            store: store,
            // A message that waited for the band goes out with the time it reached Tether, so the band
            // shows when it really came. The session reads its clock once per notification, as it's sent.
            clock: { [weak self] in self?.sendTimeOverride ?? Date() },
            schedule: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) },
            write: { [weak self] frame in self?.enqueue(frame) },
            log: { Logbook.shared.add($0) },
            settings: { BandManager.phoneSettings() })
        wireSession()
        normalizeRelayDay()
        loadTest()
        observeClock()
    }

    var hasBand: Bool { bandName != nil }
    var displayName: String { bandName ?? "your band" }
    var isReady: Bool { link == .ready }
    private var savedBandId: UUID? { defaults.string(forKey: Self.bandIdKey).flatMap(UUID.init(uuidString:)) }

    static func phoneSettings() -> BandSession.Settings {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return BandSession.Settings(languageTag: Locale.preferredLanguages.first ?? "en",
                                    hour24: uses24HourClock(pattern), timeZone: .current)
    }

    /// The region's hour pattern ("j") uses h or K, outside quoted text, for a 12-hour clock. Looking for
    /// "a" missed regions that write the time of day another way.
    static func uses24HourClock(_ pattern: String) -> Bool {
        var quoted = false
        for character in pattern {
            if character == "'" {
                quoted.toggle()
            } else if !quoted && (character == "h" || character == "K") {
                return false
            }
        }
        return true
    }

    private func wireSession() {
        session.onPhase = { [weak self] phase in self?.sessionPhase(phase) }
        session.onInfo = { [weak self] in
            guard let self else { return }
            self.firmware = self.session.firmware
        }
        // Not on onInfo: that also comes for the software version, while the session still has the battery from before
        // the band went away. It may have been charged since, or be another band's.
        session.onBattery = { [weak self] in
            guard let self else { return }
            self.battery = self.session.battery
            self.batteryAt = self.session.batteryAt
            Reminders.checkBattery(self.session.battery, at: self.session.batteryAt)
        }
        session.onNoteResult = { [weak self] sequence, shown in
            let outcome: NoteOutcome = shown == true ? .shown : (shown == false ? .refused : .unanswered)
            self?.noteWaiters.removeValue(forKey: sequence)?(outcome)
        }
        session.onBandClearedNotifications = { [weak self] in self?.log("notifications: cleared on the band") }
        session.onRingingStarted = { [weak self] in self?.holdWhileRinging() }
        session.onRingingStopped = { [weak self] reason in
            self?.findingBand = false
            self?.log("ringing stopped: \(reason)")
            self?.endRingHoldSoon()
        }
        session.onBandCallAction = { [weak self] action in self?.log("band call button: \(action)") }
        session.onWeatherRequest = { request in
            Task { @MainActor in WeatherService.shared.bandAsked(request) }
        }
        session.onMediaRequest = { request in
            Task { @MainActor in MusicService.shared.handle(request) }
        }
        session.onFaces = { [weak self] info in self?.facesArrived(info) }
        session.onFaceSelected = { [weak self] face, confirmed in self?.faceAnswered(face, confirmed: confirmed) }
        session.onSettings = { [weak self] settings in self?.bandSettings = settings }
        session.iconProvider = { app, size in NotificationIcons.icon(for: app, size: size) }
        session.health.onStatus = { [weak self] text, busy in self?.healthStatus(text, busy: busy) }
        session.health.onChange = { [weak self] in self?.revision += 1 }
        session.health.onFinished = { [weak self] outcome in self?.syncFinished(outcome) }
        // Made here, so that it knows Profile's goals before one of them is changed.
        _ = GoalSync.shared
        session.health.onGoalsAnswered = { ok in GoalSync.shared.answered(ok) }
        session.health.onBandGoals = { [weak self] observations in
            guard GoalSync.shared.bandReported(observations) else { return }
            self?.log("Profile's daily goals now match the ones set on the band")
            self?.revision += 1
        }
    }

    // MARK: Starting and choosing a band

    /// Creates the Bluetooth manager. Called at launch, before launching finishes, so iOS can hand back the
    /// link it kept when it brings Tether back for its band. `relaunchedForBluetooth` only goes in the log.
    func start(relaunchedForBluetooth: Bool) {
        guard central == nil else { return }
        log("Tether \(Self.appVersion) started\(relaunchedForBluetooth ? " in the background" : ""), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        logStoredHealth()
        Task { @MainActor in Logbook.shared.add(AppleHealth.launchNote()) }
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreId,
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
        scheduleRegularCheck()
    }

    /// Once a minute while Tether runs (on screen, or kept running in the background), ask the band for
    /// new data when 20 minutes have passed since the last try. The band sends a night only when asked,
    /// so this brings last night in soon after you wake up, and a nap soon after it ends. While iOS holds
    /// Tether suspended the check waits; the band waking Tether, opening it or a background refresh syncs.
    private func scheduleRegularCheck() {
        regularCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.regularSyncIfDue()
            self.scheduleRegularCheck()
        }
        regularCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    private func regularSyncIfDue() {
        let wait = Self.regularSyncMinutes * 60
        guard session.phase == .ready, !syncing, Elapsed.seconds(since: readyAt) > 5,
              Elapsed.seconds(since: lastSyncAttempt) > wait,
              Elapsed.seconds(since: store.lastSync) > wait else { return }
        log("sync: regular check, every \(Int(Self.regularSyncMinutes)) minutes")
        syncNow()
    }

    /// One line for the log: what the health file holds, counts and times only, never the values.
    private func logStoredHealth() {
        if store.loadFailed {
            log("health data: the file can't be opened yet (\(store.lastError ?? "no detail")); it opens after unlock")
            return
        }
        let nights = store.sleepNights()
        let naps = nights.reduce(0) { $0 + $1.naps.count }
        let newest = nights.last.map { ", newest sleep ended \(store.timeLabel(ms: max($0.end, $0.naps.map(\.end).max() ?? 0)))" } ?? ""
        let synced = (store.lastSync.map { ", last sync \(store.timeLabel(ms: Int64($0.timeIntervalSince1970 * 1000)))" } ?? ", never synced") +
            (store.lastFullSync.map { ", last full sync \(store.timeLabel(ms: Int64($0.timeIntervalSince1970 * 1000)))" } ?? "")
        log("health data on this iPhone: \(store.daySummaries().count) days of steps, \(nights.count) days with sleep (\(naps) naps)" +
            newest + synced + (store.lastError.map { "; \($0)" } ?? ""))
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    func startSearch() {
        if central == nil { start(relaunchedForBluetooth: false) }
        guard let central else { return }
        switch central.state {
        case .poweredOn:
            break
        case .unknown, .resetting:
            // Bluetooth is still starting, or waiting for the person to allow it: search once it's on.
            pendingSearch = true
            setLink(.searching, "Starting Bluetooth…")
            return
        case .unauthorized:
            notice = "Allow Bluetooth for Tether in Settings first."
            return
        default:
            notice = "Turn on Bluetooth first."
            return
        }
        pendingSearch = false
        found = []
        seen = [:]
        // A band iOS is already linked to doesn't advertise, so list those first.
        for p in central.retrieveConnectedPeripherals(withServices: [BandGATT.service]) {
            remember(p, name: p.name ?? "Galaxy Fit3")
        }
        central.scanForPeripherals(withServices: nil, options: nil)
        setLink(.searching, "Looking for your band. Wake its screen and keep it close.")
        searchStop?.cancel()
        let stop = DispatchWorkItem { [weak self] in self?.stopSearch(timedOut: true) }
        searchStop = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: stop)
    }

    func stopSearch(timedOut: Bool = false) {
        searchStop?.cancel()
        searchStop = nil
        pendingSearch = false
        central?.stopScan()
        guard link == .searching else { return }
        if found.isEmpty && timedOut {
            setLink(.noBand, Self.noneFound)
        } else {
            setLink(.noBand, found.isEmpty ? "Choose your band to connect it." : "Choose your band from the list.")
        }
    }

    private func remember(_ p: CBPeripheral, name: String) {
        seen[p.identifier] = p
        if !found.contains(where: { $0.id == p.identifier }) {
            found.append(FoundBand(id: p.identifier, name: name))
        }
    }

    func choose(_ band: FoundBand) {
        guard let p = seen[band.id] else { return }
        stopSearch()
        saveBand(p.identifier, name: band.name)
        // It may be another band, or this one after a reset: the daily goals go to it again.
        GoalSync.shared.bandForgotten()
        adopt(p)
        handshakeAttempts = 0
        connect()
    }

    /// Disconnects and forgets the band. Its health data stays on the iPhone; messages waiting for it go.
    func forgetBand() {
        stopSearch()   // one may be running for this very band, when iOS had lost it
        userDisconnected = true
        cancelTimers()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        restored = nil
        dropLink()
        outboxTimer?.cancel()
        let waiting = outbox.items
        outbox.removeAll()
        gaveUp(on: waiting, .noBand)
        defaults.removeObject(forKey: Self.bandIdKey)
        defaults.removeObject(forKey: Self.bandNameKey)
        bandName = nil
        battery = nil
        batteryAt = nil
        firmware = nil
        found = []
        faces = nil
        switchingFace = nil
        faceProblem = nil
        bandSettings = nil
        facesAskedAt = .distantPast
        defaults.removeObject(forKey: Self.facesKey)
        setLink(.noBand, "Choose your band to connect it.")
        log("band forgotten")
        KeepAlive.shared.reconcile()
    }

    /// Starts over with connecting. It says nothing when there is nothing to do, because it also runs by itself; for
    /// a button there is tryAgain().
    func retry() {
        handshakeAttempts = 0
        if peripheral == nil { resume() } else { connect() }
    }

    /// Try again, and Sync now while the band isn't connected. A button always gets an answer on screen.
    func tryAgain() {
        guard let central else {
            start(relaunchedForBluetooth: false)   // resume() connects once Bluetooth is on
            notice = statusText
            return
        }
        switch central.state {
        case .poweredOn:
            break
        case .poweredOff:
            notice = "Turn on Bluetooth first."
            return
        case .unauthorized:
            notice = "Allow Bluetooth for Tether in Settings first."
            return
        default:
            notice = statusText   // starting, restarting or not supported: the text says which
            return
        }
        // iOS has the request, or the link has only just come up: letting it finish is quicker than starting over.
        let underWay = peripheral?.state == .connecting ||
            (peripheral?.state == .connected && Elapsed.seconds(since: linkedAt) < Self.setupGrace)
        if link == .searching {
            notice = statusText
        } else if link == .waiting, peripheral?.state == .connecting {
            // iOS is trying already, and connect() would leave it at that.
            setLink(.connecting, "Connecting to \(displayName)…")
            scheduleWaitingNotice()
        } else if link == .connecting || link == .settingUp, underWay {
            notice = "Still connecting to your band. Give it a few seconds."
        } else {
            retry()
            if link == .noBand { notice = statusText }
        }
    }

    private func saveBand(_ id: UUID, name: String) {
        defaults.set(id.uuidString, forKey: Self.bandIdKey)
        defaults.set(name, forKey: Self.bandNameKey)
        bandName = name
        KeepAlive.shared.reconcile()
    }

    private func adopt(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
    }

    /// Picks up the chosen band once Bluetooth is on.
    private func resume() {
        guard let central, central.state == .poweredOn else { return }
        if let p = restored {
            restored = nil
            adopt(p)
            if p.state == .connected {
                // iOS kept the link up while Tether wasn't running, but the session that went with it
                // is gone. A fresh link makes the band repeat its handshake.
                log("iOS kept the link while Tether was closed; reconnecting for a fresh session")
                reconnectFresh()
            } else {
                connect()
            }
            return
        }
        if peripheral != nil {
            connect()
            return
        }
        guard let id = savedBandId else {
            setLink(.noBand, "Choose your band to connect it.")
            return
        }
        if let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            adopt(p)
            connect()
        } else {
            log("iOS no longer knows the saved band")
            setLink(.noBand, "Choose your band to connect it again.")
        }
    }

    // MARK: Connecting

    /// Asks iOS to connect. The request doesn't time out: iOS links up whenever the band is in reach, with
    /// Tether in the background too, and wakes Tether to finish the setup, also when iOS had closed it. Not
    /// when the person swiped Tether away in the app switcher: then nothing happens until something else starts it.
    private func connect() {
        guard let central, central.state == .poweredOn, let p = peripheral else { return }
        userDisconnected = false
        retryTimer?.cancel()
        switch p.state {
        case .connected:
            if session.phase != .ready { reconnectFresh() }
        case .connecting:
            // iOS is already trying. Say so, and say it's waiting for the band if that takes a while.
            if link != .waiting {
                setLink(.connecting, "Connecting to \(displayName)…")
                scheduleWaitingNotice()
            }
        default:
            setLink(.connecting, "Connecting to \(displayName)…")
            central.connect(p, options: nil)
            scheduleWaitingNotice()
        }
    }

    /// Something needs the band now: asks for the link if there is none, and starts over if Tether had given up.
    /// A link that is being set up goes on.
    private func reachBand() {
        if link == .failed { retry() } else { connectIfNeeded() }
    }

    /// Makes sure iOS is trying to reach the saved band: starts Bluetooth if needed and asks for the link
    /// when there is none. A connection request doesn't time out, so this is cheap to call often.
    private func connectIfNeeded() {
        guard hasBand else { return }
        guard let central else {
            start(relaunchedForBluetooth: false)   // resume() connects once Bluetooth is on
            return
        }
        guard central.state == .poweredOn else { return }
        guard let p = peripheral else { return resume() }
        if p.state == .disconnected || p.state == .disconnecting { connect() }
    }

    /// Drops the link and connects again, so the band starts a new session.
    private func reconnectFresh() {
        guard let central, let p = peripheral else { return }
        if p.state == .connected {
            refreshing = true
            setLink(.connecting, "Reconnecting to \(displayName)…")
            central.cancelPeripheralConnection(p)   // didDisconnect connects again
        } else {
            connect()
        }
    }

    private func scheduleWaitingNotice() {
        waitingTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.link == .connecting, self.peripheral?.state != .connected else { return }
            self.setLink(.waiting, "Waiting for \(self.displayName). Keep it close with its screen on. Tether connects by itself when the band is in reach, also in the background. Don't swipe Tether away in the app switcher: it then stops until you open it.")
        }
        waitingTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func retryLater(_ seconds: TimeInterval) {
        retryTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.connect()
            // iOS has the request again and wakes Tether when the band is back, so the pause needs no more time.
            self?.endHold(.link)
        }
        retryTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Makes the link anew when it gets nowhere for 15 s, three times at most: while iOS looks up the band's data link,
    /// which it sometimes never answers, and while the band has to start its handshake. Not while subscribing in
    /// between: the iPhone's pairing prompt may be waiting for an answer then.
    private func startHandshakeTimer() {
        handshakeTimer?.cancel()
        let generation = linkGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.linkGeneration, self.session.transportMtu == 0 else { return }
            self.handshakeAttempts += 1
            let what = self.writeChar == nil ? "iOS didn't open the data link" : "the band didn't start its handshake"
            self.log("\(what) (attempt \(self.handshakeAttempts))")
            if self.handshakeAttempts < 3 {
                self.reconnectFresh()
            } else {
                self.handshakeAttempts = 0
                self.fail("The band didn't answer. Wake its screen and tap Try again. If another app is connected to the band, close it: the band talks to one app at a time.")
            }
        }
        handshakeTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func fail(_ message: String) {
        log("failed: \(message)")
        handshakeTimer?.cancel()
        setLink(.failed, message)
        endHold(.link)
        retryLater(60)
    }

    /// Forgets everything about the current link. Stored data stays. Messages the band hadn't answered
    /// yet go back to the Outbox, once.
    private func dropLink() {
        linkGeneration += 1
        writeChar = nil
        queue.removeAll()
        writing = false
        subscribeAttempts = 0
        handshakeTimer?.cancel()
        session.reset()
        // A change made just before may not have reached the band: back to what it last reported.
        if bandSettings != nil { bandSettings = session.bandSettings }
        findingBand = false
        let waiters = noteWaiters
        noteWaiters.removeAll()
        for (_, done) in waiters { done(.dropped) }
        // A sync cut short by the link sends no last status, so end it here.
        if syncing { flushSyncText(nil, busy: false) }
        endHold(.link)
        endHold(.sync)
        ringHoldEnd?.cancel()
        endHold(.ring)
    }

    /// Bluetooth restarts or isn't allowed: what iOS gave out before, for the band and for the ones just found, is no
    /// good afterwards.
    private func dropHandles() {
        peripheral = nil
        restored = nil
        seen = [:]
        found = []
    }

    private func cancelTimers() {
        for t in [searchStop, handshakeTimer, waitingTimer, retryTimer] { t?.cancel() }
    }

    private func sessionPhase(_ phase: BandSession.Phase) {
        switch phase {
        case .waiting:
            break
        case .setup:
            retryTimer?.cancel()   // the band answers after all: a retry planned after a failure would cut it off
            setLink(.settingUp, "Setting up the band…")
        case .ready:
            handshakeTimer?.cancel()
            handshakeAttempts = 0
            readyAt = Date()
            setLink(.ready, "Connected")
            faceProblem = nil   // it was about a band that wasn't there
            // Before the session's first sync, which starts a moment after this.
            flushOutbox()
            Task { @MainActor in WeatherService.shared.bandConnected() }
            Task { @MainActor in MusicService.shared.bandConnected() }
        }
    }

    /// Answers the band's music screen. False when the band isn't connected.
    @discardableResult
    func sendMedia(_ message: [UInt8]) -> Bool {
        guard session.phase == .ready else { return false }
        return session.sendMedia(message)
    }

    /// Shows a forecast on the band's weather screen. False when the band isn't connected.
    @discardableResult
    func sendWeather(_ report: WeatherReport) -> Bool {
        guard session.phase == .ready else { return false }
        return session.sendWeather(report)
    }

    // MARK: Watch faces and screen settings

    /// Asks the band for its faces. Nothing happens while it isn't connected; the last list stays.
    func refreshFaces() {
        guard session.phase == .ready, session.requestFaces() else { return }
        facesAskedAt = Date()
    }

    /// Asks the band for its screen settings, when it's connected.
    func refreshSettings() {
        guard session.phase == .ready else { return }
        session.requestSettings()
    }

    /// Asks the band to show `face`. False, with `faceProblem` saying why, when it can't go now.
    @discardableResult
    func selectFace(_ face: WatchFaceCodec.Face) -> Bool {
        guard switchingFace == nil else { return false }
        guard session.phase == .ready else {
            faceProblem = "Connect your band to change its face."
            return false
        }
        guard face.selectable else {
            faceProblem = "Tether can't switch to \(face.label). Choose it on the band: touch and hold the face."
            return false
        }
        guard session.selectFace(face) else {
            faceProblem = "Tether is still reading your band's faces. Try again in a moment."
            refreshFaces()
            return false
        }
        faceProblem = nil
        switchingFace = face
        log("faces: asked the band for face \(face.id) style \(face.sampler)")
        return true
    }

    /// Writes one screen setting. The screen shows it at once; the band's read-back corrects it.
    @discardableResult
    func changeSetting(_ change: BandSettingChange) -> Bool {
        guard session.phase == .ready, session.changeSetting(change) else { return false }
        bandSettings = (bandSettings ?? BandSettings()).applying(change)
        log("settings: wrote \(change)")
        return true
    }

    /// After a sync, so the list never lands in the middle of the band's health data.
    private func refreshFacesIfStale() {
        guard Elapsed.seconds(since: facesAskedAt) > Self.facesRefresh else { return }
        let generation = linkGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, generation == self.linkGeneration else { return }
            self.refreshFaces()
        }
    }

    private func facesArrived(_ info: WatchFaceCodec.FacesInfo) {
        faces = info
        faceProblem = nil   // the band answers
        Self.saveFaces(info, to: defaults)
    }

    private func faceAnswered(_ face: WatchFaceCodec.Face, confirmed: Bool) {
        switchingFace = nil
        faceProblem = confirmed ? nil : "Your band didn't switch to \(face.label). Wake its screen and try again."
    }

    /// The face list as it's kept between launches.
    private struct SavedFaces: Codable {
        struct Face: Codable {
            let id: Int
            let wireId: Int
            let sampler: Int
            let name: String?
            let current: Bool
        }
        let currentId: Int
        let maximum: Int?
        let faces: [Face]
    }

    private static func saveFaces(_ info: WatchFaceCodec.FacesInfo, to defaults: UserDefaults) {
        let saved = SavedFaces(currentId: info.currentId, maximum: info.maximum, faces: info.faces.map {
            SavedFaces.Face(id: $0.id, wireId: $0.wireId, sampler: $0.sampler, name: $0.name, current: $0.current)
        })
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: facesKey) }
    }

    private static func loadFaces(from defaults: UserDefaults) -> WatchFaceCodec.FacesInfo? {
        guard let data = defaults.data(forKey: facesKey),
              let saved = try? JSONDecoder().decode(SavedFaces.self, from: data) else { return nil }
        return WatchFaceCodec.FacesInfo(currentId: saved.currentId, maximum: saved.maximum, faces: saved.faces.map {
            WatchFaceCodec.Face(id: $0.id, wireId: $0.wireId, sampler: $0.sampler, name: $0.name, current: $0.current)
        })
    }

    // MARK: Writing

    private func enqueue(_ frame: [UInt8]) {
        queue.append(frame)
        pump()
    }

    private func pump() {
        guard !writing, let p = peripheral, let ch = writeChar, !queue.isEmpty else { return }
        if writeType == .withoutResponse && !p.canSendWriteWithoutResponse { return }  // peripheralIsReady calls back
        let frame = queue.removeFirst()
        writing = true
        p.writeValue(Data(frame), for: ch, type: writeType)
        if writeType == .withoutResponse {
            // The band only allows writes without response: pace them, as Tether's web app did.
            let generation = linkGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, generation == self.linkGeneration else { return }
                self.writing = false
                self.pump()
            }
        }
    }

    // MARK: Health

    /// Asks the band for everything it hasn't sent yet. While the link is being set up there is nothing to do: the
    /// session syncs by itself once it's ready.
    func syncNow() {
        guard session.phase == .ready else {
            reachBand()
            return
        }
        lastSyncAttempt = Date()
        session.health.sync()
    }

    /// Sends the daily goals to the band when they changed in Tether and the band hasn't taken them yet. Only
    /// while the band is linked and idle; it runs again after every sync.
    func sendGoalsIfNeeded() {
        guard session.phase == .ready, let change = GoalSync.shared.pending else { return }
        if session.health.sendGoals(change.goals, revision: change.revision, recordId: change.recordId) {
            GoalSync.shared.sent(change.goals, revision: change.revision)
        }
    }

    /// The band only sends its data when asked, so ask whenever Tether is running and the last sync is old.
    private func syncIfDue(after minutes: Double, reason: String) {
        // Right after setup the session starts its own sync, as Tether's web app did: leave that alone.
        guard session.phase == .ready, !syncing, Elapsed.seconds(since: readyAt) > 5,
              Elapsed.seconds(since: lastSyncAttempt) > 120 else { return }
        guard Elapsed.seconds(since: store.lastSync) > minutes * 60 else { return }
        log("sync: \(reason)")
        syncNow()
    }

    private func healthStatus(_ text: String, busy: Bool) {
        if busy && !syncing { beginHold(.sync) }
        if busy == syncing {
            // A running sync updates its progress often: show it a few times a second at most.
            pendingSyncText = text
            guard !syncTextScheduled else { return }
            syncTextScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                self.syncTextScheduled = false
                if let pending = self.pendingSyncText { self.syncText = pending }
            }
            return
        }
        flushSyncText(text, busy: busy)
    }

    private func flushSyncText(_ text: String?, busy: Bool) {
        pendingSyncText = nil
        syncText = text
        let finished = syncing && !busy
        syncing = busy
        if finished { endHold(.sync) }
    }

    /// Every sync ends here exactly once, however it ended.
    private func syncFinished(_ outcome: HealthSync.Outcome) {
        // A sync that lost its link (or the band starting over) sends no last status: clear it here.
        if outcome == .linkLost && syncing { flushSyncText(nil, busy: false) }
        logStoredHealth()
        let waiters = syncWaiters
        syncWaiters.removeAll()
        for (_, done) in waiters { done(outcome) }
        endHold(.sync)
        endHold(.link)
        session.syncTimeIfNeeded()
        // After a sync that failed too: a goal changed in Profile doesn't wait until one goes well.
        sendGoalsIfNeeded()
        if outcome == .completed {
            refreshBatteryIfStale()
            refreshFacesIfStale()
            Task { @MainActor in AppleHealth.shared.exportIfOn() }
            Task { @MainActor in BackupManager.shared.runIfDue() }
        }
    }

    /// Syncs and waits for the band to finish, `timeout` seconds in all, connecting included. True only
    /// when a sync finished after the call and everything the band sent was stored. For Shortcuts, pull to
    /// refresh and background refresh.
    @MainActor
    func syncAndWait(timeout: TimeInterval) async -> Bool {
        let started = ContinuousClock.now
        guard await waitUntilReady(timeout: min(20, max(1, timeout - 4))) else { return false }
        let left = timeout - Self.seconds(since: started)
        guard left > 1 else { return false }
        let waiter = Waiter<SyncResult>()
        let id = UUID()
        syncWaiters[id] = { outcome in
            waiter.finish(outcome == HealthSync.Outcome.completed ? SyncResult.completed : SyncResult.failed)
        }
        if !session.health.syncing { syncNow() }
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { waiter.finish(.timedOut) }
        let result = await waiter.wait(cancelled: .timedOut)
        syncWaiters[id] = nil
        return result == .completed
    }

    /// For BackgroundRefresh: about 24 s in all. With the band out of reach there is nothing to wait for:
    /// iOS keeps the connection request open and wakes Tether when the band is back.
    @MainActor
    func backgroundRefresh() async -> Bool {
        log("background refresh")
        guard hasBand else { return true }
        let started = ContinuousClock.now
        if session.phase != .ready {
            // Right after a launch Bluetooth takes a moment to start: let it ask for the band first.
            var tries = 0
            while central?.state != .poweredOn && tries < 15 {
                tries += 1
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            connectIfNeeded()
            guard peripheral?.state == .connected else {
                log("background refresh: the band is out of reach; iOS wakes Tether when it's back")
                return true
            }
            guard await waitUntilReady(timeout: 10) else { return false }
        }
        return await syncAndWait(timeout: max(1, 24 - Self.seconds(since: started)))
    }

    func appBecameActive() {
        if SimStart.fakeBand { return }
        normalizeRelayDay()
        checkRelayTestTimeout()
        switch link {
        case .ready:
            syncIfDue(after: 2, reason: "Tether opened")
            refreshBatteryIfStale()
        case .failed:
            retry()
        case .waiting:
            connectIfNeeded()
        default:
            break
        }
    }

    /// Asks for the battery when the last reading is more than 30 minutes old.
    private func refreshBatteryIfStale() {
        guard session.phase == .ready, Elapsed.seconds(since: session.batteryAt) >= 30 * 60 else { return }
        session.requestBattery()
    }

    // MARK: Messages and notifications

    /// Shows a message on the band, connecting first if needed. True when it was shown or sent, or waits
    /// for the band in the Outbox; false when no band is set up or the band refused it.
    @MainActor
    func deliver(title: String, text: String, app: ForwardedApp) async -> Bool {
        await deliverMessage(Outbox.Item(title: title, text: text, app: app, at: Date(), fromShortcut: false))
    }

    /// What the Shortcuts action hands over: the self-test coming back, one of Tether's own notifications
    /// (never shown again, so nothing goes round in a loop), or a message or notification for the band.
    @MainActor
    func showFromShortcut(message: String, sender: String?, app: ForwardedApp) async {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let from = (sender ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if testCodeMatches(text, from) {
            await passRelayTest()
            return
        }
        if LocalNotifier.shared.postedRecently(in: text) || LocalNotifier.shared.postedRecently(in: from) {
            log("Shortcuts brought back one of Tether's own notifications; not shown")
            return
        }
        let item = Outbox.Item(message: text, from: from, app: app, at: Date())
        if recentMessages.isDuplicate(item, now: item.at) {
            log("message: the same one came again; shown once")
            return
        }
        _ = await deliverMessage(item)
        recentMessages.finished(item, now: Date())
    }

    @MainActor
    func sendTestMessage() async {
        _ = await deliver(title: "Tether", text: "Your iPhone's notifications will show here.", app: .test)
    }

    /// Clears every notification on the band.
    func clearBandNotifications() {
        if session.clearBandNotifications() {
            log("notifications: cleared on the band from Tether")
            notice = "Cleared the notifications on your band."
        } else {
            notice = "Connect the band first."
        }
    }

    @MainActor
    private func deliverMessage(_ item: Outbox.Item) async -> Bool {
        let started = Date()
        log("message to show: \(item.app.displayName), \(item.title.count)-character title, \(item.text.count)-character text\(item.fromShortcut ? ", from Shortcuts" : "")")
        guard hasBand else {
            record(.noBand, for: item)
            return false
        }
        beginMessage()
        defer { endMessage() }
        let waiter = Waiter<NoteOutcome>()
        guard transmit(item, then: { waiter.finish($0) }) else {
            // The band isn't ready. The Outbox sends everything that came meanwhile in one go and in order once it
            // is. Waiting here only keeps Tether awake for that.
            addToOutbox(item)
            record(.waiting, for: item)
            _ = await waitUntilReady(timeout: Self.readyWait)
            return true
        }
        // Stop waiting before Shortcuts' time is up. The band's answer still counts when it comes later.
        let left = max(0.5, Self.deliveryBudget - Date().timeIntervalSince(started))
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { waiter.finish(.timedOut) }
        let outcome = await waiter.wait(cancelled: .cancelled)
        return outcome != .refused
    }

    /// Writes one message to the band; `done` hears how it ended. False when the band isn't ready.
    private func transmit(_ item: Outbox.Item, then done: ((NoteOutcome) -> Void)? = nil) -> Bool {
        sendTimeOverride = item.at
        let sequence = session.sendNotification(title: item.title, text: item.text, app: item.app)
        sendTimeOverride = nil
        guard let sequence else { return false }
        noteWaiters[sequence] = { [weak self] outcome in
            self?.noteFinished(item, outcome)
            done?(outcome)
        }
        return true
    }

    private func noteFinished(_ item: Outbox.Item, _ outcome: NoteOutcome) {
        switch outcome {
        case .shown:
            record(.shown, for: item)
            countRelayed(item)
        case .refused:
            record(.refused, for: item)
            countRelayed(item)
        case .unanswered:
            record(.unconfirmed, for: item)
            countRelayed(item)
        case .dropped:
            record(.dropped, for: item)
            // It may not have reached the band: send it again when the band is back, but only once.
            if !item.retried && hasBand {
                var again = item
                again.retried = true
                addToOutbox(again)
            }
        case .timedOut, .cancelled:
            break
        }
    }

    private func addToOutbox(_ item: Outbox.Item) {
        let dropped = outbox.add(item, now: Date())
        if !dropped.isEmpty { log("outbox: dropped \(dropped.count) old message(s)") }
        log("outbox: \(outbox.count) waiting for the band")
        gaveUp(on: dropped, .expired)
        scheduleOutboxExpiry()
    }

    /// Drops the messages whose 10 minutes are over.
    private func dropLateMessages() {
        let late = outbox.expire(now: Date())
        if !late.isEmpty { log("outbox: \(late.count) message(s) waited 10 minutes and were dropped") }
        gaveUp(on: late, .expired)
    }

    /// These messages left the Outbox and won't show on the band, so the screen must not go on promising them: the
    /// test when it's among them, and the last message once nothing waits any more, since the newest is the last to go.
    private func gaveUp(on items: [Outbox.Item], _ state: DeliveryState) {
        queuedMessages = outbox.count
        for item in items where item.app == .test {
            relayTest = relayTest.delivered(state, messageAt: item.at, now: Date())
        }
        if outbox.count == 0, let last = lastDelivery, last.state == .waiting, !items.isEmpty {
            lastDelivery = Delivery(at: last.at, state: state, isTest: last.isTest)
        }
    }

    /// Sends what waited for the band, oldest first.
    private func flushOutbox() {
        outboxTimer?.cancel()
        dropLateMessages()
        let items = outbox.takeAll(now: Date())
        queuedMessages = 0
        guard !items.isEmpty else { return }
        log("outbox: sending \(items.count) message(s) that waited for the band")
        for (index, item) in items.enumerated() {
            if transmit(item) { continue }
            // The link went away again: keep the rest for next time.
            for rest in items[index...] { outbox.add(rest, now: Date()) }
            queuedMessages = outbox.count
            scheduleOutboxExpiry()
            return
        }
    }

    /// Drops messages from the Outbox when their 10 minutes are up, so the count stays true. By the clock on the
    /// wall: the other kind of timer stands still while the iPhone sleeps.
    private func scheduleOutboxExpiry() {
        outboxTimer?.cancel()
        guard let oldest = outbox.items.first else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.dropLateMessages()
            self?.scheduleOutboxExpiry()
        }
        outboxTimer = work
        let delay = max(1, Outbox.lifetime - Date().timeIntervalSince(oldest.at) + 1)
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay, execute: work)
    }

    private func record(_ state: DeliveryState, for item: Outbox.Item) {
        let now = Date()
        let isTest = item.app == .test
        lastDelivery = Delivery(at: now, state: state, isTest: isTest)
        if isTest { relayTest = relayTest.delivered(state, messageAt: item.at, now: now) }
        log("message: \(state.words)")
    }

    private func beginMessage() {
        messagesInFlight += 1
        beginHold(.message)
    }

    private func endMessage() {
        messagesInFlight = max(0, messagesInFlight - 1)
        if messagesInFlight == 0 { endHold(.message) }
    }

    // MARK: How the Shortcuts automations are doing

    /// Counts a message from the Shortcuts action that reached the band.
    private func countRelayed(_ item: Outbox.Item) {
        guard item.fromShortcut else { return }
        // A test whose time ran out while iOS held Tether suspended failed before this message came.
        checkRelayTestTimeout()
        relay.reachedBand(from: item.app, at: Date())
        saveRelay()
        relayTest = relayTest.after(messageFrom: item.app)
    }

    /// Starts today's count from zero once the day has changed.
    private func normalizeRelayDay() {
        guard relay.today != 0 else { return }
        let today = relay.lastAt.map { Calendar.current.isDateInToday($0) } ?? false
        guard !today else { return }
        var status = relay
        status.today = 0
        relay = status
        saveRelay()
    }

    private func saveRelay() {
        if let data = try? JSONEncoder().encode(relay) { defaults.set(data, forKey: Self.relayKey) }
    }

    private static func loadRelay(from defaults: UserDefaults) -> RelayStatus {
        guard let data = defaults.data(forKey: relayKey),
              let saved = try? JSONDecoder().decode(RelayStatus.self, from: data) else { return RelayStatus() }
        return saved
    }

    // MARK: The self-test

    /// Posts Tether's own test notification in 5 s, asking for permission first if needed. The "Band
    /// notifications" shortcut should bring it back through showFromShortcut within 60 s.
    @MainActor
    func startRelayTest() async {
        if testCode != nil || relayTest != .idle { cancelRelayTest() }
        let permission = await Permissions.shared.requestNotifications()
        guard permission == .allowed else {
            relayTest = .failed("Allow notifications for Tether in Settings, then try again.")
            log("self-test: notifications aren't allowed")
            return
        }
        let code = String(String(Int.random(in: 0...9999) + 10_000).dropFirst())
        let started = Date()
        testCode = code
        testStartedAt = started
        saveTest()
        relayTest = .waiting(until: started.addingTimeInterval(Self.testWindow))
        let posted = await LocalNotifier.shared.post(id: Self.testNotificationId, title: "Tether",
                                                     body: "Test for your band. Code \(code).", after: 5)
        guard testStartedAt == started else {
            // Cancelled meanwhile.
            if testCode == nil { LocalNotifier.shared.cancel(id: Self.testNotificationId) }
            return
        }
        guard posted else {
            testCode = nil
            testStartedAt = nil
            saveTest()
            relayTest = .failed("Tether couldn't send its test notification. Try again.")
            return
        }
        log("self-test: test notification in 5 s")
        scheduleTestTimeout(started)
    }

    func cancelRelayTest() {
        guard testCode != nil || relayTest != .idle else { return }
        LocalNotifier.shared.cancel(id: Self.testNotificationId)
        testCode = nil
        testStartedAt = nil
        saveTest()
        relayTest = .idle
        log("self-test: stopped")
    }

    /// The test's code in the text, while an answer still counts.
    private func testCodeMatches(_ texts: String...) -> Bool {
        guard let code = testCode, let started = testStartedAt,
              Date().timeIntervalSince(started) < Self.lateTestWindow else { return false }
        return texts.contains { $0.contains("Code \(code)") }
    }

    @MainActor
    private func passRelayTest() async {
        let now = Date()
        log("self-test: the test notification came back through Shortcuts")
        testCode = nil
        testStartedAt = nil
        saveTest()
        relay.testPassed(at: now)
        saveRelay()
        // That proves the shortcut. Whether the test shows on the band is known once it has gone there.
        relayTest = .passed(now, onBand: nil)
        _ = await deliverMessage(Outbox.Item(title: "Tether", text: "Notifications reach your band.",
                                             app: .test, at: now, fromShortcut: false))
    }

    /// Ends the test when its minute is over: by the clock, or `isOver` when its own timer says so.
    private func checkRelayTestTimeout(isOver: Bool = false) {
        guard case .waiting(let until) = relayTest, isOver || Date() >= until else { return }
        log("self-test: nothing came back within \(Int(Self.testWindow)) s")
        relayTest = .failed(RelayTest.noAnswer)
        relay.testFailed(at: until)
        saveRelay()
    }

    private func scheduleTestTimeout(_ started: Date) {
        let delay = max(0, started.addingTimeInterval(Self.testWindow).timeIntervalSinceNow) + 0.2
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.testStartedAt == started else { return }
            self.checkRelayTestTimeout(isOver: true)   // iOS may have put the clock back a little meanwhile
        }
    }

    private struct SavedTest: Codable {
        let code: String
        let startedAt: Date
    }

    /// Kept in UserDefaults: when the test notification comes back, iOS may have restarted Tether.
    private func saveTest() {
        if let code = testCode, let startedAt = testStartedAt,
           let data = try? JSONEncoder().encode(SavedTest(code: code, startedAt: startedAt)) {
            defaults.set(data, forKey: Self.testKey)
        } else {
            defaults.removeObject(forKey: Self.testKey)
        }
    }

    private func loadTest() {
        guard let data = defaults.data(forKey: Self.testKey),
              let saved = try? JSONDecoder().decode(SavedTest.self, from: data) else { return }
        let age = Date().timeIntervalSince(saved.startedAt)
        let end = saved.startedAt.addingTimeInterval(Self.testWindow)
        if age >= 0, age < Self.lateTestWindow {
            testCode = saved.code
            testStartedAt = saved.startedAt
        } else {
            defaults.removeObject(forKey: Self.testKey)
        }
        if age >= Self.testWindow {
            // Its time ran out, maybe while Tether was closed. An answer that comes late still passes it.
            relay.testFailed(at: end)
            saveRelay()
        } else if age >= 0 {
            relayTest = .waiting(until: end)
            scheduleTestTimeout(saved.startedAt)
        }
    }

    // MARK: Calls and finding the band

    @MainActor
    func findBand() async -> Bool {
        guard await waitUntilReady(timeout: 15) else { return false }
        findingBand = session.ring(name: "Find my band", timeout: Self.findTime)
        return findingBand
    }

    func stopFinding() {
        session.stopRinging()
        findingBand = false
    }

    func callRinging() {
        log("call: ringing")
        holdWhileRinging()   // the band rings half a second later
        // While the band isn't ready the session keeps the call and rings for it as soon as it is.
        if !session.callRinging(name: "Incoming call") { reachBand() }
    }

    func callAnswered() {
        log("call: answered")
        session.callAnswered()
        endRingHoldSoon()
    }

    /// `rang` is when a missed call rang, when iOS told of its end only much later.
    func callEnded(missed: Bool, rang: Date? = nil) {
        log("call: ended\(missed ? ", missed" : "")\(rang == nil ? "" : ", but Tether heard of it late")")
        // iOS may tell a Tether that slept of the whole call at once, long after it: nobody knows when it was then.
        session.callEnded(missed: missed, name: "Missed call", lateName: "Missed call earlier", at: rang)
        // The missed call goes to the band 2 s later, also when the band had stopped ringing long before.
        if missed { holdWhileRinging() }
        endRingHoldSoon()
    }

    /// The band rings until it hears that it should stop, so Tether has to stay awake to tell it.
    private func holdWhileRinging() {
        ringHoldEnd?.cancel()
        beginHold(.ring)
    }

    /// Ends that 3 s after the ringing stopped: the band still has to hear of it, and a missed call follows 2 s later.
    private func endRingHoldSoon() {
        ringHoldEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.session.ringing else { return }
            self.endHold(.ring)
        }
        ringHoldEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    @discardableResult
    func syncBandClock() -> Bool { session.syncTime() }

    /// Waits for a ready session, asking for the link if there is none and nudging it if it had given up. Not while
    /// Bluetooth is off: statusText says so.
    @MainActor
    func waitUntilReady(timeout: TimeInterval) async -> Bool {
        if session.phase == .ready { return true }
        guard hasBand else { return false }
        reachBand()
        let started = ContinuousClock.now
        while Self.seconds(since: started) < timeout {
            if Task.isCancelled || !hasBand { return false }   // the band may be forgotten meanwhile
            if bluetoothIsOff {
                log("not waiting for the band: Bluetooth is off or not allowed")
                return false
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
            if session.phase == .ready { return true }
        }
        log("the band wasn't ready within \(Int(timeout)) s")
        return false
    }

    /// How long a wait has lasted, also when the iPhone's own clock was set meanwhile.
    private static func seconds(since start: ContinuousClock.Instant) -> TimeInterval {
        (ContinuousClock.now - start) / .seconds(1)
    }

    /// Why the band couldn't be reached, for an action that waited for it: the reason when Tether knows one, such as
    /// Bluetooth being off or an old pairing.
    var unreachableText: String {
        switch link {
        case .bluetoothOff, .failed, .noBand: return statusText
        default: return "Couldn't reach your band. Keep it close with its screen on."
        }
    }

    /// Bluetooth is off, not allowed or missing, so the band can't come. Not while it's only restarting, which is
    /// over in seconds.
    private var bluetoothIsOff: Bool {
        guard link == .bluetoothOff, let central else { return false }
        return central.state == .poweredOff || central.state == .unauthorized || central.state == .unsupported
    }

    /// Deletes the health data kept on this iPhone. The band sends its copy again, but what it recorded until now
    /// stays out.
    func deleteData() {
        session.health.dataReplaced()
        let saved = store.clear()
        revision += 1
        log("health data deleted" + (saved ? "" : ", but that couldn't be saved (\(store.lastError ?? "no detail"))"))
    }

    /// A backup was added to the health data: the screens read it again, and the band is asked for everything that's
    /// still missing. On one link the band sends only what it hasn't sent yet, so that takes a fresh one. Without a link
    /// the next one does it.
    func dataReplaced() {
        session.health.dataReplaced()   // before the link goes: a running sync must not count as having asked
        revision += 1
        log("health data restored from a backup")
        Task { @MainActor in AppleHealth.shared.dataReplaced() }
        if syncing || session.phase == .ready { reconnectFresh() }
    }

    /// What a search says that ended without a band.
    static let noneFound = "No band found. Wake the band's screen, keep it next to your iPhone and search again."

    // MARK: Helpers

    /// Branch sim only: looks like a connected band, without Bluetooth.
    func simulate() {
        bandName = "Galaxy Fit3"
        link = .ready
        statusText = "Connected"
        battery = BatteryCodec.Reading(percent: 72, charging: false)
        batteryAt = Date()
        firmware = "R390XXU0AZE2"
        faces = .made
        var raw: [Int: Int] = [:]
        raw[BandSettingsCodec.Param.brightness] = 7
        raw[BandSettingsCodec.Param.autoBrightness] = 1
        raw[BandSettingsCodec.Param.alwaysOnDisplay] = 0
        raw[BandSettingsCodec.Param.raiseToWake] = 1
        raw[BandSettingsCodec.Param.touchToWake] = 1
        raw[BandSettingsCodec.Param.autoMedia] = 1
        raw[BandSettingsCodec.Param.screenTimeout] = 10
        raw[BandSettingsCodec.Param.wristRight] = 0
        raw[BandSettingsCodec.Param.buttonRight] = 1
        bandSettings = BandSettings(raw: raw)
        revision += 1
        simulate(SimStart.state)
    }

    /// Branch sim only: one of the states that take a real band, or a long wait, to see.
    private func simulate(_ state: String) {
        let now = Date()
        func apart(_ state: Link, _ words: String) {
            link = state
            statusText = words
        }
        switch state {
        case "away":
            apart(.waiting, "Waiting for Galaxy Fit3. Keep it close with its screen on. Tether connects by itself when the band is in reach, also in the background. Don't swipe Tether away in the app switcher.")
        case "bluetooth-off":
            apart(.bluetoothOff, "Bluetooth is off. Turn it on in Control Center or Settings.")
        case "bluetooth-refused":
            apart(.bluetoothOff, "Tether isn't allowed to use Bluetooth. Open Settings, then Tether, and turn on Bluetooth.")
        case "failed":
            apart(.failed, "The band didn't answer. Wake its screen and tap Try again. If another app is connected to the band, close it: the band talks to one app at a time.")
        case "connecting":
            apart(.connecting, "Connecting to Galaxy Fit3…")
        case "setting-up":
            apart(.settingUp, "Setting up the band…")
        case "searching":
            bandName = nil
            battery = nil
            firmware = nil
            found = [FoundBand(id: UUID(), name: "Galaxy Fit3 (4E2A)"), FoundBand(id: UUID(), name: "Galaxy Fit3 (91C0)")]
            apart(.searching, "Choose your band from the list.")
        case "none-found":
            bandName = nil
            battery = nil
            firmware = nil
            apart(.noBand, Self.noneFound)
        case "syncing":
            syncing = true
            syncText = "Receiving data… 1,284 records saved"
        case "sync-failed":
            syncText = "The band didn't answer. Tap Sync now to try again."
        case "low":
            battery = BatteryCodec.Reading(percent: 9, charging: false)
        case "charging":
            battery = BatteryCodec.Reading(percent: 34, charging: true)
        case "relay-working":
            relay.testPassed(at: now.addingTimeInterval(-86_400 * 3))
            relay.lastAt = now.addingTimeInterval(-1_500)
            relay.today = 12
        case "relay-failed":
            relay.testFailed(at: now.addingTimeInterval(-600))
            relayTest = .failed(RelayTest.noAnswer)
        case "relay-waiting":
            relayTest = .waiting(until: now.addingTimeInterval(55))
        case "relay-unshown":
            relay.testPassed(at: now)
            relayTest = .passed(now, onBand: .waiting)
            queuedMessages = 3
            lastDelivery = Delivery(at: now.addingTimeInterval(-900), state: .expired, isTest: false)
            apart(.waiting, "Waiting for Galaxy Fit3. Tether reconnects by itself when the band is in reach.")
        case "faces-failed":
            faceProblem = "The band didn't switch the face. Wake its screen and try again."
        case "faces-unknown":
            faces = nil
            bandSettings = nil
        default:
            break
        }
    }

    private func setLink(_ state: Link, _ text: String) {
        if link != state { log("link: \(state)") }
        link = state
        statusText = text
    }

    /// Asks iOS for extra time in the background while the band is busy: a new link, a sync, a message, ringing.
    private func beginHold(_ reason: Hold) {
        guard holds[reason] == nil else { return }
        let id = UIApplication.shared.beginBackgroundTask(withName: "Tether \(reason.rawValue)") { [weak self] in
            self?.holdExpired(reason)
        }
        if id != .invalid { holds[reason] = id }
    }

    /// iOS takes the time back and suspends Tether next: first see to what can't wait until something wakes it.
    private func holdExpired(_ reason: Hold) {
        switch reason {
        case .ring:
            session.stopRinging(reason: "timeout")
        case .link:
            // The pause before the next try (see didFailToConnect) ends here. iOS only wakes Tether for the band
            // while a request is open.
            if peripheral?.state == .disconnected { connect() }
        case .sync, .message:
            break
        }
        endHold(reason)
    }

    private func endHold(_ reason: Hold) {
        guard let id = holds.removeValue(forKey: reason) else { return }
        UIApplication.shared.endBackgroundTask(id)
    }

    /// "Keep Tether running" restarts its audio if iOS stopped it. At most once a minute.
    private func checkKeepAlive() {
        guard Elapsed.seconds(since: lastKeepAliveCheck) > 60 else { return }
        lastKeepAliveCheck = Date()
        KeepAlive.shared.reconcile()
    }

    /// The band's clock follows the iPhone's: set it again when the time, the time zone or the region changes.
    private func observeClock() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange,
                                          NSLocale.currentLocaleDidChangeNotification]
        for name in names {
            center.addObserver(self, selector: #selector(clockChanged), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(dayChanged), name: .NSCalendarDayChanged, object: nil)
    }

    @objc private func clockChanged() {
        DispatchQueue.main.async { [weak self] in
            // While the band is still being set up, it's told as soon as it's ready.
            guard let self, self.syncBandClock() else { return }
            self.log("the iPhone's time, time zone or region changed; set the band's clock")
        }
    }

    @objc private func dayChanged() {
        DispatchQueue.main.async { [weak self] in self?.normalizeRelayDay() }
    }

    private func log(_ line: String) { Logbook.shared.add(line) }

    static func describe(_ error: Error?) -> String {
        guard let error else { return "no error" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
    }

    private static func isStalePairing(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        return error.domain == CBErrorDomain && error.code == CBError.Code.peerRemovedPairingInformation.rawValue
    }
}

// MARK: - CBCentralManagerDelegate

extension BandManager: CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        log("iOS handed back \(peripherals.count) band link(s)")
        if let id = savedBandId, let p = peripherals.first(where: { $0.identifier == id }) {
            restored = p
            p.delegate = self
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // This is also how the answer to the Bluetooth prompt arrives.
        Task { @MainActor in Permissions.shared.bluetoothDidChange() }
        switch central.state {
        case .poweredOn:
            log("Bluetooth on")
            resume()
            if pendingSearch { startSearch() }
        case .poweredOff:
            pendingSearch = false
            dropLink()
            setLink(.bluetoothOff, "Bluetooth is off. Turn it on in Control Center or Settings.")
        case .resetting:
            dropLink()
            dropHandles()
            setLink(.bluetoothOff, "Bluetooth is restarting…")
        case .unauthorized:
            pendingSearch = false
            dropLink()
            dropHandles()
            setLink(.bluetoothOff, "Tether isn't allowed to use Bluetooth. Open Settings, then Tether, and turn on Bluetooth.")
        case .unsupported:
            pendingSearch = false
            dropLink()
            dropHandles()
            setLink(.bluetoothOff, "This iPhone can't use Bluetooth Low Energy.")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? ""
        guard name.localizedCaseInsensitiveContains("fit3") || name.localizedCaseInsensitiveContains("galaxy fit") else { return }
        remember(p, name: name)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard p == peripheral else { return }
        log("== connected to \(p.name ?? "the band")")
        waitingTimer?.cancel()
        retryTimer?.cancel()   // a retry planned earlier would cut this link off while it's being set up
        refreshing = false
        connectFailures.removeAll()
        linkedAt = Date()
        dropLink()
        setLink(.connecting, "Opening the band's data link…")
        beginHold(.link)
        checkKeepAlive()
        p.discoverServices([BandGATT.service])
        startHandshakeTimer()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        log("connect failed: \(Self.describe(error))")
        refreshing = false
        guard central.state == .poweredOn else { return }   // the screen says that it's off, and resume() asks again
        if Self.isStalePairing(error) { return fail(Self.forgetHelp) }
        setLink(.waiting, "Couldn't reach \(displayName). Trying again…")
        let now = Date()
        connectFailures = connectFailures.filter { now.timeIntervalSince($0) < 60 } + [now]
        if connectFailures.count < 5 {
            // Ask again at once: iOS keeps the request open even while Tether is suspended, when a timer
            // wouldn't run.
            central.connect(p, options: nil)
        } else {
            // A band at the edge of reach gets a pause. No request is open during it, so iOS couldn't wake Tether:
            // stay awake until the next one is, or ask at once when iOS gives no time for that. When it takes the
            // time back early, holdExpired asks.
            beginHold(.link)
            if holds[.link] != nil { retryLater(15) } else { central.connect(p, options: nil) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        log("== disconnected" + (error.map { ": \(Self.describe($0))" } ?? ""))
        dropLink()
        if userDisconnected { return }
        guard central.state == .poweredOn else { return }   // the screen says that it's off, and resume() asks again
        if Self.isStalePairing(error) { return fail(Self.forgetHelp) }
        if refreshing {
            setLink(.connecting, "Reconnecting to \(displayName)…")
            scheduleWaitingNotice()
        } else {
            setLink(.waiting, "Waiting for \(displayName). Tether reconnects by itself when the band is in reach.")
        }
        central.connect(p, options: nil)
    }
}

// MARK: - CBPeripheralDelegate

extension BandManager: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p == peripheral else { return }
        guard let service = p.services?.first(where: { $0.uuid == BandGATT.service }) else {
            log("band service not found: \(Self.describe(error))")
            return fail("This doesn't answer like a Galaxy Fit3. Wake the band's screen and tap Try again.")
        }
        p.discoverCharacteristics([BandGATT.notify, BandGATT.write], for: service)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard p == peripheral, service.uuid == BandGATT.service else { return }
        let characteristics = service.characteristics ?? []
        guard let notify = characteristics.first(where: { $0.uuid == BandGATT.notify }),
              let write = characteristics.first(where: { $0.uuid == BandGATT.write }) else {
            log("band characteristics not found: \(Self.describe(error))")
            return fail("The band's data link didn't open. Wake its screen and tap Try again.")
        }
        writeChar = write
        writeType = write.properties.contains(.write) ? .withResponse : .withoutResponse
        let largest = p.maximumWriteValueLength(for: writeType)
        session.maxFrame = min(180, largest)
        log("write mode: \(writeType == .withResponse ? "with response" : "without response"), largest write \(largest)")
        subscribeAttempts = 0
        handshakeTimer?.cancel()   // it starts again once the subscription is there
        subscribe(notify)
    }

    private func subscribe(_ characteristic: CBCharacteristic) {
        subscribeAttempts += 1
        peripheral?.setNotifyValue(true, for: characteristic)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard p == peripheral, characteristic.uuid == BandGATT.notify else { return }
        if let error {
            log("✗ subscribe (try \(subscribeAttempts)): \(Self.describe(error))")
            // The first subscription can bring up the iPhone's pairing prompt: try again after it.
            guard subscribeAttempts < 4 else { return fail(Self.forgetHelp) }
            let generation = linkGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, generation == self.linkGeneration else { return }
                self.subscribe(characteristic)
            }
            return
        }
        guard characteristic.isNotifying else { return }
        log("✓ subscribe")
        setLink(.settingUp, "Waiting for the band to answer…")
        startHandshakeTimer()
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard p == peripheral, characteristic.uuid == BandGATT.notify, let value = characteristic.value else { return }
        session.receive([UInt8](value))
        syncIfDue(after: Self.regularSyncMinutes, reason: "the band woke Tether")
        checkKeepAlive()
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard p == peripheral else { return }
        if let error { log("write error: \(Self.describe(error))") }
        writing = false
        pump()
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        guard p == peripheral else { return }
        pump()
    }
}
