// Tether for iPhone. Checks for workouts (type 128): reading the record and its samples and the weather record
// after it (type 131), what Tether works out from them (average heart rate, zones, pace, splits), keeping
// workouts in the store, and how a sync handles workout batches it can or can't read in full.
// Synthetic data only: a made-up run in the layout a real Fit3 sends, not a real band's capture.
import Foundation
import Fit3Kit

func runWorkoutChecks() {
    WorkoutCheckSuite.reading()
    WorkoutCheckSuite.workingOut()
    WorkoutCheckSuite.oddRecords()
    WorkoutCheckSuite.keeping()
    WorkoutCheckSuite.syncing()
}

private enum WorkoutCheckSuite {
    static let uuid: [UInt8] = (0x10...0x1f).map { UInt8($0) }
    static let start = ms("2026-12-10T06:30:00Z")
    static let now = date(ms("2026-12-13T10:00:00Z"))
    static let day: Int64 = 86_400_000

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }
    static func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// The heart rate of each of the 25 samples: below the zones, then zones 1 to 5 of a 200 bpm maximum
    /// (50, 50, 50, 40, 30 and 20 seconds), then a sample without one.
    static let beats: [Float] = Array(repeating: 90, count: 5) + Array(repeating: 110, count: 5)
        + Array(repeating: 130, count: 5) + Array(repeating: 150, count: 4) + Array(repeating: 170, count: 3)
        + Array(repeating: 190, count: 2) + [0]

    /// When sample `k` was taken: every 10 seconds of moving, with a 5-minute pause after the 13th.
    static func sampleTime(_ k: Int) -> Int64 { start + Int64(k + 1) * 10_000 + (k >= 13 ? 300_000 : 0) }

    struct Options {
        var uuid: [UInt8]? = WorkoutCheckSuite.uuid
        var end = true
        var unknownAfterKind = false
        var actives = true
        var maxHeart: Float = 190
        var distance: Float = 1250
        var samples = 25
    }

    /// The fields of a made-up run, in the order a real Fit3 sends them: 250 s moving over 1250 m, a sample
    /// every 10 s of it, each 50 m on from the one before.
    static func fields(_ o: Options = Options()) -> [UInt8] {
        var r: [UInt8] = []
        func u(_ fid: UInt8, _ v: Int) { r.append(fid); r += le4(v) }
        func f(_ fid: UInt8, _ v: Float) { r.append(fid); r += f32le(v) }
        func t(_ fid: UInt8, _ at: Int64) { r.append(fid); r += bandSeconds(at) }
        if let id = o.uuid { r.append(117); r += id }
        let end = sampleTime(24)
        t(5, end)
        t(1, start)
        if o.end { t(2, end) }
        u(151, 100_000)
        u(153, 100_000)
        u(3, 0)
        f(17, 123)
        u(18, 250_000)
        f(19, o.distance)
        u(20, 1002)
        if o.unknownAfterKind { u(200, 7) }
        u(22, 1000)
        u(23, 30_001)
        f(26, 6)
        f(27, 5)
        for fid: UInt8 in 28...33 { u(fid, 0) }
        f(34, 182)
        f(35, 170.4)
        f(36, o.maxHeart)
        f(37, 90)
        f(38, 25)
        for fid: UInt8 in 39...42 { u(fid, 0) }
        u(52, 1)
        for fid: UInt8 in [53, 54, 55, 56, 57, 59, 60, 65] { u(fid, 0) }
        r.append(67)
        r += [UInt8](repeating: 0, count: 10)
        var samples: [UInt8] = []
        var actives: [UInt8] = []
        for k in 0..<o.samples {
            samples += bandSeconds(sampleTime(k)) + f32le(beats[k % beats.count]) + f32le(170) + le4(25) + le4(0)
                + f32le(5) + f32le(50)
            actives += le4((k + 1) * 10_000) + le4(k / 5 + 1) + le4((k + 1) * 50 / 1000 + 1) + [0xfe]
                + bandSeconds(sampleTime(k))
        }
        r.append(46)
        r += le4(samples.count) + samples
        if o.actives {
            r.append(63)
            r += le4(actives.count) + actives
        }
        return r
    }

    /// A workout param with these records, the weather record after it, and the DeviceInfo that closes the
    /// message.
    static func batch(seq: Int, _ records: [[UInt8]], weather: Bool = true) -> [UInt8] {
        var m: [UInt8] = [0x82, weather ? 4 : 3, 0xe0, UInt8(seq & 0xff), UInt8((seq >> 8) & 0xff), 128]
        for (i, record) in records.enumerated() {
            m.append(i == records.count - 1 ? 0 : 1)
            m += le4(record.count) + record
        }
        if weather {
            let w: [UInt8] = [16] + uuid + [17] + le4(1) + [20] + f32le(18) + [21] + le4(6) + Array("Cloudy".utf8)
            m += [131, 0] + le4(w.count) + w
        }
        return m + [5, 0]
    }

    static func run() -> Workout? { HealthCodec.parseSyncData(batch(seq: 1, [fields()])).workouts.first }

    // MARK: Reading

    static func reading() {
        check(HealthCodec.DataType.name(128) == "workout" && HealthCodec.DataType.label(131) == "workout weather",
              "workouts are a kind Tether keeps, so one it can't read is kept as it came")
        let parsed = HealthCodec.parseSyncData(batch(seq: 1, [fields()]))
        check(parsed.params.map(\.type) == [128, 131] && parsed.params.allSatisfy(\.read),
              "a workout message reads, and the weather record after it is skipped as read")
        check(parsed.workouts.count == 1 && parsed.workoutsCut == 0 && parsed.unknownFields.isEmpty,
              "one workout, read in full")
        guard let w = parsed.workouts.first else { return }
        check(w.id == uuid.hex && w.kind == 1002 && w.kindName == "Running", "its uuid and kind")
        check(w.start == start && w.end == sampleTime(24), "its start and end")
        check(w.activeMs == 250_000 && w.distance == 1250 && w.steps == 1000, "its time moving, distance and strides")
        check(w.maxSpeed == 6 && w.meanSpeed == 5 && w.maxCadence == 182 && w.meanCadence == 170, "its speeds and cadence")
        check(w.maxHeart == 190 && w.minHeart == 90 && w.complete, "its highest and lowest heart rate")
        check(w.at == (1...25).map { $0 * 10 }, "the seconds moved by each sample come from the active times")
        check(w.heart == beats.map { Int($0) }, "each sample's heart rate, 0 where there was none")
        check(w.metres == (1...25).map { $0 * 50 }, "the metres covered by each sample add up")

        let weatherOnly: [UInt8] = [0x82, 3, 0xe0, 8, 0, 131, 0] + le4(3) + [1, 2, 3] + [5, 0]
        check(HealthCodec.parseSyncData(weatherOnly).params.map(\.read) == [true], "a weather record on its own is skipped as read")

        var second = Options()
        second.uuid = (0x20...0x2f).map { UInt8($0) }
        let two = HealthCodec.parseSyncData(batch(seq: 2, [fields(), fields(second)]))
        check(two.workouts.count == 2 && Set(two.workouts.map(\.id)).count == 2, "two workouts in one message")

        let long = HealthCodec.parseSyncData(batch(seq: 3, [fields(Options(samples: 3000))]))
        check(long.workouts.first?.at.count == 3000 && long.workouts.first?.complete == true,
              "a record over 64 KB, a long workout's, reads")
        func samplesKept(_ count: Int) -> Int? {
            HealthCodec.parseSyncData(batch(seq: 3, [fields(Options(samples: count))])).workouts.first?.at.count
        }
        check(samplesKept(20_000) == 20_000 && samplesKept(20_001) == 0,
              "a workout with more than 20,000 samples is kept without its curve")
    }

    // MARK: What Tether works out

    static func workingOut() {
        guard let w = run() else {
            check(false, "the made-up run reads")
            return
        }
        check(w.seconds == 250 && w.pausedSeconds == 300, "250 s moving, with a 5-minute pause")
        check(w.meanHeart == 131, "the average heart rate weighs each sample by the time it stands for (\(w.meanHeart ?? -1))")
        check(w.peakHeart == 190 && w.hasHeartSamples, "the highest heart rate")
        let zones = HeartZone.zones(maxHeart: 200)
        check(w.zoneTimes(zones) == Workout.ZoneTimes(below: 50, seconds: [50, 50, 40, 30, 20]),
              "the time in each zone (\(w.zoneTimes(zones)))")
        check(w.zoneTimes(zones).total == 240, "the sample without a heart rate isn't counted")
        check(w.pace() == 200 && w.bestPace() == 167 && w.paceStyle == .pace, "3:20 a kilometre, 2:47 at the fastest")
        check(w.speedKmh.map { abs($0 - 18) < 0.001 } == true, "18 km/h")
        check(w.splits() == [Workout.Split(number: 1, metres: 1000, seconds: 200),
                             Workout.Split(number: 2, metres: 250, seconds: 50)],
              "the first kilometre took 200 s, then 250 m took 50 s (\(w.splits()))")
        check(w.splits(every: 1609.344) == [Workout.Split(number: 1, metres: 1250, seconds: 250)],
              "in miles, one short stretch")

        let noActive = HealthCodec.parseSyncData(batch(seq: 4, [fields(Options(actives: false))])).workouts.first
        check(noActive.map { $0.at.count == 25 && $0.at[12] == 130 && $0.at[13] == 160 && $0.at.last == 270 } == true,
              "without active times, the time between samples counts up to 30 s, so a pause barely counts")

        let ride = Workout(id: "ride", kind: 11007, start: start, end: start + 600_000, distance: 5000)
        let swim = Workout(id: "swim", kind: 14001, start: start, end: start + 600_000, distance: 500)
        let yoga = Workout(id: "yoga", kind: 9002, start: start, end: start + 600_000)
        let other = Workout(id: "other", kind: 0, start: start, end: start + 600_000, distance: 800, steps: 900)
        check(ride.paceStyle == .speed && swim.paceStyle == .neither && yoga.paceStyle == .neither && other.paceStyle == .pace,
              "a ride shows its speed, a swim and yoga no pace, anything else with strides a pace")
        check(yoga.seconds == 600 && yoga.pausedSeconds == 0 && yoga.meanHeart == nil && yoga.splits().isEmpty &&
              yoga.kindName == "Yoga" && Workout.kindName(4242) == "Workout",
              "without samples or an active time, the time between start and end counts")
    }

    // MARK: Records out of the ordinary

    static func oddRecords() {
        let noId = HealthCodec.parseSyncData(batch(seq: 5, [fields(Options(uuid: nil))])).workouts.first
        check(noId?.id == "at\(start)", "a workout without a uuid goes by its start time")

        let cut = HealthCodec.parseSyncData(batch(seq: 6, [fields(Options(unknownAfterKind: true))]))
        check(cut.params.map(\.type) == [128, 131] && cut.params.allSatisfy(\.read),
              "a field Tether doesn't know ends only its record: the rest of the message still reads")
        check(cut.workoutsCut == 1 && cut.unknownFields.map(\.type) == [128] && cut.unknownFields.map(\.field) == [200],
              "the record counts as cut short, and the field is named for the log")
        check(cut.workouts.first.map { !$0.complete && $0.kind == 1002 && $0.activeMs == 250_000 && $0.steps == nil && $0.at.isEmpty } == true,
              "what came before the field is kept, nothing after it")

        let noEnd = HealthCodec.parseSyncData(batch(seq: 7, [fields(Options(end: false))]))
        check(noEnd.workouts.isEmpty && noEnd.workoutsCut == 1 && noEnd.params.first?.read == true,
              "a record without an end is left out and counts as cut short")

        let odd = HealthCodec.parseSyncData(batch(seq: 8, [fields(Options(maxHeart: 400, distance: .nan))])).workouts.first
        check(odd.map { $0.maxHeart == nil && $0.distance == nil && $0.minHeart == 90 && $0.paceStyle == .neither } == true,
              "values out of range are left out, the rest kept")

        let bad = HealthCodec.parseSyncData([0x82, 3, 0xe0, 9, 0, 128, 7, 1, 2, 3, 5, 0])
        check(bad.params.map(\.type) == [128] && bad.params.first?.read == false && bad.workouts.isEmpty,
              "a param that doesn't start like a record is unreadable")
    }

    // MARK: Keeping workouts

    static func keeping() {
        guard let w = run(), let cut = HealthCodec.parseSyncData(batch(seq: 6, [fields(Options(unknownAfterKind: true))])).workouts.first else {
            check(false, "the made-up workouts read")
            return
        }
        let store = HealthStore(fileURL: nil)
        check(store.addWorkouts([w], now: now) == 1 && store.workouts == [w] && store.workout(w.id) == w, "a workout is kept")
        let changes = store.changes
        check(store.addWorkouts([w], now: now) == 0 && store.changes == changes, "the same workout again changes nothing")

        let mending = HealthStore(fileURL: nil)
        check(mending.addWorkouts([cut], now: now) == 1 && mending.workouts.first?.complete == false,
              "a workout cut short is kept as far as it was read")
        check(mending.addWorkouts([w], now: now) == 1 && mending.workouts == [w], "the whole one replaces it when it comes")
        check(mending.addWorkouts([cut], now: now) == 0 && mending.workouts == [w], "a cut-short copy never replaces a whole one")

        var future = w
        future.start = millis(now) - 600_000
        future.end = millis(now) + 600_000
        var backwards = w
        backwards.start = w.end + 1000
        var long = w
        long.start = w.end - 49 * 3_600_000
        var old = w
        old.start = millis(now) - 401 * day
        old.end = old.start + 600_000
        check(store.workoutProblem(future, now: now) != nil && store.workoutProblem(backwards, now: now) != nil &&
              store.workoutProblem(long, now: now) != nil && store.workoutProblem(w, now: now) == nil,
              "a workout that ends after the iPhone's time, ends before it starts or lasts over 48 hours can't be kept")
        check(HealthStore(fileURL: nil).addWorkouts([future, backwards, long, old], now: now) == 0,
              "none of those is kept, nor one that ended over 400 days ago")

        var older = w
        older.id = "older"
        older.start -= day
        older.end -= day
        let ordered = HealthStore(fileURL: nil)
        check(ordered.addWorkouts([older, w], now: now) == 2 && ordered.workouts.map(\.id) == [w.id, "older"], "newest first")

        let later = now.addingTimeInterval(401 * 86_400)
        var newer = w
        newer.id = "newer"
        newer.start = millis(later) - 3_600_000
        newer.end = newer.start + 600_000
        var before = newer
        before.id = "before"
        before.start -= 2 * day
        before.end -= 2 * day
        check(ordered.addWorkouts([before, newer], now: later) == 2 && ordered.workouts.map(\.id) == ["newer", "before"],
              "workouts over 400 days old are dropped")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tether-workouts-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("health.json")
        let saved = HealthStore(fileURL: url)
        saved.addWorkouts([w], now: now)
        check(saved.save() && HealthStore(fileURL: url).workouts == [w], "workouts are saved and read back as they were")

        let mixed = dir.appendingPathComponent("mixed.json")
        let good = #"{"id":"good","kind":1001,"start":1797000000000,"end":1797000600000,"at":[10,20],"heart":[100],"metres":[20,40]}"#
        let json = #"{"version":2,"lastSync":1797000700000,"workouts":["# + good + #",{"id":"broken"}]}"#
        try? Data(json.utf8).write(to: mixed)
        let reopened = HealthStore(fileURL: mixed)
        check(!reopened.loadFailed && reopened.lastError == nil && reopened.lastSync != nil &&
              reopened.workouts.map(\.id) == ["good"], "a workout that can't be read is left out, and nothing else with it")
        check(reopened.workouts.first.map { $0.at == [10] && $0.heart == [100] && $0.metres == [20] && $0.complete } == true,
              "a kept workout's samples always line up")
    }

    // MARK: Syncing

    final class Rig {
        let clock = FakeClock(WorkoutCheckSuite.now)
        var sent: [[UInt8]] = []
        var logs: [String] = []
        let store: HealthStore
        var sync: HealthSync!

        init(store: HealthStore = HealthStore(fileURL: nil)) {
            self.store = store
            let clock = self.clock
            sync = HealthSync(store: store, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                              send: { [unowned self] in self.sent.append($0) },
                              log: { [unowned self] in self.logs.append($0) })
        }

        func acked(_ seq: Int) -> Bool {
            sent.contains([0x42, 2, 0xe0, UInt8(seq & 0xff), UInt8((seq >> 8) & 0xff), 4, 2, 1, 1])
        }
    }

    static func syncing() {
        let rig = Rig()
        rig.sync.handle(batch(seq: 0x0901, [fields()]))
        check(rig.acked(0x0901) && rig.store.workouts.count == 1 && rig.store.unreadBatchCount == 0 && rig.sync.saved.workouts == 1,
              "a workout batch is read, kept and confirmed")
        check(rig.logs.contains { $0.hasPrefix("workout from the band") && $0.hasSuffix("(running, 4 min): saved") },
              "the log says when it was and that it was saved")
        rig.clock.advance(5)
        check(rig.logs.contains { $0.hasPrefix("health sync done") && $0.contains("1 workouts") }, "the sync's summary counts it")

        let cutRig = Rig()
        cutRig.sync.handle(batch(seq: 0x0902, [fields(Options(unknownAfterKind: true))]))
        check(cutRig.acked(0x0902) && cutRig.store.unreadBatchCount == 1 && cutRig.store.workouts.first?.complete == false,
              "a workout cut short is kept as far as it was read, with a copy of the batch, and confirmed")
        check(cutRig.logs.contains { $0.hasPrefix("kept a copy of the workout batch as it came") }, "and the log says so")

        let badRig = Rig()
        badRig.sync.handle([0x82, 3, 0xe0, 0x03, 0x09, 128, 7, 1, 2, 3, 5, 0])
        check(badRig.acked(0x0903) && badRig.store.unreadBatchCount == 1,
              "a workout batch Tether can't read is kept as it came and confirmed, never just confirmed")

        let kept = HealthStore(fileURL: nil)
        kept.addUnreadBatch(batch(seq: 0x0904, [fields()]), type: 128, now: now)
        check(kept.rereadUnread(now: now) == 1 && kept.workouts.count == 1 && kept.unreadBatchCount == 0,
              "a kept workout batch is read once Tether can read it")
        let stillCut = HealthStore(fileURL: nil)
        stillCut.addUnreadBatch(batch(seq: 0x0905, [fields(Options(unknownAfterKind: true))]), type: 128, now: now)
        check(stillCut.rereadUnread(now: now) == 0 && stillCut.unreadBatchCount == 1 && stillCut.workouts.first?.complete == false,
              "one still cut short stays kept, with what could be read")
    }
}
