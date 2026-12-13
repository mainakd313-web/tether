// Tether for iPhone. Checks for sending the daily goals to the band and reading the band's own, run by main.swift:
// goals go out only while the link is idle, the band's answer reaches the app and isn't taken for a sync, and
// goals the band reports are read and confirmed. Synthetic data only.
import Foundation
import Fit3Kit

func runGoalSyncChecks() {
    let start = Date(timeIntervalSince1970: 1_797_000_000)
    let goals = ActivityGoals(steps: 8000, activeMinutes: 60, calories: 400)
    let id = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    let utc = TimeZone(identifier: "UTC")!

    let rig = CursorRig(store: HealthStore(fileURL: nil), now: start)
    var answers: [Bool] = []
    var reported: [GoalCodec.Observation] = []
    rig.sync.onGoalsAnswered = { answers.append($0) }
    rig.sync.onBandGoals = { reported = $0 }
    func answer(_ packet: [UInt8], sequenceOffset: Int = 0, ok: Bool) {
        let seq = (HealthCodec.sequenceOf(packet) ?? 0) + sequenceOffset
        rig.sync.handle([0x42, 2, 0xe0, UInt8(seq & 0xff), UInt8((seq >> 8) & 0xff), 4, 2, 1, ok ? 1 : 0])
    }

    check(!rig.sync.sendGoals(goals, revision: start, recordId: id, timeZone: utc), "no goals before the band is linked")
    rig.connect()
    check(!rig.sync.sendGoals(goals, revision: start, recordId: id, timeZone: utc), "none while a sync runs")
    rig.answer()
    rig.clock.advance(1)
    rig.sendSteps(5)
    rig.clock.advance(5)
    check(rig.outcomes == [.completed], "the sync finished")

    let before = rig.sent.count
    check(rig.sync.sendGoals(goals, revision: start, recordId: id, timeZone: utc), "after the sync the goals go out")
    let first = rig.sent.last ?? []
    check(rig.sent.count == before + 1 && first.first == 0x82 && GoalCodec.observations(first).map(\.value) == [8000, 400, 60],
          "one goals message, carrying the three goals")
    check(rig.logs.last == "sent the daily goals to the band", "the log says so, without the values")
    answer(first, ok: true)
    rig.clock.advance(5)
    check(answers == [true] && rig.outcomes.count == 1 && !rig.sync.syncing,
          "the band's yes reaches the app and isn't taken for a sync")
    check(rig.logs.contains("the band took the daily goals"), "the log says the band took them")

    check(rig.sync.sendGoals(goals, revision: start.addingTimeInterval(60), recordId: UUID(), timeZone: utc), "goals go out again")
    let second = rig.sent.last ?? []
    check(HealthCodec.sequenceOf(second) != HealthCodec.sequenceOf(first), "each goals message has its own sequence")
    answer(second, sequenceOffset: 1, ok: true)
    rig.clock.advance(5)
    check(answers == [true] && rig.outcomes.count == 1, "an answer for another message is ignored, and isn't a sync either")
    answer(second, ok: false)
    check(answers == [true, false], "the band's no reaches the app")
    answer(second, ok: true)
    check(answers == [true, false], "a message is answered once")

    let bandGoals = GoalCodec.packet(ActivityGoals(steps: 10_000, activeMinutes: 45, calories: 600), sequence: 0x3333,
                                     revision: start, timeZone: utc, recordId: id) ?? []
    rig.sync.handle(bandGoals)
    check(reported.map(\.value) == [10_000, 600, 45] && reported.allSatisfy { $0.updated == start },
          "goals set on the band reach the app, with when they were set")
    check(rig.sent.contains([0x42, 2, 0xe0, 0x33, 0x33, 4, 2, 1, 1]), "the band's goals batch is confirmed")
    check(rig.logs.contains("the band reported its daily goals") && !rig.logs.contains { $0.contains("Tether doesn't read") },
          "the log says what it was and doesn't call it unread")
    rig.clock.advance(5)

    rig.sync.sync()
    check(!rig.sync.sendGoals(goals, revision: start, recordId: id, timeZone: utc), "none while the next sync runs")
    rig.answer()
    rig.clock.advance(1)
    rig.sendSteps(1)
    rig.clock.advance(5)
    let sentBefore = rig.sent.count
    check(rig.outcomes.count == 3 && !rig.sync.sendGoals(ActivityGoals(steps: 10), revision: start, recordId: id, timeZone: utc) &&
          rig.sent.count == sentBefore, "goals outside what the band takes aren't sent")
}
