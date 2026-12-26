// Tether for iPhone. Checks for faster syncs, run by main.swift: after a sync that asked for everything, Tether
// asks the band only for what came after the last sync it asked for (less a margin); once a week, and whenever
// asking for what's new brings nothing at all, it asks for everything again. Synthetic data only: made-up
// minutes, nothing taken from a real band.
import Foundation
import Fit3Kit

func runSyncCursorChecks() {
    let start = Date(timeIntervalSince1970: 1_797_000_000)

    do { // the request: where to start goes in fields 4 and 5, now in field 6, all in band seconds
        let now = Date(timeIntervalSince1970: TimeInterval(HealthCodec.epoch1990 + 1_234_567))
        let req = HealthCodec.requestData(sequence: 10001, now: now, since: now.addingTimeInterval(-3600))
        check(req.hex == "03e0112705190100020000030433" + "0477c81200" + "0577c81200" + "0687d61200" + "0701",
              "a request for what's new carries where to start in fields 4 and 5 (got \(req.hex))")
        check(syncStart(req) == 1_234_567 - 3600 && Array(req[25..<29]) == le4(1_234_567),
              "start in bytes 15-18 and 20-23, now in bytes 25-28")
        check(syncStart(HealthCodec.requestData(sequence: 10001, now: now, since: now.addingTimeInterval(600))) == 1_234_567,
              "a start after now is sent as now")
        check(syncStart(HealthCodec.requestData(sequence: 10001, now: now, since: Date(timeIntervalSince1970: 0))) == 0,
              "a start before 1990 is sent as zero: everything")
        check(HealthCodec.requestData(sequence: 10001, now: now) == HealthCodec.requestData(sequence: 10001, now: now, since: nil),
              "no start is the request for everything, as before")
    }

    do { // where a sync starts
        func ago(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(-seconds) }
        check(HealthSync.cursor(lastAsked: nil, lastFull: nil, now: start) == nil, "the first sync asks for everything")
        check(HealthSync.cursor(lastAsked: ago(3600), lastFull: nil, now: start) == nil,
              "no full sync remembered yet (as after updating Tether): everything")
        check(HealthSync.cursor(lastAsked: ago(3600), lastFull: ago(86_400), now: start) == ago(3600 + HealthSync.overlap),
              "after a full sync: what came after the last request, less \(Int(HealthSync.overlap / 3600)) hours")
        check(HealthSync.cursor(lastAsked: ago(3600), lastFull: ago(HealthSync.fullEvery - 60), now: start) != nil,
              "a full sync less than a week ago still counts")
        check(HealthSync.cursor(lastAsked: ago(3600), lastFull: ago(HealthSync.fullEvery), now: start) == nil,
              "a week after the last full sync: everything again")
        check(HealthSync.cursor(lastAsked: start.addingTimeInterval(60), lastFull: ago(86_400), now: start) == nil &&
              HealthSync.cursor(lastAsked: ago(3600), lastFull: start.addingTimeInterval(60), now: start) == nil,
              "a clock that went back: everything")
    }

    do { // what the health file remembers
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tether-cursor-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("health.json")
        let store = HealthStore(fileURL: url)
        let t0 = start, t1 = start.addingTimeInterval(60), t2 = start.addingTimeInterval(3600), t3 = start.addingTimeInterval(3660)
        store.markSynced(t0)
        check(store.lastSync == t0 && store.lastAsked == nil && store.lastFullSync == nil,
              "a sync the band started on its own moves only the last sync time")
        store.markSynced(t1, asked: t0, full: true)
        check(store.lastSync == t1 && store.lastAsked == t0 && store.lastFullSync == t0,
              "a full sync is remembered from when Tether asked")
        store.markSynced(t3, asked: t2)
        check(store.lastAsked == t2 && store.lastFullSync == t0, "asking for what's new leaves the last full sync alone")
        let reopened = HealthStore(fileURL: url)
        check(reopened.lastSync == t3 && reopened.lastAsked == t2 && reopened.lastFullSync == t0, "all three are saved")
        let copy = HealthStore(fileURL: nil)
        check(copy.restore(store.backupHealth(now: t3), now: t3) && copy.lastSync == t3 && copy.lastAsked == nil
              && copy.lastFullSync == nil, "after a restore the next sync asks for everything, for the days since the backup")
        store.clear()
        check(store.lastAsked == nil && store.lastFullSync == nil, "deleting the data forgets them: the next sync asks for everything")
    }

    do { // syncs against a band that answers like a real one: at once, then data after a few seconds
        let rig = CursorRig(store: HealthStore(fileURL: nil), now: start)
        rig.connect()
        check(rig.requests.count == 1 && syncStart(rig.requests[0]) == 0, "the first sync asks for everything")
        check(rig.logs.contains("health sync: asking for everything the band keeps"), "and the log says so")
        rig.answer()
        rig.clock.advance(3)
        check(rig.outcomes.isEmpty, "a sync isn't called done while the band is still about to send")
        rig.sendSteps(30)
        rig.clock.advance(5)
        let firstAsked = rig.requestTimes[0]
        check(rig.outcomes == [.completed] && rig.status == "Up to date.", "one sync, completed with the data")
        check(rig.store.lastAsked == firstAsked && rig.store.lastFullSync == firstAsked,
              "remembered as a full sync, from when Tether asked")
        check(rig.logs.contains { $0.hasPrefix("health sync done in ") && $0.contains(", everything the band keeps: saved 30 step minutes") },
              "the log says how long it took and that it was everything")

        rig.clock.advance(3600)
        rig.sync.sync()
        check(rig.requests.count == 2 &&
              syncStart(rig.requests[1]) == bandTime(firstAsked.addingTimeInterval(-HealthSync.overlap)),
              "an hour later Tether asks only for what came after the last request, less the margin")
        check(rig.logs.contains { $0.hasPrefix("health sync: asking for what's new since ") }, "and the log says from when")
        rig.answer()
        rig.clock.advance(1)
        rig.sendSteps(60)
        rig.clock.advance(5)
        let secondAsked = rig.requestTimes[1]
        check(rig.outcomes == [.completed, .completed] && rig.store.lastAsked == secondAsked && rig.store.lastFullSync == firstAsked,
              "that sync moves where the next one starts, not the last full sync")
        check(rig.logs.last { $0.hasPrefix("health sync done in ") }.map { !$0.contains("everything") } == true,
              "its log line doesn't claim everything")

        rig.clock.advance(600)
        rig.handshake()
        rig.clock.advance(5)
        check(rig.outcomes.count == 3 && rig.requests.count == 2 && rig.store.lastAsked == secondAsked &&
              rig.store.lastSync.map { $0 > secondAsked } == true,
              "an exchange the band starts on its own, with no data, moves only the last sync time")

        rig.clock.advance(3600)
        rig.sync.sync()
        check(rig.requests.count == 3 && syncStart(rig.requests[2]) != 0, "the next sync asks for what's new")
        rig.answer()
        rig.clock.advance(HealthSync.firstDataWait - 0.5)
        check(rig.requests.count == 3 && rig.outcomes.count == 3, "while nothing has come, Tether waits for the band to start")
        rig.clock.advance(1)
        check(rig.requests.count == 4 && syncStart(rig.requests[3]) == 0,
              "asking for what's new brought nothing at all: Tether asks once for everything")
        check(rig.logs.contains("health sync: nothing came; asking for everything the band keeps, to be sure"), "and the log says so")
        rig.answer()
        rig.clock.advance(2)
        rig.sendSteps(10)
        rig.clock.advance(5)
        check(rig.outcomes.count == 4 && rig.outcomes.last == .completed && rig.store.lastFullSync == rig.requestTimes[3] &&
              rig.store.lastAsked == rig.requestTimes[3], "that counts as a full sync")
        check(rig.requests.count == 4, "and no further request")

        // Opened two minutes later with nothing new (band log, 2026-12-14): no second download of everything.
        rig.clock.advance(120)
        rig.sync.sync()
        rig.answer()
        rig.clock.advance(HealthSync.firstDataWait + 5)
        check(rig.requests.count == 5 && syncStart(rig.requests[4]) != 0 && rig.outcomes.count == 5
              && rig.outcomes.last == .completed && rig.status == "Up to date. No new data on the band.",
              "nothing new two minutes after a sync is just that: no request for everything")
        check(rig.logs.contains { $0.hasPrefix("health sync: nothing new since the last sync ") }, "and the log says so")
        check(rig.store.lastAsked == rig.requestTimes[4] && rig.store.lastFullSync == rig.requestTimes[3],
              "it moves where the next sync starts, not the last full sync")
    }

    do { // a request for everything that brings nothing ends there, without asking again
        let rig = CursorRig(store: HealthStore(fileURL: nil), now: start)
        rig.connect()
        rig.answer()
        rig.clock.advance(HealthSync.firstDataWait + 5)
        check(rig.outcomes == [.completed] && rig.requests.count == 1 && rig.status == "Up to date. No new data on the band.",
              "a band with nothing to send: one request, done after the wait")
    }

    do { // a request the band never confirms, with nothing after it, isn't remembered as one it answered
        let rig = CursorRig(store: HealthStore(fileURL: nil), now: start)
        rig.connect()
        rig.handshake()
        rig.clock.advance(HealthSync.firstDataWait + 5)
        check(rig.outcomes == [.completed] && rig.store.lastSync != nil && rig.store.lastAsked == nil && rig.store.lastFullSync == nil,
              "an unconfirmed request: the next sync asks for everything again")
    }

    do { // minutes summed into ten-minute stretches for Apple Health
        let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
        let nine = Int64(1_796_911_200) * 1000   // a whole hour a day before `start`: 2026-12-09 13:00 UTC
        let minute: Int64 = 60_000
        store.addStepBins([
            StepBin(start: nine, count: 100, walk: 100, run: 0, distance: 80, calories: 4, duration: 60_000),
            StepBin(start: nine + 5 * minute, count: 50, walk: 50, run: 0, distance: 40, calories: 2, duration: 60_000),
            StepBin(start: nine + 12 * minute, count: 30, walk: 30, run: 0, distance: 24, calories: 1, duration: 60_000),
            StepBin(start: nine + 25 * minute, count: 0, walk: 0, run: 0, distance: 0, calories: 0, duration: 60_000),
        ], now: start)
        let buckets = store.activityBuckets(from: nine, to: nine + 3_600_000)
        check(buckets.map(\.start) == [nine, nine + 10 * minute] && buckets.map(\.steps) == [150, 30] &&
              buckets.first.map { $0.end == nine + 10 * minute && $0.distance == 120 && $0.calories == 6 } == true,
              "minutes are summed into ten-minute stretches; a stretch without steps is left out")
        check(store.activityBuckets(from: nine + 7 * minute, to: nine + 3_600_000).map(\.steps) == [150, 30],
              "a range that starts inside a stretch still gives the whole stretch")
        check(store.activityBuckets(from: nine, to: nine + 10 * minute).map(\.steps) == [150] &&
              store.activityBuckets(from: nine, to: nine).isEmpty, "the range's end is left out")
    }

    do { // a week after the last full sync, everything again
        let store = HealthStore(fileURL: nil)
        store.markSynced(start.addingTimeInterval(-8 * 86_400), asked: start.addingTimeInterval(-8 * 86_400), full: true)
        store.markSynced(start.addingTimeInterval(-3600), asked: start.addingTimeInterval(-3600))
        let rig = CursorRig(store: store, now: start)
        rig.connect()
        check(rig.requests.count == 1 && syncStart(rig.requests[0]) == 0, "eight days after the last full sync, the sync asks for everything")
    }
}

/// Where a data request asks the band to start, in band seconds: fields 4 and 5, which Tether always sets alike.
private func syncStart(_ request: [UInt8]) -> Int? {
    guard request.count == 31, request[0] == 0x03, request[14] == 4, request[19] == 5 else { return nil }
    func u32(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(request[at + $1]) << ($1 * 8) } }
    return u32(15) == u32(20) ? u32(15) : nil
}

/// Seconds since 1990, as the band counts time.
private func bandTime(_ date: Date) -> Int {
    Int(date.timeIntervalSince1970.rounded(.down)) - Int(HealthCodec.epoch1990)
}

/// One minute of steps as the band sends it.
private func cursorStepRecord(_ startMs: Int64, steps: Int, last: Bool) -> [UInt8] {
    let t = Int(startMs / 1000 - HealthCodec.epoch1990)
    var r: [UInt8] = [last ? 0 : 1]
    for (fid, v) in [(5, t), (1, t), (2, t + 60), (3, 0), (16, steps)] { r.append(UInt8(fid)); r += le4(v) }
    r.append(17); r += f32le(Float(steps) * 0.7)
    for (fid, v) in [(18, 0), (19, 0), (20, 0), (21, steps), (22, 60_000)] { r.append(UInt8(fid)); r += le4(v) }
    r += [23, 3]
    return r
}

/// A HealthSync on a fake clock, and a band that answers like the real one in a saved log: its reply to a
/// request comes at once, with its DeviceInfo, then a DeviceInfo batch, and data only seconds later.
final class CursorRig {
    let clock: FakeClock
    let store: HealthStore
    var sync: HealthSync!
    var sent: [[UInt8]] = []
    var requestTimes: [Date] = []
    var logs: [String] = []
    var outcomes: [HealthSync.Outcome] = []
    var status = ""
    private var bandSeq = 0x3000

    init(store: HealthStore, now: Date) {
        self.store = store
        let clock = FakeClock(now)
        self.clock = clock
        sync = HealthSync(store: store, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                          send: { [unowned self] message in
                              self.sent.append(message)
                              if message.first == 0x03 { self.requestTimes.append(self.clock.now) }
                          },
                          log: { [unowned self] in self.logs.append($0) })
        sync.onFinished = { [unowned self] in self.outcomes.append($0) }
        sync.onStatus = { [unowned self] text, _ in self.status = text }
    }

    /// The data requests Tether sent, in order.
    var requests: [[UInt8]] { sent.filter { $0.first == 0x03 } }

    /// The band links up and says what it can do; Tether then asks for data.
    func connect() {
        sync.handle([0xa2, 0x02, 0xe0, 0x17, 0x27, 0xe1, 0x2d, 0x01])
        clock.advance(0.5)
        sync.sessionDidBecomeReady()
        clock.advance(1.3)
        sync.handle([0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 0x01, 0xa1, 0x04, 0x33, 0xa3, 0x11])
        clock.advance(0.3)
    }

    private func nextSeq() -> [UInt8] {
        bandSeq += 1
        return [UInt8(bandSeq & 0xff), UInt8(bandSeq >> 8)]
    }

    /// The band's DeviceInfo param, its times set to now.
    private func deviceInfo() -> [UInt8] {
        let t = bandTime(clock.now)
        return [5, 0x19, 1, 0x19, 2, 0x4c, 0x27, 3, 5, 3, 4] + le4(t) + [5] + le4(t) + [6] + le4(t) + [7, 1]
    }

    /// The band answers Tether's last request and sends its DeviceInfo batch.
    func answer() {
        guard let request = requests.last else { return }
        sync.handle([0x43, request[1], request[2], request[3], 4, 2, 1, 1] + deviceInfo())
        handshake()
    }

    /// A batch with only the band's DeviceInfo in it: no data.
    func handshake() {
        sync.handle([0x82, 2, 0xe0] + nextSeq() + deviceInfo())
    }

    /// The band sends some minutes of steps, ending now.
    func sendSteps(_ minutes: Int) {
        let end = Int64(clock.now.timeIntervalSince1970 * 1000)
        var batch: [UInt8] = [0x82, 3, 0xe0] + nextSeq() + [7]
        for i in 0..<minutes {
            batch += cursorStepRecord(end - Int64(minutes - i) * 60_000, steps: 10, last: i == minutes - 1)
        }
        sync.handle(batch)
    }
}
