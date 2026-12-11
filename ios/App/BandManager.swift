// Tether for iPhone. The Bluetooth half of the band connection: finds the band, keeps a link to it that
// survives Tether going to the background (iOS reconnects on its own and wakes the app), writes the
// frames the session produces and hands it every notification. The protocol is Fit3Kit's BandSession.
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

    struct Delivery: Equatable {
        let at: Date
        let shown: Bool
        let detail: String
    }

    @Published private(set) var link: Link = .noBand
    @Published private(set) var statusText = "Choose your band to connect it."
    @Published private(set) var bandName: String?
    @Published private(set) var battery: BatteryCodec.Reading?
    @Published private(set) var firmware: String?
    @Published private(set) var syncText: String?
    @Published private(set) var syncing = false
    @Published private(set) var found: [FoundBand] = []
    @Published private(set) var revision = 0          // the stored health data changed
    @Published private(set) var findingBand = false
    @Published private(set) var lastDelivery: Delivery?
    @Published var notice: String?                    // a short note for the screen

    let store: HealthStore
    private(set) var session: BandSession!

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
    private var lastSyncAttempt = Date.distantPast
    private var readyAt = Date.distantPast
    private var noteWaiters: [Int32: (Bool?) -> Void] = [:]
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var searchStop: DispatchWorkItem?
    private var handshakeTimer: DispatchWorkItem?
    private var waitingTimer: DispatchWorkItem?
    private var retryTimer: DispatchWorkItem?
    private var pendingSyncText: String?
    private var syncTextScheduled = false

    private let defaults = UserDefaults.standard
    private static let bandIdKey = "band.id"
    private static let bandNameKey = "band.name"
    private static let restoreId = "app.tether.fit3.central"
    private static let forgetHelp = "Couldn't connect. On your iPhone, open Settings, then Bluetooth. If Galaxy Fit3 is listed, tap the info button next to it and choose Forget This Device. Then wake the band's screen and tap Try again."

    private override init() {
        store = HealthStore(fileURL: HealthStore.defaultURL())
        super.init()
        bandName = defaults.string(forKey: Self.bandNameKey)
        if bandName != nil { statusText = "Starting Bluetooth…" }
        session = BandSession(
            store: store,
            schedule: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) },
            write: { [weak self] frame in self?.enqueue(frame) },
            log: { Logbook.shared.add($0) },
            settings: { BandManager.phoneSettings() })
        wireSession()
    }

    var hasBand: Bool { bandName != nil }
    var displayName: String { bandName ?? "your band" }
    var isReady: Bool { link == .ready }
    private var savedBandId: UUID? { defaults.string(forKey: Self.bandIdKey).flatMap(UUID.init(uuidString:)) }

    static func phoneSettings() -> BandSession.Settings {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return BandSession.Settings(languageTag: Locale.preferredLanguages.first ?? "en",
                                    hour24: !pattern.contains("a"), timeZone: .current)
    }

    private func wireSession() {
        session.onPhase = { [weak self] phase in self?.sessionPhase(phase) }
        session.onInfo = { [weak self] in
            guard let self else { return }
            self.battery = self.session.battery
            self.firmware = self.session.firmware
        }
        session.onNoteResult = { [weak self] sequence, shown in
            self?.noteWaiters.removeValue(forKey: sequence)?(shown)
        }
        session.onRingingStopped = { [weak self] reason in
            self?.findingBand = false
            self?.log("ringing stopped: \(reason)")
        }
        session.onBandCallAction = { [weak self] action in self?.log("band call button: \(action)") }
        session.health.onStatus = { [weak self] text, busy in self?.healthStatus(text, busy: busy) }
        session.health.onChange = { [weak self] in self?.revision += 1 }
    }

    // MARK: Starting and choosing a band

    /// Creates the Bluetooth manager. Called at launch, also when iOS relaunches Tether for its band.
    func start(relaunchedForBluetooth: Bool) {
        guard central == nil else { return }
        log("Tether \(Self.appVersion) started\(relaunchedForBluetooth ? " by iOS for its band" : ""), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreId,
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    func startSearch() {
        guard let central, central.state == .poweredOn else {
            notice = "Turn on Bluetooth first."
            return
        }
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
        central?.stopScan()
        guard link == .searching else { return }
        if found.isEmpty && timedOut {
            setLink(.noBand, "No band found. Wake the band's screen, keep it next to the iPhone and search again.")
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
        adopt(p)
        handshakeAttempts = 0
        connect()
    }

    /// Disconnects and forgets the band. Its health data stays on the iPhone.
    func forgetBand() {
        userDisconnected = true
        cancelTimers()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        dropLink()
        defaults.removeObject(forKey: Self.bandIdKey)
        defaults.removeObject(forKey: Self.bandNameKey)
        bandName = nil
        battery = nil
        firmware = nil
        found = []
        setLink(.noBand, "Choose your band to connect it.")
        log("band forgotten")
    }

    /// The Try again button.
    func retry() {
        handshakeAttempts = 0
        if peripheral == nil { resume() } else { connect() }
    }

    private func saveBand(_ id: UUID, name: String) {
        defaults.set(id.uuidString, forKey: Self.bandIdKey)
        defaults.set(name, forKey: Self.bandNameKey)
        bandName = name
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

    /// Asks iOS to connect. The request doesn't time out: iOS links up whenever the band is in reach,
    /// with Tether in the background or closed, and wakes Tether to finish the setup.
    private func connect() {
        guard let central, central.state == .poweredOn, let p = peripheral else { return }
        userDisconnected = false
        retryTimer?.cancel()
        switch p.state {
        case .connected:
            if session.phase != .ready { reconnectFresh() }
        case .connecting:
            break
        default:
            setLink(.connecting, "Connecting to \(displayName)…")
            central.connect(p, options: nil)
            scheduleWaitingNotice()
        }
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
            self.setLink(.waiting, "Waiting for \(self.displayName). Keep it close with its screen on. Tether connects by itself when the band is in reach, even with the app closed.")
        }
        waitingTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    private func retryLater(_ seconds: TimeInterval) {
        retryTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        retryTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func startHandshakeTimer() {
        handshakeTimer?.cancel()
        let generation = linkGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.linkGeneration, self.session.transportMtu == 0 else { return }
            self.handshakeAttempts += 1
            self.log("the band didn't start its handshake (attempt \(self.handshakeAttempts))")
            if self.handshakeAttempts < 3 {
                self.reconnectFresh()
            } else {
                self.handshakeAttempts = 0
                self.fail("The band didn't answer. Wake its screen and tap Try again. If the Tether page is open in Bluefy, close it: the band talks to one app at a time.")
            }
        }
        handshakeTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    private func fail(_ message: String) {
        log("failed: \(message)")
        setLink(.failed, message)
        releaseBackgroundTime()
        retryLater(60)
    }

    /// Forgets everything about the current link. Stored data stays.
    private func dropLink() {
        linkGeneration += 1
        writeChar = nil
        queue.removeAll()
        writing = false
        subscribeAttempts = 0
        handshakeTimer?.cancel()
        session.reset()
        findingBand = false
        let waiters = noteWaiters
        noteWaiters.removeAll()
        for (_, done) in waiters { done(false) }
        if syncing { flushSyncText(nil, busy: false) }
        releaseBackgroundTime()
    }

    private func cancelTimers() {
        for t in [searchStop, handshakeTimer, waitingTimer, retryTimer] { t?.cancel() }
    }

    private func sessionPhase(_ phase: BandSession.Phase) {
        switch phase {
        case .waiting:
            break
        case .setup:
            setLink(.settingUp, "Setting up the band…")
        case .ready:
            handshakeTimer?.cancel()
            handshakeAttempts = 0
            readyAt = Date()
            setLink(.ready, "Connected")
        }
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
            // The band only allows writes without response: pace them like the web app does.
            let generation = linkGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, generation == self.linkGeneration else { return }
                self.writing = false
                self.pump()
            }
        }
    }

    // MARK: Health

    /// Asks the band for everything it hasn't sent yet.
    func syncNow() {
        guard session.phase == .ready else {
            retry()
            return
        }
        lastSyncAttempt = Date()
        session.health.sync()
    }

    /// The band only sends its data when asked, so ask whenever Tether is running and the last sync is old.
    private func syncIfDue(after minutes: Double, reason: String) {
        // Right after setup the session starts its own sync, as the web app does: leave that alone.
        guard session.phase == .ready, !syncing, Date().timeIntervalSince(readyAt) > 5,
              Date().timeIntervalSince(lastSyncAttempt) > 120 else { return }
        guard Date().timeIntervalSince(store.lastSync ?? .distantPast) > minutes * 60 else { return }
        log("sync: \(reason)")
        syncNow()
    }

    private func healthStatus(_ text: String, busy: Bool) {
        if busy && !syncing { holdBackgroundTime("sync") }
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
        if finished { releaseBackgroundTime() }
    }

    /// Syncs and waits for the band to finish. For Shortcuts, pull to refresh and background refresh.
    @MainActor
    func syncAndWait(timeout: TimeInterval) async -> Bool {
        guard await waitUntilReady(timeout: 20) else { return false }
        if !syncing { syncNow() }
        let deadline = Date().addingTimeInterval(timeout)
        while syncing && Date() < deadline {
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return !syncing
    }

    @MainActor
    func backgroundRefresh() async -> Bool {
        log("background refresh")
        return await syncAndWait(timeout: 22)
    }

    func appBecameActive() {
        switch link {
        case .ready: syncIfDue(after: 2, reason: "Tether opened")
        case .failed: retry()
        default: break
        }
    }

    // MARK: Messages, calls and finding the band

    /// Shows a message on the band, connecting first if needed. True when it was shown or sent.
    @MainActor
    func deliver(title: String, text: String, app: ForwardedApp) async -> Bool {
        holdBackgroundTime("message")
        defer { if !syncing { releaseBackgroundTime() } }
        log("message to show: \(title.count)-character title, \(text.count)-character text")
        guard await waitUntilReady(timeout: 20) else {
            record(false, "Not shown: the band wasn't connected.")
            return false
        }
        guard let sequence = session.sendNotification(title: title, text: text, app: app) else {
            record(false, "Not shown: the band wasn't ready.")
            return false
        }
        let shown: Bool? = await withCheckedContinuation { done in
            noteWaiters[sequence] = { done.resume(returning: $0) }
        }
        switch shown {
        case true?: record(true, "Shown on the band.")
        case false?: record(false, "The band didn't show it.")
        case nil: record(true, "Sent. The band didn't confirm it.")
        }
        return shown != false
    }

    @MainActor
    func sendTestMessage() async {
        _ = await deliver(title: "Tether", text: "Your iPhone's messages will show here.", app: .test)
    }

    private func record(_ shown: Bool, _ detail: String) {
        lastDelivery = Delivery(at: Date(), shown: shown, detail: detail)
        log("message: \(detail)")
    }

    @MainActor
    func findBand() async -> Bool {
        guard await waitUntilReady(timeout: 15) else { return false }
        findingBand = session.ring(name: "Find my band", timeout: 30)
        return findingBand
    }

    func stopFinding() {
        session.stopRinging()
        findingBand = false
    }

    func callRinging() {
        log("call: ringing")
        _ = session.ring(name: "Incoming call")
    }

    func callAnswered() {
        log("call: answered")
        session.callAnswered()
    }

    func callEnded(missed: Bool) {
        log("call: ended\(missed ? ", missed" : "")")
        session.callEnded(missed: missed, name: "Missed call")
    }

    @discardableResult
    func syncBandClock() -> Bool { session.syncTime() }

    /// Waits for a ready session, nudging the connection if it had given up.
    @MainActor
    func waitUntilReady(timeout: TimeInterval) async -> Bool {
        if session.phase == .ready { return true }
        guard hasBand else { return false }
        if link == .failed { retry() }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if Task.isCancelled { return false }
            try? await Task.sleep(nanoseconds: 200_000_000)
            if session.phase == .ready { return true }
        }
        log("the band wasn't ready within \(Int(timeout)) s")
        return false
    }

    // MARK: Links that bring nights over from the web app

    func open(_ url: URL) {
        if let note = LogRelay.shared.configure(from: url) {
            notice = note
            log("log relay \(LogRelay.shared.isOn ? "on" : "off"): Tether \(Self.appVersion), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
            return
        }
        guard let nights = SleepImport.nights(in: url) else {
            log("link not understood")
            return
        }
        let added = store.importSleep(nights, now: Date())
        revision += 1
        notice = added > 0 ? "Added \(added) \(added == 1 ? "night" : "nights") of sleep." : "Those nights are already here."
        log("sleep import: \(added) of \(nights.count) nights added")
    }

    /// Deletes the health data kept on this iPhone. The band keeps its own copy until it's synced again.
    func deleteData() {
        store.clear()
        revision += 1
        log("health data deleted")
    }

    // MARK: Helpers

    private func setLink(_ state: Link, _ text: String) {
        if link != state { log("link: \(state)") }
        link = state
        statusText = text
    }

    /// Asks iOS for extra time in the background while the band is busy (setup, a sync, a message).
    private func holdBackgroundTime(_ reason: String) {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Tether \(reason)") { [weak self] in
            self?.releaseBackgroundTime()
        }
    }

    private func releaseBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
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
        switch central.state {
        case .poweredOn:
            log("Bluetooth on")
            resume()
        case .poweredOff:
            dropLink()
            setLink(.bluetoothOff, "Bluetooth is off. Turn it on in Control Center or Settings.")
        case .unauthorized:
            setLink(.bluetoothOff, "Tether isn't allowed to use Bluetooth. Open Settings, then Tether, and turn on Bluetooth.")
        case .unsupported:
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
        refreshing = false
        dropLink()
        setLink(.connecting, "Opening the band's data link…")
        holdBackgroundTime("link")
        p.discoverServices([BandGATT.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        log("connect failed: \(Self.describe(error))")
        if Self.isStalePairing(error) { return fail(Self.forgetHelp) }
        setLink(.waiting, "Couldn't reach \(displayName). Trying again…")
        retryLater(5)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        log("== disconnected" + (error.map { ": \(Self.describe($0))" } ?? ""))
        dropLink()
        if userDisconnected { return }
        if Self.isStalePairing(error) { return fail(Self.forgetHelp) }
        if refreshing {
            setLink(.connecting, "Reconnecting to \(displayName)…")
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
        syncIfDue(after: 20, reason: "the band woke Tether")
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

// MARK: - Sleep links

/// Reads `sleep=<base64url>` from a link's query or fragment: byte 1, then each night's start and end as
/// u32 little-endian Unix seconds. The same format as the web app's import links.
enum SleepImport {
    static func nights(in url: URL) -> [(start: Int64, end: Int64)]? {
        let parts = [url.query, url.fragment].compactMap { $0 }.flatMap { $0.split(separator: "&") }
        guard let item = parts.first(where: { $0.hasPrefix("sleep=") }) else { return nil }
        var text = String(item.dropFirst(6)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let data = Data(base64Encoded: text) else { return nil }
        let b = [UInt8](data)
        guard b.first == 1, b.count >= 9, (b.count - 1) % 8 == 0 else { return nil }
        func u32(_ o: Int) -> Int64 {
            var value: Int64 = 0
            for i in 0..<4 { value |= Int64(b[o + i]) << (8 * i) }
            return value
        }
        return stride(from: 1, to: b.count, by: 8).map { (start: u32($0) * 1000, end: u32($0 + 4) * 1000) }
    }
}
