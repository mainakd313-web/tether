// Tether for iPhone. The health part of a band session: answers the band's capability questions,
// asks for data once per sync, stores every batch before acknowledging it, and reports progress.
// A port of the health flow in Tether's js/band.js, which synced a month of backlog from a real
// Galaxy Fit3 (270 chunks of steps, 142 of heart rate). Timers go through `schedule`, so the
// checks can run the whole exchange on a fake clock.
import Foundation

public final class HealthSync {
    public struct Saved: Equatable {
        public var steps = 0
        public var readings = 0
        public var stages = 0
        public var details = 0
        public var total: Int { steps + readings + stages + details }
    }

    /// Seconds without anything from the band before a running sync gives up.
    /// A month of backlog takes about 25 s to arrive, with pauses of about 1 s.
    public static let quietTimeout: TimeInterval = 30

    public let store: HealthStore
    private let clock: () -> Date
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let send: ([UInt8]) -> Void
    private let log: (String) -> Void

    /// Status text for the screen, and whether a sync is running.
    public var onStatus: ((String, Bool) -> Void)?
    /// Stored data changed.
    public var onChange: (() -> Void)?

    public private(set) var syncing = false
    public private(set) var saved = Saved()
    private var sessionReady = false
    private var capable = false        // the band answered our host capability probe
    private var probePending = false
    private var pendingSeq: Int?
    private var pendingAt = Date.distantPast
    private var lastActivity = Date.distantPast
    private var requested = false
    private var unread = 0
    private var healthSeq: Int
    private let large = LargeDataReceiver()
    private var generation = 0
    private var timeoutToken = 0
    private var doneToken = 0

    public init(store: HealthStore,
                clock: @escaping () -> Date = { Date() },
                schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void,
                send: @escaping ([UInt8]) -> Void,
                log: @escaping (String) -> Void) {
        self.store = store
        self.clock = clock
        self.schedule = schedule
        self.send = send
        self.log = log
        healthSeq = Int(clock().timeIntervalSince1970) % 50_000 + 1
    }

    /// True while a chunked transfer is arriving.
    public var isReceiving: Bool { large.next > 0 }

    /// A new link: forget the previous one. Stored data stays.
    public func reset() {
        generation += 1
        sessionReady = false
        capable = false
        probePending = false
        pendingSeq = nil
        requested = false
        syncing = false
        saved = Saved()
        unread = 0
        large.reset()
        timeoutToken += 1
        doneToken += 1
    }

    /// Band setup finished. Ask for data shortly; the band often starts pushing on its own first.
    public func sessionDidBecomeReady() {
        sessionReady = true
        later(1.2) { $0.sync() }
    }

    /// Ask the band for everything it has not delivered yet.
    public func sync() {
        guard sessionReady else { return }
        if syncing && clock().timeIntervalSince(lastActivity) < 20 { return }
        begin("Asking the band for your data…")
        requested = false
        if capable {
            requestData()
        } else if !probePending {
            probePending = true
            send(HealthCodec.hostCapabilityRequest)
        }
    }

    public var summary: String {
        "saved \(saved.steps) step minutes, \(saved.readings) readings, \(saved.stages) sleep stages, " +
            "\(saved.details) nights of sleep detail" +
            (unread > 0 ? "; \(unread) batch(es) left on the band unread" : "")
    }

    /// One complete message from SAP service 10.
    public func handle(_ msg: [UInt8]) {
        let chunk = large.accept(msg)
        if let chunk, chunk.payload == nil {
            if let reply = chunk.reply {
                log("HEALTH transfer refused: \(Array(msg.prefix(6)).hex)")
                send(reply)
                return
            }
            // Part of a long transfer: show progress and keep the sync open until it ends.
            let kb = max(1, Int((Double(chunk.bytes) / 1024).rounded()))
            begin("Receiving data… \(kb) KB")
            scheduleDone()
            return
        }
        let payload = chunk?.payload ?? msg
        if let chunk { log("HEALTH transfer complete: \(chunk.chunks) chunks, \(payload.count) bytes") }
        let r = HealthCodec.replyFor(payload)
        let now = clock()
        var reply = r.reply

        // Store first, then acknowledge: the band deletes a batch once it is acknowledged.
        if r.event == .syncData {
            if !syncing { begin("Receiving data…") }
            activity()
            let type = payload.count > 5 ? Int(payload[5]) : -1
            var changed = false
            var read = false
            if let bins = HealthCodec.parseStepBins(payload) {
                read = true
                store.addStepBins(bins, now: now)
                changed = true
                saved.steps += bins.count
                log("saved \(bins.count) step minutes, \(store.timeLabel(ms: bins[0].start)) to " +
                    store.timeLabel(ms: bins[bins.count - 1].start))
            }
            if let vitals = HealthCodec.parseVitals(payload) {
                read = true
                changed = store.addVitals(vitals, now: now) || changed
                saved.readings += vitals.count
                log("saved \(vitals.count) \(HealthCodec.DataType.name(type) ?? "type \(type)") records")
            }
            if let stages = HealthCodec.parseSleepStages(payload) {
                read = true
                changed = store.addSleepStages(stages, now: now) || changed
                saved.stages += stages.count
                log("saved \(stages.count) sleep stages")
            }
            if type == HealthCodec.DataType.sleepDetail {
                // Sent once per night and gone from the band once confirmed: keep it as it came.
                let info = HealthCodec.parseSleepDetail(payload)?.first
                if store.addSleepDetail(payload, info: info, now: now) {
                    read = true
                    saved.details += 1
                    let night = info?.sleepId.map { ", night " + String($0.prefix(12)) } ?? ""
                    log("kept a night's sleep detail (\(payload.count) bytes\(night))")
                }
            }
            if !read, let name = HealthCodec.DataType.name(type) {
                // A kind of data we store but could not read: leave it on the band instead of losing it.
                unread += 1
                reply = nil
                log("could not read a \(name) batch (\(payload.count) bytes); not confirmed, so the band keeps it")
            }
            if large.next == 0 {
                let n = saved.total
                onStatus?(n > 0 ? "Receiving data… \(n.formatted()) records saved" : "Receiving data…", true)
            }
            if changed { onChange?() }
            scheduleDone()
        }
        if let chunkReply = chunk?.reply, reply != nil || r.event != .syncData { send(chunkReply) }
        if let reply { send(reply) }

        switch r.event {
        case .gmCapability:
            // Like Fit3-App: probe only once setup is finished; sessionDidBecomeReady syncs otherwise.
            later(0.65) { me in
                if me.sessionReady && !me.capable && !me.probePending { me.sync() }
            }
        case .wearableCapability:
            capable = true
            probePending = false
            // One data request per sync, and none while a transfer is arriving: a second request
            // makes the band start its transfer again.
            later(0.25) { me in
                if me.syncing && !me.requested && me.large.next == 0 { me.requestData() }
            }
        default:
            break
        }
        if let seq = pendingSeq, HealthCodec.isRequestDataSuccess(payload, expectedSequence: seq) {
            pendingSeq = nil
            scheduleDone(after: 1.5)
        }
    }

    // MARK: Internals

    /// A sync is running, asked for by us or started by the band itself.
    private func begin(_ text: String) {
        if !syncing {
            syncing = true
            saved = Saved()
            unread = 0
        }
        onStatus?(text, true)
        activity()
    }

    /// Gives up only after `quietTimeout` with nothing from the band.
    private func activity() {
        lastActivity = clock()
        timeoutToken += 1
        let token = timeoutToken
        later(Self.quietTimeout) { me in
            guard token == me.timeoutToken, me.syncing else { return }
            me.syncing = false
            me.probePending = false
            me.pendingSeq = nil
            me.log("health sync: band went quiet; " + me.summary)
            me.onStatus?(me.saved.total > 0 ? "Saved what the band sent. Tap Sync for the rest."
                                             : "The band didn't send its data. Tap Sync to try again.", false)
        }
    }

    private func requestData() {
        healthSeq = (healthSeq % 0xfffe) + 1
        pendingSeq = healthSeq
        pendingAt = clock()
        requested = true
        send(HealthCodec.requestData(sequence: healthSeq, now: clock()))
    }

    private func scheduleDone(after seconds: TimeInterval = 2.5) {
        doneToken += 1
        let token = doneToken
        later(seconds) { me in
            guard token == me.doneToken else { return }
            let now = me.clock()
            if me.pendingSeq != nil && now.timeIntervalSince(me.pendingAt) < 8 {
                me.scheduleDone()
                return
            }
            if me.large.next > 0 && now.timeIntervalSince(me.lastActivity) < 8 {
                me.scheduleDone()
                return
            }
            guard me.syncing else { return }
            me.syncing = false
            me.timeoutToken += 1
            me.store.markSynced(now)
            me.log("health sync done: " + me.summary)
            me.onChange?()
            let text: String
            if me.unread > 0 {
                text = "Some data couldn't be read. It stays on the band."
            } else if me.saved.total > 0 {
                text = "Up to date."
            } else {
                text = "Up to date. No new data on the band."
            }
            me.onStatus?(text, false)
        }
    }

    private func later(_ seconds: TimeInterval, _ work: @escaping (HealthSync) -> Void) {
        let gen = generation
        schedule(seconds) { [weak self] in
            guard let self, self.generation == gen else { return }
            work(self)
        }
    }
}
