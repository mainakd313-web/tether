// Tether for iPhone. The health part of a band session: answers the band's capability questions,
// asks for data once per sync, stores every batch before acknowledging it, and reports progress and how
// each sync ended. A port of the health flow in js/band.js of Tether's former web app (in the git
// history), which synced a month of backlog from a real Galaxy Fit3 (270 chunks of steps, 142 of heart
// rate). Timers go through `schedule`, so the checks can run the whole exchange on a fake clock.
import Foundation

public final class HealthSync {
    public struct Saved: Equatable {
        public var steps = 0
        public var readings = 0
        public var floors = 0
        public var stages = 0
        public var details = 0
        public var workouts = 0
        public var total: Int { steps + readings + floors + stages + details + workouts }
    }

    /// How a sync ended. Every sync that begins ends exactly once.
    public enum Outcome: Equatable {
        /// The band sent what it had and all of it was stored.
        case completed
        /// The band stopped answering first, or a long transfer broke or stopped half-way and hasn't come again yet.
        case wentQuiet
        /// The link dropped, or the band started over, while it ran.
        case linkLost
        /// What arrived couldn't be stored, so it wasn't confirmed and the band keeps it.
        case storeFailed
    }

    /// Seconds without anything from the band before a running sync gives up, and before a transfer
    /// that stopped half-way is dropped. A month of backlog takes 25-70 s, with pauses of about 1 s.
    public static let quietTimeout: TimeInterval = 30
    /// A sync asks for what's new from this long before the last one, so a night or a workout that began
    /// before it and ended after still comes in full. What comes twice is recognised and kept once.
    public static let overlap: TimeInterval = 36 * 3600
    /// At least this often a sync asks for everything the band keeps, in case asking for what's new ever
    /// leaves something behind.
    public static let fullEvery: TimeInterval = 7 * 86400
    /// Seconds a sync that asked waits for the first data before it is called done. A real band answers at
    /// once but takes up to about 3 s more to start sending; a sync called done before that ends too early.
    public static let firstDataWait: TimeInterval = 8
    /// Asking for what's new that brings nothing this soon after the last sync is the band having nothing
    /// new: it sends only what it hasn't sent this phone yet, whatever time the request starts from (band
    /// log, 2026-12-14). Only after a longer gap does Tether ask for everything to be sure.
    public static let recentSync: TimeInterval = 30 * 60
    /// A transfer that broke comes again by itself about two minutes later, four tries in all (band log). For this
    /// long, a sync that brings nothing isn't up to date.
    public static let resendTime: TimeInterval = 10 * 60

    /// Where a sync asks the band to start: nil for everything it keeps (the first sync, once a week, or
    /// when the phone's clock went back).
    public static func cursor(lastAsked: Date?, lastFull: Date?, now: Date) -> Date? {
        guard let lastAsked, let lastFull, lastAsked <= now, lastFull <= now,
              now.timeIntervalSince(lastFull) < fullEvery else { return nil }
        return lastAsked.addingTimeInterval(-overlap)
    }

    public let store: HealthStore
    private let clock: () -> Date
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let send: ([UInt8]) -> Void
    private let log: (String) -> Void

    /// Status text for the screen, and whether a sync is running.
    public var onStatus: ((String, Bool) -> Void)?
    /// Stored data changed.
    public var onChange: (() -> Void)?
    /// How a sync ended: once for every sync that began, right after its last status.
    public var onFinished: ((Outcome) -> Void)?
    /// The band's answer to the daily goals Tether sent: true when it took them.
    public var onGoalsAnswered: ((Bool) -> Void)?
    /// Daily goals the band reports itself, as they are set on it.
    public var onBandGoals: (([GoalCodec.Observation]) -> Void)?

    public private(set) var syncing = false
    public private(set) var saved = Saved()
    private var sessionReady = false
    private var capable = false        // the band answered our host capability probe
    private var probePending = false
    private var pendingSeq: Int?
    private var pendingAt = Date.distantPast
    private var lastActivity = Date.distantPast
    private var requested = false
    /// Batches this sync couldn't read or keep a copy of: they stay on the band.
    private var unread = 0
    /// Batches this sync couldn't read, kept as they came and confirmed.
    private var keptUnread = 0
    /// Nights of sleep detail this sync couldn't store: they stay on the band, so the sync didn't keep everything.
    private var unstored = 0
    /// A batch couldn't be saved on this link: later ones stay on the band without starting a sync each,
    /// until a save works again, `sync()` is asked for or the link starts over.
    private var storeBroken = false
    /// The end of `resendTime` after a transfer broke or stopped half-way: until it has come whole and is stored, the
    /// band still has it.
    private var owedUntil = Date.distantPast
    private var healthSeq: Int
    private let large = LargeDataReceiver()
    private var generation = 0
    private var timeoutToken = 0
    /// When the running sync began, for the log.
    private var startedAt = Date.distantPast
    /// When the running sync asked the band for its data; nil while it hasn't.
    private var askedAt: Date?
    /// The running sync asked the band for everything it keeps.
    private var fullExchange = false
    /// Data came since the running sync asked: a batch with data in it, or part of a long transfer.
    private var dataSeen = false
    /// The sequence of the goals message waiting for the band's answer.
    private var goalSeq: Int?
    private var doneToken = 0
    private var stallToken = 0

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

    /// True while a chunked transfer is arriving. One that stops half-way counts until `quietTimeout`
    /// has passed without a chunk; then it is dropped and the band sends it again another time.
    public var isTransferring: Bool { large.next > 0 }

    /// A new link: forget the previous one. Stored data stays. A sync that was running ends as linkLost.
    public func reset() {
        let wasSyncing = syncing
        generation += 1
        sessionReady = false
        capable = false
        probePending = false
        pendingSeq = nil
        goalSeq = nil
        requested = false
        syncing = false
        storeBroken = false
        owedUntil = .distantPast
        large.reset()
        timeoutToken += 1
        doneToken += 1
        stallToken += 1
        if wasSyncing {
            log("health sync: link lost; " + summary)
            onFinished?(.linkLost)
        }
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
        storeBroken = false
        guard store.reloadIfNeeded() else {
            // The health file can't be opened yet (before the first unlock after a restart, say), so
            // don't ask the band for data the phone couldn't keep. The band keeps it until then.
            storeBroken = true
            begin("Opening your health data…")
            log("health sync: the health file can't be read yet (\(store.lastError ?? "no detail")); not asking the band")
            later(0) { me in me.finish(.storeFailed, Self.storeFailedText(me.store)) }
            return
        }
        let reread = store.rereadUnread(now: clock())
        if reread > 0 {
            log("read \(reread) kept batch(es) that an earlier Tether couldn't read")
            onChange?()
        }
        begin("Asking the band for your data…")
        requested = false
        if capable {
            requestData()
        } else if !probePending {
            probePending = true
            send(HealthCodec.hostCapabilityRequest)
        }
    }

    /// Sends the daily goals to the band, when it can now: the link is set up and no sync or transfer is
    /// running, since a message in the middle of one can make the band start it again. False when it
    /// can't; send again after the next sync. `recordId` is new for each change of the goals and the same
    /// when the same change is sent again.
    @discardableResult
    public func sendGoals(_ goals: ActivityGoals, revision: Date, recordId: UUID, timeZone: TimeZone = .current) -> Bool {
        guard sessionReady, capable, !syncing, large.next == 0 else { return false }
        let sequence = (healthSeq % 0xfffe) + 1
        guard let packet = GoalCodec.packet(goals, sequence: sequence, revision: revision, timeZone: timeZone,
                                            recordId: recordId) else {
            log("daily goals not sent: outside what the band takes")
            return false
        }
        healthSeq = sequence
        goalSeq = sequence
        send(packet)
        log("sent the daily goals to the band")
        return true
    }

    var summary: String {
        "saved \(saved.steps) step minutes, \(saved.readings) readings, \(saved.floors) floor records, " +
            "\(saved.stages) sleep stages, \(saved.details) nights of sleep detail, \(saved.workouts) workouts" +
            (keptUnread > 0 ? "; \(keptUnread) batch(es) Tether couldn't read kept as they came" : "") +
            (unread > 0 ? "; \(unread) batch(es) left on the band unread" : "")
    }

    /// One complete message from SAP service 10.
    public func handle(_ msg: [UInt8]) {
        let chunk = large.accept(msg)
        if chunk != nil { watchTransfer() }
        if let chunk, chunk.ignored {
            // More of a transfer that broke, refused once already. Nothing of it is stored, so no done timer
            // may call the sync complete: the band keeps the data and sends it again.
            if !large.broken { log("HEALTH broken transfer ended; let \(large.letGo) chunks go") }
            doneToken += 1
            return
        }
        if let chunk, chunk.payload == nil {
            if let reply = chunk.reply {
                log("HEALTH transfer refused: \(Array(msg.prefix(6)).hex)" +
                    (large.broken ? "; letting the rest of it go until the band starts again" : ""))
                send(reply)
                // None of it was stored, so no done timer may call the sync complete: the band sends the
                // transfer again, or the quiet timeout ends the sync as gone quiet.
                transferBroke()
                doneToken += 1
                return
            }
            // Part of a long transfer: show progress and keep the sync open until it ends.
            if !storeBroken {
                let kb = max(1, Int((Double(chunk.bytes) / 1024).rounded()))
                begin("Receiving data… \(kb) KB")
                scheduleDone()
            }
            dataSeen = true
            return
        }
        let payload = chunk?.payload ?? msg
        if let chunk { log("HEALTH transfer complete: \(chunk.chunks) chunks, \(payload.count) bytes") }
        if let sequence = goalSeq, let answer = GoalCodec.parseAck(payload), answer.sequence == sequence {
            goalSeq = nil
            log(answer.ok ? "the band took the daily goals" : "the band didn't take the daily goals")
            onGoalsAnswered?(answer.ok)
            return
        }
        let r = HealthCodec.replyFor(payload)
        var reply = r.reply

        // Store first, then acknowledge: an acknowledged batch may be gone from the band.
        if r.event == .syncData && SAMessage.parseHeader(payload)?.type == SAMessage.typeRequest && !keep(payload) { reply = nil }
        if let chunkReply = chunk?.reply, reply != nil || r.event != .syncData {
            send(chunkReply)
            owedUntil = .distantPast
        }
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

    /// Stores one SYNC_DATA batch and saves it. True when the batch may be confirmed to the band;
    /// false leaves it there because it couldn't be saved. A batch Tether couldn't read is kept as it
    /// came and confirmed: left on the band, it would come again and again and hold back everything
    /// after it, a new night's sleep included.
    private func keep(_ payload: [UInt8]) -> Bool {
        let now = clock()
        let batch = HealthCodec.parseSyncData(payload)
        let changesBefore = store.changes
        if !batch.steps.isEmpty { store.addStepBins(batch.steps, now: now) }
        if !batch.floors.isEmpty { store.addFloors(batch.floors, now: now) }
        if !batch.vitals.isEmpty { store.addVitals(batch.vitals, now: now) }
        if !batch.stages.isEmpty { store.addSleepStages(batch.stages, now: now) }
        let newWorkouts = batch.workouts.isEmpty ? 0 : store.addWorkouts(batch.workouts, now: now)
        var detailKept = false
        if batch.hasSleepDetail {
            // Sent once per night and gone from the band once confirmed: keep it as it came.
            detailKept = store.addSleepDetail(payload, info: batch.sleepDetails.first, now: now)
        }

        guard store.save() else {
            log("could not save the health data (\(store.lastError ?? "no detail")); batch of \(payload.count) " +
                "bytes not confirmed, so the band keeps it")
            if !storeBroken {
                storeBroken = true
                if !syncing { begin("Receiving data…") }
                finish(.storeFailed, Self.storeFailedText(store))
            }
            return false
        }
        storeBroken = false
        if !syncing { begin("Receiving data…") } else { activity() }
        if !batch.params.isEmpty { dataSeen = true }
        let bandGoals = GoalCodec.observations(payload)
        if !bandGoals.isEmpty {
            log("the band reported its daily goals")
            onBandGoals?(bandGoals)
        }

        saved.steps += batch.steps.count
        saved.floors += batch.floors.count
        saved.readings += batch.vitals.count
        saved.stages += batch.stages.count
        saved.workouts += newWorkouts
        if detailKept { saved.details += 1 }
        logBatch(batch, payload: payload, detailKept: detailKept)

        var confirm = true
        // A kind of data Tether keeps, in a part it couldn't read: keep a copy of the whole batch as it came,
        // for a later Tether to read (`rereadUnread`), so confirming it loses nothing.
        let missed = batch.params.first { param in
            !param.read && HealthCodec.DataType.name(param.type) != nil &&
                !(param.type == HealthCodec.DataType.sleepDetail && detailKept)
        }
        if let missed, let name = HealthCodec.DataType.name(missed.type) {
            let firstPart = missed == batch.params.first
            if store.addUnreadBatch(payload, type: missed.type, now: now) {
                keptUnread += 1
                log("could not read a \(name) " + (firstPart ? "batch" : "part of a batch") +
                    " (\(payload.count) bytes); kept a copy as it came" + (firstPart ? " and confirmed it, so the band moves on" : ""))
            } else {
                // No copy: confirmed, what couldn't be read would be gone. The band keeps it until a copy can be kept.
                unread += 1
                confirm = false
                log("could not read a \(name) " + (firstPart ? "batch" : "part of a batch") +
                    " (\(payload.count) bytes) or keep a copy (\(store.lastError ?? "no detail")); not confirmed, so the band keeps it")
            }
        }
        // A sleep or workout record read only in part (a field Tether doesn't know cut it short) or that Tether
        // can't keep: the band sends each once and drops it when confirmed, so keep a copy of the batch as it
        // came first, for a later Tether to read (`rereadUnread`). No copy, no confirmation.
        let partial = store.sleepIncomplete(batch, now: now) ? HealthCodec.DataType.sleep
            : store.workoutIncomplete(batch, now: now) ? HealthCodec.DataType.exercise : nil
        if missed == nil, let partial {
            let name = HealthCodec.DataType.label(partial)
            if store.addUnreadBatch(payload, type: partial, now: now) {
                keptUnread += 1
                log("kept a copy of the \(name) batch as it came (\(payload.count) bytes), for a later Tether to read in full")
            } else {
                unread += 1
                confirm = false
                log("could not keep a copy of a \(name) batch Tether couldn't read in full (\(store.lastError ?? "no detail")); " +
                    "not confirmed, so the band keeps it")
            }
        }
        if confirm && batch.hasSleepDetail && !detailKept {
            // The band sends a night's sleep detail once and drops it when confirmed: no file, no confirmation.
            unread += 1
            unstored += 1
            confirm = false
            log("could not store a night's sleep detail (\(store.lastError ?? "no detail")); not confirmed, so the band keeps it")
        }
        if large.next == 0 {
            let n = saved.total
            onStatus?(n > 0 ? "Receiving data… \(n.formatted()) records saved" : "Receiving data…", true)
        }
        if store.changes != changesBefore { onChange?() }
        scheduleDone()
        return confirm
    }

    /// What a batch brought, for the log: counts and times, never the values.
    private func logBatch(_ batch: HealthCodec.SyncData, payload: [UInt8], detailKept: Bool) {
        if let first = batch.steps.map(\.start).min(), let last = batch.steps.map(\.start).max() {
            log("saved \(batch.steps.count) step minutes, \(store.timeLabel(ms: first)) to \(store.timeLabel(ms: last))")
        }
        if !batch.floors.isEmpty { log("saved \(batch.floors.count) floor records") }
        var types: [Int] = []
        for v in batch.vitals where !types.contains(v.type) { types.append(v.type) }
        for type in types where type != HealthCodec.DataType.sleep {
            let records = batch.vitals.filter { $0.type == type }
            let minutes = records.reduce(0) { $0 + $1.minutes.count }
            log("saved \(records.count) \(HealthCodec.DataType.label(type)) records" +
                (minutes > 0 ? " (\(minutes) minutes from hourly records)" : ""))
        }
        // The band sends each sleep once: say when each one was and what became of it.
        let now = clock()
        for r in batch.vitals where r.type == HealthCodec.DataType.sleep {
            var when = "with no start or end time"
            if let start = r.start, let end = r.end {
                let minutes = max(0, Int((Double(end - start) / 60_000).rounded()))
                when = "\(store.timeLabel(ms: start)) to \(store.timeLabel(ms: end)) (\(minutes / 60) h \(minutes % 60) min)"
            }
            if let problem = store.sleepProblem(r, now: now) {
                log("sleep from the band, \(when): not kept, \(problem)")
            } else if let end = r.end, store.sleepTooOld(end: end, now: now) {
                log("sleep from the band, \(when): ended over 30 days ago, not kept")
            } else {
                log("sleep from the band, \(when): saved")
            }
        }
        if !batch.stages.isEmpty { log("saved \(batch.stages.count) sleep stages") }
        // The band sends each workout once too.
        for w in batch.workouts {
            let when = "\(store.timeLabel(ms: w.start)) (\(w.kindName.lowercased()), \((w.seconds + 30) / 60) min" +
                (w.complete ? ")" : ", cut short)")
            if let problem = store.workoutProblem(w, now: now) {
                log("workout from the band, \(when): not kept, \(problem)")
            } else if store.workoutTooOld(end: w.end, now: now) {
                log("workout from the band, \(when): ended over 400 days ago, not kept")
            } else {
                log("workout from the band, \(when): saved")
            }
        }
        if detailKept {
            let night = batch.sleepDetails.first?.sleepId.map { ", night " + String($0.prefix(12)) } ?? ""
            log("kept a night's sleep detail (\(payload.count) bytes\(night))")
        }
        var cut: [Int: [Int]] = [:]
        for u in batch.unknownFields { cut[u.type, default: []].append(u.field) }
        for type in cut.keys.sorted() {
            let fields = cut[type] ?? []
            let ids = Set(fields).sorted().map(String.init).joined(separator: ", ")
            log("\(fields.count) \(HealthCodec.DataType.label(type)) record(s) had a field Tether can't read " +
                "(field \(ids)); kept what came before it")
        }
        // Kinds Tether keeps are logged with their copy in `keep`; the walk stops at the first unread part.
        for param in batch.params.dropFirst() where !param.read && HealthCodec.DataType.name(param.type) == nil {
            log("could not read a \(HealthCodec.DataType.label(param.type)) part of a batch; the rest of it was skipped")
        }
        if let first = batch.params.first, !first.read, HealthCodec.DataType.name(first.type) == nil,
           !GoalCodec.goalTypes.contains(first.type) {
            log("confirmed a \(HealthCodec.DataType.label(first.type)) batch Tether doesn't read (\(payload.count) bytes)")
        }
    }

    /// The stored data changed at once, by a restored backup or a deletion. A sync that is running asked for what was
    /// missing before that, so it doesn't count as having asked: the next one asks for everything.
    public func dataReplaced() {
        askedAt = nil
        fullExchange = false
    }

    /// A sync is running, asked for by us or started by the band itself.
    private func begin(_ text: String) {
        if !syncing {
            syncing = true
            startedAt = clock()
            askedAt = nil
            fullExchange = false
            dataSeen = false
            saved = Saved()
            unread = 0
            keptUnread = 0
            unstored = 0
        }
        onStatus?(text, true)
        activity()
    }

    /// Ends the running sync, once: the last status, then the outcome.
    private func finish(_ outcome: Outcome, _ text: String) {
        guard syncing else { return }
        syncing = false
        probePending = false
        pendingSeq = nil
        timeoutToken += 1
        doneToken += 1
        onStatus?(text, false)
        onFinished?(outcome)
    }

    private var quietText: String {
        if owed { return Self.owedText }
        return saved.total > 0 ? "Saved what the band sent. Tap Sync now for the rest."
                               : "The band didn't send its data. Tap Sync now to try again."
    }

    private static let owedText = "The band sends its data again in a minute or two."

    /// The band still has to send a transfer that broke. A time further away than `resendTime` comes from a clock that
    /// went back, and doesn't count.
    private var owed: Bool {
        let left = owedUntil.timeIntervalSince(clock())
        return left > 0 && left <= Self.resendTime
    }

    private func transferBroke() {
        owedUntil = clock().addingTimeInterval(Self.resendTime)
    }

    static func storeFailedText(_ store: HealthStore) -> String {
        store.loadFailed
            ? "Unlock your iPhone so Tether can open your health data. The band keeps it until then."
            : "Couldn't save your health data. The band keeps it. Tap Sync now to try again."
    }

    /// Gives up only after `quietTimeout` with nothing from the band.
    private func activity() {
        lastActivity = clock()
        timeoutToken += 1
        let token = timeoutToken
        later(Self.quietTimeout) { me in
            guard token == me.timeoutToken, me.syncing else { return }
            if me.large.next > 0 { me.transferBroke() }
            me.large.reset()
            me.log("health sync: band went quiet; " + me.summary)
            me.finish(.wentQuiet, me.quietText)
        }
    }

    /// A chunk arrived. If none follows within `quietTimeout`, the transfer stopped half-way: drop it,
    /// so that a new one can start and isTransferring turns false. A running sync ends as gone quiet.
    private func watchTransfer() {
        stallToken += 1
        let token = stallToken
        later(Self.quietTimeout) { me in
            guard token == me.stallToken, me.large.next > 0 else { return }
            me.log("HEALTH transfer stopped after \(me.large.next) chunks; the band sends it again later")
            me.transferBroke()
            me.large.reset()
            if me.syncing {
                me.log("health sync: band went quiet; " + me.summary)
                me.finish(.wentQuiet, me.quietText)
            }
        }
    }

    /// Asks the band for what's new since the last sync Tether asked for, or for everything it keeps.
    private func requestData(everything: Bool = false) {
        healthSeq = (healthSeq % 0xfffe) + 1
        pendingSeq = healthSeq
        let now = clock()
        pendingAt = now
        requested = true
        askedAt = now
        dataSeen = false
        let since = everything ? nil : Self.cursor(lastAsked: store.lastAsked, lastFull: store.lastFullSync, now: now)
        fullExchange = since == nil
        if let since {
            log("health sync: asking for what's new since \(store.timeLabel(ms: HealthStore.ms(since)))")
        } else {
            log("health sync: asking for everything the band keeps")
        }
        send(HealthCodec.requestData(sequence: healthSeq, now: now, since: since))
    }

    private func scheduleDone(after seconds: TimeInterval = 2.5) {
        doneToken += 1
        let token = doneToken
        later(seconds) { me in
            guard token == me.doneToken, me.syncing else { return }
            let now = me.clock()
            if me.pendingSeq != nil && now.timeIntervalSince(me.pendingAt) < 8 {
                me.scheduleDone()
                return
            }
            // A transfer still arriving, or stopped half-way, isn't done: wait for it or for the
            // quiet timeout, which ends the sync as gone quiet instead of claiming it finished.
            if me.large.next > 0 {
                me.scheduleDone()
                return
            }
            if let asked = me.askedAt, !me.dataSeen {
                let waited = now.timeIntervalSince(asked)
                if waited < Self.firstDataWait {
                    me.scheduleDone(after: min(2.5, Self.firstDataWait - waited))
                    return
                }
                if !me.fullExchange && !me.owed {
                    // A last sync in the future, from before the phone's clock went back, counts as none.
                    let ago = me.store.lastSync.map { me.startedAt.timeIntervalSince($0) } ?? -1
                    if ago >= 0 && ago < Self.recentSync {
                        // Nothing new since a sync minutes ago: normal, and no reason for the 28 days again.
                        me.log("health sync: nothing new since the last sync \(Int(ago / 60)) min ago")
                    } else {
                        // Asking for what's new brought nothing after a long gap. In case the band read the
                        // request another way, ask once for everything.
                        me.log("health sync: nothing came; asking for everything the band keeps, to be sure")
                        me.requestData(everything: true)
                        me.scheduleDone()
                        return
                    }
                }
            }
            // A transfer that broke is still on the band, whatever else came. This sync doesn't count as having asked,
            // so that the next one, and Apple Health, still start before those hours.
            if me.owed {
                me.log("health sync: the band still has to send a broken transfer again; " + me.summary)
                me.finish(.wentQuiet, Self.owedText)
                return
            }
            // A request the band neither confirmed nor answered with data says nothing about what's here.
            let answered = me.pendingSeq == nil || me.dataSeen
            let full = answered && me.fullExchange
            if !me.store.markSynced(now, asked: answered ? me.askedAt : nil, full: full) {
                me.log("could not save the sync time (\(me.store.lastError ?? "no detail"))")
            }
            let took = String(format: "%.1f", now.timeIntervalSince(me.startedAt))
            me.log("health sync done in \(took) s\(full ? ", everything the band keeps" : ""): " + me.summary)
            me.onChange?()
            if me.unstored > 0 {
                // A night's sleep detail couldn't be stored and stays on the band: not everything was kept.
                me.finish(.storeFailed, Self.storeFailedText(me.store))
                return
            }
            let text: String
            if me.unread > 0 {
                text = "Some data couldn't be read. It stays on the band."
            } else if me.keptUnread > 0 {
                text = "Up to date. Tether kept some data it can't show yet."
            } else if me.saved.total > 0 {
                text = "Up to date."
            } else {
                text = "Up to date. No new data on the band."
            }
            me.finish(.completed, text)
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
