// Checks for the report for a doctor (DoctorReport), on made-up data.
import Foundation
import Fit3Kit

func runDoctorReportChecks() {
    let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000
    // Sunday 20 December 2026, 14:30 UTC.
    let today = ms("2026-12-20T00:00:00Z")
    let now = Date(timeIntervalSince1970: TimeInterval(today + 14 * hour + 30 * minute) / 1000)
    func emptyStore() -> HealthStore { HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC")) }

    let empty = DoctorReport.make(emptyStore(), now: now, days: 14)
    check(!empty.hasData && empty.restingAverage == nil && empty.sleepAverage == nil && empty.bedtime == nil
          && empty.spo2Average == nil && empty.stepsAverage == nil && empty.workouts.isEmpty,
          "a report from an empty store has nothing in it")
    check(empty.days == 14 && empty.firstDay == "2026-12-07" && empty.lastDay == "2026-12-20",
          "a two-week report runs up to today")
    check(DoctorReport.make(emptyStore(), now: now, days: 90).days == 30,
          "a report reaches back no further than the 30 days of heart rate and sleep Tether keeps")

    // Each of the last 30 days: asleep 23:00 to 07:00 (8 h), except 01:30 to 07:00 (5 h 30 min) on the 15th and
    // 17th; a resting heart rate of 58 (64 on the 18th, 50 on 30 November) and 90 in the afternoon; 8,000 steps,
    // with 2,000 so far today. A 45-minute nap on the 18th.
    let store = emptyStore()
    var vitals: [VitalRecord] = []
    var bins: [StepBin] = []
    for back in Int64(0)...29 {
        let start = today - back * day
        let short = back == 3 || back == 5
        vitals.append(VitalRecord(type: 16, start: start + (short ? 90 : -60) * minute, end: start + 7 * hour,
                                  value: nil, uuid: "night\(back)"))
        let resting = back == 2 ? 64 : back == 20 ? 50 : 58
        vitals.append(VitalRecord(type: 10, start: start + 3 * hour, end: start + 3 * hour + 10 * minute,
                                  value: resting, min: resting, max: resting))
        if back > 0 {
            vitals.append(VitalRecord(type: 10, start: start + 15 * hour, end: start + 15 * hour + 10 * minute,
                                      value: 90, min: 90, max: 90))
        }
        for k in Int64(0)..<(back == 0 ? 2 : 8) {
            bins.append(StepBin(start: start + (8 + k) * hour, count: 1000, walk: 1000, run: 0, distance: 800,
                                calories: 40, duration: 60_000))
        }
    }
    let napStart = today - 2 * day + 14 * hour
    vitals.append(VitalRecord(type: 16, start: napStart, end: napStart + 45 * minute, value: nil, uuid: "nap"))
    for (back, value) in [(Int64(1), 97), (4, 93), (10, 89), (20, 96)] {
        vitals.append(VitalRecord(type: 112, start: today - back * day + 10 * hour, end: nil, value: value))
    }
    for (back, value) in [(Int64(1), 30), (3, 70), (12, 50), (25, 40)] {
        vitals.append(VitalRecord(type: 19, start: today - back * day + 11 * hour, end: nil, value: value))
    }
    store.addVitals(vitals, now: now)
    store.addStepBins(bins, now: now)
    let walkStart = today - 2 * day + 18 * hour
    let runStart = today - 20 * day + 18 * hour
    store.addWorkouts([
        Workout(id: "walk", kind: 1001, start: walkStart, end: walkStart + 30 * minute, activeMs: 1_800_000, distance: 2500),
        Workout(id: "run", kind: 1002, start: runStart, end: runStart + 40 * minute, activeMs: 2_400_000, distance: 6000),
    ], now: now)

    let two = DoctorReport.make(store, now: now, days: 14)
    check(two.hasData && two.resting.count == 14 && two.restingAverage == 58 && two.restingLowest == 58
          && two.restingHighest == 64, "the resting heart rate of each day in the two weeks")
    check(two.heartLowest == 58 && two.heartHighest == 90, "the lowest and highest heart rate in the two weeks")
    check(two.sleep.count == 14 && two.sleepAverage == 459 && two.shortNights == 2 && two.naps == 1,
          "two weeks of nights: the average, the short ones under 6 h and the nap")
    let bed = DoctorReport.clock(two.bedtime ?? 0), up = DoctorReport.clock(two.wake ?? 0)
    check(two.bedtime == 660 && bed.hour == 23 && bed.minute == 0 && two.wake == 1140 && up.hour == 7 && up.minute == 0,
          "the middle times of falling asleep and waking up")
    check(two.stages == nil, "nights without stages give no stage split")
    check(two.spo2.map(\.value) == [89, 93, 97] && two.spo2Average == 93 && two.spo2Lowest == 89
          && two.spo2Under95 == 2 && two.spo2Under90 == 1, "blood oxygen readings in the two weeks, oldest first")
    check(two.stress.map(\.value) == [50, 70, 30] && two.stressAverage == 50 && two.stressHigh == 1,
          "stress readings in the two weeks and the high ones")
    check(two.steps.count == 14 && two.steps.last?.value == 2000 && two.stepsAverage == 8000
          && (two.activeAverage ?? 0) > 0, "steps each day, averaged over the days that are over")
    check(two.workouts.map(\.id) == ["walk"] && two.workouts.first?.name == "Walking"
          && two.workouts.first?.seconds == 1800 && two.workouts.first?.distance == 2500
          && two.workouts.first?.heart == nil, "the workouts in the two weeks")

    let four = DoctorReport.make(store, now: now, days: 28)
    check(four.firstDay == "2026-11-23" && four.sleep.count == 28 && four.restingLowest == 50 && four.heartLowest == 50,
          "four weeks reach the lower resting heart rate of 30 November")
    check(four.spo2.count == 4 && four.stress.count == 4 && four.workouts.map(\.id) == ["walk", "run"],
          "four weeks of readings, and the workouts newest first")

    let midnight = DoctorReport.clock(720), late = DoctorReport.clock(-30), past = DoctorReport.clock(2200)
    check(midnight.hour == 0 && midnight.minute == 0 && late.hour == 11 && late.minute == 30
          && past.hour == 0 && past.minute == 40, "times after noon the day before as a clock")
}
