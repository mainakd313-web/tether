// Tether for iPhone. Checks for the profile (UserProfile) and heart rate zones, run by main.swift.
// Made-up people only.
import Foundation
import Fit3Kit

func runProfileChecks() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let now = Date(timeIntervalSince1970: TimeInterval(ms("2026-12-20T10:00:00Z")) / 1000)

    var person = UserProfile()
    check(person.isEmpty && person.age(on: now, calendar: calendar) == nil && person.maxHeart(on: now, calendar: calendar) == nil
          && person.bmi == nil && person.initials == "" && person.firstName == nil && person.sleepGoalMinutes == 480,
          "an empty profile")

    person.birthYear = 1990
    person.birthMonth = 12
    person.birthDay = 21
    check(person.age(on: now, calendar: calendar) == 35, "the day before a birthday")
    person.birthDay = 20
    check(person.age(on: now, calendar: calendar) == 36 && !person.isEmpty, "on the birthday")
    check(person.maxHeart(on: now, calendar: calendar) == 184, "the maximum heart rate is 220 minus age")
    person.maxHeartRate = 195
    check(person.maxHeart(on: now, calendar: calendar) == 195 && person.estimatedMaxHeart(on: now, calendar: calendar) == 184,
          "a maximum the person set wins over the estimate")
    person.maxHeartRate = 90
    check(person.maxHeart(on: now, calendar: calendar) == 184, "a maximum outside 120 to 220 is ignored")
    person.maxHeartRate = nil

    var leap = UserProfile()
    leap.birthYear = 2000
    leap.birthMonth = 2
    leap.birthDay = 30
    check(leap.birthday(calendar: calendar) == nil && leap.age(on: now, calendar: calendar) == nil, "30 February isn't a birthday")
    leap.setBirthday(Date(timeIntervalSince1970: TimeInterval(ms("2000-02-29T00:00:00Z")) / 1000), calendar: calendar)
    check(leap.birthYear == 2000 && leap.birthMonth == 2 && leap.birthDay == 29 && leap.age(on: now, calendar: calendar) == 26,
          "a birthday set from a date keeps its calendar day")
    leap.setBirthday(nil)
    check(leap.birthYear == nil && leap.birthMonth == nil && leap.birthDay == nil, "a birthday can be removed")

    person.heightCm = 175
    person.weightKg = 70
    check(person.bmi == 22.9, "body mass index is weight over height squared")
    person.name = "  Ada King Lovelace "
    check(person.initials == "AL" && person.firstName == "Ada", "initials and the first name come from the name")
    person.name = "cher"
    check(person.initials == "C", "one word gives one initial")

    let zones = HeartZone.zones(maxHeart: 194)
    check(zones.map(\.low) == [97, 117, 136, 156, 175] && zones.map(\.high) == [116, 135, 155, 174, 194]
          && zones.map(\.name) == ["Very light", "Light", "Moderate", "Hard", "Maximum"],
          "five heart rate zones from half the maximum up to it")
    check(HeartZone.zones(maxHeart: 200).map(\.low) == [100, 120, 140, 160, 180], "zone edges on whole tenths")
    check(HeartZone.zone(of: 150, in: zones)?.number == 3 && HeartZone.zone(of: 90, in: zones) == nil
          && HeartZone.zone(of: 200, in: zones)?.number == 5, "the zone a heart rate falls in")

    var wild = UserProfile()
    wild.name = String(repeating: "x", count: 60)
    wild.heightCm = 300
    wild.weightKg = 10
    wild.sleepGoalMinutes = 60
    wild.maxHeartRate = 300
    wild.birthYear = 2030
    wild.birthMonth = 1
    wild.birthDay = 1
    let cleaned = wild.cleaned(now: now, calendar: calendar)
    check(cleaned.name.count == 40 && cleaned.heightCm == 230 && cleaned.weightKg == 30 && cleaned.sleepGoalMinutes == 240
          && cleaned.maxHeartRate == nil && cleaned.birthYear == nil, "out-of-range values are brought into range")

    let saved = (try? JSONEncoder().encode(person)).flatMap { try? JSONDecoder().decode(UserProfile.self, from: $0) }
    check(saved == person, "a profile survives saving and loading")
    let older = try? JSONDecoder().decode(UserProfile.self, from: Data(#"{"name":"Ada","sex":"robot","heightCm":"tall"}"#.utf8))
    check(older?.name == "Ada" && older?.sex == nil && older?.heightCm == nil && older?.sleepGoalMinutes == 480,
          "a profile with unknown or missing values still opens, with defaults")
}
