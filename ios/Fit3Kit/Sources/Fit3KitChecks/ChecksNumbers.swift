// Tether for iPhone. Checks that Tether's screens agree with each other, run by main.swift: a number against its usual
// range, the week in Ask and in the weekly report, a day the band hasn't sent the rest of, the line under the health
// status, the best day, short nights, and the words for what a number is.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runNumberChecks() {
    NumberChecks.wholeRanges()
    NumberChecks.oneWeek()
    NumberChecks.daysOfTheWeek()
    NumberChecks.dayStillOpen()
    NumberChecks.reportsOfAnOpenDay()
    NumberChecks.runsOverAnOpenDay()
    NumberChecks.lineOfTheDay()
    NumberChecks.bestDay()
    NumberChecks.shortNights()
    NumberChecks.restingHeartRate()
    NumberChecks.words()
}

private enum NumberChecks {
    static let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    /// Saturday 26 December 2026.
    static let today = ms("2026-12-26T00:00:00Z")

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    static func store() -> HealthStore { HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")) }

    /// `count` steps on the day `back` days before today, 100 a minute from 08:00.
    static func walk(_ back: Int64, _ count: Int) -> [StepBin] {
        (0..<Int64(count / 100)).map { StepBin(start: today - back * day + 8 * hour + $0 * minute, count: 100, walk: 100,
                                               run: 0, distance: 75, calories: 1, duration: 60_000) }
    }

    /// Ten minutes of heart rate at 3 in the morning.
    static func pulse(_ back: Int64, _ value: Int) -> VitalRecord {
        let at = today - back * day + 3 * hour
        return VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }

    /// The night that ended at 07:00 on the day `back` days before today.
    static func night(_ back: Int64, _ minutes: Int64 = 480) -> VitalRecord {
        let end = today - back * day + 7 * hour
        return VitalRecord(type: 16, start: end - minutes * minute, end: end, value: nil, uuid: "night\(back)")
    }

    /// "12:47 PM", or "12:47" where the clock runs to 24.
    static func clock(_ at: Int64) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: "UTC") ?? .current
        return date(at).formatted(style)
    }

    // MARK: Your usual

    static func wholeRanges() {
        // Eleven nights at 60 bpm, then 62, 63 and 63: nine in ten are at most 62.7, which the screens write as 63.
        let s = store(), now = date(today + 10 * hour)
        let values = [Int](repeating: 60, count: 11) + [62, 63, 63]
        s.addVitals([night(0), pulse(0, 63)] + values.enumerated().flatMap { index, value in
            [night(Int64(index) + 1), pulse(Int64(index) + 1, value)]
        }, now: now)
        let normal = HealthAdvisor.brief(s, now: now).normal(.restingHeart)
        check(normal?.high == 63 && normal?.status == .within,
              "a value inside the range on screen isn't above it (\(normal?.rangeText ?? "none"), \(normal?.high ?? 0))")
        check(normal?.standing(64) == .above && normal?.standing(57) == .below, "one outside it is")
    }

    // MARK: Weeks

    static func oneWeek() {
        // Weeks from Sunday. This one has 5,000 steps a day so far and the last had 6,000, but its Saturday, still among
        // the last 7 days, had 20,000.
        let s = store(), now = date(today + 10 * hour)
        var steps = [Int64: Int]()
        for back in Int64(1)...6 { steps[back] = 5_000; steps[back + 7] = 6_000; steps[back + 14] = 8_000 }
        steps[7] = 20_000
        steps[14] = 1_000
        s.addStepBins(steps.flatMap { walk($0.key, $0.value) }, now: now)
        func ask(_ question: String, _ firstWeekday: Int = 1) -> String {
            HealthAdvisor.answer(question, store: s, now: now, firstWeekday: firstWeekday)
        }
        let report = WeekReport.make(s, now: now, firstWeekday: 1), change = report.stepsChange ?? "none"
        check(change == "17% fewer than the same days last week", "the report's week (\(change))")
        for question in ["Am I walking more this week?", "Am I walking more than last week?",
                         "How do my steps compare with last week?"] {
            let answer = ask(question)
            check(answer.contains("This week you've averaged 5,000 steps a day so far, \(change)."),
                  "\(question) gets the report's own answer (\(answer))")
        }
        let last = ask("How many steps did I take last week?")
        check(last.contains("Last week you averaged 8,000 steps a day, 14% more than the week before."),
              "last week is the one before this one (\(last))")
        let lately = "Over the 7 days before today you averaged 7,143 steps a day, 35% more than the week before (5,286)."
        for question in ["Am I walking more lately?", "How much did I walk over the last week?",
                         "Did I walk much in the last 7 days?", "How much did I walk last weekend?"] {
            let answer = ask(question)
            check(answer.contains(lately), "\(question) is about the last 7 days (\(answer))")
        }
        let first = ask("Am I walking more this week?", 7)
        check(first.contains(lately), "on a week's first day no day of it is over yet (\(first))")
    }

    static func daysOfTheWeek() {
        // Nights of 6 h this week, of 7 h the week before.
        let s = store(), now = date(today + 10 * hour)
        s.addVitals((Int64(0)...13).map { night($0, $0 < 7 ? 360 : 420) }, now: now)
        func ask(_ question: String) -> String { HealthAdvisor.answer(question, store: s, now: now, firstWeekday: 1) }
        let current = ask("How did I sleep this week?"), last = ask("How did I sleep last week?")
        check(current.hasPrefix("This week you've slept 6 h a night on average, across 7 nights. That's 1 h less a night than "
                                + "the same days last week. "), "sleep of this week (\(current))")
        check(last.hasPrefix("Last week you slept 7 h a night on average, across 7 nights. "), "and of the last (\(last))")
        let few = store()
        few.addVitals([night(0)], now: now)
        few.addStepBins(walk(1, 6_000), now: now)
        let none = HealthAdvisor.answer("How did I sleep last week?", store: few, now: now, firstWeekday: 1)
        check(none.hasPrefix("Tether has no nights from last week. "), "a week without a night (\(none))")
        let still = HealthAdvisor.answer("How many steps did I take last week?", store: few, now: now, firstWeekday: 1)
        check(still.contains("Tether has no whole day of steps from last week."), "and one without steps (\(still))")
    }

    // MARK: A day the band hasn't sent the rest of

    /// Two weeks of nights, and of 7,800 steps a day but `yesterday` on the last one, which the band sent at 12:47.
    static func openYesterday(_ yesterday: Int) -> HealthStore {
        let s = store(), noon = today - day + 12 * hour + 47 * minute
        s.addStepBins((Int64(2)...14).flatMap { walk($0, 7_800) } + walk(1, yesterday), now: date(noon))
        s.addVitals((Int64(1)...14).flatMap { [night($0), pulse($0, 56)] }, now: date(noon))
        s.markSynced(date(noon))
        return s
    }

    static func dayStillOpen() {
        let s = openYesterday(2_500), now = date(today + 10 * hour), noon = today - day + 12 * hour + 47 * minute
        check(s.openDay(now: now) == "2026-12-25", "the rest of the day of the last sync is still on the band")
        check(s.openDay(now: date(noon + 5 * hour)) == nil, "but that same day is just today")
        check(store().openDay(now: now) == nil, "before the first sync no day is open")
        let steps = HealthAdvisor.brief(s, now: now).status.items[1]
        check(steps.score == nil && steps.value == "2,500 steps"
              && steps.detail == "Yesterday until \(clock(noon)), when your band last synced. "
              + "The day counts once the rest of it is in.", "its steps aren't scored yet (\(steps.detail))")
        let history = HealthAdvisor.statusHistory(s, now: now).days
        check(history.last?.score == HealthAdvisor.brief(s, now: now).status.score && history.last?.parts == [],
              "the history's last day is the ring's (\(history.last?.score ?? -1))")
        let ask = HealthAdvisor.answer("How many steps did I take yesterday?", store: s, now: now)
        check(ask.hasPrefix("Yesterday you had taken 2,500 steps by \(clock(noon)), when your band last synced. "),
              "Ask says until when (\(ask))")

        let met = HealthAdvisor.brief(openYesterday(6_200), now: now).status.items[1]
        check(met.score == 100 && met.detail == "Yesterday, 103% of your 6,000 step goal",
              "a goal already reached counts at once (\(met.detail))")

        // The next sync brings the rest.
        s.addStepBins(walk(1, 7_800), now: now)
        s.markSynced(now)
        let whole = HealthAdvisor.brief(s, now: now).status.items[1]
        check(s.openDay(now: now) == nil && whole.score == 100 && whole.value == "7,800 steps",
              "after the next sync the day counts (\(whole.detail))")
        // A sync that broke off can bring today's steps without having finished.
        let broken = openYesterday(2_500)
        broken.addStepBins(walk(0, 300), now: now)
        check(broken.openDay(now: now) == nil, "steps from today mean yesterday's are in")
    }

    static func reportsOfAnOpenDay() {
        let s = openYesterday(2_500), now = date(today + 10 * hour)
        let week = WeekReport.make(s, now: now, firstWeekday: 1)
        check(week.summary.averageSteps == 7_800 && week.summary.stepDays == 5
              && week.stepsChange == "about the same as the same days last week",
              "the weekly report leaves the day out, and that of the week before (\(week.stepsChange ?? "none"))")
        check(week.summary.nights == 6 && week.previous.nights == 6,
              "the nights up to it count, against as many of last week (\(week.previous.nights))")
        let sunday = WeekReport.make(s, now: date(today + day + 10 * hour), weeksBack: 1, firstWeekday: 1)
        check(sunday.summary.averageSteps == 7_800 && sunday.summary.stepDays == 5, "so does a week that has ended since")

        let normal = HealthAdvisor.normals(s, now: now)
        check(normal.days[.steps] == 13 && normal.normals.first { $0.metric == .steps }?.low == 7_300,
              "your usual steps come from whole days")
        let lately = HealthAdvisor.answer("Am I walking more lately?", store: s, now: now)
        check(lately.contains("On the 6 days recorded in the 7 before today you averaged 7,800 steps a day"),
              "and so does Ask's average (\(lately))")
        let doctor = DoctorReport.make(s, now: now, days: 14)
        check(doctor.stepsAverage == 7_800 && doctor.stepsDays == 12 && doctor.openDate.map(s.dayKey) == "2026-12-25",
              "the doctor's report says which day it left out (\(doctor.stepsAverage ?? 0), \(doctor.stepsDays))")
        s.markSynced(now)
        check(DoctorReport.make(s, now: now, days: 14).openDate == nil, "and has none after a sync today")
        check(HealthRules.averageSteps([7_800, 7_800, 2_500, nil], open: 2) == 7_800
              && HealthRules.averageSteps([nil, 2_500, nil], open: 1) == 2_500,
              "the average of steps on their screen, from that day only while there is no other")

        // Two quiet days after four weeks of others, then the one the band sent half of.
        let quiet = store(), noon = today - day + 12 * hour
        quiet.addStepBins((Int64(4)...28).flatMap { walk($0, 8_000) } + walk(3, 3_000) + walk(2, 3_000) + walk(1, 1_000),
                          now: date(noon))
        quiet.markSynced(date(noon))
        func warned() -> Bool { HealthAdvisor.brief(quiet, now: now).alerts.contains { $0.contains("for three days") } }
        check(!warned(), "half a day isn't the third quiet one")
        quiet.markSynced(now)
        check(warned(), "once it's all in, it is")
    }

    static func runsOverAnOpenDay() {
        let now = date(today + 10 * hour)
        func run(_ s: HealthStore, _ now: Date) -> [Int?] {
            let week = WeekReport.make(s, now: now, firstWeekday: 1)
            return [week.stepStreak?.current, week.sleepStreak?.current]
        }
        check(run(openYesterday(2_500), now) == [13, 14], "a day that isn't all in doesn't end the run of days")
        check(run(openYesterday(6_200), now) == [14, 14], "and joins it once it's at the goal")
        check(run(openYesterday(2_500), date(today + 2 * day + 10 * hour)) == [13, 14],
              "nor do the days since the last sync")
        let s = openYesterday(2_500)
        s.markSynced(now)
        check(run(s, now) == [0, 14], "a whole day under the goal does")
        s.addStepBins(walk(0, 300), now: date(today + day + hour))
        s.markSynced(date(today + day + hour))
        check(run(s, date(today + day + 10 * hour)) == [0, 0], "and so does a night that didn't come with the sync after it")
    }

    // MARK: The line under the health status

    static func lineOfTheDay() {
        let now = date(today + 10 * hour)
        /// Two weeks of nights of 8 h at 60 bpm, on every third of them 65, and of 7,000 steps a day.
        func line(night last: Int64? = 480, resting: Int = 60, yesterday: Int = 7_000, today steps: Int = 0,
                  always: Bool = true) -> String {
            let s = store()
            s.addStepBins((Int64(2)...14).flatMap { walk($0, always ? 7_000 : 0) } + walk(1, yesterday) + walk(0, steps),
                          now: now)
            if always {
                s.addVitals((Int64(1)...14).flatMap { [night($0), pulse($0, $0 % 3 == 0 ? 65 : 60)] }, now: now)
            }
            if let last { s.addVitals([night(0, last)] + (always ? [pulse(0, resting)] : []), now: now) }
            s.markSynced(now)
            return HealthAdvisor.brief(s, now: now).status.headline
        }
        let all = line()
        check(all == "Sleep, steps and resting heart rate all look on track.", "nothing out of the usual (\(all))")
        let walked = line(yesterday: 2_000, today: 6_100), still = line(yesterday: 2_000, today: 3_000)
        check(walked == "Yesterday was quieter than your step goal, but you've already reached today's.",
              "a walk isn't suggested once today's goal is reached (\(walked))")
        check(still == "Yesterday was quieter than your step goal. Try to fit in a walk today.", "before that it is (\(still))")
        let upper = line(resting: 65), above = line(resting: 67)
        check(upper == "Your resting heart rate is in the upper part of your usual range, so take it a little easier today.",
              "a heart rate inside your usual range isn't called up (\(upper))")
        check(above.hasPrefix("Your resting heart rate is up, so take it easier today."), "one above it is (\(above))")
        let short = line(night: 415)
        check(short == "Mostly on track, but last night was short.", "Sleep habits calls the same night short (\(short))")
        let alone = line(night: nil, always: false)
        check(alone == "This comes from yesterday's steps alone: Tether has no sleep from last night.",
              "a score from steps alone says so (\(alone))")
        let two = line(always: false)
        check(two == "Sleep and steps both look on track.", "it names only what was measured (\(two))")

        // A steady heart rate of 60, and 63 today: out of the usual 58 to 62 while still a good score.
        let s = store()
        s.addVitals((Int64(0)...14).flatMap { [night($0), pulse($0, $0 == 0 ? 63 : 60)] }, now: now)
        s.addStepBins((Int64(1)...14).flatMap { walk($0, 7_000) }, now: now)
        let high = HealthAdvisor.brief(s, now: now).status
        check(high.headline == "Mostly on track, but your resting heart rate is above your usual range."
              && high.level == .great, "a heart rate above your usual shows with a good score too (\(high.headline))")
    }

    // MARK: Best day and short nights

    static func bestDay() {
        // Two weeks of nights of 7 h 30 min; the band on the charger one night, after 8,000 steps.
        let s = store(), now = date(today + 10 * hour)
        s.addVitals((Int64(0)...14).filter { $0 != 3 }.flatMap { [night($0, 450), pulse($0, 56)] }, now: now)
        s.addStepBins((Int64(1)...15).flatMap { walk($0, 8_000) }, now: now)
        s.markSynced(now)
        let history = HealthAdvisor.statusHistory(s, now: now), charger = history.days.first { $0.day == "2026-12-23" }
        check(charger?.score == 100 && charger?.parts == [.activity] && charger?.basis == "steps only"
              && charger?.isWhole == false, "a day scored on its steps alone gets 100 (\(charger?.basis ?? "none"))")
        check(history.best?.day == "2026-12-26" && history.best?.score == 98 && history.best?.basis == nil,
              "but the best day is one with all three parts (\(history.best?.day ?? "none"))")
        let young = HealthStatusHistory(days: Array(history.days.prefix { $0.day <= "2026-12-14" }))
        check(young.best != nil && young.best?.basis == "without heart rate",
              "as long as there is one (\(young.best?.basis ?? "none"))")
    }

    static func shortNights() {
        // Three short nights, last night the third, among ten.
        let s = store(), now = date(today + 10 * hour)
        s.addVitals((Int64(0)...9).map { night($0, [0, 4, 8].contains($0) ? 360 : 480) }, now: now)
        s.addStepBins((Int64(1)...9).flatMap { walk($0, 5_000) } + walk(0, 100), now: now)
        s.markSynced(now)
        let habits = SleepHabits.make(s, now: now, goal: 480)
        check(habits.shortNights?.short == 3 && habits.shortNights?.other == 7
              && habits.shortNightLines.first == "3 of your 10 nights in the last 30 days were short, under 7 h.",
              "last night is one of the last 30 days' (\(habits.shortNightLines.first ?? "none"))")
        check(habits.shortNights?.stepsAfterShort == nil && habits.shortNights?.stepsAfterOther == 5_000,
              "but the steps of the day after it aren't all in")
    }

    // MARK: Resting heart rate

    static func restingHeartRate() {
        let s = store(), now = date(today + 10 * hour)
        // The band's heart rate of three days, a night only on the last two, and that of today with too little sleep.
        let early = (0...2).flatMap { back in
            (Int64(6)..<36).map { slot -> VitalRecord in
                let at = today - Int64(back) * day + slot * 10 * minute
                return VitalRecord(type: 10, start: at, end: at + 10 * minute, value: 58, min: 58, max: 58)
            }
        }
        s.addVitals(early + [night(1), night(0, 120)], now: now)
        func note(_ back: Int64) -> String { HealthRules.restingNote(s.heartDay(s.dayKey(date(today - back * day + hour)))) }
        check(s.heartDay("2026-12-24").resting == 58 && note(2).contains("between 1 and 6 in the morning"),
              "before the first night the number is from the early morning (\(note(2)))")
        check(note(1) == "Resting is your lowest 10-minute average while you slept.", "with a night it's from sleep")
        check(s.heartDay("2026-12-26").resting == nil
              && note(0) == "Resting heart rate needs a night of 3 hours or more with heart rate readings.",
              "a night too short to have one is still a night (\(note(0)))")
        check(note(5) == "Resting heart rate needs a night with your band.", "without a night it takes one")
        let heart = HealthAdvisor.brief(s, now: now).status.items[2]
        check(heart.value == nil && heart.detail == "It takes a night of 3 hours or more with heart rate readings.",
              "the health status says the same (\(heart.detail))")

        let fresh = store()
        fresh.addVitals(early, now: now)
        let first = HealthAdvisor.answer("What's my resting heart rate?", store: fresh, now: now)
        check(first.hasPrefix("Your resting heart rate today is 58 bpm")
              && first.contains("the lowest 10-minute average between 1 and 6 in the morning."),
              "and Ask says how it was measured (\(first))")
        fresh.addVitals([night(0)], now: now)
        check(HealthAdvisor.answer("What's my resting heart rate?", store: fresh, now: now)
                .hasSuffix("Resting heart rate here is the lowest 10-minute average while you slept."), "also from a night")
        check(HealthAdvisor.brief(fresh, now: now).status.items[2].detail
              == "Counts once Tether knows your normal, after 7 nights.", "your normal takes nights")
    }

    // MARK: Words

    static func words() {
        check(HealthAdvisor.stepCount(1) == "1 step" && HealthAdvisor.stepCount(0) == "0 steps"
              && HealthAdvisor.stepCount(7_400) == "7,400 steps", "one step is one step")
        let s = store(), now = date(today + 10 * hour)
        s.addStepBins(walk(1, 5_900) + [StepBin(start: today - day + 20 * hour, count: 85, walk: 85, run: 0, distance: 60,
                                                calories: 1, duration: 60_000)], now: now)
        s.markSynced(now)
        let steps = HealthAdvisor.brief(s, now: now).status.items[1]
        check(steps.value == "5,985 steps" && steps.detail == "Yesterday, 99% of your 6,000 step goal",
              "a goal just missed isn't at 100% (\(steps.detail))")
        check(Workout.minutes(1_770) == 30 && Workout.minutes(1_769) == 29 && Workout.minutes(29) == 0,
              "a workout's minutes are rounded, not cut")

        // 8 h of sleep with little deep sleep and much REM, then the other way round.
        for (deep, rem) in [(Int64(20), Int64(200)), (180, 20), (80, 110)] {
            let s = store(), start = today - hour
            s.addVitals([night(0)], now: now)
            var from: Int64 = 0, stages: [SleepStageRecord] = []
            for (kind, end) in [(HealthCodec.SleepStageKind.deep, deep), (HealthCodec.SleepStageKind.rem, deep + rem),
                                (HealthCodec.SleepStageKind.light, 480)] {
                stages.append(SleepStageRecord(sleepId: "night0", start: start + from * minute, end: start + end * minute,
                                               kind: kind))
                from = end
            }
            s.addSleepStages(stages, now: now)
            let notes = s.latestSleep().map { SleepInsights.notes(for: $0, nights: []) } ?? []
            let ranges = notes.filter { $0.contains("13 to 23%") || $0.contains("20 to 25%") }
            check(ranges.count == 2 && ranges.allSatisfy { $0.contains("usual for adults") },
                  "the usual shares of deep and REM sleep are those of adults, not yours (\(notes))")
        }
    }
}
