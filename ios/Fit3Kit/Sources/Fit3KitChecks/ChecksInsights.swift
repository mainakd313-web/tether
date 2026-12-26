// Tether for iPhone. Checks for what the Health tab says, run by main.swift: steps against the usual by this time of
// day, the usual ranges, the alerts, the answers to questions, the weekly report's weeks and words, and the doctor's
// report.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runChecksInsights() {
    InsightsChecks.stepsByNow()
    InsightsChecks.stepsSinceTheLastSync()
    InsightsChecks.fewSteps()
    InsightsChecks.nightsRunning()
    InsightsChecks.questions()
    InsightsChecks.timesInAnswers()
    InsightsChecks.stepsOfTheWeek()
    InsightsChecks.workoutsByNow()
    InsightsChecks.weeksWithGaps()
    InsightsChecks.wordsOfAWeek()
    InsightsChecks.doctorsReport()
}

private enum InsightsChecks {
    static let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    static let utc = TimeZone(identifier: "UTC") ?? .current
    /// 5 hours behind UTC in December.
    static let newYork = TimeZone(identifier: "America/New_York") ?? .current
    /// Saturday 26 December 2026.
    static let today = ms("2026-12-26T00:00:00Z")

    // MARK: Helpers

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    static func store() -> HealthStore { HealthStore(fileURL: nil, timeZone: utc) }

    /// `count` steps in each of the `minutes` minutes from `start`.
    static func walk(_ start: Int64, minutes: Int64, _ count: Int) -> [StepBin] {
        (0..<minutes).map { StepBin(start: start + $0 * minute, count: count, walk: count, run: 0,
                                    distance: Double(count) * 0.75, calories: 1, duration: 60_000) }
    }

    /// Ten minutes of heart rate, all at `value`.
    static func pulse(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }

    /// The night that ended at 07:00 on the day `back` days before today, `minutes` long.
    static func night(_ back: Int64, minutes: Int64) -> VitalRecord {
        let end = today - back * day + 7 * hour
        return VitalRecord(type: 16, start: end - minutes * minute, end: end, value: nil, uuid: "night\(back)")
    }

    static func workout(_ id: String, _ start: Int64) -> Workout {
        Workout(id: id, kind: 1001, start: start, end: start + 45 * minute, activeMs: 45 * 60_000, distance: 3_000)
    }

    /// A time of day in the style of the iPhone's region, as the answers write it: "8:00 PM" or "20:00".
    static func clock(_ at: Int64, _ zone: TimeZone = utc) -> String {
        let format = DateFormatter()
        format.dateStyle = .none
        format.timeStyle = .short
        format.timeZone = zone
        return format.string(from: date(at))
    }

    /// "Friday 25 December".
    static func dayName(_ back: Int64) -> String {
        let format = DateFormatter()
        format.dateFormat = "EEEE d MMMM"
        format.timeZone = utc
        return format.string(from: date(today - back * day + 12 * hour))
    }

    static func hasLogDate(_ text: String) -> Bool {
        text.range(of: "[0-9]{4}-[0-9]{2}-[0-9]{2}", options: .regularExpression) != nil
    }

    // MARK: Steps by this time of day

    /// 14 days with a walk from 08:10 to 08:50 at 100 steps a minute and one from 18:00 to 19:00 at 50, and today's
    /// steps: the same up to `until`.
    static func walkingDays(todayUntil until: Int64) -> HealthStore {
        let s = store()
        var bins: [StepBin] = []
        for back in Int64(0)...14 {
            let start = today - back * day
            bins += walk(start + 8 * hour + 10 * minute, minutes: 40, 100) + walk(start + 18 * hour, minutes: 60, 50)
        }
        s.addStepBins(bins.filter { $0.start < today + until }, now: date(today + max(until, minute)))
        return s
    }

    static func steps(_ s: HealthStore, _ at: Int64) -> HealthNormal? {
        HealthAdvisor.normals(s, now: date(today + at)).normals.first { $0.metric == .steps }
    }

    static func stepsByNow() {
        for (time, count) in [(8 * hour + 30 * minute, 2_000), (8 * hour + 59 * minute, 4_000),
                              (18 * hour + 30 * minute, 5_500)] {
            let normal = steps(walkingDays(todayUntil: time), time)
            check(normal?.typicalByNow == Double(count) && normal?.latest == Double(count) && normal?.status == .within,
                  "a day like all others is on pace \(time / minute) minutes into it (\(normal?.typicalByNow ?? -1))")
        }
        let still = walkingDays(todayUntil: 0), nearNine = 8 * hour + 58 * minute
        still.markSynced(date(today + nearNine))
        let missed = steps(still, nearNine)
        check(missed?.typicalByNow == 4_000 && missed?.status == .below,
              "a missed morning walk is behind usual before 9")
        let halfPast = 8 * hour + 30 * minute
        let half = HealthAdvisor.answer("How many steps have I taken?", store: walkingDays(todayUntil: halfPast),
                                        now: date(today + halfPast))
        check(half.hasPrefix("You've taken 2,000 steps so far today. "
                             + "By this time of day you usually have about 2,000."), "and Ask says the same (\(half))")

        // 30 steps in the night on every day but this one: too few to compare.
        let s = walkingDays(todayUntil: 0)
        s.addStepBins((Int64(1)...14).flatMap { walk(today - $0 * day + 3 * hour, minutes: 1, 30) },
                      now: date(today + hour))
        for time in [5 * hour, 7 * hour + 30 * minute, 8 * hour + 10 * minute] {
            s.markSynced(date(today + time))
            let early = steps(s, time)
            check(early?.typicalByNow == nil && early?.status == nil && early?.typical == 7_030,
                  "before you usually have 100 steps nothing is behind usual, \(time / minute) minutes into the day")
        }
        s.markSynced(date(today + 8 * hour + 20 * minute))
        check(steps(s, 8 * hour + 20 * minute)?.status == .below, "and once you usually have more, it is")
    }

    static func stepsSinceTheLastSync() {
        // Before the band's first whole sync no steps doesn't mean none were taken.
        let question = "How many steps today?", noon = date(today + 12 * hour)
        let none = HealthAdvisor.answer(question, store: store(), now: noon)
        check(none == "Your band hasn't sent today's steps yet.", "an empty store doesn't call them none (\(none))")
        let begun = walkingDays(todayUntil: 0), unknown = steps(begun, 12 * hour)
        check(unknown?.typical == 7_000 && unknown?.typicalByNow == nil && unknown?.status == nil,
              "nor is a first sync that has brought only past days behind usual")
        begun.markSynced(noon)
        let quiet = HealthAdvisor.answer(question, store: begun, now: noon)
        check(steps(begun, 12 * hour)?.status == .below && quiet.hasPrefix("You've taken 0 steps so far today. "),
              "after a whole sync no steps today are none (\(quiet))")

        let morning = 10 * hour + minute, s = walkingDays(todayUntil: morning)
        s.markSynced(date(today + morning))
        check(steps(s, morning + 19 * minute)?.status == .within, "20 minutes after a sync today still compares")
        let afternoon = steps(s, 19 * hour)
        check(afternoon?.typicalByNow == nil && afternoon?.status == nil && afternoon?.latest == 4_000
              && afternoon?.typical == 7_000,
              "hours after the last sync today's steps aren't compared with what you usually have by now")
        let answer = HealthAdvisor.answer("How many steps today?", store: s, now: date(today + 19 * hour))
        check(answer.hasPrefix("You had taken 4,000 steps today at \(clock(today + morning)), "
                               + "when your band last sent them. ")
              && !answer.contains("so far") && !answer.contains("By this time"),
              "and Ask says when they are from (\(answer))")

        // Past midnight before the next sync: nothing is known of the new day.
        let late = today + 23 * hour + 50 * minute, next = date(today + day + 20 * minute)
        s.markSynced(date(late))
        check(HealthAdvisor.normals(s, now: next).normals.first { $0.metric == .steps }?.typicalByNow == nil,
              "just after midnight the new day isn't compared")
        let after = HealthAdvisor.answer("How many steps today?", store: s, now: next)
        check(after.hasPrefix("Your band hasn't sent today's steps yet: it last synced at \(clock(late)) "
                              + "on \(dayName(0))."), "and Ask doesn't call the new day's steps none (\(after))")

        // A sync that broke off brought the minutes up to 08:40; the last whole one was at 08:00.
        let broken = walkingDays(todayUntil: 8 * hour + 40 * minute)
        broken.markSynced(date(today + 8 * hour))
        let normal = steps(broken, 8 * hour + 45 * minute)
        check(normal?.typicalByNow == 3_000 && normal?.status == .within,
              "steps newer than the last whole sync compare with the usual up to them (\(normal?.typicalByNow ?? -1))")
    }

    // MARK: Usual ranges

    static func fewSteps() {
        let s = store(), now = date(today + 12 * hour)
        s.addStepBins((Int64(1)...14).flatMap { walk(today - $0 * day + 9 * hour, minutes: 3, 100) }, now: now)
        for back in Int64(1)...14 {
            let end = today - back * day + 7 * hour, id = "night\(back)"
            s.addVitals([VitalRecord(type: 16, start: end - 300 * minute, end: end, value: nil, uuid: id)], now: now)
            s.addSleepStages([
                SleepStageRecord(sleepId: id, start: end - 300 * minute, end: end - 4 * minute,
                                 kind: HealthCodec.SleepStageKind.light),
                SleepStageRecord(sleepId: id, start: end - 4 * minute, end: end, kind: HealthCodec.SleepStageKind.deep),
            ], now: now)
        }
        let normals = HealthAdvisor.normals(s, now: now).normals
        let steps = normals.first { $0.metric == .steps }, deep = normals.first { $0.metric == .deepSleep }
        check(steps?.typical == 300 && steps?.low == 0 && steps?.high == 800 && steps?.rangeText == "0-800",
              "the usual range of a few hundred steps starts at 0 (\(steps?.rangeText ?? "none"))")
        check(deep?.typical == 4 && deep?.low == 0, "so does that of a few minutes of deep sleep (\(deep?.low ?? -1))")
        check(HealthAdvisor.answer("What's normal for me?", store: s, now: now)
                .contains("Steps: usually 300, most days 0-800"), "and Ask gives the same range")
    }

    // MARK: Three short nights

    static func nightsRunning() {
        /// Nights of 8 h, but 5 h `short` days ago, and none on the days in `off` (0 is last night).
        func alerted(short: [Int64], off: [Int64]) -> Bool {
            let s = store(), now = date(today + 10 * hour)
            let nights = (Int64(0)...28).filter { !off.contains($0) }
            s.addVitals(nights.map { night($0, minutes: short.contains($0) ? 300 : 480) }, now: now)
            return HealthAdvisor.brief(s, now: now).alerts.contains { $0.contains("three nights running") }
        }
        check(!alerted(short: [0, 3, 6], off: [1, 2, 4, 5]),
              "three short nights days apart aren't three nights running")
        check(!alerted(short: [0, 2, 3], off: [1]), "nor are they with one night missing")
        check(alerted(short: [0, 1, 2], off: []), "three short nights in a row are")
        check(alerted(short: [1, 2, 3], off: [0]), "also before last night is in")
        check(!alerted(short: [2, 3, 4], off: [0, 1]), "but not when two nights are missing since")
    }

    // MARK: Questions

    /// Two weeks of nights with the band's stages, a resting heart rate, steps, and readings of stress and blood
    /// oxygen. Last night: 1 h deep, 1 h 30 min REM and 4 h 30 min light sleep.
    static func everything(now: Date) -> HealthStore {
        let s = store()
        var vitals: [VitalRecord] = [], stages: [SleepStageRecord] = [], bins: [StepBin] = []
        for back in Int64(0)...14 {
            let start = today - back * day
            vitals += [night(back, minutes: 420), pulse(start + 3 * hour, 56)]
            var at = start
            for (kind, length) in [(HealthCodec.SleepStageKind.light, Int64(270)),
                                   (HealthCodec.SleepStageKind.deep, 60), (HealthCodec.SleepStageKind.rem, 90)] {
                let end = at + length * minute
                stages.append(SleepStageRecord(sleepId: "night\(back)", start: at, end: end, kind: kind))
                at = end
            }
            bins += walk(start + 9 * hour, minutes: 30, 100)
        }
        for back in Int64(1)...3 {
            vitals += [VitalRecord(type: 19, start: today - back * day + 20 * hour, end: nil, value: 30 + Int(back)),
                       VitalRecord(type: 112, start: today - back * day + 21 * hour, end: nil, value: 95 + Int(back))]
        }
        s.addVitals(vitals, now: now)
        s.addSleepStages(stages, now: now)
        s.addStepBins(bins, now: now)
        return s
    }

    static func questions() {
        let now = date(today + 10 * hour), s = everything(now: now)
        func expect(_ words: String, _ questions: String...) {
            for question in questions {
                let answer = HealthAdvisor.answer(question, store: s, now: now)
                check(answer.contains(words), "\(question) gets an answer about it (\(answer))")
            }
        }
        expect("Your band measured your blood oxygen 3 times", "What was my blood oxygen last night?",
               "Is my blood oxygen normal?", "What's my usual blood oxygen?", "Is my oxygen level normal?")
        expect("Your band measured your stress 3 times", "How was my stress last night?", "Was I stressed last night?",
               "Am I stressed at night?", "What is my normal stress?", "How stressed have I been?")
        expect("Your resting heart rate today is 56 bpm", "What was my heart rate while walking?",
               "How is my pulse at night?", "Was my heart rate high at night?", "What's my resting heart rate?",
               "What's my normal heart rate?")
        expect("Last night you got 4 h 30 min of light sleep, 64% of your sleep (45 to 60% is usual for adults).",
               "How much light sleep did I get?", "Is my light sleep normal?")
        expect("Last night you got 1 h 0 min of deep sleep, 14% of your sleep (13 to 23% is usual for adults).",
               "How much deep sleep do I get?", "What's my usual deep sleep?")
        expect("Last night you got 1 h 30 min of REM sleep, 21% of your sleep (20 to 25% is usual for adults).",
               "How much REM did I get?")
        expect("Last night you got 1 h 0 min of deep sleep (14%), 1 h 30 min of REM sleep (22%) and "
               + "4 h 30 min of light sleep (64%).",
               "What were my sleep stages last night?", "How much deep and REM sleep did I get?")
        expect("steps so far today", "Did I walk more than usual?", "Am I walking more this week?",
               "How many steps today?")
        expect("Last night you slept 7 h 0 min", "How did I sleep last night?", "Am I getting enough rest?",
               "Why am I tired?", "Did I sleep more than usual?")
        expect("Over your last 28 days: Sleep: usually", "What's normal for me?", "What's usual for me?")
        expect("I can answer questions", "Tell me a joke")
    }

    static func timesInAnswers() {
        let now = date(today + 10 * hour), s = everything(now: now)
        func answer(_ question: String, _ at: Date) -> String { HealthAdvisor.answer(question, store: s, now: at) }
        let asked = HealthAdvisor.suggestions
            + ["How was my blood oxygen?", "How many steps today?", "How did I sleep this week?"]
        for at in [now, date(today + 3 * day + 10 * hour)] {
            check(!asked.contains { hasLogDate(answer($0, at)) }, "no answer writes a date the way the log does")
        }
        let times = "from \(clock(today)) to \(clock(today + 7 * hour))"
        check(answer("How did I sleep last night?", now).hasPrefix("Last night you slept 7 h 0 min, \(times)"),
              "last night's times are in the iPhone's own style")
        check(answer("How did I sleep last night?", date(today + 2 * day + 10 * hour))
                .hasPrefix("On your last recorded night, ending \(dayName(0)), you slept 7 h 0 min, \(times)"),
              "an older night is named by the day it ended on")
        check(answer("How much deep sleep do I get?", date(today + day + 10 * hour))
                .hasPrefix("On your last night with stages, ending \(dayName(0)), you got 1 h 0 min of deep sleep"),
              "so is an older night with stages")
        let early = clock(today + 3 * hour + 10 * minute), pulse = answer("What's my pulse?", now)
        check(pulse.contains("The latest reading was 56 bpm at \(early). "),
              "a reading from today has its time (\(pulse))")
        check(answer("What's my pulse?", date(today + day + 10 * hour))
                .contains("The latest reading was 56 bpm at \(early) on \(dayName(0)). "),
              "one that isn't says which day it was")
        check(answer("How stressed have I been?", now)
                .contains("The latest was 31, at \(clock(today - day + 20 * hour)) on \(dayName(1)); "),
              "so does the latest of the stress readings")

        // The next evening in New York: the night still reads as the clock showed it at home.
        s.markSynced(now)
        s.timeZone = newYork
        let there = HealthAdvisor.answer("How did I sleep last night?", store: s, now: date(today + 22 * hour))
        check(there.contains(times), "a flight doesn't change the times of a night slept before it (\(there))")
    }

    // MARK: Steps of the last 7 days

    static func stepsOfTheWeek() {
        /// 1,000 steps for each of `thousands`, on the day that many days ago.
        func answer(_ thousands: [Int64: Int64], _ question: String = "Am I walking more this week?") -> String {
            let s = store(), now = date(today + 9 * hour)
            s.addStepBins(thousands.flatMap { walk(today - $0.key * day + 12 * hour, minutes: 10 * $0.value, 100) },
                          now: now)
            return HealthAdvisor.answer(question, store: s, now: now)
        }
        // Three weeks in a drawer, back on the wrist for two days.
        var drawer: [Int64: Int64] = [1: 8, 2: 8]
        for back in Int64(22)...28 { drawer[back] = 4 }
        let back = answer(drawer)
        check(back.contains("On the 2 days recorded in the last 7 you averaged 8,000 steps a day.")
              && !back.contains("the week before"),
              "days from before a break aren't among the last 7 (\(back))")
        let first = answer([1: 8])
        check(first.contains("On the one day recorded in the last 7 you took 8,000 steps."),
              "a single day is one day (\(first))")
        var week: [Int64: Int64] = [:]
        for back in Int64(1)...7 { week[back] = 6; week[back + 7] = 4 }
        check(answer(week).contains("Over the last 7 days you averaged 6,000 steps a day, "
                                    + "50% more than the week before (4,000)."), "a full week against the one before")
        check(answer(week, "How many steps today?").contains("Over the last 7 days you averaged 6,000 steps a day. "),
              "which only a question about the week compares")
        let gap = answer([12: 5, 13: 5, 14: 5])
        check(gap.contains("Tether has no steps from the 7 days before today.") && !gap.contains("averaged"),
              "without steps in the last 7 days there's no average (\(gap))")
        let one = answer([1: 6, 8: 4, 9: 4])
        check(one.contains("you took 6,000 steps, 50% more than an average day the week before (4,000)."),
              "one day compares with a day, not with a week (\(one))")
    }

    // MARK: Workouts of the week so far

    static func workoutsByNow() {
        // Wednesday 16 December 2026, a workout from 18:00 to 18:45 on every day up to the day before.
        let wednesday = ms("2026-12-16T00:00:00Z")
        func change(at time: Int64, synced: Int64? = nil, done: Bool = false) -> String? {
            let s = store(), now = date(wednesday + time)
            s.addWorkouts((Int64(done ? 0 : 1)...16).map { workout("w\($0)", wednesday - $0 * day + 18 * hour) },
                          now: now)
            if let synced { s.markSynced(date(wednesday + synced)) }
            return WeekReport.make(s, now: now, firstWeekday: 2).workoutsChange
        }
        let same = "as many as the same days last week", morning = change(at: 8 * hour)
        check(morning == same, "this evening's workout isn't missing in the morning (\(morning ?? "nil"))")
        check(change(at: 18 * hour + 20 * minute) == same, "nor while it's still going on")
        check(change(at: 19 * hour, done: true) == same, "once it's done it counts on both sides")
        check(change(at: 19 * hour) == "1 fewer than the same days last week",
              "a workout left out is one fewer in the evening")
        check(change(at: 21 * hour, synced: 9 * hour) == same, "but not when the band hasn't synced since the morning")
        let s = store(), now = date(wednesday + 8 * hour)
        s.addWorkouts((Int64(1)...16).map { workout("w\($0)", wednesday - $0 * day + 18 * hour) }, now: now)
        let last = WeekReport.make(s, now: now, weeksBack: 1, firstWeekday: 2)
        check(last.summary.workouts == 7 && last.previous.workouts == 7,
              "a past week counts all of its workouts and those of the week before")
    }

    // MARK: Weeks without the band

    static func weeksWithGaps() {
        // Wednesday 16 December 2026. Weeks from Sunday: this one from 13 December, the last from 6 December.
        let wednesday = ms("2026-12-16T00:00:00Z"), now = date(wednesday + 10 * hour)
        func worn(_ backs: [Int64], now: Date) -> HealthStore {
            let s = store()
            for back in backs.sorted(by: >) {
                let start = wednesday - back * day
                s.addStepBins(walk(start + 9 * hour, minutes: 1, 100), now: min(now, date(start + 20 * hour)))
            }
            return s
        }
        /// The oldest week the arrow reaches and the week on the Health tab's card.
        func weeks(_ s: HealthStore, _ now: Date) -> [Int?] {
            [WeekReport.oldestWeek(s, now: now, firstWeekday: 1), WeekReport.cardWeek(s, now: now, firstWeekday: 1)]
        }
        check(weeks(store(), now) == [0, nil], "without data there is no card and no older week")

        // Off from 22 November to 5 December, two whole weeks; worn before and since.
        let gap = worn(Array(0...10) + Array(25...40), now: now)
        check(weeks(gap, now) == [6, 0], "weeks without the band don't hide those before them (\(weeks(gap, now)))")
        let reports = (0...6).map { WeekReport.make(gap, now: now, weeksBack: $0, firstWeekday: 1).hasData }
        check(reports == [true, true, false, false, true, true, true],
              "and the weeks between have a report without data")

        // Worn up to Saturday 12 December and not since.
        let left = worn(Array(4...20), now: now)
        for (back, card) in [(Int64(3), 1), (2, 1), (0, 1), (-3, 1), (-4, 2), (-5, 2), (-25, 5)] {
            let at = date(wednesday - back * day + 10 * hour)
            check(weeks(left, at).last == card, "\(3 - back) days into a break the card is the newest week with data")
        }
        // Worn again on Sunday 27 December, a week's first day, after a whole week without it.
        let again = worn(Array(4...20), now: now), sunday = wednesday + 11 * day
        again.addStepBins(walk(sunday + 9 * hour, minutes: 1, 100), now: date(sunday + 10 * hour))
        check(weeks(again, date(sunday + 10 * hour)) == [5, 0],
              "on a week's first day after a week without the band it's this week")
        let steady = worn(Array(-11...20), now: date(sunday + 10 * hour))
        check(weeks(steady, date(sunday + 10 * hour)).last == 1, "and with the band worn all along it's last week")

        // A night or a workout alone makes a week too.
        let few = store()
        let monday = wednesday - 9 * day
        few.addVitals([VitalRecord(type: 16, start: monday - hour, end: monday + 7 * hour, value: nil, uuid: "n")],
                      now: now)
        check(weeks(few, now) == [1, 1], "a week with only a night in it")
        few.addWorkouts([workout("w", wednesday - 16 * day + 9 * hour)], now: now)
        check(weeks(few, now) == [2, 1], "and an older one with only a workout")

        let year = worn((0...395).filter { $0 % 5 == 0 }.map(Int64.init), now: now)
        check(weeks(year, now) == [WeekReport.maxWeeksBack, 0], "it goes back a year of weeks and no further")
        check(WeekReport.make(year, now: now, weeksBack: WeekReport.maxWeeksBack, firstWeekday: 1).hasData,
              "to a week with data")

        // The clock ran three days ahead for a while: steps dated Saturday, in this week, that no report shows yet.
        let ahead = store()
        ahead.addStepBins(walk(wednesday + 3 * day, minutes: 1, 100), now: date(wednesday + 3 * day + hour))
        check(weeks(ahead, now) == [0, nil], "days after today don't make a week")
    }

    static func wordsOfAWeek() {
        let s = store(), now = date(today + 10 * hour)
        let current = WeekReport.make(s, now: now), past = WeekReport.make(s, now: now, weeksBack: 6)
        func words(_ week: WeekReport) -> [String] {
            [week.name, week.noData, week.noSteps, week.noNights, week.emptyTitle, week.emptyMessage]
        }
        let ofNow = ["this week", "yet", "wear "]
        check(!words(past).contains { text in ofNow.contains { text.lowercased().contains($0) } },
              "nothing said of a past week speaks of now (\(words(past)))")
        check(current.name == "This week" && current.noSteps == "No steps yet"
              && current.noNights.hasPrefix("No nights this week yet"), "the week we're in can still fill up")
    }

    // MARK: The doctor's report

    static func doctorsReport() {
        // 26 min awake, 159 light, 53 deep and 62 REM: 8.7, 53, 17.7 and 20.7 percent, 101 when each is rounded alone.
        let s = store(), now = date(today + 10 * hour), start = today + hour
        s.addVitals([VitalRecord(type: 16, start: start, end: start + 300 * minute, value: nil, uuid: "n")], now: now)
        var at = start, stages: [SleepStageRecord] = []
        for (kind, length) in [(HealthCodec.SleepStageKind.light, Int64(159)), (HealthCodec.SleepStageKind.awake, 26),
                               (HealthCodec.SleepStageKind.deep, 53), (HealthCodec.SleepStageKind.rem, 62)] {
            stages.append(SleepStageRecord(sleepId: "n", start: at, end: at + length * minute, kind: kind))
            at += length * minute
        }
        s.addSleepStages(stages, now: now)
        let split = DoctorReport.make(s, now: now, days: 14).stages
        let shares = split.map { [$0.awake, $0.light, $0.deep, $0.rem] } ?? []
        check(shares.count == 4 && shares.reduce(0, +) == 100 && shares.first == 9 && split?.light == 53,
              "the stages in the doctor's report add up to 100% (\(shares))")

        // The report on screen is made again only when it differs, so it may not hold the time it was made at.
        s.addVitals([VitalRecord(type: 112, start: today - day + 23 * hour, end: nil, value: 96)], now: now)
        s.addWorkouts([workout("w", today - day + 18 * hour)], now: now)
        let shown = DoctorReport.make(s, now: now, days: 14)
        check(DoctorReport.make(s, now: date(today + 15 * hour), days: 14) == shown,
              "the same data makes the same report later that day")
        s.markSynced(now)
        check(DoctorReport.make(s, now: now, days: 14) == shown, "and after a sync that brought nothing")

        // In New York a workout at 18:00 and a reading at 23:00 stay at those times of their day.
        s.timeZone = newYork
        let evening = date(today + 20 * hour), there = DoctorReport.make(s, now: evening, days: 14)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let walk = there.workouts.first.map { calendar.dateComponents([.day, .hour], from: $0.date) }
        let reading = there.spo2.first.map { calendar.dateComponents([.day, .hour], from: $0.date) }
        check(walk?.day == 25 && walk?.hour == 18, "a workout before a flight keeps its time in the doctor's report")
        check(reading?.day == 25 && reading?.hour == 23, "so does a blood oxygen reading")
        s.addVitals([VitalRecord(type: 112, start: today + 12 * hour, end: nil, value: 97)], now: evening)
        check(DoctorReport.make(s, now: evening, days: 14) != there, "new data makes another report")

        // Tether newly installed: the band hands over 10 days of heart rate, but only the last 3 nights.
        let fresh = store()
        let hearts = (Int64(0)...9).flatMap { back in
            (Int64(6)..<36).map { pulse(today - back * day + $0 * 10 * minute, 58) }
        }
        fresh.addVitals(hearts + (Int64(0)...2).map { night($0, minutes: 420) }, now: now)
        let first = DoctorReport.make(fresh, now: now, days: 14)
        check(first.resting.count == 10 && first.sleep.count == 3 && first.restingBeforeNights,
              "the doctor's report knows when resting heart rates are from before the first night")
        fresh.addVitals((Int64(3)...9).map { night($0, minutes: 420) }, now: now)
        check(!DoctorReport.make(fresh, now: now, days: 14).restingBeforeNights, "and when each is from a night")
    }
}
