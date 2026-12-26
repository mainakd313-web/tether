// Tether for iPhone. Checks for the weekly report (WeekReport), run by main.swift: the week's days against
// the same days of the week before, the words, the best day and the streaks.
// Synthetic data only: made-up weeks, nothing taken from a real band.
import Foundation
import Fit3Kit

func runWeekReportChecks() {
    let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    // Thursday 17 December 2026, 14:30 UTC. Weeks from Monday: this week runs 14-20 December, the last 7-13.
    let today = ms("2026-12-17T00:00:00Z")
    let now = Date(timeIntervalSince1970: TimeInterval(today + 14 * hour + 30 * minute) / 1000)
    let goals = HealthGoals(steps: 6000, sleepMinutes: 480)

    /// 600 steps at the start of each hour from 08:00, in one-minute bins: a minute of active time and 450 m each.
    func steps(_ dayStart: Int64, hours: Int64) -> [StepBin] {
        (0..<hours).map { StepBin(start: dayStart + (8 + $0) * hour, count: 600, walk: 600, run: 0, distance: 450,
                                  calories: 20, duration: 600_000) }
    }
    func heart(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }
    func workout(_ id: String, back: Int64) -> Workout {
        let start = today - back * day + 7 * hour
        return Workout(id: id, kind: 1001, start: start, end: start + 30 * minute, activeMs: 1_800_000, distance: 2500)
    }

    // The week before: 6,000 steps a day (3,000 on the Thursday), 7 h nights, resting 60. This week: 8,400,
    // 9,000 and 7,800 steps, three 8 h nights at 57 and a 5 h one last night at 53; today 3,000 steps by now.
    let plan: [(back: Int64, hours: Int64, sleep: Int64, resting: Int)] = [
        (10, 10, 420, 60), (9, 10, 420, 60), (8, 10, 420, 60), (7, 5, 420, 60), (6, 10, 420, 60), (5, 10, 420, 60),
        (4, 10, 420, 60), (3, 14, 480, 57), (2, 15, 480, 57), (1, 13, 480, 57), (0, 5, 300, 53),
    ]
    let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    var bins: [StepBin] = []
    var vitals: [VitalRecord] = []
    for p in plan {
        let start = today - p.back * day
        bins += steps(start, hours: p.hours)
        let end = start + 6 * hour + 30 * minute
        vitals.append(VitalRecord(type: 16, start: end - p.sleep * minute, end: end, value: nil, uuid: "night\(p.back)"))
        vitals += [heart(start + 3 * hour, p.resting), heart(start + 10 * hour, 80)]
    }
    store.addStepBins(bins, now: now)
    store.addVitals(vitals, now: now)
    store.addWorkouts([workout("a", back: 9), workout("b", back: 6), workout("c", back: 2)], now: now)

    let week = WeekReport.make(store, now: now, firstWeekday: 2, goals: goals)
    check(week.isCurrent && week.first == "2026-12-14" && week.last == "2026-12-20"
          && week.previousDays.first?.day == "2026-12-07", "the week runs from Monday, after the week before")
    check(week.days[3].isToday && !week.days[2].isFuture && week.days[4].isFuture && week.daysCounted == 4,
          "today and the days to come")
    check(week.days[4].steps == 0 && !week.days[4].hasSteps && week.days[4].sleepMinutes == nil
          && week.days[4].resting == nil, "days to come have nothing")
    check(week.summary.stepDays == 3 && week.summary.averageSteps == 8_400 && week.previous.averageSteps == 6_000,
          "steps count on the days that are over, against the same days last week")
    check(week.stepsChange == "40% more than the same days last week", "the steps change in words")
    check(week.summary.nights == 4 && week.summary.averageSleep == 435 && week.previous.averageSleep == 420
          && week.sleepChange == "15 min more a night than the same days last week",
          "sleep counts up to last night's, against the same nights last week")
    check(week.summary.averageResting == 56 && week.previous.averageResting == 60
          && week.restingChange == "4 bpm lower than the same days last week",
          "the resting heart rate counts up to last night's too, as that night is over")
    check(week.summary.averageActive == 14 && week.previous.averageActive == 10
          && week.activeChange == "4 min more a day than the same days last week", "active time a day")
    check(week.workouts.map(\.id) == ["c"] && week.summary.workouts == 1 && week.previous.workouts == 1
          && week.summary.workoutSeconds == 1800 && week.workoutsChange == "as many as the same days last week",
          "workouts up to today, against the same days last week")
    check(week.totalSteps == 28_200 && week.distance == 21_150, "the week's steps and distance so far, today's included")
    check(week.bestDay?.day == "2026-12-15" && week.bestDay?.steps == 9_000, "the best day")
    check(week.stepGoalDays == 3 && week.sleepGoalNights == 3 && week.longestNight?.day == "2026-12-14",
          "days at the step goal, nights at the sleep goal and the longest night")
    check(week.stepStreak == WeekReport.Streak(current: 6, longest: 6),
          "the step streak runs back from yesterday until today reaches the goal, over the short day before")
    check(week.sleepStreak == WeekReport.Streak(current: 0, longest: 3), "a short night last night ends the sleep streak")

    let last = WeekReport.make(store, now: now, weeksBack: 1, firstWeekday: 2, goals: goals)
    check(!last.isCurrent && last.first == "2026-12-07" && last.stepStreak == nil && last.sleepStreak == nil
          && last.comparedWith == "the week before", "a past week, without streaks")
    check(last.summary.stepDays == 7 && last.summary.averageSteps == 5_571 && last.previous.averageSteps == nil
          && last.stepsChange == nil, "a past week counts all seven days; with nothing the week before, no comparison")
    check(last.workouts.map(\.id) == ["b", "a"] && last.summary.workouts == 2
          && last.workoutsChange == "2 more than the week before", "a past week's workouts, newest first")

    let fromSunday = WeekReport.make(store, now: now, firstWeekday: 1, goals: goals)
    check(fromSunday.first == "2026-12-13" && fromSunday.days[4].isToday && fromSunday.summary.stepDays == 4,
          "weeks can start on Sunday")

    let monday = Date(timeIntervalSince1970: TimeInterval(today - 3 * day + 10 * hour) / 1000)
    let firstDay = WeekReport.make(store, now: monday, firstWeekday: 2, goals: goals)
    check(firstDay.summary.averageSteps == nil && firstDay.summary.averageSleep == 480
          && firstDay.summary.averageResting == 57 && firstDay.daysCounted == 1
          && firstDay.sleepChange == "1 h more a night than the same days last week",
          "on a week's first day only last night counts so far")

    let joined = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    joined.addStepBins(steps(today - day, hours: 10), now: now)
    let firstDays = WeekReport.make(joined, now: now, firstWeekday: 2, goals: goals)
    check(firstDays.stepGoalDays == 1 && firstDays.daysCounted == 2,
          "days from before the band aren't missed goals; today counts")

    let quiet = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    var quietBins: [StepBin] = []
    for back in Int64(1)...10 { quietBins += steps(today - back * day, hours: back >= 4 ? 10 : 5) }
    quiet.addStepBins(quietBins, now: now)
    let down = WeekReport.make(quiet, now: now, firstWeekday: 2, goals: goals)
    check(down.stepsChange == "50% fewer than the same days last week"
          && down.activeChange == "5 min less a day than the same days last week", "fewer steps and less active time")
    let steady = WeekReport.make(quiet, now: now, weeksBack: 1, firstWeekday: 2, goals: goals)
    check(steady.summary.averageActive == 10 && steady.activeChange == nil, "no active time change without the week before")

    let noGoals = WeekReport.make(store, now: now, firstWeekday: 2, goals: HealthGoals(steps: 0, sleepMinutes: 0))
    check(noGoals.stepStreak == nil && noGoals.sleepStreak == nil && noGoals.stepGoalDays == 0
          && noGoals.sleepGoalNights == 0, "without goals there are no streaks")

    let empty = WeekReport.make(HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")), now: now,
                                firstWeekday: 2, goals: goals)
    check(!empty.hasData && empty.summary == WeekReport.Summary() && empty.stepsChange == nil
          && empty.workoutsChange == nil && empty.bestDay == nil
          && empty.stepStreak == WeekReport.Streak(current: 0, longest: 0), "an empty week")
}
