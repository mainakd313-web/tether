// Tether for iPhone. Checks for what Today and the health screens show, run by main.swift: the average of a week's
// steps, what a day's sleep is called, what a night leaves out when nothing tells it and why, each sleep stage's share,
// the days and nights each number has to go on, from when on the pace of the day counts, the days a chart of readings
// spans, and the words after a sync.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runChecksToday() {
    TodayChecks.averages()
    TodayChecks.sleepNames()
    TodayChecks.nightsWithoutARecord()
    TodayChecks.stageShares()
    TodayChecks.nightInTwoParts()
    TodayChecks.chartSpans()
    TodayChecks.ownCounts()
    TodayChecks.paceOfTheDay()
    TodayChecks.wordsAfterASync()
}

private enum TodayChecks {
    typealias Kind = HealthCodec.SleepStageKind

    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000

    // MARK: Helpers

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// Unix ms of a wall-clock time in India ("2026-12-26 07:30"), which has no daylight saving.
    static func ist(_ text: String) -> Int64 { ms(text.replacingOccurrences(of: " ", with: "T") + ":00+05:30") }

    static func store(_ url: URL? = nil) -> HealthStore {
        HealthStore(fileURL: url, timeZone: TimeZone(identifier: "Asia/Kolkata"))
    }

    static func sleep(_ from: Int64, _ to: Int64, _ id: String) -> VitalRecord {
        VitalRecord(type: 16, start: from, end: to, value: nil, uuid: id)
    }

    /// Ten minutes of heart rate, all at `value`.
    static func pulse(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }

    /// One minute of steps, at most 1,000: more is refused as impossible.
    static func steps(_ at: Int64, _ count: Int) -> StepBin {
        StepBin(start: at, count: count, walk: count, run: 0, distance: Double(count) * 0.75,
                calories: Double(count) * 0.25, duration: 60_000)
    }

    /// A walk of that many minutes from `at`, 1,000 steps each.
    static func walk(_ at: Int64, _ minutes: Int64) -> [StepBin] {
        (0..<minutes).map { steps(at + $0 * minute, 1_000) }
    }

    /// The day's sleep once the band has sent these parts of it, without its minute-by-minute record.
    static func slept(_ parts: (String, String)...) -> HealthStore.SleepNight? {
        let s = store(), now = date(ist("2026-12-26 20:00"))
        s.addVitals(parts.enumerated().map { sleep(ist($1.0), ist($1.1), "part \($0)") }, now: now)
        return s.latestSleep()
    }

    /// Five hours of sleep from `start` with the minute-by-minute record, so Tether estimates the stages.
    static func recorded(_ start: Int64) -> HealthStore {
        let s = store(), now = date(ist("2026-12-26 20:00")), id = [UInt8](repeating: 0x5a, count: 16)
        s.addVitals([sleep(start, start + 300 * minute, id.hex)], now: now)
        let message = sleepRecordMessage(minutes: madeUpNight(), uuid: [UInt8](repeating: 0x77, count: 16), night: id,
                                         at: start)
        s.addSleepDetail(message, info: HealthCodec.parseSyncData(message).sleepDetails.first, now: now)
        return s
    }

    /// A night from 23:00 with the band's own stages, each up to that many minutes after 23:00.
    static func measured(_ ends: [(Int64, Int)]) -> HealthStore.SleepNight? { measuredStore(ends).latestSleep() }

    /// The same night in a store, for what reads the store itself.
    static func measuredStore(_ ends: [(Int64, Int)]) -> HealthStore {
        let s = store(), now = date(ist("2026-12-26 20:00")), start = ist("2026-12-25 23:00")
        s.addVitals([sleep(start, start + (ends.last?.0 ?? 0) * minute, "own")], now: now)
        var from: Int64 = 0
        s.addSleepStages(ends.map { end, kind in
            defer { from = end }
            return SleepStageRecord(sleepId: "own", start: start + from * minute, end: start + end * minute, kind: kind)
        }, now: now)
        return s
    }

    /// 7 hours asleep, 71 minutes of them deep and 76 REM, then half an hour awake.
    static let wholeNight: [(Int64, Int)] = [(200, Kind.light), (271, Kind.deep), (347, Kind.rem), (420, Kind.light),
                                             (450, Kind.awake)]

    // MARK: Steps

    static func averages() {
        // 8,000 steps on each of six days, and 200 so far at 9 on Saturday morning.
        let now = ist("2026-12-26 09:00"), s = store()
        s.addStepBins((1...6).flatMap { walk(now - $0 * day, 8) } + [steps(now - hour, 200)], now: date(now))
        func average(_ count: Int) -> Int? {
            HealthRules.averageSteps(s.recentDays(now: date(now), count: count).map { $0.hasData ? $0.steps : nil })
        }
        check(average(7) == 8_000 && average(30) == 8_000, "the daily average of steps leaves the unfinished today out")
        check(WeekReport.make(s, now: date(now), firstWeekday: 1).summary.averageSteps == average(7),
              "and is the weekly report's over the same days")
        check(HealthRules.averageSteps([4_000, nil, 7_000, 100]) == 5_500,
              "a day without data doesn't pull the average down")
        check(HealthRules.averageSteps([nil, nil, 100]) == 100, "on the first day with the band, today is the average")
        check(HealthRules.averageSteps([3_000, nil]) == 3_000 && HealthRules.averageSteps([nil, nil]) == nil
              && HealthRules.averageSteps([]) == nil, "nothing counted today or ever")
    }

    static func ownCounts() {
        // Nine days of steps, and the band worn to bed on the last three nights.
        let today = ist("2026-12-26 00:00"), now = today + 20 * hour, s = store()
        let walks = (1...9).flatMap { (back: Int64) -> [StepBin] in walk(today - back * day + 10 * hour, 5) }
        let nights = (1...3).flatMap { (back: Int64) -> [VitalRecord] in
            let midnight = today - back * day
            return [sleep(midnight - hour, midnight + 6 * hour, "night \(back)"), pulse(midnight + 3 * hour, 55)]
        }
        s.addStepBins(walks, now: date(now))
        s.addVitals(nights, now: date(now))
        let usual = HealthAdvisor.normals(s, now: date(now))
        check(usual.days[.steps] == 9 && usual.days[.sleep] == 3 && usual.days[.restingHeart] == 3,
              "each number counts its own days and nights: \(usual.days)")
        check(usual.normals.map(\.metric) == [.steps],
              "so steps have a usual while sleep and heart rate wait for more nights")
    }

    static func paceOfTheDay() {
        // 30 steps to the bathroom on most nights but not last night, and a walk of 3,000 at 10.
        let today = ist("2026-12-26 00:00"), s = store()
        let bins = (1...14).flatMap { (back: Int64) -> [StepBin] in
            let midnight = today - back * day
            return [steps(midnight + 3 * hour, 30)] + walk(midnight + 10 * hour, 3)
        }
        s.addStepBins(bins, now: date(today))
        func usualByNow(at time: Int64) -> Double? {
            s.markSynced(date(today + time))
            let normal = HealthAdvisor.normals(s, now: date(today + time)).normals.first { $0.metric == .steps }
            check(normal != nil, "two weeks of steps have a usual")
            return normal.flatMap { HealthRules.usualByNow($0) }
        }
        check(usualByNow(at: 7 * hour + 30 * minute) == nil,
              "30 usual steps by half past seven say nothing about your pace")
        check(usualByNow(at: 11 * hour) == 3_030, "after the usual walk they do")
    }

    // MARK: Sleep

    static func sleepNames() {
        func title(_ day: String, night: Bool, on today: String, _ date: String = "Thu 24 Dec") -> String {
            HealthRules.sleepTitle(day: day, isNight: night, today: today, date: date)
        }
        check(title("2026-12-26", night: true, on: "2026-12-26") == "Last night"
              && title("2026-12-24", night: true, on: "2026-12-26") == "Thu 24 Dec",
              "only the night that ended today is last night; an older one has its date")
        check(title("2026-12-26", night: false, on: "2026-12-26") == "Nap today"
              && title("2026-12-25", night: false, on: "2026-12-26") == "Nap yesterday"
              && title("2026-12-24", night: false, on: "2026-12-26") == "Nap on Thu 24 Dec",
              "a nap is never called a night")
        check(title("2026-02-28", night: false, on: "2026-03-01") == "Nap yesterday"
              && title("2028-02-28", night: false, on: "2028-03-01", "Mon 28 Feb") == "Nap on Mon 28 Feb"
              && title("2026-12-31", night: false, on: "2027-01-01") == "Nap yesterday",
              "yesterday across months and years")
        check(HealthRules.nightName(day: "2026-12-26", today: "2026-12-26") == "Last night"
              && HealthRules.nightName(day: "2026-12-25", today: "2026-12-26") == "This night",
              "the newest night kept isn't last night when it's older")

        // A night, then a day with the band on the charger until an hour's nap after lunch.
        let now = date(ist("2026-12-26 20:00")), s = store()
        s.addVitals([sleep(ist("2026-12-24 23:00"), ist("2026-12-25 06:30"), "night"),
                     sleep(ist("2026-12-26 14:00"), ist("2026-12-26 15:00"), "nap")], now: now)
        let names = s.sleepNights().map { title($0.day, night: $0.isNight, on: s.dayKey(now), "Fri 25 Dec") }
        check(names == ["Fri 25 Dec", "Nap today"], "a day without a night shows its nap as a nap: \(names)")
    }

    static func nightsWithoutARecord() {
        let missing = "the band's minute-by-minute record of it is missing or has too few readings."
        guard let whole = slept(("2026-12-25 23:30", "2026-12-26 06:30")),
              let split = slept(("2026-12-25 23:30", "2026-12-26 03:00"), ("2026-12-26 03:40", "2026-12-26 06:30")),
              let nap = slept(("2026-12-26 14:00", "2026-12-26 15:00")),
              let estimated = recorded(ist("2026-12-25 23:30")).latestSleep(), let own = measured(wholeNight) else {
            check(false, "the made-up nights are there")
            return
        }
        check(whole.efficiency == nil && HealthRules.awakenings(whole) == nil,
              "nothing tells how often you woke in a night recorded in one piece without its record")
        check(HealthRules.sleepNote(whole)
              == "Tether can't tell the stages of this night or when you were awake: " + missing,
              "and the note says why: \(HealthRules.sleepNote(whole) ?? "none")")
        check(split.efficiency == 90 && HealthRules.awakenings(split) == 1
              && HealthRules.sleepNote(split) == "Efficiency is how much of your time in bed you were asleep. "
              + "Tether can't tell the stages of this night: " + missing, "the gap in a night of two parts is a waking")
        check(!nap.isNight && HealthRules.awakenings(nap) == nil && HealthRules.sleepNote(nap)
              == "Tether can't tell the stages of this nap or when you were awake: " + missing,
              "a nap's note calls it a nap")
        check(estimated.estimated && (estimated.efficiency ?? 100) < 100
              && (HealthRules.awakenings(estimated) ?? 0) >= 1
              && HealthRules.sleepNote(estimated) == "Time asleep is what your band counted. Tether estimates that you "
              + "were awake for \(estimated.stages?.awake ?? 0) min of it, so the efficiency is lower. It and the stages "
              + "won't match your band's screen minute for minute.",
              "a night with its record has both, and the note says why they don't add up "
              + "(\(HealthRules.sleepNote(estimated) ?? "none"))")
        check(!own.estimated && own.efficiency == 93 && HealthRules.awakenings(own) == 0
              && HealthRules.sleepNote(own) == "Efficiency is how much of your time in bed you were asleep.",
              "and the band's own stages are no estimate")
    }

    static func stageShares() {
        guard let whole = slept(("2026-12-25 23:30", "2026-12-26 06:30")),
              let estimated = recorded(ist("2026-12-25 23:30")).latestSleep(), let own = measured(wholeNight),
              let short = measured([(160, Kind.light), (200, Kind.deep), (240, Kind.rem)]) else {
            check(false, "the made-up nights are there")
            return
        }
        for night in [estimated, own] {
            let shares = HealthRules.stageShares(night), asleep = shares.filter { $0.kind != Kind.awake }
            let stages = night.stages
            check(shares.map(\.kind) == [Kind.deep, Kind.light, Kind.rem, Kind.awake]
                  && shares.map(\.minutes) == [stages?.deep, stages?.light, stages?.rem, stages?.awake],
                  "every stage with its minutes")
            check(asleep.reduce(0) { $0 + ($1.percent ?? 0) } == 100 && shares.last?.percent == nil,
                  "the shares are of the time asleep and add up to 100, with none for the time awake")
        }
        // 420 minutes asleep: 71 deep, 273 light, 76 REM.
        check(HealthRules.stageShares(own).map(\.percent) == [17, 65, 18, nil],
              "whole percents of the seven hours asleep: \(HealthRules.stageShares(own).map(\.percent))")
        let equal = HealthRules.stageShares(short).map(\.percent)
        check(equal == [17, 66, 17, nil], "40 minutes each of deep and REM sleep are the same share: \(equal)")
        check(HealthRules.stageShares(whole).isEmpty, "no shares without stages")
        // Deep 18.6%, REM 23.6% and light 57.8%: only two of the three can be rounded up.
        let s = measuredStore([(93, Kind.deep), (211, Kind.rem), (500, Kind.light)]), now = date(ist("2026-12-26 20:00"))
        let listed = s.latestSleep().map { HealthRules.stageShares($0).map(\.percent) } ?? []
        let notes = s.latestSleep().map { SleepInsights.notes(for: $0, nights: []) } ?? []
        check(listed == [19, 58, 23, nil], "the shares add up to 100 on an uneven night too: \(listed)")
        check(notes.contains { $0.contains(", 19% of your sleep") } && notes.contains { $0.contains(", 23% of your sleep") },
              "the notes under them name the same shares: \(notes)")
        for (question, share) in [("deep", "19%"), ("REM", "23%"), ("light", "58%")] {
            let answer = HealthAdvisor.answer("How much \(question) sleep did I get?", store: s, now: now)
            check(answer.contains("\(share) of your sleep"), "and so does Ask, asked for one stage: \(answer)")
        }
    }

    static func nightInTwoParts() {
        // Asleep from 23:00, awake in bed at 0:30, up from 1:00 to 2:00, then asleep until 6:00.
        let s = store(), now = date(ist("2026-12-26 20:00")), start = ist("2026-12-25 23:00")
        func stage(_ id: String, _ from: Int64, _ to: Int64, _ kind: Int) -> SleepStageRecord {
            SleepStageRecord(sleepId: id, start: start + from * minute, end: start + to * minute, kind: kind)
        }
        s.addVitals([sleep(start, start + 120 * minute, "first"),
                     sleep(start + 180 * minute, start + 420 * minute, "second")], now: now)
        s.addSleepStages([stage("first", 0, 90, Kind.deep), stage("first", 90, 120, Kind.awake),
                          stage("second", 180, 420, Kind.light)], now: now)
        guard let night = s.latestSleep() else {
            check(false, "the made-up night is there")
            return
        }
        let minutes = HealthRules.stageShares(night).map(\.minutes)
        check(minutes == [90, 240, 0, 90] && night.awakeMinutes == 90 && night.efficiency == 79,
              "the hour between the parts is time awake in the list of stages, as in the efficiency: \(minutes)")
        check(night.wakes.map(\.minutes) == [90] && minutes.reduce(0, +) == night.inBedMinutes,
              "and in the wake-ups, so the list adds up to the time in bed")
        let report = DoctorReport.make(s, now: now, days: 14).stages
        check(report?.awake == 22 && report?.light == 57 && report?.deep == 21 && report?.rem == 0,
              "the doctor's report counts the same time awake: \(String(describing: report))")
    }

    // MARK: Readings

    static func chartSpans() {
        func calendar(_ zone: String) -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone) ?? .current
            return calendar
        }
        let now = ist("2026-12-26 09:41"), india = calendar("Asia/Kolkata")
        let week = HealthRules.chartSpan([date(now - 6 * day), date(now - hour)], days: 7, now: date(now), india)
        check(week.start == date(now - 7 * day) && week.end == date(ist("2026-12-27 00:00")),
              "the chart of the last 7 days ends with today, so today has its name under it")
        let empty = HealthRules.chartSpan([], days: 30, now: date(ist("2026-12-26 00:00")), india)
        check(empty.start == date(ist("2026-11-26 00:00")) && empty.end == date(ist("2026-12-27 00:00")),
              "at midnight and without a reading too")
        let flown = HealthRules.chartSpan([date(now - 7 * day - 3 * hour), date(ist("2026-12-27 02:30"))], days: 7,
                                          now: date(now), india)
        check(flown.start == date(now - 7 * day - 3 * hour) && flown.end == date(ist("2026-12-28 00:00")),
              "readings whose clock lies outside these days after a flight are on the chart, with their day")
        let night = date(ms("2026-10-25T01:30:00+02:00"))
        let long = HealthRules.chartSpan([], days: 7, now: night, calendar("Europe/Berlin"))
        check(long.end == date(ms("2026-10-26T00:00:00+01:00")), "the day the clocks go back has 25 hours")
    }

    // MARK: Syncing

    static func wordsAfterASync() {
        let now = ist("2026-12-26 09:00")
        func quiet(_ store: HealthStore, _ body: (CursorRig) -> Void = { _ in }) -> String {
            let rig = CursorRig(store: store, now: date(now))
            rig.sync.sessionDidBecomeReady()
            rig.clock.advance(2)
            body(rig)
            rig.clock.advance(HealthSync.quietTimeout + 1)
            return rig.status
        }
        let missingFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tether-today-\(UUID().uuidString)").appendingPathComponent("health.json")
        let silent = quiet(store())
        let broken = quiet(store()) {  // a minute of steps, then the start of a long transfer
            $0.sync.handle(stepsMessage(now - hour, 90))
            $0.sync.handle([0x3f, 0x08, 0, 0, 0, 0, 1])
        }
        let unsaved = quiet(store(missingFolder)) { $0.sync.handle(stepsMessage(now - hour, 90)) }
        let endings = [("a band that doesn't answer", silent), ("a sync that breaks off", broken),
                       ("data that can't be saved", unsaved)]
        check(Set(endings.map(\.1)).count == 3, "three different endings: \(endings.map(\.1))")
        for (name, text) in endings {
            let words = HealthRules.pullDown(text)
            check(!words.contains("Sync") && words.contains("Pull down") == text.contains("Tap Sync now"),
                  "\(name): Today says to pull down, as it has no Sync button: \(words)")
        }
        check(silent.contains("Tap Sync now") && unsaved.contains("Tap Sync now"), "two of them name the button as it's called")
        check(HealthRules.pullDown("Saved what the band sent. Tap Sync now for the rest.")
              == "Saved what the band sent. Pull down for the rest."
              && HealthRules.pullDown("Up to date.") == "Up to date.", "the rest of the words stay")
    }

    /// One minute of steps, as the band sends it.
    static func stepsMessage(_ at: Int64, _ count: Int) -> [UInt8] {
        func fields(_ values: [(field: UInt8, value: Int)]) -> [UInt8] { values.flatMap { [$0.field] + le4($0.value) } }
        let t = Int(at / 1000 - HealthCodec.epoch1990)
        let head: [UInt8] = [0x82, 3, 0xe0, 0x07, 0x41, 7, 0], distance = [17] + f32le(Float(count) * 0.75)
        return head + fields([(5, t), (1, t), (2, t + 60), (3, 0), (16, count)]) + distance
            + fields([(18, 0), (19, 0), (20, 0), (21, count), (22, 60_000)]) + [23, 3]
    }
}
