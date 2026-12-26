// Tether for iPhone. Checks for Tether's sleep stage estimate (SleepEstimate), run by main.swift: reading
// the minutes of a type 139 record, the stages it gives, and how the store shows them.
// Synthetic data only: a made-up night in the layout of a real record, nothing taken from a real band.
import Foundation
import Fit3Kit

extension HealthStore {
    /// The sleep that ended on a local day.
    func sleepNight(_ day: String) -> SleepNight? { sleepNights().first { $0.day == day } }
    /// The most recent day with sleep data.
    func latestSleep() -> SleepNight? { sleepNights().last }
}

/// A made-up type 139 message: one record whose field 173 holds `minutes`, each with six empty slots.
func sleepRecordMessage(minutes: [[Int]], uuid: [UInt8], night: [UInt8], at: Int64) -> [UInt8] {
    var blob: [UInt8] = []
    for values in minutes {
        for v in values { blob += [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)] }
        blob += le4(6)
        for _ in 0..<6 { blob += [1, 0xff, 0xff, 0xff] }
    }
    let fields: [[UInt8]] = [[117], uuid, [5], bandSeconds(at), [151], le4(100_032), [153], le4(100_032),
                             [83], night, [173], le4(blob.count), blob]
    let body = Array(fields.joined())
    return [0x82, 3, 0xe0, 0x20, 0x00, 139, 0] + le4(body.count) + body
}

/// 300 made-up minutes: moving at the start, a slow steady heart at 30-69 (deep), a quick unsteady one
/// while lying still at 10-15 (too soon for REM) and 120-149 (REM), moving at 200-209 (a wake-up), and
/// one stir at 250. A small wobble that repeats every 7 minutes keeps the rest from being flat.
func madeUpNight() -> [[Int]] {
    let wobble = [-9, -6, -3, 0, 3, 6, 9]
    return (0..<300).map { i in
        let w = wobble[i % 7], u = wobble[(i + 3) % 7]
        var rhythm = 45_000 - 20 * u, beat = 900 + w, steady = 51_000 + 30 * w, calm = 3_100 + 4 * u, move = 420 + w
        switch i {
        case 0..<5, 200..<210, 250:
            move = 3_000
        case 30..<70:
            beat += 150; steady += 3_000; calm += 400; rhythm -= 4_000
        case 10..<16, 120..<150:
            beat -= 120; steady -= 3_000; calm -= 400; rhythm += 4_000
        default:
            break
        }
        return [rhythm, beat, steady, 35_000, 1_000, calm, move]
    }
}

func runSleepEstimateChecks() {
    typealias Kind = HealthCodec.SleepStageKind
    let start = ms("2026-12-10T22:00:00Z")
    let nightId = [UInt8](repeating: 0x5a, count: 16)
    let recordId = [UInt8](repeating: 0x77, count: 16)
    let message = sleepRecordMessage(minutes: madeUpNight(), uuid: recordId, night: nightId, at: start)

    let nights = SleepEstimate.nights(in: message)
    check(nights.count == 1 && nights.first?.minutes.count == 300 && nights.first?.info.sleepId == nightId.hex
          && nights.first?.info.at == start, "a sleep record's minutes are read")
    check(nights.first?.minutes[50].values == madeUpNight()[50], "a minute's numbers kept in order")
    check(SleepEstimate.nights(in: sleepDetailPayload()).isEmpty, "minutes that don't fill the record exactly aren't read")
    var cut = message
    cut.removeLast(3)
    check(SleepEstimate.nights(in: cut).isEmpty, "a truncated sleep record gives no minutes")

    let kinds = SleepEstimate.stages(nights.first?.minutes ?? [])
    check(kinds.count == 300, "one stage a minute")
    if kinds.count == 300 {
        check(kinds[2] == Kind.awake, "moving at the start is awake")
        check(kinds[50] == Kind.deep, "a slow, steady heart is deep sleep")
        check(kinds[135] == Kind.rem, "a quick, unsteady heart while lying still is REM sleep")
        check(kinds[12] == Kind.light, "no REM sleep in the first 45 minutes")
        check(kinds[205] == Kind.awake, "moving in the night is a wake-up")
        check(kinds[250] == Kind.light && kinds[280] == Kind.light, "a single stir isn't a wake-up")
    }
    let few = Array(madeUpNight()[100..<120]).map { SleepEstimate.Minute($0) }
    check(SleepEstimate.stages(few).isEmpty, "too few minutes give no estimate")
    let lost = madeUpNight().enumerated().map { $0.offset % 3 == 0 ? $0.element : [1, 5_000, 0, 0, 0, 0, 0] }
    check(SleepEstimate.stages(lost.map { SleepEstimate.Minute($0) }).isEmpty,
          "a night when the sensor mostly lost the pulse gives no estimate")

    // Through the store: the night shows Tether's estimate, and the band's sleep time stays as it was.
    let end = start + 295 * 60_000  // the record runs a few minutes past the night, as real ones do
    let now = Date(timeIntervalSince1970: TimeInterval(end) / 1000 + 3_600)
    let store = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    store.addVitals([VitalRecord(type: 16, start: start, end: end, value: nil, uuid: nightId.hex)], now: now)
    check(store.latestSleep()?.stages == nil && store.latestSleep()?.estimated == false,
          "without its minute record a night has no stages")
    store.addSleepDetail(message, info: HealthCodec.parseSyncData(message).sleepDetails.first, now: now)
    let night = store.latestSleep()
    check(night?.estimated == true && night?.stages != nil, "a night with its minute record gets estimated stages")
    check(night?.minutes == 295, "estimated stages leave the band's sleep time as it was")
    check(night?.blocks.first?.start == start && night?.blocks.last?.end == end, "estimated stages fill the night exactly")
    check((night?.stages?.deep ?? 0) >= 40 && (night?.stages?.rem ?? 0) >= 30 && (night?.stages?.awake ?? 0) >= 10,
          "estimated minutes in each stage")
    check(night?.awakenings == 1, "the wake-up in the night counts, falling asleep at the start doesn't")

    let other = HealthStore(fileURL: nil, timeZone: TimeZone(identifier: "UTC"))
    other.addVitals([VitalRecord(type: 16, start: start, end: end, value: nil, uuid: recordId.hex)], now: now)
    other.addSleepDetail(message, info: HealthCodec.parseSyncData(message).sleepDetails.first, now: now)
    check(other.latestSleep()?.estimated == false, "a minute record only counts for its own night")

    // Notes on the night's stages.
    let notes = night.map { SleepInsights.notes(for: $0, nights: store.sleepNights()) } ?? []
    check(notes.count >= 2 && notes[0].hasPrefix("Deep sleep") && notes[1].hasPrefix("REM sleep was short"),
          "notes on deep and REM sleep against the usual shares")
    check(other.latestSleep().map { SleepInsights.notes(for: $0, nights: []) } == [], "no notes without stages")
}
