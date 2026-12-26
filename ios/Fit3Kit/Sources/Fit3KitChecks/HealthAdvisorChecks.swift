// Tether for iPhone. Checks for the Health tab's rules (HealthAdvisor), run by main.swift: your normal over
// the last 4 weeks, today against it, the alerts, and answers to plain questions.
// Synthetic data only: two made-up weeks, nothing taken from a real band.
import Foundation
import Fit3Kit

func runHealthAdvisorChecks() {
    let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    let today = ms("2026-12-20T00:00:00Z")
    let now = Date(timeIntervalSince1970: TimeInterval(today + 14 * hour + 30 * minute) / 1000)  // 14:30
    let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))

    func steps(onDayStarting start: Int64, hours: ClosedRange<Int64>) -> [StepBin] {
        hours.map { StepBin(start: start + $0 * hour, count: 600, walk: 600, run: 0, distance: 450, calories: 20,
                            duration: 600_000) }
    }
    func heart(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }
    var bins: [StepBin] = []
    var vitals: [VitalRecord] = []
    for back in Int64(1)...14 {
        let start = today - back * day
        bins += steps(onDayStarting: start, hours: 8...20)                       // 7,800 a day
        vitals += [heart(start + 3 * hour, 58 + Int(back % 5)), heart(start + 15 * hour, 80)]
        let end = start + 6 * hour + 30 * minute
        vitals.append(VitalRecord(type: 16, start: end - 450 * minute, end: end, value: nil, uuid: "night\(back)"))
    }
    bins += steps(onDayStarting: today, hours: 8...13)                            // 3,600 by 14:30
    vitals += [heart(today + 3 * hour, 72),
               VitalRecord(type: 16, start: today - 30 * minute, end: today + 4 * hour + 30 * minute, value: nil,
                           uuid: "lastnight")]
    store.addStepBins(bins, now: now)
    store.addVitals(vitals, now: now)

    func grouped(_ n: Int, _ region: String) -> String { HealthAdvisor.grouped(n, locale: Locale(identifier: region)) }
    check(grouped(7_421, "en_US") == "7,421" && grouped(7_421, "en_DE") == "7.421" && grouped(128_421, "en_IN") == "1,28,421",
          "numbers are written as the iPhone's region writes them")

    let brief = HealthAdvisor.brief(store, now: now)
    check(brief.normal(.sleep)?.typical == 450 && brief.normal(.sleep)?.days == 14, "your normal sleep from past nights")
    check(brief.normal(.steps)?.typical == 7_800 && brief.normal(.steps)?.typicalByNow == 4_200,
          "your normal steps, and what you usually have by now")
    check(brief.normal(.restingHeart)?.status == .above && brief.normal(.deepSleep) == nil,
          "today's resting heart rate is above your normal; no deep sleep normal without stages")
    check(brief.summary.first?.hasPrefix("Last night you slept 5 h, 2 h 30 min less than your normal of 7 h 30 min") == true,
          "the summary compares last night with your normal")
    check(brief.summary.contains { $0.hasPrefix("3,600 steps so far today, about what you usually have by now") },
          "the summary compares today's steps with the same time on other days")
    check(brief.summary.contains { $0.hasPrefix("Resting heart rate 72 bpm, above your normal") },
          "the summary says where today's resting heart rate stands")
    check(brief.alerts.contains { $0.hasPrefix("Your resting heart rate today, 72 bpm, is above your normal") },
          "a resting heart rate well above your normal is flagged")
    check(!brief.alerts.contains { $0.contains("three nights running") }, "one short night isn't flagged as a run")

    func answer(_ q: String) -> String { HealthAdvisor.answer(q, store: store, now: now) }
    check(answer("How did I sleep last night?").hasPrefix("Last night you slept 5 h, "), "a sleep question")
    check(answer("What's normal for me?").hasPrefix("Over your last 28 days:"), "a question about your normal")
    check(answer("Am I walking more lately?").contains("averaged 7,800 steps a day, the same as the week before"),
          "a steps question compares the last 7 days with the 7 before")
    check(answer("What's my resting heart rate?").hasPrefix("Your resting heart rate today is 72 bpm"), "a heart question")
    check(answer("How stressed have I been?").hasPrefix("Your band hasn't measured your stress"),
          "a question about numbers the band hasn't measured says so")
    check(answer("How much deep sleep do I get?").hasPrefix("There are no sleep stages yet"),
          "a stages question without stages says so")
    check(answer("Tell me a joke").hasPrefix("I can answer questions"), "anything else gets what Tether can answer")

    // The health status round the profile picture.
    let status = brief.status
    check(status.items.map(\.part) == [.sleep, .activity, .heart], "the health status has its three parts in order")
    check(status.items[0].score == 63 && status.items[0].value == "5 h"
          && status.items[0].detail == "Last night, 63% of your 8 h goal", "sleep counts last night against the sleep goal")
    check(status.items[1].score == 100 && status.items[1].value == "7,800 steps"
          && status.items[1].detail == "Yesterday, 130% of your 6,000 step goal",
          "activity counts yesterday's steps against the step goal, up to 100")
    check(status.items[2].score == 0 && status.items[2].value == "72 bpm"
          && status.items[2].detail == "Today, 12 bpm above your usual 60 bpm",
          "a resting heart rate well above your usual scores low")
    check(status.score == 55 && status.level == .fair, "the parts weigh 40, 30 and 30")
    check(status.headline.hasPrefix("Your resting heart rate is up"), "the weakest part leads the headline")
    check(brief.daysOfData == 14, "days of data for your normal")
    let goals = HealthAdvisor.brief(store, now: now, goals: HealthGoals(steps: 10_000, sleepMinutes: 300)).status
    check(goals.items[0].score == 100 && goals.items[1].score == 78 && goals.score == 63 && goals.level == .good
          && goals.items[0].detail == "Last night, 100% of your 5 h goal", "the goals set the scores")
    check(HealthStatus.Level(score: 80) == .great && HealthStatus.Level(score: 79) == .good
          && HealthStatus.Level(score: 40) == .fair && HealthStatus.Level(score: 39) == .low, "the levels' edges")

    let empty = HealthAdvisor.brief(HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")), now: now)
    check(empty.normals.isEmpty && empty.summary == ["Wear your band and let it sync to see your day here."]
          && empty.alerts.isEmpty, "without data the Health tab asks you to wear the band")
    check(empty.status.score == nil && empty.status.items.allSatisfy { $0.score == nil && $0.value == nil }
          && empty.status.headline.hasPrefix("Wear your band") && empty.daysOfData == 0,
          "without data there is no health status yet, and each part says how to get it")

    // Your usual, on the screens of steps, heart rate and sleep.
    let usual = HealthAdvisor.normals(store, now: now)
    check(usual.normals == brief.normals && usual.daysOfData == 14, "the metric screens get the Health tab's normals")
    let sleepNormal = brief.normal(.sleep)
    check(sleepNormal?.low == 430 && sleepNormal?.high == 470 && sleepNormal?.standing(300) == .below
          && sleepNormal?.standing(450) == .within && sleepNormal?.standing(500) == .above,
          "any night stands against the usual range")

    // The health status of the last 30 days, under the ring.
    let history = HealthAdvisor.statusHistory(store, now: now)
    func scoreOn(_ key: String) -> Int? { history.days.first { $0.day == key }?.score }
    check(history.days.count == 30 && history.days.first?.day == "2026-11-21" && history.days.last?.day == "2026-12-20"
          && history.days.last?.isToday == true && history.days.dropLast().allSatisfy { !$0.isToday },
          "the history covers the last 30 days, today last")
    check(history.days.last?.score == brief.status.score && brief.status.score == 55, "today's score in the history is the ring's")
    check(history.days.prefix(while: { $0.day < "2026-12-06" }).allSatisfy { $0.score == nil } && history.scored.count == 15,
          "a day without a night, steps the day before or a resting heart rate has no score")
    check(scoreOn("2026-12-06") == 94 && scoreOn("2026-12-07") == 97,
          "before there's a normal, a past day is scored on its night and the steps of the day before")
    check(scoreOn("2026-12-13") == 98 && scoreOn("2026-12-16") == 95,
          "with 7 days behind it, a day's resting heart rate counts against the normal before it")
    check(history.average == 94 && history.count(.great) == 14 && history.count(.fair) == 1
          && history.best?.day == "2026-12-19" && history.levelsText == "Great on 14 days and fair on 1",
          "the history's average, best day and levels")
    let quiet = HealthAdvisor.statusHistory(HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")), now: now)
    check(quiet.days.count == 30 && quiet.average == nil && quiet.best == nil && quiet.levelsText == nil,
          "without data the history has no scores")
}
