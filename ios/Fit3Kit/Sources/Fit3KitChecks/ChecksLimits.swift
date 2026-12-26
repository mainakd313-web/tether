// Tether for iPhone. Checks for what one band can put into the store (HealthStore's limits), run by main.swift: a band at
// fault, or a device that passes itself off as one, must neither fill the iPhone nor make Tether too slow to start, and a
// changed backup's numbers must not close it. Made-up times and values only.
import Foundation
import Fit3Kit

func runLimitChecks() {
    LimitChecks.manySleeps()
    LimitChecks.manyReadings()
    LimitChecks.rawNights()
    LimitChecks.workoutSamples()
    LimitChecks.numbersTooLargeToAdd()
}

private enum LimitChecks {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000
    static let now = ms("2026-12-26T12:00:00Z")

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }
    static func store(_ url: URL? = nil) -> HealthStore { HealthStore(fileURL: url, timeZone: TimeZone(identifier: "UTC")) }
    static func sleep(_ from: Int64, _ to: Int64, _ id: String) -> VitalRecord {
        VitalRecord(type: 16, start: from, end: to, value: nil, uuid: id)
    }
    /// Whether a backup made of the store now would be taken back.
    static func restores(_ s: HealthStore) -> Bool {
        let backup = TetherBackup(created: date(now), app: "build 42", health: s.backupHealth(now: date(now)),
                                  profile: UserProfile(), goals: ActivityGoals(), photo: nil)
        guard let file = try? backup.encoded() else { return false }
        return (try? TetherBackup.decode(file, now: date(now))) != nil
    }
    static func parts(_ s: HealthStore) -> [HealthStore.SleepSpan] { s.sleepParts(from: now - 60 * day, to: now + day) }

    /// Four weeks cut into 3,000 sleeps of 5 minutes with 15,000 stages, then a real night.
    static func manySleeps() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tether-sleeps-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let s = store(file), first = now - 28 * day
        let starts = (0..<3_000).map { first + Int64($0) * 13 * minute }
        s.addVitals(starts.enumerated().map { sleep($1, $1 + 5 * minute, "s\($0)") }, now: date(now))
        check(parts(s).count == 1_000, "at most 1,000 sleeps are kept: \(parts(s).count)")
        check(parts(s).last?.start == starts.last, "the newest of them")

        var stages: [SleepStageRecord] = []
        for (n, start) in starts.enumerated() {
            for k in 0..<5 {
                stages.append(SleepStageRecord(sleepId: "s\(n)", start: start + Int64(k) * minute,
                                               end: start + Int64(k + 1) * minute, kind: k == 0 ? 40_001 : 40_002))
            }
        }
        check(s.addSleepStages(stages, now: date(now)), "their stages")
        check(!s.addSleepStages(Array(stages.suffix(500)), now: date(now)), "the same ones again change nothing")
        let from = now - 9 * hour, to = now - 2 * hour
        s.addVitals([sleep(from, to, "night")], now: date(now))
        s.addSleepStages([SleepStageRecord(sleepId: "night", start: from, end: from + 2 * hour, kind: 40_003),
                          SleepStageRecord(sleepId: "night", start: from + 2 * hour, end: to, kind: 40_002)], now: date(now))
        let last = s.latestSleep()
        check(last?.minutes == 420 && last?.stages?.deep == 120 && last?.stages?.light == 300,
              "last night is there beside them, with its stages: \(String(describing: last?.stages))")
        check(restores(s), "and a backup of all that can be restored")
        let saved = s.save() ? try? Data(contentsOf: file) : nil
        let stored = saved.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        check((stored?["stages"] as? [Any])?.count == 10_000,
              "at most 10,000 stages are stored: \(String(describing: (stored?["stages"] as? [Any])?.count))")

        // The band sends the night again, and has thought better of its stages.
        s.addSleepStages([SleepStageRecord(sleepId: "night", start: from, end: to, kind: 40_002)], now: date(now))
        let again = s.latestSleep()?.stages
        check(again?.light == 420 && again?.deep == 0, "sent again with others, only the new ones count: \(String(describing: again))")
    }

    static func manyReadings() {
        let s = store()
        // One a second: 27 hours of stress, and as much blood oxygen.
        func many(_ type: Int, _ value: Int) -> [VitalRecord] {
            (0..<100_500).map { VitalRecord(type: type, start: now - Int64($0) * 1000, end: now - Int64($0) * 1000, value: value) }
        }
        s.addVitals(many(19, 30) + many(112, 97), now: date(now))
        let stress = s.stressReadings(now: date(now), days: 30), oxygen = s.spo2Readings(now: date(now), days: 30)
        check(stress.count == 100_000 && oxygen.count == 100_000, "at most 100,000 readings of a kind are kept: \(stress.count)")
        check(stress.last?.at == now && oxygen.last?.at == now, "the newest of them")

        let bins = (0..<60_500).map {
            StepBin(start: now - Int64($0) * 1000, count: 1, walk: 1, run: 0, distance: 0.75, calories: 0.04, duration: 1000)
        }
        let walk = store()
        walk.addStepBins(bins, now: date(now))
        check(walk.daySummaries().values.reduce(0) { $0 + $1.steps } == 60_000, "at most 60,000 records of steps are kept")
        walk.addFloors((0..<20_500).map { FloorRecord(at: now - Int64($0) * 1000, floors: 1) }, now: date(now))
        check(walk.daySummaries().values.reduce(0.0) { $0 + $1.floors } == 20_000, "and 20,000 of floors")
        check(restores(s) && restores(walk), "backups of that many can be restored")
    }

    static func rawNights() {
        func info(_ id: String, _ at: Int64) -> SleepDetailInfo { SleepDetailInfo(uuid: id, sleepId: nil, at: at, bytes: 1) }
        let night = [UInt8](repeating: 7, count: 20_000)
        let s = store()
        for i in 0..<3 { s.addSleepDetail(night, info: info("real\(i)", now - Int64(i) * day - 4 * hour), now: date(now)) }
        check(s.addSleepDetail([UInt8](repeating: 1, count: 2 * 1024 * 1024 + 1), info: info("huge", now), now: date(now))
              && s.sleepDetailCount == 3, "a raw night of over 2 MB isn't kept, and the band may forget it")
        // Dated 100 years ahead, these would be the newest nights for 100 years.
        for i in 0..<117 { s.addSleepDetail([1], info: info("ahead\(i)", now + 36_500 * day), now: date(now - 10 * day)) }
        check((0..<3).allSatisfy { s.sleepDetail("real\($0)") == night }, "raw nights dated far ahead don't push out the real ones")
        s.addSleepDetail([1], info: info("today", now - hour), now: date(now + 22 * day))
        check((0..<3).allSatisfy { s.sleepDetail("real\($0)") == night } && s.sleepDetail("ahead0") == nil,
              "and they go when a night of the day they came would")
        let big = store()
        for i in 0..<8 { big.addSleepDetail([UInt8](repeating: 1, count: 1_500_000), info: info("n\(i)", now - Int64(i) * hour), now: date(now)) }
        check(big.sleepDetailCount == 4 && big.sleepDetail("n0") != nil && big.sleepDetail("n3") != nil,
              "all raw nights together take 8 MB at most, the newest first: \(big.sleepDetailCount)")
        check(restores(s), "a backup with raw nights can be restored")
    }

    static func workoutSamples() {
        func workout(_ n: Int, _ samples: Int) -> Workout {
            let start = now - Int64(n + 1) * 50 * hour
            let count = Array(1...samples)
            return Workout(id: "w\(n)", kind: 1001, start: start, end: start + 47 * hour, steps: 5_000, at: count.map { $0 * 8 },
                           heart: Array(repeating: 100, count: samples), metres: count)
        }
        let s = store()
        s.addWorkouts((0..<25).map { workout($0, 20_000) }, now: date(now))
        check(s.workouts.count == 25 && s.workouts.allSatisfy { $0.steps == 5_000 }, "25 very long workouts are all kept")
        check(s.workouts.filter { !$0.at.isEmpty }.map(\.id) == (0..<20).map { "w\($0)" },
              "the newest of them with their curves, up to 400,000 samples in all")
        check(restores(s), "a backup of them can be restored")
    }

    /// A backup that somebody changed: numbers so large that adding them up would close Tether at every sync.
    static func numbersTooLargeToAdd() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tether-limits-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("health.json"), bucket = now - 3 * hour
        let s = store(url)
        s.addVitals([VitalRecord(type: 10, start: bucket, end: bucket, value: 60)], now: date(now))
        guard s.save(), let data = try? Data(contentsOf: url),
              var file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var heart = file["heart"] as? [String: Any], var reading = heart["\(bucket)"] as? [String: Any] else {
            check(false, "the store's file can be read and changed")
            return
        }
        reading["spots"] = [Int.max, 1]
        heart["\(bucket)"] = reading
        file["heart"] = heart
        try? JSONSerialization.data(withJSONObject: file).write(to: url)
        let changed = store(url)
        changed.addVitals([VitalRecord(type: 10, start: bucket + 2 * minute, end: bucket + 2 * minute, value: 80)], now: date(now))
        check(changed.heartRates(from: bucket, to: bucket + 1).map(\.value) == [80],
              "readings no heart can have don't count beside a new one: \(changed.heartRates(from: bucket, to: bucket + 1))")
    }
}
