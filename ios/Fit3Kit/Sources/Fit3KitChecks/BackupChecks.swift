// Tether for iPhone. Checks for backups (TetherBackup), run by main.swift: a backup written and read back
// gives the same data, restoring adds to what's there, and a file that isn't a backup as Tether wrote it
// is refused as a whole. Synthetic data only: made-up days, nothing taken from a real band.
import Foundation
import Fit3Kit

func runBackupChecks() {
    let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    // Sunday 20 December 2026, 14:00 UTC.
    let today = ms("2026-12-20T00:00:00Z")
    let now = Date(timeIntervalSince1970: TimeInterval(today + 14 * hour) / 1000)
    let utc = TimeZone(identifier: "UTC")!
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc

    // Steps on three days, a heart rate reading, a night, a workout and a night's raw detail.
    let store = HealthStore(fileURL: nil, timeZone: utc)
    store.addStepBins((0..<3).map {
        StepBin(start: today - Int64($0) * day + 9 * hour, count: 500, walk: 500, run: 0, distance: 400, calories: 20,
                duration: 60_000)
    }, now: now)
    store.addVitals([
        VitalRecord(type: 10, start: today + 3 * hour, end: today + 3 * hour + 10 * minute, value: 58, min: 55, max: 61),
        VitalRecord(type: 16, start: today - 2 * hour, end: today + 6 * hour, value: nil, uuid: "night1"),
    ], now: now)
    store.addWorkouts([Workout(id: "w1", kind: 1002, start: today + 7 * hour, end: today + 7 * hour + 30 * minute,
                               distance: 5_000, steps: 4_000, at: [10, 20], heart: [120, 130], metres: [30, 60])],
                      now: now)
    store.addSleepDetail([1, 2, 3, 4], info: nil, now: now)

    var profile = UserProfile()
    profile.name = "Sam Example"
    profile.heightCm = 170
    profile.weightKg = 65
    profile.sleepGoalMinutes = 450
    let goals = ActivityGoals(steps: 8_000, activeMinutes: 60, calories: 400)
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + [UInt8](repeating: 7, count: 60))
    let backup = TetherBackup(created: now, app: "build 33", health: store.backupHealth(now: now), profile: profile,
                              goals: goals, photo: jpeg)

    let raw = try? backup.encoded()
    check(raw != nil, "a backup encodes")
    let back = raw.flatMap { try? TetherBackup.decode($0, now: now) }
    check(back?.created == now && back?.app == "build 33" && back?.goals == goals && back?.profile == profile
          && back?.photo == jpeg, "a backup reads back as it was written")
    let counts = back?.health.counts(calendar: calendar)
    check(counts?.stepDays == 3 && counts?.nights == 1 && counts?.workouts == 1 && back?.health.isEmpty == false,
          "what a backup holds: days of steps, nights and workouts")
    check(HealthStore(fileURL: nil, timeZone: utc).backupHealth(now: now).isEmpty, "an empty store gives an empty backup")

    // Restoring.
    if let back {
        let fresh = HealthStore(fileURL: nil, timeZone: utc)
        check(fresh.restore(back.health, now: now), "restoring into an empty store")
        check(fresh.daySummaries() == store.daySummaries() && fresh.sleepNights() == store.sleepNights()
              && fresh.workouts == store.workouts && fresh.heartRate == store.heartRate,
              "the restored store has the same steps, sleep, workouts and heart rate")
        check(fresh.sleepDetailCount == 1, "the night's raw detail comes back too")

        let other = HealthStore(fileURL: nil, timeZone: utc)
        other.addStepBins([StepBin(start: today - 5 * day + 9 * hour, count: 999, walk: 999, run: 0, distance: 800,
                                   calories: 40, duration: 60_000)], now: now)
        let before = other.changes
        check(other.restore(back.health, now: now) && other.daySummary("2026-12-15").steps == 999
              && other.daySummaries().filter { $0.key != "2026-12-15" } == store.daySummaries()
              && other.changes > before, "restoring adds to what was there, and counts as a change")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tether-backup-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("health.json")
        check(HealthStore(fileURL: url, timeZone: utc).restore(back.health, now: now), "restoring saves to disk")
        let reopened = HealthStore(fileURL: url, timeZone: utc)
        check(reopened.daySummaries() == store.daySummaries() && reopened.sleepDetailCount == 1
              && reopened.workouts == store.workouts, "a restored store opens again with the backup's data")
        try? FileManager.default.removeItem(at: dir)
    }

    // Refusals. Each edit starts from the good backup and breaks one thing.
    func refusal(_ data: Data?, maxBytes: Int = TetherBackup.maxBytes) -> TetherBackup.Problem? {
        guard let data else { return nil }
        do {
            _ = try TetherBackup.decode(data, now: now, maxBytes: maxBytes)
            return nil
        } catch let problem as TetherBackup.Problem {
            return problem
        } catch {
            return nil
        }
    }
    func damaged(_ data: Data?) -> Bool {
        if case .damaged = refusal(data) { return true }
        return false
    }
    func edited(_ change: (inout [String: Any]) -> Void) -> Data? {
        guard let raw, var json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return nil }
        change(&json)
        return try? JSONSerialization.data(withJSONObject: json)
    }
    func editedHealth(_ change: (inout [String: Any]) -> Void) -> Data? {
        edited { json in
            var health = json["health"] as? [String: Any] ?? [:]
            change(&health)
            json["health"] = health
        }
    }

    check(refusal(Data("hello".utf8)) == .notABackup && refusal(Data("[1, 2]".utf8)) == .notABackup
          && refusal(Data(#"{"kind": "notes", "version": 1}"#.utf8)) == .notABackup && refusal(Data()) == .notABackup,
          "a file that isn't a backup")
    check(refusal(raw, maxBytes: (raw?.count ?? 1) - 1) == .tooLarge, "a file over the size limit isn't read")
    check(refusal(edited { $0["version"] = 2 }) == .newerVersion
          && refusal(editedHealth { $0["version"] = 3 }) == .newerVersion, "a backup from a newer Tether")
    check(damaged(edited { $0["version"] = 0 }) && damaged(edited { $0.removeValue(forKey: "version") }),
          "a backup without a usable version")
    check(damaged(edited { $0["health"] = "nope" }) && damaged(edited { $0.removeValue(forKey: "goals") }),
          "a part that's missing or of the wrong kind")
    check(damaged(edited { $0["created"] = today + 14 * hour + 3 * day }), "a backup made in the future")
    check(damaged(editedHealth { $0["days"] = ["2026-13-40": ["steps": 5]] })
          && damaged(editedHealth { $0["days"] = ["2026-02-29": ["steps": 5]] }), "a day that isn't a real day")
    check(damaged(editedHealth { $0["heartRate"] = ["value": 60, "at": 9_000_000_000_000_000] })
          && damaged(editedHealth { $0["heartRate"] = ["value": 60, "at": -1] }), "a reading at an impossible time")
    check(damaged(editedHealth { $0["heartRate"] = ["value": -4, "at": today] })
          && damaged(editedHealth { $0["heartRate"] = ["value": 50_000, "at": today] }), "a reading out of range")
    func spots(_ values: [Int]) -> Data? {
        editedHealth { $0["heartRate"] = ["value": 60, "at": today, "spots": values] as [String: Any] }
    }
    check(refusal(spots([58, 62])) == nil && damaged(spots([58, -1])) && damaged(spots([58, 50_000]))
          && damaged(spots(Array(repeating: 60, count: 601))), "what a reading was averaged from is checked too")
    check(damaged(editedHealth { $0["episodes"] = [["id": "x", "start": today + hour, "end": today]] })
          && damaged(editedHealth { $0["episodes"] = [["id": "x", "start": today - 3 * day, "end": today]] }),
          "a sleep whose times are out of order or too long")
    check(damaged(editedHealth { health in
        let workouts = health["workouts"] as? [Any] ?? []
        health["workouts"] = workouts + workouts
    }), "two workouts with the same id")
    check(damaged(editedHealth { health in
        var bins = health["bins"] as? [String: Any] ?? [:]
        if let key = bins.keys.first, var bin = bins[key] as? [String: Any] {
            bin["c"] = -5
            bins[key] = bin
        }
        health["bins"] = bins
    }), "a minute with negative steps")
    check(damaged(editedHealth { health in
        var days: [String: Any] = [:]
        for back in 0..<501 {
            let date = Date(timeIntervalSince1970: TimeInterval(today - Int64(back) * day) / 1000)
            days[TetherBackup.day(date, calendar: calendar)] = ["steps": 100]
        }
        health["days"] = days
    }), "too many days")
    check(damaged(edited { $0["goals"] = ["steps": 10, "activeMinutes": 60, "calories": 400] }), "a goal out of range")
    check(damaged(edited { $0["photo"] = Data("<svg/>".utf8).base64EncodedString() })
          && damaged(edited { $0["photo"] = "!!!" }), "a picture that isn't a JPEG")
    check(damaged(edited { $0["sleepDetail"] = ["k": ["at": today, "data": "%%%"]] }), "sleep detail that can't be read")
    check(damaged(edited { $0["app"] = String(repeating: "x", count: 500) }), "text that's too long")

    let longName = edited { json in
        var profile = json["profile"] as? [String: Any] ?? [:]
        profile["name"] = String(repeating: "a", count: 500)
        profile["heightCm"] = 900
        json["profile"] = profile
    }
    let cleaned = longName.flatMap { try? TetherBackup.decode($0, now: now) }
    check(cleaned?.profile.name.count == UserProfile.nameLimit && cleaned?.profile.heightCm == 230,
          "a profile is tidied the way Tether tidies its own")
    check(edited { $0.removeValue(forKey: "photo") }.flatMap { try? TetherBackup.decode($0, now: now) }?.photo == nil,
          "a backup without a picture")

    // File names.
    check(TetherBackup.fileName(day: "2026-12-20") == "Tether backup 2026-12-20.json"
          && TetherBackup.beforeRestoringName(now, calendar: calendar)
              == "Tether backup 2026-12-20 14.00.00 before restoring.json"
          && TetherBackup.day(now, calendar: calendar) == "2026-12-20", "backup file names")
    check(TetherBackup.day(ofDailyName: "Tether backup 2026-12-20.json") == "2026-12-20"
          && TetherBackup.day(ofDailyName: "Tether backup 2026-12-20 before restoring.json") == nil
          && TetherBackup.day(ofDailyName: "Tether backup 2026-12-20 14.00.00 before restoring.json") == nil
          && TetherBackup.day(ofDailyName: "Tether backup 2026-02-30.json") == nil
          && TetherBackup.day(ofDailyName: "notes.json") == nil, "only Tether's daily backups count as daily")
    let names: [String] = Array((10...20).map { "Tether backup 2026-12-\($0).json" }.reversed())
        + ["Tether backup 2026-12-01 before restoring.json", "photo.jpg"]
    check(Set(TetherBackup.outdated(names, keep: 7, today: "2026-12-20"))
              == Set((10...13).map { "Tether backup 2026-12-\($0).json" })
          && TetherBackup.outdated(names, keep: 20, today: "2026-12-20").isEmpty,
          "only daily backups past the newest 7 are removed")
}
