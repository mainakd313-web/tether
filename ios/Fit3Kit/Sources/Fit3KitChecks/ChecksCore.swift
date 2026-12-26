// Tether for iPhone. Checks for what the health store remembers and for how long (HealthStore, LocalTime), run by
// main.swift: which sleep is a day's night, the resting heart rate that comes from it, nights after their details are
// dropped, restoring a backup beside newer data, a deletion that lasts, flights, stages of split nights, readings that
// share ten minutes, files from build 41, a clock set far ahead and the copies of batches Tether couldn't read.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runCoreChecks() {
    CoreChecks.nightsAndNaps()
    CoreChecks.restingHeartRate()
    CoreChecks.daysWithoutANight()
    CoreChecks.newInstall()
    CoreChecks.stepsByNow()
    CoreChecks.oldestChange()
    CoreChecks.longMemory()
    CoreChecks.restoringBesideNewerData()
    CoreChecks.deletingLasts()
    CoreChecks.flights()
    CoreChecks.flightsAroundADeletion()
    CoreChecks.midnightTwice()
    CoreChecks.stagesOfSplitNights()
    CoreChecks.readingsTogether()
    CoreChecks.olderFiles()
    CoreChecks.damagedBackups()
    CoreChecks.clockFarAhead()
    CoreChecks.beganAhead()
    CoreChecks.unreadCopies()
    CoreChecks.partsOfASleep()
    CoreChecks.timesAhead()
    CoreChecks.shares()
    CoreChecks.beginningAfresh()
}

private enum CoreChecks {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000
    static let india = TimeZone(identifier: "Asia/Kolkata") ?? .current
    static let newYork = TimeZone(identifier: "America/New_York") ?? .current

    // MARK: A store that began from nothing

    static func beginningAfresh() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tether-afresh-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = ist("2026-12-26 09:00"), started = Int64(Date().timeIntervalSince1970 * 1000)

        for (name, content) in [("damaged", "{\"version\": 2, \"bins\": "), ("newer", "{\"version\": 99}")] {
            let url = folder.appendingPathComponent("\(name).json")
            try? Data(content.utf8).write(to: url)
            let first = store(url)
            check((first.beganAfresh ?? 0) >= started && first.lastError != nil,
                  "a \(name) health file: the store says when it began afresh, and why")
            check((store(url).beganAfresh ?? 0) >= started, "and still says so after another start before any sync")
            check((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?
                .contains { $0.hasPrefix("\(name).json.bad-") } == true, "the \(name) file itself is kept")
        }

        let new = store(folder.appendingPathComponent("new.json"))
        check(new.beganAfresh == nil, "a new install never began afresh")
        _ = new.addStepBins([steps(now - hour, 100)], now: date(now))
        let full = new.backupHealth(now: date(now))
        new.clear(now: date(now))
        check(new.beganAfresh == now, "deleting the health data counts as beginning afresh")
        check(new.restore(full, now: date(now + minute)) && new.beganAfresh == now,
              "restoring a backup doesn't forget it, because another backup may hold more")
        let another = store()
        check(another.restore(new.backupHealth(now: date(now + minute)), now: date(now + minute)) && another.beganAfresh == nil,
              "a backup doesn't carry it to another iPhone")
    }

    // MARK: Helpers

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// Unix ms of a wall-clock time in India ("2026-12-26 07:30"), which has no daylight saving.
    static func ist(_ text: String) -> Int64 { ms(text.replacingOccurrences(of: " ", with: "T") + ":00+05:30") }

    static func store(_ url: URL? = nil) -> HealthStore { HealthStore(fileURL: url, timeZone: india) }

    static func sleep(_ from: Int64, _ to: Int64, _ id: String) -> VitalRecord {
        VitalRecord(type: 16, start: from, end: to, value: nil, uuid: id)
    }

    /// Ten minutes of heart rate, all at `value`.
    static func pulse(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }

    static func steps(_ at: Int64, _ count: Int) -> StepBin {
        StepBin(start: at, count: count, walk: count, run: 0, distance: Double(count) * 0.75, calories: Double(count) * 0.25,
                duration: 60_000)
    }

    static func run(_ id: String, _ start: Int64) -> Workout {
        Workout(id: id, kind: 1002, start: start, end: start + 30 * minute, activeMs: 30 * 60_000, distance: 5_000,
                at: [10, 20], heart: [120, 130], metres: [30, 60])
    }

    /// Steady days, the last one starting at `last`: 6,400 steps, a night from 23:30 to 06:45 with a heart rate of
    /// `asleep`, and 74 at noon. `nightsOff`: days before the last whose night the band wasn't worn.
    static func steady(_ store: HealthStore, last: Int64, days: Int, now: Int64, asleep: Int = 57, nightsOff: Set<Int> = []) {
        var bins: [StepBin] = [], vitals: [VitalRecord] = []
        for back in 0..<days {
            let start = last - Int64(back) * day
            bins += (0..<8).map { steps(start + 10 * hour + Int64($0) * minute, 800) }
            vitals.append(pulse(start + 12 * hour, 74))
            guard !nightsOff.contains(back) else { continue }
            vitals += [1, 3, 5].map { pulse(start + $0 * hour, asleep) }
            vitals.append(sleep(start - 30 * minute, start + 6 * hour + 45 * minute, "night \(start)"))
        }
        store.addStepBins(bins, now: date(now))
        store.addVitals(vitals, now: date(now))
    }

    static func inFolder(_ body: (URL) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tether-core-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        body(folder)
    }

    static func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    static func uuid(_ n: Int) -> [UInt8] { le4(n) + le4(n) + le4(n) + le4(n) }

    /// One minute of steps as the band sends it, the only one in its part.
    static func stepPart(_ at: Int64, _ count: Int) -> [UInt8] {
        let t = Int(at / 1000 - HealthCodec.epoch1990)
        var part: [UInt8] = [7, 0]
        for (field, value) in [(5, t), (1, t), (2, t + 60), (3, 0), (16, count)] { part.append(UInt8(field)); part += le4(value) }
        part.append(17)
        part += f32le(Float(count) * 0.75)
        for (field, value) in [(18, 0), (19, 0), (20, 0), (21, count), (22, 60_000)] { part.append(UInt8(field)); part += le4(value) }
        return part + [23, 3]
    }

    // MARK: Nights and naps

    static func nightsAndNaps() {
        func shown(_ sleeps: (String, String)...) -> HealthStore.SleepNight? {
            let s = store()
            s.addVitals(sleeps.enumerated().map { sleep(ist($1.0), ist($1.1), "sleep \($0)") }, now: date(ist("2026-12-20 23:59")))
            return s.latestSleep()
        }
        let short = shown(("2026-12-20 04:00", "2026-12-20 06:00"), ("2026-12-20 14:00", "2026-12-20 17:00"))
        check(short?.isNight == true && short?.minutes == 120 && short?.napMinutes == 180,
              "a short night stays the night beside a longer afternoon nap")
        let nap = shown(("2026-12-20 14:00", "2026-12-20 15:00"))
        check(nap?.isNight == false && nap?.minutes == 60 && nap?.naps.isEmpty == true, "a day with only a nap has no night")
        check(shown(("2026-12-19 21:00", "2026-12-20 00:30"))?.isNight == true, "a sleep that reaches past midnight is a night")
        check(shown(("2026-12-20 08:00", "2026-12-20 15:00"))?.isNight == true, "after a night shift, the long sleep of the day is the night")
        check(shown(("2026-12-20 21:30", "2026-12-20 22:15"))?.isNight == false, "a doze in the evening is a nap")
        check(shown(("2026-12-20 06:40", "2026-12-20 09:50"))?.isNight == true, "three hours that began at dawn are the night")
        check(shown(("2026-12-20 07:30", "2026-12-20 08:30"))?.isNight == false, "an hour's doze after breakfast is a nap")
        check(shown(("2026-12-20 09:10", "2026-12-20 12:30"))?.isNight == false, "and so are three hours from ten past nine")
        let awake = shown(("2026-12-19 23:00", "2026-12-20 02:00"), ("2026-12-20 04:15", "2026-12-20 07:00"))
        check(awake?.minutes == 345 && awake?.awakeMinutes == 135 && awake?.awakenings == 1 && awake?.naps.isEmpty == true,
              "more than two hours awake in the small hours stay inside the night")

        // Thirteen steady nights, then a night with the band on the charger and an hour's nap after lunch.
        let s = store(), today = ist("2026-12-26 00:00"), now = date(today + 18 * hour)
        steady(s, last: today, days: 14, now: today + 18 * hour, nightsOff: [0])
        s.addVitals([sleep(today + 14 * hour, today + 15 * hour, "nap")], now: now)
        let brief = HealthAdvisor.brief(s, now: now)
        check(!brief.summary.contains { $0.contains("1 h") } && brief.status.items.first?.value == nil,
              "a nap isn't called last night, and doesn't count against the sleep goal")
        let habits = SleepHabits.make(s, now: now, goal: 420)
        check(habits.nights.count == 13 && habits.naps == 1 && habits.napMinutes == 60 && habits.bedtime?.spread == 0
              && habits.balance == 6 * 15, "a nap changes neither the usual bedtime nor the sleep owed")
        let doctor = DoctorReport.make(s, now: now, days: 14)
        check(doctor.sleep.count == 13 && doctor.sleepAverage == 435 && doctor.shortNights == 0 && doctor.naps == 1,
              "the doctor's report counts a day's only nap as a nap")
        let week = WeekReport.make(s, now: now, goals: HealthGoals(steps: 6_000, sleepMinutes: 420))
        check(week.days.first { $0.day == "2026-12-26" }?.sleepMinutes == nil && week.summary.averageSleep == 435,
              "the week's average night leaves a nap out")
        check(s.backupHealth(now: now).counts(calendar: calendar(india)).nights == 13, "a backup's nights don't count a nap")
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    // MARK: Resting heart rate

    static func restingHeartRate() {
        let s = store(), today = ist("2026-12-26 00:00")
        steady(s, last: today - day, days: 14, now: today - hour)
        // Still up at 00:12, with the first ten minutes of the new day measured.
        let late = date(today + 12 * minute)
        s.addVitals([pulse(today, 74)], now: late)
        let brief = HealthAdvisor.brief(s, now: late)
        check(s.heartDay("2026-12-26").resting == nil && brief.status.items.last?.value == nil && brief.alerts.isEmpty,
              "awake after midnight there's no resting heart rate yet, and no alarm")
        check(s.heartDay("2026-12-25").resting == 57, "the day before keeps its night's resting heart rate")

        let morning = date(today + 8 * hour)
        s.addVitals([sleep(today + 30 * minute, today + 7 * hour, "tonight"), pulse(today + 3 * hour, 56), pulse(today + 5 * hour, 61)],
                    now: morning)
        check(s.heartDay("2026-12-26").resting == 56 && s.restDays()["2026-12-26"]?.minutes == 390,
              "the lowest ten minutes of the night are the day's resting heart rate")
        s.addVitals([pulse(today + 15 * hour, 49)], now: date(today + 16 * hour))
        check(s.heartDay("2026-12-26").resting == 56 && s.heartDay("2026-12-26").lowest == 49,
              "a lower reading in the daytime leaves it as it was")

        func resting(_ minutes: Int64) -> Int? {
            let s = store(), start = ist("2026-12-20 01:00")
            s.addVitals([sleep(start, start + minutes * minute, "short"), pulse(start + hour, 66)], now: date(start + 10 * hour))
            return s.heartDay("2026-12-20").resting
        }
        check(resting(170) == nil && resting(180) == 66, "a night shorter than 3 hours has no resting heart rate")
    }

    static func daysWithoutANight() {
        let s = store(), today = ist("2026-12-26 00:00"), now = date(today + 14 * hour)
        steady(s, last: today, days: 15, now: today + 14 * hour, nightsOff: [0, 5])
        let brief = HealthAdvisor.brief(s, now: now)
        check(brief.alerts.isEmpty && brief.status.items.last?.value == nil && brief.normal(.restingHeart)?.typical == 57,
              "a night on the charger gives no resting heart rate from the daytime, and no alarm")
        let history = HealthAdvisor.statusHistory(s, now: now, goals: HealthGoals(steps: 6_000, sleepMinutes: 420))
        check(history.days.first { $0.day == "2026-12-21" }?.score == 100, "the history scores such a day on its steps alone")
        let week = WeekReport.make(s, now: now)
        check(week.days.first { $0.day == "2026-12-21" }?.resting == nil && week.summary.averageResting == 57,
              "the week leaves its resting heart rate out")
        let doctor = DoctorReport.make(s, now: now, days: 14)
        check(doctor.restingHighest == 57 && doctor.resting.count == 12, "and so does the doctor's report")
    }

    /// A new install: the band sends four weeks of heart rate, but no night it has handed over before.
    static func newInstall() {
        let s = store(), today = ist("2026-12-26 00:00"), now = date(today + 9 * hour)
        var readings: [VitalRecord] = []
        for back in Int64(0)..<28 {
            let start = today - back * day
            // Eight days ago the band was on the charger until four in the morning.
            for i in Int64(0)..<30 where back != 8 || i >= 18 { readings.append(pulse(start + hour + i * 10 * minute, i == 25 ? 55 : 60)) }
            readings.append(pulse(start + 30 * minute, 50))
            readings.append(pulse(start + 7 * hour, 48))
        }
        s.addVitals(readings, now: now)
        let brief = HealthAdvisor.brief(s, now: now)
        check(s.restingHeart("2026-12-20") == 55 && s.heartDay("2026-12-20").resting == 55 && brief.normal(.restingHeart)?.typical == 55,
              "without any night, the small hours give the resting heart rate and the usual range")
        check(s.restingHeart("2026-12-18") == nil, "but not from a band that wasn't worn through them")
        check(WeekReport.make(s, now: now, weeksBack: 1, firstWeekday: 2).summary.averageResting == 55, "the weekly report has it too")
        s.addVitals([sleep(today - day - hour, today - day + 6 * hour, "first night")], now: now)
        check(s.restingHeart("2026-12-25") == 50 && s.restingHeart("2026-12-20") == 55 && s.restingHeart("2026-12-26") == nil,
              "from the first night on it takes a night")
        let usual = HealthAdvisor.normals(s, now: now)
        check(usual.days[.restingHeart] == 26 && usual.days[.sleep] == 1 && usual.days[.steps] == 0,
              "each number says how many days it has to go on (\(usual.days))")
    }

    static func stepsByNow() {
        let s = store(), today = ist("2026-12-26 00:00")
        for back in Int64(0)..<10 {
            s.addStepBins((0..<20).map { steps(today - back * day + 8 * hour + Int64($0) * minute, 100) }, now: date(today + 20 * hour))
        }
        let days = ["2026-12-25", "2026-12-20", "2026-11-01"]
        check(s.steps(on: days, upTo: date(today + 8 * hour + 5 * minute)) == ["2026-12-25": 500, "2026-12-20": 500],
              "a past day's steps count to the same minute, not to the full hour")
        check(s.steps(on: days, upTo: date(today + 7 * hour)) == ["2026-12-25": 0, "2026-12-20": 0], "none before the first")
    }

    static func oldestChange() {
        let s = store(), today = ist("2026-12-26 00:00"), now = date(today + 15 * hour)
        check(s.takeOldestChange() == nil, "nothing has changed yet")
        s.addStepBins([steps(today + 14 * hour, 40), steps(today + 9 * hour, 70)], now: now)
        s.addVitals([pulse(today + 11 * hour + 3 * minute, 70), VitalRecord(type: 112, start: nil, end: today + 12 * hour, value: 97)],
                    now: now)
        check(s.takeOldestChange() == today + 9 * hour && s.takeOldestChange() == nil, "the oldest change is handed out once")
        s.addStepBins([steps(today + 9 * hour, 70)], now: now)
        s.addVitals([pulse(today + 11 * hour + 3 * minute, 70)], now: now)
        check(s.takeOldestChange() == nil, "the same data again is no change")
        s.addVitals([pulse(today + 5 * hour, 58)], now: now)
        check(s.takeOldestChange() == today + 5 * hour, "a lost transfer that comes late is one")
    }

    // MARK: How long things are kept

    static func longMemory() {
        inFolder { folder in
            let url = folder.appendingPathComponent("health.json")
            let s = store(url), today = ist("2026-12-26 00:00")
            let goals = HealthGoals(steps: 6_000, sleepMinutes: 420)
            // 45 days as they come in, one sync each evening. The night of 28 November had a quicker heart.
            var scoreThen: Int?
            for back in (0..<45).reversed() {
                let start = today - Int64(back) * day, now = start + 20 * hour
                steady(s, last: start, days: 1, now: now, asleep: back == 28 ? 61 : 57)
                if back == 27 {
                    scoreThen = HealthAdvisor.statusHistory(s, now: date(now), goals: goals).days.first { $0.day == "2026-11-28" }?.score
                }
            }
            let now = date(today + 20 * hour)
            check(s.sleepNights().count == 31 && s.restDays().count == 45 && s.restDays()["2026-11-12"]?.minutes == 435
                  && s.restDays()["2026-11-12"]?.resting == 57, "each night leaves its length and resting heart rate after 30 days")
            let scoreNow = HealthAdvisor.statusHistory(s, now: now, goals: goals).days.first { $0.day == "2026-11-28" }?.score
            check(scoreThen != nil && scoreNow == scoreThen && (scoreNow ?? 100) < 100,
                  "a past day keeps the score it had (\(scoreThen ?? -1) then, \(scoreNow ?? -1) now)")
            let old = WeekReport.make(s, now: now, weeksBack: 5, goals: goals)
            check(old.summary.nights == 7 && old.summary.averageSleep == 435 && old.summary.averageResting == 57,
                  "a week from last month still has its nights and resting heart rate")
            let edge = (1...5).map { WeekReport.make(s, now: now, weeksBack: $0, goals: goals) }
            check(edge.allSatisfy { week in week.days.allSatisfy { $0.day == "2026-11-28" || $0.resting == 57 } },
                  "no week shows a resting heart rate from a half-kept day")
            check((WeekReport.make(s, now: now, goals: goals).sleepStreak?.current ?? 0) == 45,
                  "a run of nights over the sleep goal goes on past 30 nights")

            check(s.save(), "saved")
            let again = store(url)
            check(again.restDays() == s.restDays() && again.daySummaries() == s.daySummaries(), "all of it opens again")
        }

        // 400 days later the night goes too. The band is still worn, so the days count back from now.
        let s = store(), first = ist("2025-11-01 00:00")
        steady(s, last: first, days: 1, now: first + 20 * hour)
        func wear(_ after: Int64) {
            let end = first + after * day + 20 * hour
            for back in Int64(0)...3 { s.addStepBins([steps(end - back * day, 1)], now: date(end)) }
        }
        wear(399)
        check(s.restDays()["2025-11-01"]?.minutes == 435 && s.sleepNights().isEmpty, "a night's numbers are kept 400 days")
        wear(402)
        check(s.restDays().isEmpty, "and dropped after that, like the step totals")
    }

    // MARK: Backups

    static func restoringBesideNewerData() {
        let home = store()
        steady(home, last: ist("2026-12-23 00:00"), days: 10, now: ist("2026-12-23 23:50"))
        home.addWorkouts([run("old run", ist("2026-12-20 18:00"))], now: date(ist("2026-12-23 23:50")))
        home.markSynced(date(ist("2026-12-24 00:10")), asked: date(ist("2026-12-24 00:10")), full: true)
        let backup = home.backupHealth(now: date(ist("2026-12-24 00:10")))

        // Tether deleted and installed again: it synced before the backup was restored. The band hands each night and
        // each workout over once.
        let s = store(), now = date(ist("2026-12-26 12:00"))
        steady(s, last: ist("2026-12-26 00:00"), days: 3, now: ist("2026-12-26 12:00"))
        s.addWorkouts([run("new run", ist("2026-12-25 18:00"))], now: now)
        s.markSynced(now, asked: now, full: true)
        check(s.restore(backup, now: now) && s.sleepNights().count == 13 && s.workouts.map(\.id) == ["new run", "old run"],
              "restoring keeps the nights and the run the band has handed over since")
        check(s.daySummaries().count == 13 && s.daySummaries().allSatisfy { $0.value.steps == 6_400 }, "and every day's steps")
        check(s.lastAsked == nil && s.lastFullSync == nil && s.lastSync == now, "the next sync asks for everything the band keeps")
        let once = (s.daySummaries(), s.sleepNights(), s.workouts, s.restDays(), s.heartDay("2026-12-22"))
        check(s.restore(backup, now: now) && s.daySummaries() == once.0 && s.sleepNights() == once.1 && s.workouts == once.2
              && s.restDays() == once.3 && s.heartDay("2026-12-22") == once.4, "restoring twice is the same as once")

        // The same days in both: the backup holds the old ones as minutes, the iPhone as totals, and the other way round.
        let later = store()
        steady(later, last: ist("2026-12-23 00:00"), days: 10, now: ist("2026-12-23 23:50"))
        let end = ist("2027-02-10 20:00")
        for back in Int64(0)...3 { later.addStepBins([steps(end - back * day, 1)], now: date(end)) }
        let folded = later.backupHealth(now: date(end))
        check(later.restore(backup, now: date(end)) && later.daySummary("2026-12-20").steps == 6_400
              && later.restDays()["2026-12-20"]?.minutes == 435, "a day kept as a total there and as minutes in the backup counts once")
        let empty = store()
        check(empty.restore(folded, now: date(end)) && empty.restore(backup, now: date(end))
              && empty.daySummary("2026-12-20").steps == 6_400 && empty.daySummaries() == later.daySummaries(),
              "in either order")

        // A deletion, then the backup after all: what the backup holds is wanted back, and the band may fill the gap.
        s.clear(now: now)
        check(s.restore(backup, now: now) && s.sleepNights().count == 10, "a backup brings back what was deleted after it was made")
        check(s.addStepBins([steps(ist("2026-12-25 10:00"), 500)], now: now) == 1, "and the band's days since then come in again")
    }

    static func deletingLasts() {
        inFolder { folder in
            let url = folder.appendingPathComponent("health.json"), today = ist("2026-12-26 00:00"), now = today + 15 * hour
            try? Data("{".utf8).write(to: url)
            let s = store(url)  // sets the damaged file aside
            try? Data("log".utf8).write(to: folder.appendingPathComponent("log.txt"))
            let night = sleep(today - 30 * minute, today + 6 * hour, "in the copy")
            let copy: [UInt8] = [0x82, 3, 0xe0, 1, 0, 16, 0] + le4(10) + [1] + bandSeconds(night.start ?? 0) + [2]
                + bandSeconds(night.end ?? 0) + [5, 0]
            func band(_ store: HealthStore) {  // its last four weeks, as at every full sync
                steady(store, last: today, days: 28, now: now)
                store.addFloors([FloorRecord(at: today + 11 * hour, floors: 2)], now: date(now))
                store.addWorkouts([run("run", today + 9 * hour)], now: date(now))
                store.addSleepDetail([1, 2, 3], info: SleepDetailInfo(uuid: "d", sleepId: "n", at: today - 30 * minute, bytes: 3),
                                     now: date(now))
                store.addSleepStages([SleepStageRecord(sleepId: "n", start: today, end: today + hour, kind: 1)], now: date(now))
            }
            func nothing(_ store: HealthStore) -> Bool {
                store.daySummaries().isEmpty && store.sleepNights().isEmpty && store.restDays().isEmpty && store.workouts.isEmpty
                    && store.heartRate == nil && store.sleepDetailCount == 0 && store.unreadBatchCount == 0
                    && store.backupHealth(now: date(now)).isEmpty
            }
            band(s)
            s.addUnreadBatch(copy, type: 16, now: date(now))
            check(s.save() && names(folder).contains { $0.hasPrefix("health.json.bad-") } && names(folder).contains("unread.json")
                  && names(folder).contains("sleepdetail.json"), "health data, copies and a file set aside")
            check(s.clear(now: date(now)) && nothing(s) && names(folder) == ["health.json", "log.txt"],
                  "deleting removes the copies and the files set aside too, and nothing else (\(names(folder)))")
            band(s)
            check(nothing(s), "what the band sends again of the time before stays deleted")
            let again = store(url)
            check(again.rereadUnread(now: date(now)) == 0 && nothing(again), "and after a restart")
            band(again)
            check(nothing(again) && again.lastSync == nil, "then too")
            let after = date(now + 2 * hour)
            again.addStepBins([steps(now - hour, 900), steps(now + hour, 50)], now: after)
            again.addVitals([pulse(now + hour, 72)], now: after)
            check(again.daySummary("2026-12-26").steps == 50 && again.heartRate?.value == 72, "what comes after the deletion counts")
        }

        // Deleted while the iPhone's clock was a month ahead: that may not keep out the month that follows.
        let s = store(), now = ist("2026-12-26 15:00")
        s.clear(now: date(now + 30 * day))
        s.addStepBins([steps(now - minute, 10)], now: date(now))
        s.addStepBins([steps(now + hour, 70)], now: date(now + 2 * hour))
        check(s.daySummary("2026-12-26").steps == 70, "a deletion that lies ahead of the clock counts from now")
    }

    // MARK: Time zones

    static func flights() {
        inFolder { folder in
            let url = folder.appendingPathComponent("health.json")
            let s = store(url), leaving = ist("2026-12-20 20:00")
            steady(s, last: ist("2026-12-20 00:00"), days: 14, now: leaving)
            s.addFloors([FloorRecord(at: ist("2026-12-18 00:20"), floors: 1)], now: date(leaving))
            s.markSynced(date(leaving))
            let days = s.daySummaries(), nights = s.sleepNights(), rest = s.restDays(), hours = s.hourlySteps("2026-12-20")

            // Landed in New York: 08:30 there on the 21st.
            s.timeZone = newYork
            let landed = ms("2026-12-21T14:00:00Z")
            check(s.daySummaries() == days && s.sleepNights() == nights && s.restDays() == rest,
                  "a new time zone alone moves no day and no night")
            s.addStepBins([steps(ms("2026-12-21T13:30:00Z"), 100)], now: date(landed))
            var known = s.daySummaries()
            check(known.removeValue(forKey: "2026-12-21")?.steps == 100 && known == days, "steps there count for the day there")
            check(s.sleepNights() == nights && s.restDays() == rest && s.hourlySteps("2026-12-20") == hours,
                  "the days, nights and hours at home stay where they were")
            let there = calendar(newYork).dateComponents([.hour, .minute], from: s.clockDate(ms: nights[0].start))
            check(there.hour == 23 && there.minute == 30, "a night slept from 23:30 at home still reads 23:30")
            check(s.clockDate(ms: landed) == date(landed), "a time since the landing is just that time")
            // The clocks there go forward on 14 March.
            let spring = store(), woke = ist("2027-03-14 07:15")
            spring.markSynced(date(woke + hour))
            spring.timeZone = newYork
            let read = calendar(newYork).dateComponents([.hour, .minute], from: spring.clockDate(ms: woke))
            check(read.hour == 7 && read.minute == 15,
                  "a morning at home reads right on the day the clocks change there")
            let habits = SleepHabits.make(s, now: date(landed))
            check(habits.bedtime?.typical == 690 && habits.wake?.typical == 1_125 && habits.bedtime?.spread == 0,
                  "the usual bedtime doesn't move with the flight")
            check(DoctorReport.make(s, now: date(landed), days: 14).bedtime == 690, "nor does the one in the doctor's report")

            // The first night there, 22:00 to 06:00.
            s.addVitals([sleep(ms("2026-12-22T03:00:00Z"), ms("2026-12-22T11:00:00Z"), "there"),
                         pulse(ms("2026-12-22T07:00:00Z"), 55)], now: date(ms("2026-12-22T14:00:00Z")))
            let first = s.sleepNight("2026-12-22")
            check(first?.minutes == 480 && s.heartDay("2026-12-22").resting == 55
                  && SleepHabits.make(s, now: date(ms("2026-12-22T14:00:00Z"))).nights.last?.bedtime == 600,
                  "a night there goes by the clock there")
            check(s.save(), "saved")
            let again = HealthStore(fileURL: url, timeZone: newYork)
            check(again.sleepNights() == s.sleepNights() && again.daySummaries() == s.daySummaries(), "after a restart it's the same")

            // Home again: both stretches stay as they were lived.
            s.timeZone = india
            s.addStepBins([steps(ist("2026-12-28 09:00"), 30)], now: date(ist("2026-12-28 10:00")))
            check(s.sleepNight("2026-12-22")?.minutes == 480 && s.sleepNight("2026-12-20") == nights.last
                  && s.daySummary("2026-12-21").steps == 100 && s.daySummary("2026-12-28").steps == 30, "and back home too")
        }
    }

    static func flightsAroundADeletion() {
        let s = store(), leaving = ist("2026-12-10 20:00")
        steady(s, last: ist("2026-12-10 00:00"), days: 6, now: leaving)
        s.markSynced(date(leaving))

        // A week in New York with a walk late every evening, which is the next day already in India.
        s.timeZone = newYork
        let walks = (0..<7).map { ms("2026-12-12T04:30:00Z") + Int64($0) * day }
        for at in walks { s.addStepBins([steps(at, 100)], now: date(at + hour)) }
        let there = s.daySummaries()
        check(there["2026-12-11"]?.steps == 100 && there["2026-12-17"]?.steps == 100 && there["2026-12-18"] == nil,
              "a walk late in the evening counts for that evening")
        let backup = s.backupHealth(now: date(walks[6] + 2 * hour))

        // Everything deleted there, home again, and the backup put back.
        check(s.clear(now: date(walks[6] + 9 * hour)), "deleted")
        s.timeZone = india
        s.addStepBins([steps(ist("2026-12-22 09:00"), 30)], now: date(ist("2026-12-22 10:00")))
        check(s.restore(backup, now: date(ist("2026-12-22 11:00"))), "restored")
        var back = s.daySummaries()
        check(back.removeValue(forKey: "2026-12-22")?.steps == 30 && back == there,
              "after a deletion, a flight and a restore the days abroad stay as they were lived")

        // Deleted right after landing, before the band brought anything: the hours there go by the clock there.
        let t = store()
        steady(t, last: ist("2026-12-10 00:00"), days: 6, now: leaving)
        t.markSynced(date(leaving))
        let copy = t.backupHealth(now: date(leaving))
        t.timeZone = newYork
        let evening = ms("2026-12-12T04:30:00Z")
        check(t.clear(now: date(evening + hour)) && t.restore(copy, now: date(evening + 2 * hour)), "deleted and restored")
        t.addStepBins([steps(evening, 100)], now: date(evening + 3 * hour))
        check(t.daySummary("2026-12-11").steps == 100, "a new time zone is noted before everything is deleted")
    }

    /// Dubai to New York in the afternoon: midnight passes over the ocean, and once more after landing at 19:30.
    static func midnightTwice() {
        let dubai = TimeZone(identifier: "Asia/Dubai") ?? .current, landing = ms("2026-12-11T00:30:00Z")
        let s = HealthStore(fileURL: nil, timeZone: dubai)
        let times = (-96..<96).map { (i: Int) -> Int64 in landing + Int64(i) * 30 * minute }
        for (i, at) in times.enumerated() {
            s.timeZone = at < landing ? dubai : newYork
            s.addStepBins([steps(at, i + 1)], now: date(at + minute))
            s.addVitals([pulse(at, 60 + i % 20)], now: date(at + 20 * minute))
            s.markSynced(date(at + 20 * minute))
        }
        let days = (8...13).map { (date: Int) -> String in String(format: "2026-12-%02d", date) }
        let total = days.reduce(0) { $0 + s.daySummary($1).steps }
        let wrong = days.filter { s.hourlySteps($0)?.reduce(0, +) != s.daySummary($0).steps }
        check(total == times.count * (times.count + 1) / 2 && wrong.isEmpty,
              "with midnight twice on the way, the hours of each day still add up to its steps")
        check(days.reduce(0) { $0 + s.heartDay($1).buckets.count } == times.count,
              "and each heart rate belongs to one day")

        // Awake again after three and a half hours, at 4:30 in the morning there.
        let start = ms("2026-12-11T06:00:00Z"), end = ms("2026-12-11T09:30:00Z")
        s.addVitals([sleep(start, end, "first night")], now: date(landing + 2 * day))
        check(s.sleepNight("2026-12-11")?.isNight == true && s.restingHeart("2026-12-11") != nil,
              "a short first night there is a night, not a nap")
        let nap = HealthStore(fileURL: nil, timeZone: dubai)
        nap.addStepBins([steps(landing - 30 * minute, 1)], now: date(landing))
        nap.timeZone = newYork
        nap.addVitals([sleep(start + 8 * hour, end + 8 * hour, "after breakfast")], now: date(landing + 2 * day))
        check(nap.sleepNight("2026-12-11")?.isNight == false, "and one from 9:00 to 12:30 there is a nap")
    }

    // MARK: Sleep stages

    static func stagesOfSplitNights() {
        // A night of 5 hours and a nap of an hour every day for 30 days, each with its minute-by-minute record.
        let s = store(), today = ist("2026-12-26 00:00")
        var record = 0
        func add(_ s: HealthStore, _ start: Int64, minutes: Int, to end: Int64, now: Int64) -> [UInt8] {
            record += 1
            let id = uuid(1_000 + record)
            s.addVitals([sleep(start, end, id.hex)], now: date(now))
            let message = sleepRecordMessage(minutes: Array(madeUpNight().prefix(minutes)), uuid: uuid(record), night: id, at: start)
            s.addSleepDetail(message, info: HealthCodec.parseSyncData(message).sleepDetails.first, now: date(now))
            return id
        }
        for back in (0..<30).reversed() {
            let start = today - Int64(back) * day
            _ = add(s, start - 30 * minute, minutes: 300, to: start + 4 * hour + 30 * minute, now: start + 20 * hour)
            _ = add(s, start + 14 * hour, minutes: 60, to: start + 15 * hour, now: start + 20 * hour)
        }
        check(s.sleepNights().count == 30 && s.sleepNights().allSatisfy { $0.stages != nil && $0.naps.count == 1 },
              "with a nap every day all 30 nights keep their stages (\(s.sleepNights().filter { $0.stages != nil }.count))")

        // Awake time comes from the estimate, so efficiency isn't 100% on a night with a wake-up.
        if let night = s.latestSleep(), let stages = night.stages {
            check(night.estimated && stages.awake > 0 && night.awakeMinutes == stages.awake && (night.efficiency ?? 100) < 100
                  && night.awakenings == 1, "an estimated wake-up counts as time awake (\(night.efficiency ?? -1)%)")
            check(night.wakes.first.map { $0.start > night.start && $0.end < night.end && $0.minutes >= 5 } == true,
                  "and has its time and length")
        } else {
            check(false, "an estimated night")
        }

        // The band sends the night again, ending 20 minutes earlier.
        let one = store(), start = ist("2026-12-20 00:00"), now = ist("2026-12-20 12:00")
        let id = add(one, start, minutes: 300, to: start + 5 * hour, now: now)
        check(one.latestSleep()?.blocks.last?.end == start + 5 * hour, "the stages reach the night's end")
        one.addVitals([sleep(start, start + 5 * hour - 20 * minute, id.hex)], now: date(now))
        check(one.latestSleep()?.blocks.last?.end == start + 5 * hour - 20 * minute, "a corrected night's stages follow at once")

        // A doze of 25 minutes before the night, too short for an estimate of its own.
        let doze = store()
        doze.addVitals([sleep(start, start + 25 * minute, "doze")], now: date(now))
        _ = add(doze, start + 40 * minute, minutes: 300, to: start + 5 * hour + 40 * minute, now: now)
        let night = doze.latestSleep()
        check(night?.stages != nil && night?.minutes == 325 && night?.stages.map { $0.deep + $0.light + $0.rem + $0.awake } == 325,
              "a short doze before the night leaves its stages, and they add up")
        let half = store()
        half.addVitals([sleep(start, start + 3 * hour, "no record")], now: date(now))
        _ = add(half, start + 3 * hour + 20 * minute, minutes: 300, to: start + 8 * hour + 20 * minute, now: now)
        check(half.latestSleep()?.stages == nil && half.latestSleep()?.minutes == 480,
              "with three hours of the night unrecorded there are no stages for all of it")
    }

    // MARK: Readings

    static func readingsTogether() {
        let at = ist("2026-12-20 10:00"), now = date(at + hour)
        func spot(_ value: Int, _ after: Int64) -> VitalRecord { VitalRecord(type: 10, start: at + after, end: at + after, value: value) }
        for order in [[spot(150, minute), spot(95, 7 * minute)], [spot(95, 7 * minute), spot(150, minute)]] {
            let s = store()
            for one in order { s.addVitals([one], now: now) }
            let bucket = s.heartDay("2026-12-20").buckets.first
            check(bucket?.value == 123 && bucket?.min == 95 && bucket?.max == 150 && s.heartRate?.value == 95,
                  "two readings in the same ten minutes both count, whichever comes first")
            let before = s.changes
            s.addVitals(order, now: now)
            check(s.changes == before, "sent again, they change nothing")
        }
        let s = store()
        s.addVitals([spot(48, 0), spot(66, 2 * minute), spot(60, 4 * minute)], now: now)
        check(s.heartDay("2026-12-20").lowest == 48 && s.heartDay("2026-12-20").highest == 66
              && s.heartDay("2026-12-20").average == 58, "three readings: the lowest, the highest and their average")

        // An hour measured minute by minute: the latest is its last minute, not the hour's average.
        let minutes = (0..<60).map { HeartMinute(at: at + Int64($0) * minute, average: 60 + $0, min: 59 + $0, max: 61 + $0) }
        let hourly = store()
        hourly.addVitals([VitalRecord(type: 10, start: at, end: at + hour, value: 90, min: 59, max: 120, minutes: minutes)], now: now)
        check(hourly.heartRate?.value == 119 && hourly.heartRate?.at == at + 59 * minute && hourly.heartDay("2026-12-20").buckets.count == 6,
              "the latest heart rate is the newest minute")
        hourly.addVitals([spot(77, 5 * minute)], now: now)
        check(hourly.heartDay("2026-12-20").buckets.first?.value == 65 && hourly.heartRate?.value == 119,
              "a single reading doesn't replace ten measured minutes")
    }

    // MARK: Files

    /// A health file as build 41 writes it.
    static func fileOfBuild41(_ today: Int64) -> [String: Any] {
        func reading(_ value: Int, _ at: Int64) -> [String: Any] { ["value": value, "min": value, "max": value, "at": at] }
        let workout = (try? JSONEncoder().encode(run("run", today + 9 * hour)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
        return [
            "version": 2,
            "bins": ["\(today + 10 * hour)": ["c": 120, "w": 120, "r": 0, "d": 90.0, "k": 5.0, "t": 60_000]],
            "days": ["2026-11-20": ["steps": 9_000, "distance": 7_000.0, "calories": 300.0, "active": 3_600_000, "floors": 4.0]],
            "floors": ["\(today + 11 * hour)": 2.0],
            "heart": ["\(today + 3 * hour)": reading(58, today + 3 * hour), "\(today + 12 * hour)": reading(80, today + 12 * hour)],
            "stressLog": ["\(today + 8 * hour)": ["value": 40, "at": today + 8 * hour] as [String: Any]],
            "spo2Log": ["\(today + 8 * hour)": ["value": 97, "at": today + 8 * hour] as [String: Any]],
            "heartRate": reading(80, today + 12 * hour),
            "episodes": [["id": "night", "start": today - 30 * minute, "end": today + 6 * hour + 45 * minute, "score": 81] as [String: Any]],
            "stages": [Any](), "workouts": [workout], "lastSync": today + 13 * hour, "lastAsked": today + 13 * hour,
            "lastFullSync": today - 3 * day,
        ]
    }

    static func olderFiles() {
        inFolder { folder in
            let url = folder.appendingPathComponent("health.json"), today = ist("2026-12-26 00:00")
            try? JSONSerialization.data(withJSONObject: fileOfBuild41(today)).write(to: url)
            let s = store(url)
            check(s.lastError == nil && s.daySummary("2026-12-26").steps == 120 && s.daySummary("2026-11-20").steps == 9_000
                  && s.workouts.count == 1 && s.spo2Readings(now: date(today + 14 * hour), days: 3).count == 1,
                  "a health file from build 41 opens with everything in it (\(s.lastError ?? "no error"))")
            check(s.latestSleep()?.minutes == 435 && s.latestSleep()?.score == 81 && s.heartDay("2026-12-26").resting == 58
                  && s.lastSync == date(today + 13 * hour) && s.lastAsked != nil, "its night gives the resting heart rate")
            s.addVitals([pulse(today + 13 * hour, 70)], now: date(today + 14 * hour))
            check(s.save() && store(url).heartRate?.value == 70 && store(url).latestSleep()?.minutes == 435, "and it goes on from there")
        }
    }

    static func damagedBackups() {
        let today = ist("2026-12-26 00:00"), now = date(today + 14 * hour)
        let s = store()
        steady(s, last: today, days: 3, now: today + 14 * hour)
        s.addWorkouts([run("one", today + 9 * hour), run("two", today - day + 9 * hour)], now: now)
        let good = try? TetherBackup(created: now, app: "build 42", health: s.backupHealth(now: now), profile: UserProfile(),
                                     goals: ActivityGoals(steps: 6_000, activeMinutes: 60, calories: 400), photo: nil).encoded()
        func decoded(_ change: (inout [String: Any]) -> Void) -> TetherBackup? {
            guard let good, var json = (try? JSONSerialization.jsonObject(with: good)) as? [String: Any],
                  var health = json["health"] as? [String: Any] else { return nil }
            change(&health)
            json["health"] = health
            return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? TetherBackup.decode($0, now: now) }
        }
        check(decoded { _ in }?.health.counts(calendar: calendar(india)).workouts == 2, "a whole backup is read")
        for part in ["bins", "days", "heart", "episodes", "stages", "workouts"] {
            check(decoded { $0.removeValue(forKey: part) } == nil, "a backup without its \(part) is refused")
        }
        check(decoded { health in
            var list = health["workouts"] as? [[String: Any]] ?? []
            list[0].removeValue(forKey: "start")
            health["workouts"] = list
        } == nil, "a backup with a workout that can't be read is refused, not read without it")
        check(decoded { health in
            var list = health["workouts"] as? [[String: Any]] ?? []
            list[0]["distance"] = "far"
            health["workouts"] = list
        } == nil, "nor is a workout read without its damaged distance")
        check(decoded { health in
            var list = health["workouts"] as? [[String: Any]] ?? []
            list[0].removeValue(forKey: "distance")
            health["workouts"] = list
        }?.health.counts(calendar: calendar(india)).workouts == 2, "one that never had a distance is read")
        check(decoded { health in  // as build 41 wrote it
            for part in ["restDays", "zones", "clearedBefore"] { health.removeValue(forKey: part) }
        } != nil, "a backup from build 41 is read")
    }

    // MARK: Clocks

    /// The health file couldn't be used while the date was set two months ahead: the store began from nothing "then".
    static func beganAhead() {
        inFolder { folder in
            let url = folder.appendingPathComponent("health.json"), now = ist("2026-12-26 14:00")
            let s = store(url)
            steady(s, last: ist("2026-12-26 00:00"), days: 2, now: now)
            check(s.save(), "saved")
            guard let raw = try? Data(contentsOf: url),
                  var json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else {
                return check(false, "the health file is readable")
            }
            json["startedAfresh"] = now + 60 * day
            try? JSONSerialization.data(withJSONObject: json).write(to: url)
            let again = store(url)
            check(again.beganAfresh == now + 60 * day, "read as it was written")
            again.addStepBins([steps(now - hour, 10)], now: date(now))
            check(again.beganAfresh == now, "with the right date, beginning from nothing doesn't lie ahead")
        }
    }

    static func clockFarAhead() {
        let s = store(), today = ist("2026-12-26 00:00")
        steady(s, last: today, days: 28, now: today + 14 * hour, nightsOff: [0])
        s.addFloors([FloorRecord(at: today - 10 * day + 11 * hour, floors: 3)], now: date(today + 14 * hour))
        let nights = s.sleepNights(), heart = s.heartDay("2026-12-01"), hours = s.hourlySteps("2026-12-10"), days = s.daySummaries()
        check(nights.count == 27 && heart.buckets.count == 4 && hours?[10] == 6_400, "four weeks of data")

        // The iPhone's date is set two months ahead for one sync, and the band takes its time from it. Last night's
        // sleep, recorded before that, comes in then too.
        let ahead = today + 60 * day + 15 * hour
        s.addStepBins([steps(ahead - hour, 200)], now: date(ahead))
        s.addVitals([pulse(ahead - 20 * minute, 88), sleep(today - 30 * minute, today + 6 * hour + 45 * minute, "last night"),
                     pulse(today + 3 * hour, 57)], now: date(ahead))
        check(s.sleepNights().count == 28 && s.sleepNights().dropLast() == nights[...] && s.sleepNight("2026-12-26")?.minutes == 435,
              "a date set far ahead for one sync drops no night, and last night still comes in")
        check(s.heartDay("2026-12-01") == heart && s.hourlySteps("2026-12-10") == hours, "nor any heart rate or hour")

        // The date is right again.
        let now = today + 16 * hour
        s.addStepBins([steps(today + 15 * hour, 300)], now: date(now))
        s.addVitals([pulse(today + 15 * hour + 30 * minute, 71)], now: date(now))
        check(s.daySummary("2026-12-26").steps == 6_700 && s.heartRate?.value == 71, "with the right date, new steps and readings count at once")
        s.addFloors([FloorRecord(at: today - 10 * day + 11 * hour, floors: 3)], now: date(now))
        check(s.daySummary("2026-12-16").floors == 3 && s.daySummary("2026-12-16").steps == days["2026-12-16"]?.steps,
              "what the band sends again counts once")

        // After weeks without the band, its first new days are real: the old ones age out once more follow.
        let gap = store()
        steady(gap, last: today, days: 10, now: today + 20 * hour)
        for after in Int64(40)...43 { steady(gap, last: today + after * day, days: 1, now: today + after * day + 20 * hour) }
        check(gap.sleepNights().count == 4 && gap.restDays().count == 14 && gap.daySummaries().count == 14,
              "after a long break the old nights leave their numbers, and the new ones count")
    }

    // MARK: Copies of batches Tether couldn't read

    static func unreadCopies() {
        let now = ist("2026-12-26 09:00")
        func night(_ seq: Int, _ last: UInt8 = 2) -> [UInt8] { [0x82, 3, 0xe0, UInt8(seq), 0x40, 16, 0, 0xff, 0xff, 0xff, 0x7f, 1, last] }
        let s = store()
        for seq in 0..<20 { s.addUnreadBatch(night(seq), type: 16, now: date(now)) }
        check(s.unreadBatchCount == 1, "a batch the band sends again under a new number is kept once")
        s.addUnreadBatch(night(3, 9), type: 16, now: date(now))
        check(s.unreadBatchCount == 2, "another one is kept beside it")

        // Steps, and behind them in the same message a sleep Tether can't read.
        let message: [UInt8] = [0x82, 3, 0xe0, 0x07, 0x41] + stepPart(now - hour, 90) + [16, 0, 0xff, 0xff, 0xff, 0x7f, 1, 2]
        let confirmation: [UInt8] = [0x42, 2, 0xe0, 0x07, 0x41, 4, 2, 1, 1]
        inFolder { folder in
            let url = folder.appendingPathComponent("health.json")
            let rig = CursorRig(store: store(url), now: date(now))
            rig.sync.handle(message)
            check(rig.sent.contains(confirmation) && rig.store.unreadBatchCount == 1 && rig.store.daySummary("2026-12-26").steps == 90,
                  "the steps are in, and a copy is kept for the sleep behind them")
            let later = store(url)
            check(later.rereadUnread(now: date(now)) == 0 && later.unreadBatchCount == 1, "the copy is still there after a restart")
        }
        inFolder { folder in  // a folder in the copies' place: they can't be written
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent("unread.json"), withIntermediateDirectories: true)
            let rig = CursorRig(store: store(folder.appendingPathComponent("health.json")), now: date(now))
            rig.sync.handle(message)
            check(!rig.sent.contains(confirmation) && rig.store.daySummary("2026-12-26").steps == 90,
                  "without a copy it isn't confirmed, so the band keeps it")
        }
    }

    // MARK: Parts of a sleep, for Apple Health

    static func partsOfASleep() {
        let s = store(), now = date(ist("2026-12-20 20:00"))
        s.addVitals([sleep(ist("2026-12-19 23:00"), ist("2026-12-20 02:00"), "a"), sleep(ist("2026-12-20 03:00"), ist("2026-12-20 06:00"), "b"),
                     sleep(ist("2026-12-20 14:00"), ist("2026-12-20 14:30"), "c"), sleep(ist("2026-12-20 14:45"), ist("2026-12-20 15:15"), "d")],
                    now: now)
        guard let night = s.latestSleep(), let nap = night.naps.first else {
            check(false, "a night and a nap in two parts each")
            return
        }
        let parts = s.sleepParts(from: night.start, to: night.end)
        check(parts.map(\.start) == [ist("2026-12-19 23:00"), ist("2026-12-20 03:00")] && parts.map(\.minutes) == [180, 180]
              && parts.reduce(0) { $0 + $1.minutes } == night.minutes, "a night in two parts is two stretches of sleep")
        check(s.sleepParts(from: nap.start, to: nap.end).map(\.minutes) == [30, 30] && nap.minutes == 60, "and so is a nap")
        s.addVitals([sleep(ist("2026-12-20 01:30"), ist("2026-12-20 02:30"), "e"), sleep(ist("2026-12-20 02:30"), ist("2026-12-20 02:40"), "f")],
                    now: now)
        check(s.latestSleep().map { s.sleepParts(from: $0.start, to: $0.end).map(\.minutes) } == [220, 180],
              "parts that overlap or touch are one")
    }

    /// Readings from a clock that was ahead for a while may not make every backup useless.
    static func timesAhead() {
        for ahead in [Int64(3), 45] {
            let s = store(), now = ist("2026-12-26 12:00"), later = now + ahead * day
            steady(s, last: ist("2026-12-26 00:00"), days: 5, now: now)
            s.addVitals([pulse(later, 80), sleep(later - 9 * hour, later - hour, "ahead")], now: date(later))
            s.addVitals([VitalRecord(type: HealthCodec.DataType.stress, start: later, end: later, value: 30),
                         VitalRecord(type: HealthCodec.DataType.spo2, start: later, end: later, value: 97)],
                        now: date(later))
            s.addSleepStages([SleepStageRecord(sleepId: "ahead", start: later - 9 * hour, end: later - hour,
                                               kind: HealthCodec.SleepStageKind.deep)], now: date(later))
            s.addSleepDetail([1], info: SleepDetailInfo(uuid: "d", sleepId: "ahead", at: later - 9 * hour, bytes: 1),
                             now: date(later))
            s.addStepBins([steps(later, 30)], now: date(later))
            s.addFloors([FloorRecord(at: later, floors: 1)], now: date(later))
            s.addWorkouts([run("ahead", later - hour)], now: date(later))
            s.timeZone = newYork
            s.markSynced(date(later), asked: date(later), full: true)
            let backup = TetherBackup(created: date(now), app: "build 42", health: s.backupHealth(now: date(now)),
                                      profile: UserProfile(), goals: ActivityGoals(), photo: nil)
            let read = (try? backup.encoded()).flatMap { try? TetherBackup.decode($0, now: date(now)) }
            check(read?.health.counts(calendar: calendar(india)).nights == 5, "a backup opens after the clock was \(ahead) days ahead")
        }
    }

    static func shares() {
        check(SleepInsights.percents([1, 1, 1]) == [34, 33, 33] && SleepInsights.percents([0, 0]) == [0, 0]
              && SleepInsights.percents([]) == [] && SleepInsights.percents([5, 0]) == [100, 0], "shares add up to 100")
        var wrong = 0
        for deep in stride(from: 0, through: 120, by: 7) {
            for light in stride(from: 1, through: 330, by: 13) {
                let parts = [deep, light, 83, 20], out = SleepInsights.percents(parts), whole = Double(parts.reduce(0, +))
                if out.reduce(0, +) != 100 || zip(out, parts).contains(where: { abs(Double($0) - Double($1) * 100 / whole) >= 1 }) { wrong += 1 }
            }
        }
        check(wrong == 0, "for every mix, each within a point of the exact share")
    }
}
