// Tether for iPhone. Checks for which backups are kept, when one is due, and what a restore says, run by main.swift.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runChecksBackup() {
    BackupRules.due()
    BackupRules.dayOfBackups()
    BackupRules.installedAgain()
    BackupRules.sameInstall()
    BackupRules.beganFromNothing()
    BackupRules.whichToKeep()
    BackupRules.installedAgainTwice()
    BackupRules.names()
    BackupRules.nothingToBackUp()
    BackupRules.whatARestoreKeeps()
    BackupRules.olderBuilds()
    BackupRules.profileInABackup()
}

private enum BackupRules {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000
    static let india = TimeZone(identifier: "Asia/Kolkata") ?? .current

    // MARK: When one is due

    static func due() {
        /// Times in India on 26 December, or on the day given.
        func due(_ now: String, last: String?, tried: String? = nil, held: String?, newest: String?) -> Bool {
            func at(_ time: String) -> Int64 { ist(time.count == 5 ? "2026-12-26 " + time : time) }
            return TetherBackup.isDue(now: date(at(now)), last: last.map { date(at($0)) }, tried: tried.map { date(at($0)) },
                                      held: held.map(at), newest: newest.map(at), calendar: calendar)
        }
        check(due("09:00", last: nil, held: nil, newest: nil), "the first backup is due at once")
        check(due("00:10", last: "2026-12-25 07:20", held: "2026-12-25 07:00", newest: "2026-12-25 07:00"),
              "a new day's first backup is due")
        check(due("07:20", last: "00:10", held: "2026-12-25 07:00", newest: "07:00"),
              "one more is due once the night is in, as the day's first was made before it")
        check(!due("08:30", last: "07:20", held: "07:00", newest: "07:00")
              && !due("23:50", last: "07:20", held: "07:00", newest: "07:00"), "and then no more that day")
        check(due("08:10", last: "07:07", held: "2026-12-25 07:00", newest: "07:00"),
              "nor is a night missed that ended before the last backup but came in after it")
        check(due("18:45", last: "07:20", held: "07:00", newest: "18:30"), "a workout asks for one more too")
        check(!due("08:00", last: "07:20", held: "07:00", newest: "07:45")
              && due("08:20", last: "07:20", held: "07:00", newest: "07:45"),
              "but not within an hour of the last")
        check(!due("00:20", last: "2026-12-25 23:50", held: nil, newest: nil)
              && due("00:50", last: "2026-12-25 23:50", held: nil, newest: nil),
              "nor just past midnight")
        check(!due("09:30", last: "2026-12-25 07:20", tried: "09:00", held: nil, newest: nil)
              && due("10:00", last: "2026-12-25 07:20", tried: "09:00", held: nil, newest: nil),
              "a try that failed is made again after an hour")
        check(due("09:00", last: "2027-03-01 09:00", tried: "2027-03-01 09:00", held: nil, newest: nil),
              "a last backup from a clock that was ahead holds nothing up")
        check(due("09:00", last: "07:20", held: nil, newest: "07:00") && !due("09:00", last: "07:20", held: nil, newest: nil),
              "after a backup by build 41, which didn't note what it held, one more is due if there's a sleep or a workout")
        check(!due("09:00", last: "07:20", held: "07:00", newest: nil), "deleting the health data doesn't ask for a backup")
    }

    /// Two days and nights with a sync every 20 minutes: the day's file has the night, and the workout of the evening.
    static func dayOfBackups() {
        for overnight in [true, false] {
            let phone = Phone(store: filled(until: ist("2026-12-24 22:00"))), folder = Folder()
            var now = ist("2026-12-24 22:00"), made = 0
            phone.store.addVitals([night("2026-12-24")], now: date(now))
            phone.store.addWorkouts([run("2026-12-24")], now: date(now))
            phone.backUp(to: folder, now)
            while now < ist("2026-12-26 22:00") {
                now += 20 * minute
                let today = key(now), hour = calendar.component(.hour, from: date(now))
                // At night Tether may be asleep: opened at 7, it looks for a due backup before the sync brings the
                // night.
                guard overnight || hour >= 7 else { continue }
                if !overnight, phone.backUpIfDue(to: folder, now - minute) { made += 1 }
                if now >= ist("\(today) 07:00") { phone.store.addVitals([night(today)], now: date(now)) }
                if now >= ist("\(today) 18:30") { phone.store.addWorkouts([run(today)], now: date(now)) }
                if phone.backUpIfDue(to: folder, now) { made += 1 }
            }
            let last = folder.read("Tether backup 2026-12-26.json", now)
            let copy = HealthStore(fileURL: nil, timeZone: india)
            check(last.map { copy.restore($0.health, now: date(now)) } == true && copy.sleepNight("2026-12-26") != nil
                  && copy.workout("run 2026-12-26") != nil && folder.names.count == 3 && made == 6,
                  "the day's backup holds that day's night and workout\(overnight ? "" : ", with no syncs at night"): \(made) made")
        }
    }

    // MARK: Backups from before

    /// Tether is deleted and installed again, or it's a new iPhone, and the folder with the backups is chosen before
    /// anything is restored.
    static func installedAgain() {
        let folder = Folder(), old = Phone(store: filled(until: ist("2026-12-19 07:20")))
        old.backUp(to: folder, ist("2026-12-19 07:20"))
        for back in (0..<7).reversed() {
            let now = ist("2026-12-26 07:20") - Int64(back) * day
            old.store.addVitals([night(key(now))], now: date(now))
            old.backUp(to: folder, now)
        }
        let before = folder.names, kept = "Tether backup 2026-12-26 07.20.00 earlier.json"
        let nights = old.store.restDays().count, workouts = old.store.workouts.count
        check(before.count == 7 && nights == 67 && workouts == 9, "a week of backups, the newest with \(nights) nights")

        // The first sync brings 28 days of steps, but no night the band has handed over before.
        let new = Phone(store: HealthStore(fileURL: nil, timeZone: india)), noon = ist("2026-12-26 12:00")
        walk(new.store, days: 28, now: noon)
        check(new.backUp(to: folder, noon) && Set(folder.names) == Set(before + [kept]),
              "the first backup of a new install first copies the newest one there")
        check(counts(folder.read(kept, noon), noon)?.nights == nights
              && counts(folder.read("Tether backup 2026-12-26.json", noon), noon)?.nights == 0,
              "as the day's file has only what the new install knows")
        check(new.missing == [date(ist("2026-12-26 07:20"))], "and says when it was made, as it has more than the iPhone")

        for later in 1...9 {
            let now = ist("2026-12-26 07:20") + Int64(later) * day
            new.store.addVitals([night(key(now))], now: date(now))
            new.backUp(to: folder, now)
        }
        let now = ist("2027-01-04 12:00")
        check(folder.names.filter { TetherBackup.day(ofDailyName: $0) != nil }.count == 7
              && folder.names.count == 8 && folder.names.contains(kept), "nine days later that copy is still there, and only one")
        let earlier = folder.read(kept, now)
        check(earlier.map { new.store.restore($0.health, now: date(now)) } == true && new.store.restDays().count == nights + 9
              && new.store.workouts.count == workouts, "restoring it brings back every night and workout beside the new ones")

        // Restored first, and then the folder chosen: nothing is missing, so there's nothing to tell.
        let third = Phone(store: HealthStore(fileURL: nil, timeZone: india))
        _ = earlier.map { third.store.restore($0.health, now: date(now)) }
        folder.files["Tether backup 2027-01-04.json"] = folder.files[kept]
        check(third.backUp(to: folder, now) && folder.names.contains(kept) && third.missing.isEmpty,
              "a backup restored before the folder is chosen isn't told of")

        // Written before the band was linked: an empty store with a filled in profile.
        var profile = UserProfile()
        profile.name = "Sam Example"
        let bare = Phone(store: HealthStore(fileURL: nil, timeZone: india), profile: profile), other = Folder()
        other.files["Tether backup 2026-12-25.json"] = folder.files[kept]
        check(bare.backUp(to: other, noon)
              && other.names == ["Tether backup 2026-12-25.json", kept, "Tether backup 2026-12-26.json"].sorted(),
              "the same with only a profile on the iPhone, and with the newest backup from the day before")
    }

    static func sameInstall() {
        let folder = Folder(), phone = Phone(store: filled(until: ist("2026-12-16 07:20")))
        for back in (0..<10).reversed() {
            let now = ist("2026-12-26 07:20") - Int64(back) * day
            phone.store.addVitals([night(key(now))], now: date(now))
            phone.backUp(to: folder, now)
        }
        let seven = folder.names
        check(seven == (20...26).map { "Tether backup 2026-12-\($0).json" }, "ten ordinary days leave the newest seven, and no copies")
        phone.choose(folder, ist("2026-12-26 13:00"))
        check(folder.names == seven && phone.missing.isEmpty, "choosing the same folder again adds no copy")

        // Another folder with another install's backups in it, and then the first one again.
        let other = Folder(), another = Phone(store: filled(until: ist("2026-11-02 07:20")))
        another.backUp(to: other, ist("2026-11-02 07:20"))
        phone.choose(other, ist("2026-12-26 14:00"))
        check(other.names.count == 3 && other.names.contains("Tether backup 2026-11-02 07.20.00 earlier.json")
              && phone.missing == [date(ist("2026-11-02 07:20"))], "another folder with somebody's backups in it keeps the newest")
        phone.choose(other, ist("2026-12-26 14:30"))
        check(other.names.count == 3 && phone.missing == [date(ist("2026-11-02 07:20"))],
              "chosen again, it has no other copy, and is still told of")
        phone.choose(folder, ist("2026-12-26 15:00"))
        check(folder.names.count == 8 && folder.names.contains("Tether backup 2026-12-26 13.00.00 earlier.json")
              && phone.missing.isEmpty,
              "back in the first folder, its own last one is kept, with nothing to tell")
    }

    /// The health data is deleted, or its file can't be used, while the backups go on.
    static func beganFromNothing() {
        let folder = Folder(), phone = Phone(store: filled(until: ist("2026-12-25 07:20")))
        phone.backUp(to: folder, ist("2026-12-25 07:20"))
        phone.store.clear(now: date(ist("2026-12-25 20:00")))
        check(!phone.backUpIfDue(to: folder, ist("2026-12-25 20:30")), "deleting the health data leaves the day's backup")
        for hours in [0, 12, 36] as [Int64] {
            let now = ist("2026-12-26 08:00") + hours * hour
            walk(phone.store, days: 1, now: now)
            phone.backUp(to: folder, now)
        }
        check(folder.names == ["Tether backup 2026-12-25 07.20.00 earlier.json"]
              + (25...27).map { "Tether backup 2026-12-\($0).json" },
              "after a deletion the backup from before it is kept, once")
        check(counts(folder.read(folder.names[0], ist("2026-12-27 20:00")), ist("2026-12-27 20:00"))?.nights == 60,
              "with every night in it")

        let place = FileManager.default.temporaryDirectory.appendingPathComponent("tether-rules-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: place) }
        let url = place.appendingPathComponent("health.json"), started = Date()
        try? Data("{\"version\": 2, \"bins\": ".utf8).write(to: url)
        let damaged = HealthStore(fileURL: url, timeZone: india)
        check(TetherBackup.mustKeepEarlier(last: started.addingTimeInterval(-60), beganAfresh: damaged.beganAfresh)
              && !TetherBackup.mustKeepEarlier(last: started.addingTimeInterval(60), beganAfresh: damaged.beganAfresh),
              "the same when the health file couldn't be used, up to the next backup")
        check(!TetherBackup.mustKeepEarlier(last: started, beganAfresh: nil)
              && TetherBackup.mustKeepEarlier(last: nil, beganAfresh: nil),
              "otherwise only the first backup in a folder asks")
    }

    static func whichToKeep() {
        let now = ist("2026-12-26 12:00"), new = backup(HealthStore(fileURL: nil, timeZone: india), now)
        func file(_ time: String, _ change: (inout [String: Any]) -> Void = { _ in }) -> Data {
            edited(backup(filled(until: ist(time)), ist(time)), change)
        }
        func earlier(_ files: [String: Data], own: Date? = nil) -> TetherBackup.Earlier? {
            TetherBackup.earlier(in: Array(files.keys), than: new, own: own, beganAfresh: nil, now: date(now),
                                 calendar: calendar) { files[$0] }
        }
        let good = file("2026-12-24 07:20"), older = file("2026-12-23 07:20"), empty = edited(new) { _ in }
        let fromNewer = file("2026-12-25 07:20") { $0["version"] = 2 }, damaged = file("2026-12-25 07:20") { $0["goals"] = [:] }
        let goodName = "Tether backup 2026-12-24 07.20.00 earlier.json"

        let two = earlier(["Tether backup 2026-12-23.json": older, "Tether backup 2026-12-24.json": good, "notes.json": older])
        check(two?.copies.map(\.name) == [goodName] && two?.copies.first?.contents == good, "the newest is kept, byte for byte")
        check(earlier([:])?.copies.isEmpty == true && earlier(["photo.jpg": good])?.copies.isEmpty == true,
              "an empty folder has nothing to keep")
        check(earlier(["Tether backup 2026-12-24.json": good, goodName: good])?.copies.isEmpty == true,
              "one that's kept already isn't copied again")

        for (name, content) in [("one from a newer Tether", fromNewer), ("a damaged one", damaged)] {
            let both = earlier(["Tether backup 2026-12-25.json": content, "Tether backup 2026-12-24.json": good])
            check(both?.copies.map(\.name) == ["Tether backup 2026-12-25 earlier.json", goodName]
                  && both?.missing == [date(ist("2026-12-24 07:20"))],
                  "\(name) doesn't stand in for the newest that opens: both are kept")
        }
        let past = earlier(["Tether backup 2026-12-26.json": empty, "Tether backup 2026-12-25.json": Data("half a file".utf8),
                            "Tether backup 2026-12-24.json": good])
        check(past?.copies.map(\.name) == [goodName], "one with nothing in it, or that isn't a backup, is passed over")

        var asked: [String] = []
        let away = TetherBackup.earlier(in: [".Tether backup 2026-12-24.json.icloud"], than: new, own: nil, beganAfresh: nil,
                                        now: date(now), calendar: calendar) { asked.append($0); return nil }
        check(away == nil && asked == ["Tether backup 2026-12-24.json"],
              "one that iCloud Drive can't fetch is asked for by its own name, and nothing may be written until it's there")
    }

    /// Tether is installed again twice, without a restore in between: which backups to restore, and in what order.
    static func installedAgainTwice() {
        let folder = Folder(), first = Phone(store: filled(until: ist("2026-12-10 07:20")))
        first.backUp(to: folder, ist("2026-12-10 07:20"))
        let second = Phone(store: HealthStore(fileURL: nil, timeZone: india))
        for back in (0...4).reversed() {
            let now = ist("2026-12-15 07:20") - Int64(back) * day
            walk(second.store, days: 28, now: now)
            if back < 4 { second.store.addVitals([night(key(now))], now: date(now)) }
            second.backUp(to: folder, now)
        }
        let third = Phone(store: HealthStore(fileURL: nil, timeZone: india)), now = ist("2026-12-15 20:00")
        walk(third.store, days: 28, now: now)
        third.backUp(to: folder, now)
        let copies = ["Tether backup 2026-12-10 07.20.00 earlier.json", "Tether backup 2026-12-15 07.20.00 earlier.json"]
        check(third.missing == [date(ist("2026-12-10 07:20")), date(ist("2026-12-15 07:20"))]
              && folder.names.filter { $0.hasSuffix("earlier.json") } == copies,
              "after two new installs both earlier backups are told of, the one with the most first: \(third.missing.count)")
        for name in copies { _ = folder.read(name, now).map { third.store.restore($0.health, now: date(now)) } }
        third.choose(folder, ist("2026-12-15 20:10"))
        check(third.store.restDays().count == 64 && third.missing.isEmpty, "and with both restored nothing is missing")
    }

    // MARK: Names

    static func names() {
        let now = date(ist("2026-12-26 20:04") + 13_000), next = now.addingTimeInterval(1)
        let first = TetherBackup.beforeRestoringName(now, calendar: calendar)
        let second = TetherBackup.beforeRestoringName(next, calendar: calendar)
        check(first == "Tether backup 2026-12-26 20.04.13 before restoring.json" && second != first,
              "every restore has a copy of its own")
        check(TetherBackup.freeName(first, in: [second]) == first
              && TetherBackup.freeName(first, in: [first]) == "Tether backup 2026-12-26 20.04.13 before restoring 2.json"
              && TetherBackup.freeName(first, in: [first, "Tether backup 2026-12-26 20.04.13 before restoring 2.json"])
              == "Tether backup 2026-12-26 20.04.13 before restoring 3.json", "even in the same second")
        let earlier = TetherBackup.earlierName(now, calendar: calendar)
        check(earlier == "Tether backup 2026-12-26 20.04.13 earlier.json", "an earlier backup is named by when it was made")

        let kept = [first, second, earlier, "Tether backup 2026-12-25 earlier.json", "Tether backup 2026-12-25 before restoring.json",
                    TetherBackup.freeName(first, in: [first])]
        let days = (10...26).map { TetherBackup.fileName(day: "2026-12-\($0)") }
        check(kept.allSatisfy { TetherBackup.day(ofDailyName: $0) == nil }
              && Set(TetherBackup.outdated(kept + days, keep: 7, today: "2026-12-26")) == Set(days.prefix(10)),
              "none of them is ever removed")

        let ahead = (1...8).map { TetherBackup.fileName(day: "2027-03-0\($0)") }
        check(Set(TetherBackup.outdated(ahead + days, keep: 7, today: "2026-12-26")) == Set(days.prefix(10))
              && TetherBackup.outdated(ahead + days, keep: 7, today: "2027-03-08").count == 18,
              "a week of backups from a clock that was ahead doesn't push out today's")

        var thai = Calendar(identifier: .buddhist)
        thai.timeZone = india
        check(TetherBackup.day(now, calendar: thai) == "2026-12-26" && TetherBackup.beforeRestoringName(now, calendar: thai) == first,
              "an iPhone set to another calendar gets the same names, or its daily backups would never be cleared")
    }

    static func nothingToBackUp() {
        let now = ist("2026-12-26 12:00"), store = HealthStore(fileURL: nil, timeZone: india)
        check(backup(store, now).isEmpty, "a new install has nothing to back up")
        var profile = UserProfile()
        profile.sleepGoalMinutes = 420
        check(backup(store, now, profile: profile).isEmpty, "nor with only a sleep goal")
        profile.heightCm = 170
        check(!backup(store, now, profile: profile).isEmpty, "a profile is something")
        var pictured = backup(store, now)
        pictured.photo = Data([0xFF, 0xD8, 0xFF])
        check(!pictured.isEmpty, "a picture too")
        walk(store, days: 1, now: now)
        check(!backup(store, now).isEmpty, "and so are steps")
    }

    /// The restore dialog: what it says comes with a backup is there afterwards.
    static func whatARestoreKeeps() {
        let made = ist("2026-12-26 07:20"), full = backup(filled(until: made), made)
        for (later, days, nights, workouts, old) in [(0, 60, 60, 9, false), (29, 60, 60, 9, false), (31, 60, 60, 9, true),
                                                     (370, 31, 31, 5, true), (500, 0, 0, 0, false)] as [(Int64, Int, Int, Int, Bool)] {
            let now = made + later * day, told = full.health.counts(calendar: calendar, now: date(now))
            check(told.stepDays == days && told.nights == nights && told.workouts == workouts
                  && full.health.hasOnlyOldNights(calendar: calendar, now: date(now)) == old,
                  "a backup from \(later) days ago: \(told)")
            // On an iPhone that has synced that day.
            let store = HealthStore(fileURL: nil, timeZone: india)
            walk(store, days: 28, now: now)
            check(store.restore(full.health, now: date(now)) && store.restDays().count == nights && store.workouts.count == workouts
                  && store.daySummaries().filter { $0.key <= key(made) && $0.value.steps > 0 }.count == days
                  && store.sleepNights().isEmpty == (old || nights == 0), "and that's what a restore leaves")
        }
        check(full.health.counts(calendar: calendar).nights == 60, "without a date it counts what's in the file")
    }

    // MARK: Backups by other builds, and damaged ones

    /// Backups as builds 34 (the first that made them) and 41 wrote them: made-up data, put through their own code.
    static func olderBuilds() {
        let now = date(ms("2026-12-20T15:00:00Z")), utc = TimeZone(identifier: "UTC") ?? .current
        for (build, raw) in [(34, build34), (41, build41)] {
            guard let old = try? TetherBackup.decode(Data(raw.utf8), now: now) else {
                check(false, "a backup by build \(build) opens")
                continue
            }
            var profile = UserProfile()
            profile.name = "Sam Example"
            profile.birthYear = 1990
            profile.birthMonth = 5
            profile.birthDay = 17
            profile.heightCm = 170
            check(old.app == "build \(build)" && old.profile == profile && old.photo == nil
                  && old.goals == ActivityGoals(steps: 8_000, activeMinutes: 60, calories: 400), "a backup by build \(build) opens")
            let store = HealthStore(fileURL: nil, timeZone: utc)
            store.addVitals([VitalRecord(type: 16, start: ms("2026-12-17T22:00:00Z"), end: ms("2026-12-18T06:00:00Z"), value: nil,
                                         uuid: "here")], now: now)
            check(store.restore(old.health, now: now) && store.sleepNights().map(\.day) == ["2026-12-18", "2026-12-19", "2026-12-20"]
                  && store.daySummary("2026-12-20").steps == 230 && store.daySummary("2026-12-20").floors == 2
                  && store.daySummary("2026-10-31").steps == 900 && store.workout("run1")?.heart == [120, 130]
                  && store.heartRate?.value == 54 && store.sleepDetailCount == 1,
                  "and everything in it is restored beside what's here")
        }
    }

    /// A damaged profile refuses a backup, as anything else damaged does. The profile kept on the iPhone opens anyway.
    static func profileInABackup() {
        var profile = UserProfile()
        profile.name = "Sam Example"
        profile.birthYear = 1990
        profile.birthMonth = 5
        profile.birthDay = 17
        profile.sex = .other
        profile.heightCm = 170
        profile.weightKg = 65.5
        profile.maxHeartRate = 185
        let now = ist("2026-12-26 12:00"), whole = backup(HealthStore(fileURL: nil, timeZone: india), now, profile: profile)
        func read(_ change: (inout [String: Any]) -> Void) -> UserProfile? {
            try? TetherBackup.decode(edited(whole) { json in
                var part = json["profile"] as? [String: Any] ?? [:]
                change(&part)
                json["profile"] = part
            }, now: date(now)).profile
        }
        check(read { _ in } == profile, "a whole profile is read")
        for key in ["birthYear", "birthMonth", "birthDay", "sex", "heightCm", "weightKg", "maxHeartRate"] {
            check(read { $0.removeValue(forKey: key) } != nil, "a backup of a profile without \(key) opens")
            check(read { $0[key] = ["damaged"] } == nil, "one whose \(key) can't be read is refused")
        }
        check(read { $0["sex"] = "damaged" } == nil && read { $0["heightCm"] = "170" } == nil,
              "so is one with a value of the wrong kind")
        for key in ["name", "sleepGoalMinutes"] {
            check(read { $0.removeValue(forKey: key) } == nil && read { $0[key] = NSNull() } == nil
                  && read { $0[key] = ["damaged"] } == nil,
                  "and one without \(key), which every Tether writes")
        }
        let own = try? JSONDecoder().decode(UserProfile.self, from: Data(#"{"name": 5, "heightCm": "170", "weightKg": 65.5}"#.utf8))
        check(own?.name == "" && own?.heightCm == nil && own?.weightKg == 65.5
              && own?.sleepGoalMinutes == UserProfile.defaultSleepGoal,
              "the profile saved on the iPhone still opens with what can be read")
    }

    // MARK: The folder and the iPhone

    /// A folder in Files.
    private final class Folder {
        var files: [String: Data] = [:]
        var names: [String] { files.keys.sorted() }

        func read(_ name: String, _ now: Int64) -> TetherBackup? {
            files[name].flatMap { try? TetherBackup.decode($0, now: date(now)) }
        }
    }

    /// An iPhone with daily backups on: what BackupManager remembers and does, with a dictionary for the folder.
    private final class Phone {
        let store: HealthStore
        let profile: UserProfile
        private var last: Date?
        private var held: Int64?
        private(set) var missing: [Date] = []

        init(store: HealthStore, profile: UserProfile = UserProfile()) {
            self.store = store
            self.profile = profile
        }

        func backUpIfDue(to folder: Folder, _ now: Int64) -> Bool {
            TetherBackup.isDue(now: date(now), last: last, tried: last, held: held, newest: store.newestSleepOrWorkoutEnd,
                               calendar: calendar) && backUp(to: folder, now)
        }

        func choose(_ folder: Folder, _ now: Int64) {
            let own = last
            last = nil
            missing = []
            backUp(to: folder, now, own: own)
        }

        @discardableResult
        func backUp(to folder: Folder, _ now: Int64, own: Date? = nil) -> Bool {
            let new = BackupRules.backup(store, now, profile: profile)
            guard !new.isEmpty, let raw = try? new.encoded() else { return false }
            if TetherBackup.mustKeepEarlier(last: last, beganAfresh: store.beganAfresh) {
                guard let earlier = TetherBackup.earlier(in: folder.names, than: new, own: own ?? last, beganAfresh: store.beganAfresh,
                                                         now: date(now), calendar: calendar,
                                                         read: { folder.files[$0] }) else { return false }
                for copy in earlier.copies { folder.files[copy.name] = copy.contents }
                missing = earlier.missing
            }
            let today = TetherBackup.day(date(now), calendar: calendar)
            folder.files[TetherBackup.fileName(day: today)] = raw
            for name in TetherBackup.outdated(folder.names, keep: 7, today: today) { folder.files[name] = nil }
            last = date(now)
            held = store.newestSleepOrWorkoutEnd
            return true
        }
    }

    // MARK: Helpers

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = india
        return calendar
    }()

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// Unix ms of a wall-clock time in India ("2026-12-26 07:30"), which has no daylight saving.
    static func ist(_ text: String) -> Int64 { ms(text.replacingOccurrences(of: " ", with: "T") + ":00Z") - 5 * hour - 30 * minute }

    /// The day in India, "2026-12-26".
    static func key(_ at: Int64) -> String { TetherBackup.day(date(at), calendar: calendar) }

    /// The night from 23:00 to 7:00 on this day.
    static func night(_ day: String) -> VitalRecord {
        VitalRecord(type: 16, start: ist("\(day) 07:00") - 8 * hour, end: ist("\(day) 07:00"), value: nil, uuid: "night \(day)")
    }

    /// A run from 18:00 to 18:30 on this day.
    static func run(_ day: String) -> Workout {
        Workout(id: "run \(day)", kind: 1002, start: ist("\(day) 18:00"), end: ist("\(day) 18:30"))
    }

    /// What the band sends whenever it's asked for everything: a walk at 6 each morning.
    static func walk(_ store: HealthStore, days: Int, now: Int64) {
        store.addStepBins((0..<days).map { back in
            StepBin(start: ist("\(key(now - Int64(back) * day)) 06:00"), count: 100, walk: 100, run: 0, distance: 70, calories: 4,
                    duration: 60_000)
        }, now: date(now))
    }

    /// An iPhone that Tether has been on for 60 days: a walk and a night each day, and a run once a week.
    static func filled(until now: Int64) -> HealthStore {
        let store = HealthStore(fileURL: nil, timeZone: india)
        for back in (0..<60).reversed() {
            let then = now - Int64(back) * day, today = key(then)
            walk(store, days: 1, now: then)
            store.addVitals([night(today)], now: date(then))
            if back % 7 == 1 { store.addWorkouts([run(today)], now: date(then + 12 * hour)) }
        }
        return store
    }

    static func backup(_ store: HealthStore, _ now: Int64, profile: UserProfile = UserProfile()) -> TetherBackup {
        TetherBackup(created: date(now), app: "build 42", health: store.backupHealth(now: date(now)), profile: profile,
                     goals: ActivityGoals(steps: 8_000, activeMinutes: 60, calories: 400), photo: nil)
    }

    static func counts(_ backup: TetherBackup?, _ now: Int64) -> (stepDays: Int, nights: Int, workouts: Int)? {
        backup?.health.counts(calendar: calendar, now: date(now))
    }

    /// The bytes of a backup with something in it changed.
    static func edited(_ backup: TetherBackup, _ change: (inout [String: Any]) -> Void) -> Data {
        guard let raw = try? backup.encoded(),
              var json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return Data() }
        change(&json)
        return (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    }

    static let build34 = """
        {"profile":{"sleepGoalMinutes":480,"name":"Sam Example","birthYear":1990,"birthMonth":5,"birthDay":17,\
        "heightCm":170},"created":1797775200000,"version":1,"health":{"lastSync":1797775200000,"bins":{\
        "1797757200000":{"t":60000,"r":0,"d":84,"c":120,"k":4.8,"w":120},\
        "1797757260000":{"t":60000,"r":0,"d":77,"c":110,"k":4.4,"w":110}},"days":{\
        "2026-11-01":{"distance":630,"calories":36,"active":60000,"floors":0,"steps":900},\
        "2026-10-31":{"distance":630,"calories":36,"active":60000,"floors":0,"steps":900}},\
        "heart":{"1797735600000":{"value":54,"min":52,"max":58,"at":1797735600000}},"stressLog":{},"version":2,\
        "spo2Log":{},"heartRate":{"max":58,"min":52,"value":54,"at":1797736200000},"floors":{"1797757200000":2},\
        "stages":[],"episodes":[{"start":1797631200000,"id":"night0","end":1797656400000},\
        {"start":1797717600000,"id":"night1","end":1797746400000}],"workouts":[{"steps":4000,"at":[10,20],\
        "complete":true,"distance":5000,"metres":[30,60],"start":1797750000000,"heart":[120,130],"id":"run1",\
        "end":1797751800000,"kind":1002}]},"app":"build 34","goals":{"calories":400,"steps":8000,"activeMinutes":60},\
        "sleepDetail":{"at1797775200000":{"at":1797775200000,"data":"AQIDBA=="}},"kind":"tether-backup"}
        """

    static let build41 = """
        {"health":{"stressLog":{},"floors":{"1797757200000":2},"stages":[],"spo2Log":{},\
        "heartRate":{"at":1797736200000,"min":52,"value":54,"max":58},"episodes":[{"start":1797631200000,\
        "end":1797656400000,"id":"night0"},{"start":1797717600000,"end":1797746400000,"id":"night1"}],\
        "heart":{"1797735600000":{"at":1797735600000,"min":52,"value":54,"max":58}},"lastFullSync":1797775140000,\
        "workouts":[{"metres":[30,60],"end":1797751800000,"id":"run1","complete":true,"at":[10,20],\
        "start":1797750000000,"distance":5000,"steps":4000,"heart":[120,130],"kind":1002}],"bins":{\
        "1797757260000":{"d":77,"r":0,"t":60000,"w":110,"k":4.4,"c":110},\
        "1797757200000":{"d":84,"r":0,"t":60000,"w":120,"k":4.8,"c":120}},"version":2,"lastSync":1797775200000,\
        "lastAsked":1797775140000,"days":{\
        "2026-10-31":{"calories":36,"floors":0,"distance":630,"active":60000,"steps":900},\
        "2026-11-01":{"calories":36,"floors":0,"distance":630,"active":60000,"steps":900}}},\
        "profile":{"name":"Sam Example","birthMonth":5,"birthYear":1990,"birthDay":17,"heightCm":170,\
        "sleepGoalMinutes":480},"kind":"tether-backup","app":"build 41","version":1,\
        "sleepDetail":{"at1797775200000":{"at":1797775200000,"data":"AQIDBA=="}},"created":1797775200000,\
        "goals":{"steps":8000,"activeMinutes":60,"calories":400}}
        """
}
