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

    let brief = HealthAdvisor.brief(store, now: now)
    check(brief.normal(.sleep)?.typical == 450 && brief.normal(.sleep)?.days == 14, "your normal sleep from past nights")
    check(brief.normal(.steps)?.typical == 7_800 && brief.normal(.steps)?.typicalByNow == 3_600,
          "your normal steps, and what you usually have by now")
    check(brief.normal(.restingHeart)?.status == .above && brief.normal(.deepSleep) == nil,
          "today's resting heart rate is above your normal; no deep sleep normal without stages")
    check(brief.summary.first?.hasPrefix("Last night you slept 5 h 0 min, 2 h 30 min less than your normal of 7 h 30 min") == true,
          "the summary compares last night with your normal")
    check(brief.summary.contains { $0.hasPrefix("3,600 steps so far today, about what you usually have by now") },
          "the summary compares today's steps with the same time on other days")
    check(brief.summary.contains { $0.hasPrefix("Resting heart rate 72 bpm, above your normal") },
          "the summary says where today's resting heart rate stands")
    check(brief.alerts.contains { $0.hasPrefix("Your resting heart rate today, 72 bpm, is above your normal") },
          "a resting heart rate well above your normal is flagged")
    check(!brief.alerts.contains { $0.contains("three nights running") }, "one short night isn't flagged as a run")

    func answer(_ q: String) -> String { HealthAdvisor.answer(q, store: store, now: now) }
    check(answer("How did I sleep last night?").hasPrefix("Last night you slept 5 h 0 min"), "a sleep question")
    check(answer("What's normal for me?").hasPrefix("Over your last 28 days:"), "a question about your normal")
    check(answer("Am I walking more this week?").contains("averaged 7,800 steps a day, the same as the week before"),
          "a steps question compares this week with the last")
    check(answer("What's my resting heart rate?").hasPrefix("Your resting heart rate today is 72 bpm"), "a heart question")
    check(answer("How stressed have I been?").hasPrefix("Your band hasn't measured your stress"),
          "a question about numbers the band hasn't measured says so")
    check(answer("How much deep sleep do I get?").hasPrefix("There are no sleep stages yet"),
          "a stages question without stages says so")
    check(answer("Tell me a joke").hasPrefix("I can answer questions"), "anything else gets what Tether can answer")

    let empty = HealthAdvisor.brief(HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")), now: now)
    check(empty.normals.isEmpty && empty.summary == ["Wear your band and let it sync to see your day here."]
          && empty.alerts.isEmpty, "without data the Health tab asks you to wear the band")
}
