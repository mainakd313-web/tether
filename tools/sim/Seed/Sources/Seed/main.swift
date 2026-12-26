// Fills a health store with four weeks of made-up data, for pictures of the app in the simulator. Nothing in it is
// anybody's: every number comes from the small generator below, which gives the same ones each time.
import Fit3Kit
import Foundation

struct Rolls {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    mutating func pick(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
}

var rolls = Rolls(state: 20261226)
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let store = HealthStore(fileURL: folder.appendingPathComponent("health.json"))
let calendar = Calendar.current
let now = Date()
let nowMs = Int64(now.timeIntervalSince1970 * 1000)
let minute: Int64 = 60_000

func ms(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }
func at(_ day: Date, _ hour: Int, _ minutes: Int = 0) -> Int64 {
    ms(calendar.date(bySettingHour: hour, minute: minutes, second: 0, of: day)!)
}

for back in stride(from: 27, through: 0, by: -1) {
    let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: now)!)
    // Steps: a few walks a day, and small bits in between.
    var bins: [StepBin] = []
    func walk(_ start: Int64, minutes: Int, pace: Int) {
        for i in 0..<minutes {
            let t = start + Int64(i) * minute
            guard t < nowMs - minute else { continue }
            let count = max(1, pace + rolls.pick(-12...12))
            bins.append(StepBin(start: t, count: count, walk: count, run: 0, distance: Double(count) * 0.72,
                                calories: Double(count) * 0.041, duration: Int(minute)))
        }
    }
    walk(at(day, 7, 40), minutes: rolls.pick(12...22), pace: 96)
    for hour in 9...20 { walk(at(day, hour, rolls.pick(0...50)), minutes: rolls.pick(2...7), pace: rolls.pick(24...70)) }
    walk(at(day, 18, 10), minutes: rolls.pick(18...46), pace: 104)
    _ = store.addStepBins(bins, now: now)

    // Heart rate every 10 minutes, stress twice an hour while awake.
    var vitals: [VitalRecord] = []
    for slot in 0..<144 {
        let t = ms(day) + Int64(slot) * 10 * minute
        guard t < nowMs else { break }
        let hour = slot / 6
        let base = hour < 7 ? 54 : hour < 9 ? 78 : hour < 18 ? 74 : hour < 20 ? 96 : 68
        let bpm = base + rolls.pick(-6...9)
        vitals.append(VitalRecord(type: HealthCodec.DataType.heartRate, start: t, end: t, value: bpm, min: bpm, max: bpm))
        if hour >= 8, hour < 23, slot % 3 == 0 {
            vitals.append(VitalRecord(type: HealthCodec.DataType.stress, start: t, end: t, value: rolls.pick(18...62)))
        }
    }
    // The night that ended this morning, with its stages and blood oxygen.
    let bed = at(calendar.date(byAdding: .day, value: -1, to: day)!, 23, rolls.pick(0...55))
    let wake = at(day, 6, rolls.pick(10...58))
    if wake < nowMs, back != 9 {
        let id = "night-\(back)"
        vitals.append(VitalRecord(type: HealthCodec.DataType.sleep, start: bed, end: wake, value: nil, score: rolls.pick(68...91), uuid: id))
        var stages: [SleepStageRecord] = []
        var t = bed
        let kinds = [HealthCodec.SleepStageKind.light, HealthCodec.SleepStageKind.deep, HealthCodec.SleepStageKind.light,
                     HealthCodec.SleepStageKind.rem, HealthCodec.SleepStageKind.awake]
        var k = 0
        while t < wake {
            let kind = kinds[k % kinds.count]
            let length = kind == HealthCodec.SleepStageKind.awake ? rolls.pick(2...6) : rolls.pick(18...34)
            let end = min(wake, t + Int64(length) * minute)
            stages.append(SleepStageRecord(sleepId: id, start: t, end: end, kind: kind))
            t = end
            k += 1
        }
        _ = store.addVitals(vitals, now: now)
        _ = store.addSleepStages(stages, now: now)
        vitals = []
        for i in 0..<5 {
            let t = bed + Int64(i + 1) * 70 * minute
            vitals.append(VitalRecord(type: HealthCodec.DataType.spo2, start: t, end: t, value: rolls.pick(94...99)))
        }
    }
    _ = store.addVitals(vitals, now: now)

    // A run or a walk every third day.
    if back % 3 == 1 {
        let start = at(day, 18, 12)
        let seconds = 60 * rolls.pick(24...41)
        guard start + Int64(seconds) * 1000 < nowMs else { continue }
        var secondsAt: [Int] = [], heart: [Int] = [], metres: [Int] = []
        var covered = 0.0
        for s in stride(from: 10, through: seconds, by: 10) {
            covered += back % 2 == 0 ? 27 : 14.5
            secondsAt.append(s)
            heart.append(min(171, 98 + s / 40 + rolls.pick(-4...6)))
            metres.append(Int(covered))
        }
        _ = store.addWorkouts([Workout(
            id: "workout-\(back)", kind: back % 2 == 0 ? 1002 : 1001, start: start, end: start + Int64(seconds) * 1000,
            activeMs: seconds * 1000, distance: covered, steps: Int(covered / 0.8), maxSpeed: 3.4,
            meanSpeed: covered / Double(seconds), maxCadence: 176, meanCadence: 158, maxHeart: heart.max(),
            minHeart: heart.min(), at: secondsAt, heart: heart, metres: metres)], now: now)
    }
}
_ = store.markSynced(now, asked: now, full: true)
print(store.save() ? "saved \(folder.path)" : "NOT saved")
