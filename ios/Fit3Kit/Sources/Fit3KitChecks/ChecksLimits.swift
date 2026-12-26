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
    LimitChecks.oneDayGoesWrong()
    LimitChecks.foldedDay()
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
        // On 28 days, from noon on the first to the afternoon of the last.
        check(parts(s).count == 28 * 32, "at most 32 sleeps a day are kept: \(parts(s).count)")
        check(parts(s).first?.start == starts.first, "those that came first")

        var stages: [SleepStageRecord] = []
        for (n, start) in starts.enumerated() {
            for k in 0..<5 {
                stages.append(SleepStageRecord(sleepId: "s\(n)", start: start + Int64(k) * minute,
                                               end: start + Int64(k + 1) * minute, kind: k == 0 ? 40_001 : 40_002))
            }
        }
        check(s.addSleepStages(stages, now: date(now)), "their stages")
        check(!s.addSleepStages(stages, now: date(now)), "the same ones again change nothing")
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
        let ends = (stored?["stages"] as? [[String: Any]] ?? []).compactMap { ($0["end"] as? NSNumber)?.int64Value }
        let perDay = Dictionary(grouping: ends) { $0 / day }.mapValues(\.count)
        check(perDay.count == 29 && perDay.values.max() == 320 && perDay[to / day] == 2,
              "at most 320 stages a day are stored: \(perDay.values.sorted())")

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
        check(stress.count == 2 * 800 && oxygen.count == 2 * 800, "at most 800 readings of a kind a day are kept: \(stress.count)")
        check(stress.last?.at == now && oxygen.last?.at == now, "those that came first")

        let bins = (0..<60_500).map {
            StepBin(start: now - Int64($0) * 1000, count: 1, walk: 1, run: 0, distance: 0.75, calories: 0.04, duration: 1000)
        }
        let walk = store()
        walk.addStepBins(bins, now: date(now))
        check(walk.daySummaries().values.map(\.steps) == [1_900, 1_900], "at most 1,900 records of steps a day are kept")
        walk.addFloors((0..<20_500).map { FloorRecord(at: now - Int64($0) * 1000, floors: 1) }, now: date(now))
        check(walk.daySummaries()["2026-12-26"]?.floors == 600, "and 600 of floors")
        check(restores(s) && restores(walk), "backups of that many can be restored")
    }

    static func rawNights() {
        func info(_ id: String, _ at: Int64) -> SleepDetailInfo { SleepDetailInfo(uuid: id, sleepId: nil, at: at, bytes: 1) }
        let night = [UInt8](repeating: 7, count: 20_000)
        let s = store()
        for i in 0..<3 { s.addSleepDetail(night, info: info("real\(i)", now - Int64(i) * day - 4 * hour), now: date(now)) }
        check(s.addSleepDetail([UInt8](repeating: 1, count: 1_500_001), info: info("huge", now), now: date(now))
              && s.sleepDetailCount == 3, "a raw night of over 1.5 MB isn't kept, and the band may forget it")
        // Dated ahead, these would be the newest nights for years.
        for i in 0..<130 { s.addSleepDetail([1], info: info("ahead\(i)", now + Int64(300 + i) * day), now: date(now)) }
        check(s.sleepDetailCount == 120 && (0..<3).allSatisfy { s.sleepDetail("real\($0)") == night },
              "raw nights dated far ahead don't push out the real ones: \(s.sleepDetailCount)")
        for i in 0..<117 { s.addSleepDetail([2], info: info("part\(i)", now - Int64(i) * 6 * hour), now: date(now)) }
        check(s.sleepDetailCount == 120 && s.sleepDetail("ahead0") == nil && s.sleepDetail("part116") != nil
              && (0..<3).allSatisfy { s.sleepDetail("real\($0)") == night }, "and give way to those that come later")
        // The iPhone's date was 40 days behind when this night came.
        let behind = store()
        behind.addSleepDetail(night, info: info("last night", now - 4 * hour), now: date(now - 40 * day))
        behind.addSleepDetail(night, info: info("the next", now + 20 * hour), now: date(now + day))
        check(behind.sleepDetail("last night") == night, "a raw night that came while the iPhone's date was behind stays")
        let big = store()
        func add(_ id: String, _ at: Int64) {
            big.addSleepDetail([UInt8](repeating: 1, count: 1_500_000), info: info(id, at), now: date(now))
        }
        for i in 0..<8 { add("n\(i)", now - Int64(i) * day) }
        check(big.sleepDetailCount == 4 && big.sleepDetail("n0") != nil && big.sleepDetail("n3") != nil,
              "all raw nights together take 8 MB at most, the newest first: \(big.sleepDetailCount)")
        for i in 0..<8 { add("m\(i)", now - Int64(i) * hour) }
        check(big.sleepDetailCount == 4 && big.sleepDetail("n3") != nil, "and a day has room for only one that large")
        check(restores(s) && restores(big), "a backup with raw nights can be restored")
    }

    static func workoutSamples() {
        func workout(_ id: String, _ start: Int64, hours: Int64, _ samples: Int) -> Workout {
            let count = Array(1...samples)
            return Workout(id: id, kind: 1001, start: start, end: start + hours * hour, steps: 5_000, at: count.map { $0 * 8 },
                           heart: Array(repeating: 100, count: samples), metres: count)
        }
        func curves(_ s: HealthStore) -> [String] { s.workouts.filter { !$0.at.isEmpty }.map(\.id) }
        let s = store()
        s.addWorkouts((0..<25).map { workout("w\($0)", now - Int64($0 + 1) * 50 * hour, hours: 47, 20_000) }, now: date(now))
        check(s.workouts.count == 25 && s.workouts.allSatisfy { $0.steps == 5_000 }, "25 very long workouts are all kept")
        check(curves(s) == (0..<20).map { "w\($0)" }, "the newest of them with their curves, up to 400,000 samples in all")
        check(restores(s), "a backup of them can be restored")

        let busy = store()
        busy.addWorkouts((0..<4).map { workout("today \($0)", now - Int64($0 + 1) * 2 * hour, hours: 1, 15_000) }
                         + [workout("yesterday", now - day, hours: 1, 15_000)], now: date(now))
        check(curves(busy) == ["today 0", "today 1", "yesterday"], "a day has room for 40,000 samples: \(curves(busy))")
        check(busy.workouts.count == 5 && busy.workouts.allSatisfy { $0.steps == 5_000 },
              "its older workouts keep their numbers")
    }

    /// Everything the band can send, far too often, all of it from today: the real days before stay as they were.
    static func oneDayGoesWrong() {
        let s = store(), raw = [UInt8](repeating: 7, count: 20_000)
        for back in (1...14).reversed() {
            let then = now - Int64(back) * day
            s.addStepBins((0..<90).map { minutes in
                StepBin(start: then + Int64(minutes) * minute, count: 100, walk: 100, run: 0, distance: 75, calories: 4, duration: 60_000)
            }, now: date(then + 6 * hour))
            s.addFloors([FloorRecord(at: then + hour, floors: 3)], now: date(then + 6 * hour))
            s.addVitals([sleep(then - 13 * hour, then - 5 * hour, "night \(back)"),
                         VitalRecord(type: 19, start: then, end: then, value: 30),
                         VitalRecord(type: 112, start: then, end: then, value: 97)], now: date(then + 6 * hour))
            s.addSleepStages([SleepStageRecord(sleepId: "night \(back)", start: then - 13 * hour, end: then - 5 * hour, kind: 40_002)],
                             now: date(then + 6 * hour))
            s.addSleepDetail(raw, info: SleepDetailInfo(uuid: "raw \(back)", sleepId: "night \(back)", at: then - 5 * hour, bytes: 1),
                             now: date(then + 6 * hour))
            s.addWorkouts([Workout(id: "run \(back)", kind: 1002, start: then, end: then + hour, steps: 5_000, at: [10_000, 20_000],
                                   heart: [120, 130], metres: [20, 40])], now: date(then + 6 * hour))
        }
        func pasts() -> String {
            let days = s.daySummaries().filter { $0.key < "2026-12-26" }.sorted { $0.key < $1.key }
            let nights = s.sleepNights().filter { $0.end < now - 12 * hour }
            let readings = [s.stressReadings(now: date(now), days: 30), s.spo2Readings(now: date(now), days: 30)]
                .map { $0.filter { $0.at < now - 12 * hour } }
            let details = (1...14).filter { s.sleepDetail("raw \($0)") == raw }.count
            return "\(days) \(nights) \(readings) \(s.workouts.filter { $0.id.hasPrefix("run") }) \(details)"
        }
        let before = pasts()
        check(before.hasSuffix(" 14") && s.workouts.count == 14 && s.sleepNights().count == 14, "14 ordinary days")

        let list = (0..<65_000).map { Int64($0) }
        s.addStepBins(list.map { StepBin(start: now - $0 * 600, count: 1_000, walk: 1_000, run: 0, distance: 750, calories: 40,
                                         duration: 60_000) }, now: date(now))
        s.addFloors(list.map { FloorRecord(at: now - $0 * 600, floors: 500) }, now: date(now))
        s.addVitals(list.map { VitalRecord(type: 19, start: now - $0 * 600, end: now - $0 * 600, value: 90) }
                    + list.map { VitalRecord(type: 112, start: now - $0 * 600, end: now - $0 * 600, value: 60) }, now: date(now))
        s.addVitals(list.prefix(1_100).map { sleep(now - 6 * hour + $0 * 15_000, now - 6 * hour + $0 * 15_000 + 10_000, "x\($0)") },
                    now: date(now))
        s.addSleepStages(list.prefix(12_000).map {
            SleepStageRecord(sleepId: "x\($0 % 1_100)", start: now - 6 * hour + $0 * 1_000, end: now - 6 * hour + $0 * 1_000 + 900, kind: 40_003)
        }, now: date(now))
        for i in 0..<7 {
            s.addSleepDetail([UInt8](repeating: 1, count: 1_400_000),
                             info: SleepDetailInfo(uuid: "y\(i)", sleepId: nil, at: now - Int64(i) * hour, bytes: 1), now: date(now))
        }
        s.addWorkouts(list.prefix(1_100).map {
            let samples = Array(repeating: 5, count: $0 < 30 ? 30_000 : 1)
            return Workout(id: "z\($0)", kind: 1001, start: now - 6 * hour + $0 * 1_000, end: now - 5 * hour + $0 * 1_000, at: samples,
                           heart: samples, metres: samples)
        }, now: date(now))
        check(pasts() == before, "a flood of everything on one day leaves the 14 days before it as they were")
        check(s.workouts.count == 14 + 48 && s.daySummaries()["2026-12-26"]?.steps == 1_900_000 && restores(s),
              "that day has only so much of it, and a backup can still be restored")
    }

    /// The day is folded into a total a month later, which is no more than a backup may have.
    static func foldedDay() {
        let s = store(), then = now - 40 * day
        s.addStepBins((0..<1_900).map { StepBin(start: then + Int64($0) * 10_000, count: 1_000, walk: 1_000, run: 0, distance: 100_000,
                                                calories: 10_000, duration: 60_000) }, now: date(then + 8 * hour))
        s.addFloors((0..<600).map { FloorRecord(at: then + Int64($0) * 10_000, floors: 500) }, now: date(then + 8 * hour))
        s.addVitals([now - 26 * hour, now].map { VitalRecord(type: 10, start: $0, end: $0, value: 60) }, now: date(now))
        let total = s.daySummaries()["2026-11-16"]
        check(total?.steps == 1_900_000 && total?.floors == 100_000, "a day of odd values has a total that fits: \(total?.floors ?? 0)")
        check(restores(s), "and a backup with it can be restored")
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
