// Tether for iPhone. Checks for days that aren't plain ones (LocalTime, WeekReport, UserProfile), run by main.swift: clocks
// that go forward at midnight, a flight over a week's end, a morning after a flight without a night, calendars other than
// the Gregorian, and readings dated ahead because the iPhone's date was set ahead by hand. Made-up times and values only.
import Foundation
import Fit3Kit

func runClockChecks() {
    ClockChecks.dayFromOne()
    ClockChecks.flightOverAWeeksEnd()
    ClockChecks.morningAfterAFlight()
    ClockChecks.otherCalendars()
    ClockChecks.nightDatedAhead()
}

private enum ClockChecks {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000

    static func zone(_ name: String) -> TimeZone { TimeZone(identifier: name) ?? .current }
    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }
    /// Unix ms of a time in India, "2026-12-26 07:30".
    static func ist(_ text: String) -> Int64 { ms(text.replacingOccurrences(of: " ", with: "T") + ":00+05:30") }

    static func steps(_ at: Int64, _ count: Int) -> StepBin {
        StepBin(start: at, count: count, walk: count, run: 0, distance: Double(count) * 0.75, calories: Double(count) * 0.04,
                duration: 60_000)
    }
    static func vital(_ type: Int, _ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: type, start: at, end: at, value: value)
    }
    static func pulse(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at + 10 * minute, value: value, min: value, max: value)
    }
    static func sleep(_ from: Int64, _ to: Int64, _ id: String) -> VitalRecord {
        VitalRecord(type: 16, start: from, end: to, value: nil, uuid: id)
    }
    /// One stretch of deep sleep.
    static func stage(_ id: String, _ from: Int64, _ to: Int64) -> SleepStageRecord {
        SleepStageRecord(sleepId: id, start: from, end: to, kind: 40_003)
    }

    /// In Egypt 24 April 2026 begins at 1:00 and has 23 hours.
    static func dayFromOne() {
        let s = HealthStore(fileURL: nil, timeZone: zone("Africa/Cairo"))
        let next = ms("2026-04-24T21:00:00Z")
        s.addStepBins([steps(ms("2026-04-24T09:00:00Z"), 300), steps(next + 10 * minute, 600)], now: date(next + 20 * hour))
        let day = s.span(ofDay: "2026-04-24")
        check(day?.end == next && day.map { $0.end - $0.start } == 23 * hour && s.span(ofDay: "2026-04-25")?.start == next,
              "a day that begins at 1:00 ends at midnight")
        check(s.hourlySteps("2026-04-24")?.reduce(0, +) == 300 && s.daySummary("2026-04-24").steps == 300
              && s.hourlySteps("2026-04-25")?.first == 600, "and its hours leave out the first hour of the next day")
    }

    /// The last sync at home is on Monday at 1:30. In London it's still Sunday evening then.
    static func flightOverAWeeksEnd() {
        let s = HealthStore(fileURL: nil, timeZone: zone("Asia/Kolkata"))
        let left = ist("2026-12-28 01:30")
        s.addStepBins([steps(ist("2026-12-27 10:00"), 500), steps(left - 10 * minute, 40)], now: date(left))
        s.markSynced(date(left))
        s.timeZone = zone("Europe/London")
        let walk = ms("2026-12-27T22:00:00Z"), now = date(ms("2026-12-28T12:00:00Z"))
        s.addWorkouts([Workout(id: "sunday", kind: 1001, start: walk, end: walk + 30 * minute, activeMs: 1_800_000,
                               distance: 2_000)], now: now)
        s.addStepBins([steps(walk, 90)], now: now)
        let week = WeekReport.make(s, now: now, firstWeekday: 2), last = WeekReport.make(s, now: now, weeksBack: 1, firstWeekday: 2)
        check(week.days.first?.day == "2026-12-28" && week.workouts.isEmpty && last.workouts.map(\.id) == ["sunday"],
              "a walk on Sunday evening in London belongs to the week that ends, although it was Monday at home before the flight")
        check(week.totalSteps == 40 && last.totalSteps == 590, "as its steps do")
    }

    /// Before the first night the band recorded, the resting heart rate is the lowest from 1 to 6 in the morning, by the
    /// clock where you woke.
    static func morningAfterAFlight() {
        let s = HealthStore(fileURL: nil, timeZone: zone("Asia/Kolkata"))
        let left = ist("2026-12-28 01:30"), midnight = ms("2026-12-28T00:00:00Z")
        s.addVitals((0..<9).map { pulse(left - hour + Int64($0 % 6) * 10 * minute, 95) }, now: date(left))
        s.markSynced(date(left))
        s.timeZone = zone("Europe/London")
        s.addVitals((0..<72).map { pulse(midnight + Int64($0) * 10 * minute, (6..<36).contains($0) ? 52 + $0 % 5 : 88) },
                    now: date(midnight + 13 * hour))
        check(s.restingHeart("2026-12-28") == 52, "the morning after a flight counts by the clock there: "
              + "\(s.restingHeart("2026-12-28").map(String.init) ?? "none")")
    }

    /// The iPhone can show its dates in another calendar, and begins with one in some countries.
    static func otherCalendars() {
        let now = date(ms("2026-12-20T10:00:00Z")), born = date(ms("1995-05-14T12:00:00Z"))
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = zone("UTC")
        for kind in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .persian, .hebrew] {
            var calendar = Calendar(identifier: kind)
            calendar.timeZone = zone("UTC")
            var person = UserProfile()
            person.setBirthday(born, calendar: calendar)
            check(person.birthYear == 1995 && person.birthMonth == 5 && person.birthDay == 14
                  && person.birthday(calendar: calendar) == born && person.birthday(calendar: gregorian) == born
                  && person.age(on: now, calendar: calendar) == 31 && person.age(on: now, calendar: gregorian) == 31,
                  "a birthday stays the same day and the age the same under the \(kind) calendar")
        }
    }

    /// The date stood three days ahead for a night, then it was put right.
    static func nightDatedAhead() {
        let s = HealthStore(fileURL: nil, timeZone: zone("Asia/Kolkata"))
        s.addVitals([sleep(ist("2026-12-21 23:30"), ist("2026-12-22 07:00"), "before"), vital(19, ist("2026-12-22 08:00"), 30),
                     vital(112, ist("2026-12-22 08:05"), 97), pulse(ist("2026-12-22 08:10"), 71)],
                    now: date(ist("2026-12-22 09:00")))
        s.addSleepStages([stage("before", ist("2026-12-21 23:30"), ist("2026-12-22 07:00"))], now: date(ist("2026-12-22 09:00")))
        s.addVitals([sleep(ist("2026-12-25 23:30"), ist("2026-12-26 05:10"), "ahead"), vital(19, ist("2026-12-26 07:30"), 91),
                     vital(112, ist("2026-12-26 07:35"), 90), pulse(ist("2026-12-26 07:40"), 140)],
                    now: date(ist("2026-12-26 08:00")))
        s.addSleepStages([stage("ahead", ist("2026-12-25 23:30"), ist("2026-12-26 05:10"))], now: date(ist("2026-12-26 08:00")))
        let now = date(ist("2026-12-24 09:00"))
        let latest = { [s.latestStress(now: now)?.value, s.latestSpo2(now: now)?.value, s.latestHeart(now: now)?.value] }
        check(latest() == [30, 97, 71], "until a new reading comes, the latest is the one before now: \(latest())")
        let staged = HealthAdvisor.answer("How much deep sleep did I get?", store: s, now: now)
        check(staged.contains("22 December") && !staged.contains("26 December"),
              "Ask's last night with stages isn't one dated ahead: \(staged)")
        let heart = HealthAdvisor.answer("What is my heart rate?", store: s, now: now)
        check(heart.contains("71 bpm") && !heart.contains("140"), "nor is its latest heart rate: \(heart)")
        s.addVitals([sleep(ist("2026-12-23 23:30"), ist("2026-12-24 07:00"), "real"), vital(19, ist("2026-12-24 08:00"), 26),
                     vital(112, ist("2026-12-24 08:05"), 98)], now: now)
        check(latest() == [26, 98, 71], "a new one is the latest at once: \(latest())")
        check(s.sleepNights(now: now).map(\.day) == ["2026-12-22", "2026-12-24"] && s.sleepNights().count == 3,
              "the newest night is last night's, not the one dated ahead")
        check(s.stressReadings(now: now, days: 30).map(\.value) == [30, 26]
              && s.spo2Readings(now: now, days: 30).map(\.value) == [97, 98],
              "readings dated ahead wait for their time")
        let stress = HealthAdvisor.answer("How is my stress?", store: s, now: now)
        check(stress.contains("26") && !stress.contains("91"), "Ask names the reading that was the latest: \(stress)")
        check(s.sleepNights(now: date(ist("2026-12-26 08:00"))).count == 3, "once that date is there, they count")
    }
}
