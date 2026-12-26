// Tether for iPhone. Checks for the weather, the goals and the music row, run by main.swift.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runChecksMedia() {
    goalOrderChecks()
    goalBandChecks()
    goalKeptChecks()
    goalPlayChecks()
    forecastChecks()
    uvChecks()
    musicRowChecks()
}

// MARK: - Daily goals: Profile's and the band's

private typealias GoalKind = GoalCodec.Observation.Kind

/// Profile's goals and the ledger that keeps them the same as the band's. Times are seconds after a made-up moment, at
/// which most of the checks change a goal in Profile.
private struct GoalRig {
    static let start = 1_797_000_000.0
    static func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: start + seconds) }

    var profile = ActivityGoals(steps: 6000, activeMinutes: 90, calories: 500)
    var ledger: GoalLedger

    /// `agreed`: the goals were set in Profile two days earlier, and the band took them.
    init(agreed: Bool = true) {
        ledger = GoalLedger(hasGoals: agreed, now: Self.date(-172_800))
        if agreed { send(at: -172_790) }
    }

    @discardableResult
    mutating func edit(at time: Double, _ change: (inout ActivityGoals) -> Void) -> Bool {
        change(&profile)
        return ledger.edited(profile, now: Self.date(time))
    }

    /// One message of the band: goals, and when each was set on it. True when Profile's goals changed.
    @discardableResult
    mutating func report(at time: Double, _ reports: [(GoalKind, Int, Double)]) -> Bool {
        let before = profile
        let observations = reports.map { GoalCodec.Observation(kind: $0.0, value: $0.1, updated: Self.date($0.2)) }
        profile = ledger.reported(observations, to: profile, now: Self.date(time))
        return profile != before
    }

    /// Sends what is waiting; `answer` nil: the band says nothing.
    @discardableResult
    mutating func send(at time: Double, answer: Bool? = true) -> Bool {
        guard let change = ledger.pending else { return false }
        ledger.sent(profile, revision: change.revision)
        if let answer { ledger.answered(answer) }
        return true
    }

    /// Tether starts again, with what it kept.
    mutating func restart(at time: Double) {
        ledger = GoalLedger(revision: ledger.revision, recordId: ledger.recordId, sentRevision: ledger.sentRevision,
                            editedAt: ledger.editedAt, seen: ledger.seen, isNewBand: ledger.isNewBand,
                            hasGoals: ledger.revision != nil, now: Self.date(time))
    }

    /// Profile's goals, and whether they still have to go to the band.
    var state: String { Self.text(profile) + (ledger.pending == nil ? "" : " to send") }

    static func text(_ goals: ActivityGoals) -> String { "\(goals.steps)/\(goals.activeMinutes)/\(goals.calories)" }
}

/// Goals changed in Profile and on the band before the two meet: the last change of each goal counts.
private func goalOrderChecks() {
    let day = -86_400.0
    var rig = GoalRig()
    check(rig.state == "6000/90/500", "goals: the band took Profile's goals, nothing is waiting")

    rig.edit(at: 0) { $0.steps = 8000 }
    rig.report(at: 3600, [(.steps, 6000, day), (.calories, 600, 300), (.activeMinutes, 90, day)])
    check(rig.state == "8000/90/600 to send",
          "goals: steps set in Profile and calories on the band both stay (got \(rig.state))")

    rig = GoalRig()
    rig.edit(at: 0) { $0.steps = 8000 }
    rig.report(at: 3600, [(.steps, 6000, day)])
    rig.report(at: 3601, [(.calories, 600, 300)])
    rig.report(at: 3602, [(.activeMinutes, 90, day)])
    check(rig.state == "8000/90/600 to send",
          "goals: the same when the band sends each goal by itself (got \(rig.state))")

    rig = GoalRig()
    rig.report(at: 3600, [(.steps, 9000, 600), (.steps, 4000, 60)])
    check(rig.state == "9000/90/500",
          "goals: of two reports of one goal the later one counts, in any order (got \(rig.state))")
    rig = GoalRig()
    rig.report(at: 3600, [(.steps, 9000, 600)])
    check(!rig.report(at: 3601, [(.steps, 4000, 60)]) && rig.state == "9000/90/500",
          "goals: an older report that comes later changes nothing (got \(rig.state))")
    rig.restart(at: 7200)
    check(!rig.report(at: 7201, [(.steps, 4000, 60), (.steps, 9000, 600)]) && rig.state == "9000/90/500",
          "goals: nor when it is sent again after Tether's next start (got \(rig.state))")

    rig = GoalRig()
    rig.report(at: 3600, [(.calories, 600, 60), (.steps, 9000, 360)])
    check(rig.state == "9000/90/600", "goals: two goals set on the band, in one message (got \(rig.state))")
    rig = GoalRig()
    rig.report(at: 3600, [(.steps, 9000, 360)])
    rig.report(at: 3601, [(.calories, 600, 60)])
    check(rig.state == "9000/90/600",
          "goals: two goals set on the band, the later one reported first (got \(rig.state))")

    rig = GoalRig()
    rig.edit(at: 0) { $0.steps = 8000 }
    rig.report(at: 3600, [(.steps, 7000, 300)])
    check(rig.state == "7000/90/500 to send", "goals: the same goal set later on the band wins (got \(rig.state))")
    rig = GoalRig()
    rig.edit(at: 0) { $0.steps = 8000 }
    check(!rig.report(at: 3600, [(.steps, 7000, -300)]) && rig.state == "8000/90/500 to send",
          "goals: set on the band first and in Profile later, Profile's wins (got \(rig.state))")

    rig = GoalRig()
    rig.edit(at: 0) { $0.steps = 8000 }
    rig.send(at: 2)
    check(!rig.report(at: 3600, [(.steps, 8000, 0), (.calories, 500, 0), (.activeMinutes, 90, 0)])
          && rig.state == "8000/90/500",
          "goals: the band sends Tether's own goals back (got \(rig.state))")

    rig = GoalRig(agreed: false)
    check(rig.report(at: 0, [(.steps, 9000, -60)]) && rig.state == "9000/90/500",
          "goals: only ever set on the band (got \(rig.state))")
    rig.restart(at: 60)
    check(rig.state == "9000/90/500", "goals: the band's own goals aren't sent back to it after the next start")

    // Another goal set on the band before Profile's edit is as good as one set after it.
    rig = GoalRig()
    rig.edit(at: 0) { $0.steps = 8000 }
    rig.report(at: 3600, [(.calories, 600, -300), (.steps, 6000, day)])
    check(rig.state == "8000/90/600 to send",
          "goals: calories set on the band before the steps in Profile stay (got \(rig.state))")

    // 700 kcal set in Profile, later 8,000 steps on the band, and 45 active minutes too.
    for single in [false, true] {
        for both in [false, true] {
            rig = GoalRig()
            rig.edit(at: 0) { $0.calories = 700 }
            let reports: [(GoalKind, Int, Double)] = [(.steps, 8000, 3620), (.calories, 500, day),
                                                      both ? (.activeMinutes, 45, 3600) : (.activeMinutes, 90, day)]
            if single {
                for (n, report) in reports.enumerated() { rig.report(at: 7200 + Double(n), [report]) }
            } else {
                rig.report(at: 7200, reports)
            }
            let wanted = both ? "8000/45/700" : "8000/90/700"
            check(rig.state == wanted + " to send", "goals: \(wanted) after changes on both sides (got \(rig.state))")
            check(rig.send(at: 7210) && rig.state == wanted, "goals: and the band gets them")
        }
    }
}

/// What Tether sends the band, and when: retries, a change put back too soon, an open Profile, a new band.
private func goalBandChecks() {
    // Put back while the band is still answering.
    var rig = GoalRig()
    rig.edit(at: 0) { $0.steps = 12_000 }
    rig.send(at: 2, answer: nil)
    check(rig.edit(at: 2.3) { $0.steps = 6000 }, "goals: a goal put back while the band answers is an edit")
    rig.ledger.answered(true)
    check(rig.state == "6000/90/500 to send", "goals: and still goes to the band (got \(rig.state))")
    rig.send(at: 4)
    check(!rig.edit(at: 5) { $0.steps = 6000 } && rig.state == "6000/90/500",
          "goals: the same goals again aren't an edit")

    // Profile is open while the band's goals come in, so it says that they changed.
    rig = GoalRig()
    rig.edit(at: 0) { $0.calories = 700 }
    rig.report(at: 3600, [(.steps, 8000, 1200)])
    check(!rig.edit(at: 3600.1) { _ in }, "goals: goals taken from the band aren't an edit in Profile")
    rig.report(at: 3601, [(.activeMinutes, 45, 1100)])
    check(rig.state == "8000/45/700 to send", "goals: so the band's next message still counts (got \(rig.state))")

    // The edit is in Profile already, but nobody has said so when the band's goals arrive.
    rig = GoalRig()
    rig.profile.calories = 700
    rig.report(at: 10, [(.steps, 8000, 5)])
    check(!rig.edit(at: 10.1) { _ in } && rig.state == "8000/90/700 to send",
          "goals: an edit made in the moment the band reports isn't lost (got \(rig.state))")

    // Retries carry the same id and time; a new change gets new ones, always in a later second.
    rig = GoalRig()
    rig.edit(at: 0.9) { $0.steps = 8000 }
    let first = rig.ledger.pending
    rig.send(at: 1, answer: nil)
    check(first != nil && rig.ledger.pending?.recordId == first?.recordId
          && rig.ledger.pending?.revision == first?.revision,
          "goals: a retry is the same change")
    rig.send(at: 2, answer: nil)
    rig.send(at: 3, answer: nil)
    check(rig.ledger.pending == nil, "goals: three sends without an answer are enough")
    rig.restart(at: 4)
    check(rig.ledger.pending?.recordId == first?.recordId, "goals: Tether's next start tries again")
    rig.send(at: 5, answer: false)
    check(rig.ledger.pending == nil, "goals: a change the band refused isn't sent again")
    rig = GoalRig()
    rig.edit(at: 0.1) { $0.steps = 8000 }
    rig.send(at: 0.2, answer: nil)
    rig.edit(at: 0.9) { $0.steps = 9000 }
    rig.ledger.answered(true)
    let second = rig.ledger.pending
    check(second?.recordId != nil && second?.recordId != first?.recordId
          && (second?.revision.timeIntervalSince1970 ?? 0).rounded(.down) == GoalRig.start + 1,
          "goals: two changes in one second reach the band with different times")

    // A new band, or the same one after a reset, gets Profile's goals.
    rig = GoalRig()
    rig.profile = ActivityGoals(steps: 10_000, activeMinutes: 60, calories: 400)
    rig.ledger.edited(rig.profile, now: GoalRig.date(0))
    rig.send(at: 2)
    check(rig.state == "10000/60/400", "goals: the first band has them")
    rig.ledger.bandForgotten(rig.profile, now: GoalRig.date(1000))
    check(rig.state == "10000/60/400 to send", "goals: the next band gets them too")
    let factory: [(GoalKind, Int, Double)] = [(.steps, 6000, 900), (.calories, 500, 900), (.activeMinutes, 90, 900)]
    check(!rig.report(at: 1060, factory) && rig.send(at: 1070) && rig.state == "10000/60/400",
          "goals: its own goals, from its reset, don't replace them (got \(rig.state))")

    // The same, when its own goals are dated after it was chosen, and Tether starts again in between.
    rig.ledger.bandForgotten(rig.profile, now: GoalRig.date(2000))
    rig.restart(at: 2030)
    let setup: [(GoalKind, Int, Double)] = [(.steps, 6000, 2055), (.calories, 500, 2050), (.activeMinutes, 90, 2050)]
    check(!rig.report(at: 2040, setup) && rig.state == "10000/60/400 to send",
          "goals: nor when its setup came after it was chosen (got \(rig.state))")
    check((rig.ledger.pending?.revision ?? .distantPast) > GoalRig.date(2055), "goals: Profile's are the later ones")
    rig.send(at: 2070)
    check(!rig.report(at: 2075, setup) && rig.state == "10000/60/400",
          "goals: nor when it reports them once more (got \(rig.state))")
    check(rig.report(at: 5000, [(.steps, 12_000, 4000)]) && rig.state == "12000/60/400",
          "goals: a goal set on the new band later counts (got \(rig.state))")

    // A band that takes the goals but never answers doesn't get them for ever.
    rig.ledger.bandForgotten(rig.profile, now: GoalRig.date(6000))
    var sends = 0
    for n in 0..<10 {
        let time = 6010 + Double(n) * 10
        if let change = rig.ledger.pending {
            let sent = change.revision.timeIntervalSince1970 - GoalRig.start
            rig.send(at: time, answer: nil)
            sends += 1
            rig.report(at: time + 5, [(.steps, 12_000, sent), (.activeMinutes, 60, sent), (.calories, 400, sent)])
        }
    }
    check(sends == GoalLedger.maxTries, "goals: a new band that doesn't answer gets them three times (\(sends))")
    rig.report(at: 7000, [(.steps, 9000, 6900)])
    rig.report(at: 7001, [(.activeMinutes, 45, 6950)])
    check(rig.state == "9000/45/400 to send", "goals: and then the ones set on it count (got \(rig.state))")

    rig = GoalRig(agreed: false)
    rig.ledger.bandForgotten(rig.profile, now: GoalRig.date(0))
    check(rig.state == "6000/90/500" && rig.report(at: 60, [(.steps, 7000, 30)]) && rig.state == "7000/90/500",
          "goals: without goals in Profile the first band keeps its own, and Profile takes them")
}

/// What earlier builds kept, and clocks that were wrong.
private func goalKeptChecks() {
    // An earlier build kept one time for all goals: the last change, which the band took.
    let old = GoalRig.start
    func earlier(sent: Double?) -> GoalRig {
        var rig = GoalRig()
        rig.ledger = GoalLedger(revision: old, recordId: UUID(), sentRevision: sent, hasGoals: true,
                                now: GoalRig.date(100))
        return rig
    }
    var rig = earlier(sent: old)
    check(rig.state == "6000/90/500", "goals: what an earlier build sent isn't sent again")
    check(!rig.report(at: 200, [(.steps, 7000, -50)]) && rig.report(at: 201, [(.steps, 8000, 50)])
          && rig.state == "8000/90/500",
          "goals: its last change is the time the band's goals are measured by (got \(rig.state))")
    rig = earlier(sent: old)
    check(rig.edit(at: 200) { $0.steps = 9000 } && rig.state == "9000/90/500 to send",
          "goals: the first edit after an update is sent")
    rig = earlier(sent: old)
    rig.ledger.started(with: rig.profile)
    rig.edit(at: 200) { $0.calories = 600 }
    rig.report(at: 203, [(.steps, 8000, 150)])
    check(rig.state == "8000/90/600 to send",
          "goals: and keeps another goal that was set on the band before it (got \(rig.state))")
    rig.profile.calories = 700
    rig.ledger.started(with: rig.profile)
    check(rig.edit(at: 300) { _ in }, "goals: an edit that is there when Tether starts isn't taken for an old goal")
    rig = earlier(sent: old)
    rig.ledger.started(with: rig.profile)
    rig.edit(at: 200) { $0 = ActivityGoals(steps: 7000, activeMinutes: 45, calories: 350) }
    check(!rig.report(at: 203, [(.steps, 8000, 150)]) && rig.state == "7000/45/350 to send",
          "goals: those a backup puts back right after an update all go to the band (got \(rig.state))")
    rig = earlier(sent: nil)
    check(rig.state == "6000/90/500 to send", "goals: a change an earlier build couldn't send is still waiting")
    rig = earlier(sent: old - 500)
    check(rig.state == "6000/90/500 to send", "goals: also when the band took one before it")

    check(GoalLedger(hasGoals: false, now: GoalRig.date(0)).pending == nil,
          "goals: nothing to send before anybody set any")
    check(GoalLedger(hasGoals: true, now: GoalRig.date(0)).pending != nil,
          "goals: those set before Tether sent goals go once")

    // Only the calories were ever set in Profile.
    rig = GoalRig(agreed: false)
    rig.ledger.started(with: rig.profile)
    check(rig.edit(at: 0) { $0.calories = 600 } && rig.state == "6000/90/600 to send",
          "goals: the first goal anybody sets is sent")
    rig.restart(at: 60)
    var other = rig
    rig.report(at: 120, [(.steps, 8000, -300)])
    check(rig.state == "8000/90/600 to send",
          "goals: another one, set on the band before it, counts after Tether's next start too (got \(rig.state))")
    other.send(at: 120)
    other.report(at: 3600, [(.steps, 8000, -300)])
    check(other.state == "6000/90/600",
          "goals: but not once the band took Profile's in its place (got \(other.state))")

    // The clock was ten days ahead when the goals were set and sent, and is right again.
    let ahead = 864_000.0
    rig = GoalRig()
    rig.edit(at: ahead) { $0.steps = 8000 }
    rig.send(at: ahead + 2)
    check(rig.report(at: 100, [(.steps, 7000, 60)]) && rig.state == "7000/90/500",
          "goals: a clock that was ahead doesn't keep out what is set on the band afterwards (got \(rig.state))")
    check(rig.edit(at: 200) { $0.steps = 9000 } && (rig.ledger.pending?.revision ?? .distantPast) > GoalRig.date(ahead),
          "goals: nor what is set in Profile, sent with a later time than the band knows")
    rig = GoalRig()
    check(!rig.report(at: 100, [(.steps, 7000, ahead)]) && rig.state == "6000/90/500",
          "goals: a time far ahead of now isn't believed (got \(rig.state))")
}

/// Any order of changes in Profile, on the band and of meetings between the two: afterwards both have the last change
/// of each goal. The pretend band takes Tether's goals only when they are newer than its own, and every meeting starts
/// with what the band reports, as GoalSync does it.
private func goalPlayChecks() {
    var seed: UInt64 = 7
    func random(_ below: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(below))
    }
    let kinds = GoalKind.allCases
    let values: [GoalKind: [Int]] = [.steps: [6000, 7000, 8000, 9000], .activeMinutes: [45, 60, 90],
                                     .calories: [400, 500, 600]]
    var wrong: [String] = []
    for game in 0..<400 {
        // In every third game nobody has set goals in Profile yet. Every other band reports a goal as it was set on it,
        // also after Tether's took its place.
        var rig = GoalRig(agreed: game % 3 != 0), band = rig.profile, last = rig.profile
        rig.ledger.started(with: rig.profile)
        var setAt: [GoalKind: Double] = [:], unread: [(GoalKind, Int, Double)] = []
        var time = 0.0
        func meet(ordered: Bool) {
            // The band reports what changed on it, in one message or in several, in any order.
            var reports = game % 2 == 0 ? unread : unread.map { ($0.0, band[$0.0], setAt[$0.0] ?? 0) }
            if !ordered { reports.shuffle(using: &Shuffler.shared) }
            if random(2) == 0 {
                rig.report(at: time, reports)
            } else {
                for report in reports { rig.report(at: time, [report]) }
            }
            unread = random(4) == 0 ? unread : []
            guard let change = rig.ledger.pending else { return }
            let sent = (change.revision.timeIntervalSince1970 - GoalRig.start).rounded(.down)
            for kind in kinds where sent > setAt[kind] ?? -.infinity {
                band[kind] = rig.profile[kind]
                setAt[kind] = sent
            }
            rig.send(at: time)
        }
        for _ in 0..<12 {
            time += Double(2 + random(5000)) + 0.4
            let kind = kinds[random(kinds.count)]
            let choices = values[kind] ?? []
            let value = choices[random(choices.count)]
            switch random(5) {
            case 0, 1:
                if rig.edit(at: time, { $0[kind] = value }) { last[kind] = value }
            case 2, 3:
                band[kind] = value
                last[kind] = value
                setAt[kind] = time.rounded(.down)
                unread.append((kind, value, time.rounded(.down)))
            default:
                if random(3) == 0 { rig.restart(at: time) }
                meet(ordered: random(2) == 0)
            }
        }
        time += 10
        meet(ordered: true)
        time += 10
        meet(ordered: true)
        if rig.profile != last || band != last || rig.ledger.pending != nil {
            wrong.append("game \(game): Profile \(rig.state), band \(GoalRig.text(band)), "
                         + "last set \(GoalRig.text(last))")
        }
    }
    check(wrong.isEmpty,
          "goals: 400 games end with the last change of each goal on both sides "
          + "(\(wrong.count) don't: \(wrong.first ?? ""))")
}

/// The same shuffles at every run.
private struct Shuffler: RandomNumberGenerator {
    static var shared = Shuffler()
    private var state: UInt64 = 11
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}

// MARK: - Weather: a forecast that is sent again later

/// An answer fetched on 9 Dec 2026 at 14:00 in Kolkata: 33 °C, clear, day. Its own forecast for that night is thunder.
private struct ForecastSample {
    static let midnight = 1_796_668_200                       // 8 Dec 2026 00:00 IST
    static let fetched = midnight + 86_400 + 14 * 3600
    static let place = WeatherPlace(latitude: 22.57, longitude: 88.36, city: "Kolkata", region: "West Bengal",
                                    country: "India")

    var current = "\"time\":\(fetched),\"interval\":900,\"temperature_2m\":33.4,\"relative_humidity_2m\":31,"
        + "\"apparent_temperature\":36.2,\"is_day\":1,\"weather_code\":0,\"wind_speed_10m\":4.1"
    /// Answers kept from earlier builds don't have the last three hourly lists.
    var hasAllLists = true
    /// Hours, counted from the first one, without a temperature, and what stands there.
    var gaps: Set<Int> = []
    var gapValue = "null"
    var rain = "20"
    var firstTime = "\(midnight)"

    /// The hour's place in the lists: 22:00 on the 9th is hour 46.
    static func night(_ i: Int) -> Bool { i % 24 < 6 || i % 24 >= 18 }

    var data: Data {
        func list(_ value: (Int) -> String) -> String { "[" + (0..<72).map(value).joined(separator: ",") + "]" }
        let more = ",\"apparent_temperature\":" + list { Self.night($0) ? "18.4" : "34.5" }
            + ",\"relative_humidity_2m\":" + list { Self.night($0) ? "77" : "40" }
            + ",\"wind_speed_10m\":" + list { Self.night($0) ? "11.2" : "6.3" }
        return Data("""
            {"timezone":"Asia/Kolkata","current":{\(current)},
             "hourly":{"time":\(list { $0 == 0 ? firstTime : String(Self.midnight + $0 * 3600) }),
                       "temperature_2m":\(list { gaps.contains($0) ? gapValue : Self.night($0) ? "19.0" : "31.0" }),
                       "precipitation_probability":\(list { _ in rain }),
                       "weather_code":\(list { Self.night($0) ? "95" : "2" }),
                       "is_day":\(list { Self.night($0) ? "0" : "1" })\(hasAllLists ? more : "")},
             "daily":{"time":[\(Self.midnight),\(Self.midnight + 86_400),\(Self.midnight + 172_800)],
                      "weather_code":[61,2,3],
                      "temperature_2m_max":[25.5,33.6,29.0],"temperature_2m_min":[17.1,18.4,16.2],
                      "uv_index_max":[5.1,6.2,2.6]}}
            """.utf8)
    }

    /// The report as it stands this many hours after the fetch.
    func report(after hours: Double) -> WeatherReport? {
        try? OpenMeteo.report(from: data, place: Self.place, now: Self.date(hours))
    }

    static func date(_ hours: Double) -> Date { Date(timeIntervalSince1970: Double(fetched) + hours * 3600) }
}

private func forecastChecks() {
    func text(_ r: WeatherReport?) -> String {
        guard let r else { return "nothing" }
        return "\(r.temperature) feels \(r.feelsLike), code \(r.wmoCode), \(r.isDay ? "day" : "night"), "
            + "wind \(r.windKph.map { "\($0)" } ?? "-"), humidity \(r.humidity.map { "\($0)" } ?? "-")"
    }
    let measured = "33.4 feels 36.2, code 0, day, wind 4.1, humidity 31"
    let sample = ForecastSample()

    for hours in [0, 0.25, 0.99] {
        check(text(sample.report(after: hours)) == measured,
              "weather: the measured values for an hour (got \(text(sample.report(after: hours))))")
    }
    check(text(sample.report(after: 1)) == "31.0 feels 34.5, code 2, day, wind 6.3, humidity 40",
          "weather: then the forecast's own for the current hour (got \(text(sample.report(after: 1))))")
    // A slip of the service: numbers that can't be temperatures. The band must not get them, and the Band tab's row
    // can't write one that large.
    var slip = sample
    slip.current = slip.current.replacingOccurrences(of: "33.4", with: "1e300")
    check(text(slip.report(after: 0)) == "31.0 feels 34.5, code 2, day, wind 6.3, humidity 40",
          "weather: the hour's forecast stands in for an impossible temperature (got \(text(slip.report(after: 0))))")
    slip.gaps = Set(0..<72)
    check(slip.report(after: 0) == nil, "weather: without a forecast for the hour there is no report then")
    slip = sample
    slip.current = slip.current.replacingOccurrences(of: "36.2", with: "-1e12")
    check(slip.report(after: 0)?.feelsLike == 33.4, "weather: nor does an impossible \"feels like\" count")
    let evening = sample.report(after: 8.6)                    // 22:36
    check(text(evening) == "19.0 feels 18.4, code 95, night, wind 11.2, humidity 77",
          "weather: a forecast from 14:00 shows the night's weather at 22:36 (got \(text(evening)))")
    check(evening?.temperature == evening?.hours.first?.temperature && evening?.wmoCode == evening?.hours.first?.wmoCode
          && evening?.isDay == evening?.hours.first?.isDay, "weather: the same as the first hour of its own list")
    check(evening?.updated == ForecastSample.date(0) && sample.report(after: 0.25)?.updated == ForecastSample.date(0),
          "weather: 'updated' is when it was measured, not when it is sent")
    let nextDay = sample.report(after: 23.8)                   // 13:48 the next day
    check(text(nextDay) == "31.0 feels 34.5, code 2, day, wind 6.3, humidity 40" && nextDay?.high == 29
          && nextDay?.yesterdayHigh == 33.6,
          "weather: the next day it is that day's weather (got \(text(nextDay)))")

    // An answer kept from an earlier build has no hourly feels-like temperature, wind and humidity.
    var kept = ForecastSample()
    kept.hasAllLists = false
    check(text(kept.report(after: 0)) == measured, "weather: a forecast kept by an earlier build still opens")
    check(text(kept.report(after: 8.6)) == "19.0 feels 19.0, code 95, night, wind 4.1, humidity 31",
          "weather: and keeps its measured wind and humidity (got \(text(kept.report(after: 8.6))))")

    // What reaches the band.
    func param(_ report: WeatherReport?, _ id: Int) -> [UInt8]? {
        report.flatMap { weatherParams(WeatherCodec.packet($0)) }?.first { $0.id == id }?.value
    }
    check(param(evening, 20) == [19, 0] && param(evening, 23) == [18, 0] && param(evening, 17) == [0]
          && param(evening, 52) == [11, 0] && param(evening, 54) == [77, 0],
          "weather: the band gets the night's values")
    check(param(evening, 19) == SAParams.be32(UInt32(ForecastSample.fetched)), "weather: and when they were measured")

    var silent = ForecastSample()
    silent.current = "\"time\":\(ForecastSample.fetched),\"temperature_2m\":33.4,\"relative_humidity_2m\":null,"
        + "\"apparent_temperature\":null,\"is_day\":1,\"weather_code\":0"
    let filled = silent.report(after: 0)
    check(text(filled) == "33.4 feels 33.4, code 0, day, wind 6.3, humidity 40"
          && param(filled, 52) == [6, 0] && param(filled, 54) == [40, 0],
          "weather: a missing wind or humidity comes from the hour's forecast, never as 0 (got \(text(filled)))")

    // Answers with something missing.
    var gap = ForecastSample()
    gap.gaps = [46]
    check(text(gap.report(after: 8.6)) == measured,
          "weather: without a value for this hour the measured ones stay (got \(text(gap.report(after: 8.6))))")
    gap.gapValue = "1e300"
    check(text(gap.report(after: 8.6)) == measured,
          "weather: nor does one that can't be a temperature count (got \(text(gap.report(after: 8.6))))")
    var undated = ForecastSample()
    undated.current = undated.current.replacingOccurrences(of: "\"time\":\(ForecastSample.fetched),", with: "")
    check(text(undated.report(after: 0.5)) == measured
          && undated.report(after: 0.5)?.updated == ForecastSample.date(0.5),
          "weather: without a time the measured values count as fresh")
    check(sample.report(after: -0.5)?.updated == ForecastSample.date(-0.5),
          "weather: never dated ahead of the iPhone's clock")
    var absurd = ForecastSample()
    absurd.rain = "1e300"
    absurd.firstTime = "\(Int.max)"
    absurd.current = absurd.current.replacingOccurrences(of: "\"relative_humidity_2m\":31",
                                                         with: "\"relative_humidity_2m\":-1e300")
    let odd = absurd.report(after: 0)
    check(odd != nil && odd?.humidity == 0 && (odd?.hours.allSatisfy { $0.rainChance == 100 } ?? false),
          "weather: absurd numbers don't stop Tether")

    let url = OpenMeteo.forecastURL(latitude: 22.572_646, longitude: 88.363_895)?.absoluteString ?? ""
    let hourly = url.components(separatedBy: "&").first { $0.hasPrefix("hourly=") } ?? ""
    check(["temperature_2m", "precipitation_probability", "weather_code", "is_day", "apparent_temperature",
           "relative_humidity_2m", "wind_speed_10m"].allSatisfy(hourly.contains),
          "weather: Tether asks for all of it by the hour (\(hourly))")

    // How old a kept forecast is.
    let now = ForecastSample.date(0)
    func fresh(_ age: TimeInterval, _ maxAge: TimeInterval) -> Bool {
        OpenMeteo.isFresh(now.addingTimeInterval(-age), maxAge: maxAge, now: now)
    }
    check(fresh(0, 1800) && fresh(1799, 1800) && !fresh(1800, 1800),
          "weather: fresh until it reaches the age asked for")
    check(!fresh(1799, 1800 - 60), "weather: a half-hour timer that comes a second early still fetches")
    check(!fresh(0, 0) && !fresh(-5, 0) && fresh(-5, 1800), "weather: asked for now, it is always fetched")
    check(!fresh(-3600, 1800) && !fresh(-864_000, 86_400),
          "weather: one fetched with the clock ahead isn't fresh until then")
    check(!OpenMeteo.isFresh(nil, maxAge: 1800, now: now), "weather: none is never fresh")
}

/// The UV index: the word next to the number is the number's.
private func uvChecks() {
    func shown(_ index: Double?) -> (number: Int, word: String)? {
        var report = WeatherReport(city: "", region: "", country: "", timeZoneId: "UTC",
                                   updated: ForecastSample.date(0), wmoCode: 0, isDay: true,
                                   temperature: 20, feelsLike: 20, high: 20, low: 20, yesterdayHigh: nil,
                                   yesterdayLow: nil, sunrise: nil, sunset: nil, hours: [], fahrenheit: false)
        report.uvIndex = index
        guard let params = weatherParams(WeatherCodec.packet(report)),
              let number = params.first(where: { $0.id == 50 })?.value.first,
              let word = params.first(where: { $0.id == 51 })?.value else { return nil }
        return (Int(number), String(decoding: word, as: UTF8.self))
    }
    let wanted: [(Double, Int, String)] = [
        (2.4, 2, "Low"), (2.5, 3, "Moderate"), (2.6, 3, "Moderate"), (5.6, 6, "High"), (7.5, 8, "Very high"),
        (10.7, 11, "Extreme"), (0, 0, "Low"), (12, 12, "Extreme"),
    ]
    for (index, number, word) in wanted {
        let got = shown(index)
        check(got?.number == number && got?.word == word,
              "UV \(index) shows \(number) and \(word) (got \(got.map { "\($0)" } ?? "nothing"))")
    }
    let differing = (0...150).map { Double($0) / 10 }.filter { index in
        shown(index).map { WeatherCodec.uvDescription(Double($0.number)) != $0.word } ?? true
    }
    check(differing.isEmpty, "UV: the word is the number's, from 0 to 15 (not at \(differing))")
    check(shown(nil)?.word == "" && shown(.nan)?.word == "" && shown(.infinity)?.word == "",
          "UV: no word without a number")
}

// MARK: - The Music row

/// A button on the band's music screen that did nothing: how long the Music row tells it, and what ends it sooner.
private func musicRowChecks() {
    let at = Date(timeIntervalSince1970: 1_797_000_000)
    func failure(_ reason: MusicFailure.Reason, wasPlaying: Bool = false) -> MusicFailure {
        MusicFailure(reason, at: at, wasPlaying: wasPlaying)
    }
    let ages = [-86_400, -61, -5, 0, 60, 599, 600, 86_400]
    let shown = ages.filter { failure(.nothingChanged).isShown(now: at.addingTimeInterval(Double($0))) }
    check(shown == [-5, 0, 60, 599], "music row: a failure shows for ten minutes, not the next day (at \(shown) s)")

    // Started or stopped after all, only later than Tether waited for.
    check(failure(.nothingChanged).isOver(playing: true, hasAccess: false),
          "music row: 'nothing started' ends when music plays")
    check(!failure(.nothingChanged).isOver(playing: false, hasAccess: true), "music row: and stays while nothing plays")
    check(failure(.nothingChanged, wasPlaying: true).isOver(playing: false, hasAccess: false)
          && !failure(.nothingChanged, wasPlaying: true).isOver(playing: true, hasAccess: true),
          "music row: 'nothing stopped' ends when the music stops, not while it plays on")
    for reason in [MusicFailure.Reason.otherApp, .nothingToPlay, .nothingToSkip] {
        check(failure(reason).isOver(playing: true, hasAccess: true)
              && !failure(reason).isOver(playing: false, hasAccess: true),
              "music row: '\(reason)' ends when the Music app plays")
    }
    check(failure(.needsAccess).isOver(playing: false, hasAccess: true)
          && !failure(.needsAccess).isOver(playing: true, hasAccess: false),
          "music row: missing access ends with the access, not when music plays")
    for reason in [MusicFailure.Reason.notTaken, .volume, .volumeWhileClosed] {
        check(!failure(reason).isOver(playing: true, hasAccess: true)
              && !failure(reason).isOver(playing: false, hasAccess: true),
              "music row: '\(reason)' has nothing to do with what plays")
    }
    let texts = Set(MusicFailure.Reason.allCases.map { failure($0).text })
    check(texts.count == MusicFailure.Reason.allCases.count && !texts.contains(""),
          "music row: every failure has its own words")

    // Whether a button did what it's for: the row says "Playing" or "Paused" only then.
    func done(_ button: MediaCodec.RemoteAction) -> [Bool] {
        [(false, false), (true, false), (false, true), (true, true)].map {
            button.isDone(playing: $0.0, wasPlaying: $0.1)
        }
    }
    check(done(.playPause) == [false, true, true, false],
          "music row: play and pause is done once something started or stopped")
    check(done(.stop) == [true, false, true, false], "music row: stop is done once nothing plays")
    check(done(.next).allSatisfy { $0 } && done(.previous).allSatisfy { $0 },
          "music row: nothing tells whether a player skipped")
}
