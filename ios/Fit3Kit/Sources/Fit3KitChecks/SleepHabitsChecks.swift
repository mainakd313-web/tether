// Tether for iPhone. Checks for sleep habits (SleepHabits), run by main.swift: the usual bedtime and wake-up
// and how steady they are, sleep owed against the goal, naps, and short nights with the days after them.
// Synthetic data only: made-up nights, nothing taken from a real band.
import Foundation
import Fit3Kit

func runSleepHabitsChecks() {
    let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    // Sunday 20 December 2026, 14:30 UTC.
    let today = ms("2026-12-20T00:00:00Z")
    let now = Date(timeIntervalSince1970: TimeInterval(today + 14 * hour + 30 * minute) / 1000)

    /// A night that ended `back` days ago, its times in minutes after noon the day before.
    func night(_ back: Int64, bedtime: Int64, wake: Int64) -> VitalRecord {
        let noonBefore = today - back * day - 12 * hour
        return VitalRecord(type: 16, start: noonBefore + bedtime * minute, end: noonBefore + wake * minute, value: nil,
                           uuid: "night\(back)")
    }
    func heart(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }
    /// `count` one-minute bins of 500 steps, an hour apart from 06:00.
    func steps(_ back: Int64, count: Int64) -> [StepBin] {
        (0..<count).map { StepBin(start: today - back * day + (6 + $0) * hour, count: 500, walk: 500, run: 0,
                                  distance: 400, calories: 20, duration: 60_000) }
    }

    // The last two weeks: asleep at 23:00 or 23:40 on alternate nights, up at 07:00, so 8 h or 7 h 20 min,
    // with a 45-minute nap on the 18th. Before that, four 6 h nights (asleep at 01:00) and eight of 8 h.
    // The short nights have a resting heart rate of 66 and 4,000 steps on the day after; the others 60 and 8,000.
    let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    var vitals: [VitalRecord] = []
    var bins: [StepBin] = []
    for back in Int64(0)...25 {
        let short = (14...17).contains(back)
        let bedtime: Int64 = short ? 780 : (back < 14 && back % 2 == 1 ? 700 : 660)
        vitals.append(night(back, bedtime: bedtime, wake: 1140))
        guard back > 0 else { continue }
        let start = today - back * day
        vitals += [heart(start + 3 * hour, short ? 66 : 60), heart(start + 15 * hour, 85)]
        bins += steps(back, count: short ? 8 : 16)
    }
    let napStart = today - 2 * day + 14 * hour
    vitals.append(VitalRecord(type: 16, start: napStart, end: napStart + 45 * minute, value: nil, uuid: "nap"))
    store.addVitals(vitals, now: now)
    store.addStepBins(bins, now: now)

    let habits = SleepHabits.make(store, now: now, goal: 480)
    check(habits.nights.count == 14 && habits.nights.first?.day == "2026-12-07" && habits.nights.last?.day == "2026-12-20",
          "two weeks of nights, oldest first")
    check(habits.nights.last?.bedtime == 660 && habits.nights.last?.wake == 1140 && habits.nights.last?.minutes == 480,
          "a night's times are minutes after noon the day before")
    check(habits.bedtime?.typical == 680 && habits.bedtime?.early == 660 && habits.bedtime?.late == 700
          && habits.bedtime?.spread == 20 && habits.bedtime?.regularity == .steady, "the usual bedtime, and how steady it is")
    check(habits.wake?.typical == 1140 && habits.wake?.spread == 0 && habits.wake?.regularity == .steady, "the usual wake-up")
    check(habits.balance == -120 && habits.balanceNights == 7 && habits.balanceText == "2 h short of your goal"
          && habits.balanceSpan == "over the last 7 nights", "sleep owed over the last 7 nights")
    check(habits.naps == 1 && habits.napMinutes == 45 && habits.nights.first { $0.naps == 1 }?.day == "2026-12-18",
          "the naps of the last two weeks")
    check(habits.shortNights?.short == 4 && habits.shortNights?.other == 22 && habits.shortUnder == 420,
          "short nights in the last 30 days, last night among them")
    check(habits.shortNightLines == [
        "4 of your 26 nights in the last 30 days were short, under 7 h.",
        "In them your resting heart rate averaged 66 bpm, against 60 bpm in the others.",
        "You took 4,000 steps the next day on average, against 8,000 after the others.",
    ], "the resting heart rate in short nights, and the steps on the days after them")

    check(SleepHabits.Regularity(spread: 30) == .steady && SleepHabits.Regularity(spread: 31) == .fairlySteady
          && SleepHabits.Regularity(spread: 60) == .fairlySteady && SleepHabits.Regularity(spread: 61) == .irregular,
          "regularity's edges")

    // Five nights of 8 h 9 min: too few for a usual time, a little over the goal, nothing to compare.
    let few = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    few.addVitals((Int64(0)...4).map { night($0, bedtime: 651, wake: 1140) }, now: now)
    let early = SleepHabits.make(few, now: now, goal: 480)
    check(early.nights.count == 5 && early.bedtime == nil && early.wake == nil, "no usual times before 7 nights")
    check(early.balance == 45 && early.balanceText == "45 min over your goal"
          && early.balanceSpan == "over the 5 nights recorded in the last 7 days", "sleep over the goal, on fewer nights")
    check(early.shortNights == nil && early.shortNightLines.isEmpty, "no comparison without 3 short nights and 3 others")
    let onGoal = SleepHabits.make(few, now: now, goal: 489)
    check(onGoal.balanceText == "Right on your goal", "close to the goal is on it")

    let empty = SleepHabits.make(HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")), now: now)
    check(empty.nights.isEmpty && empty.bedtime == nil && empty.balance == nil && empty.balanceText == nil
          && empty.naps == 0 && empty.shortNights == nil && empty.goal == UserProfile.defaultSleepGoal, "no nights yet")
}
