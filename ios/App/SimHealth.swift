// Branch sim only, never in a release: reads back what Tether wrote into the simulator's Apple Health and puts it next
// to what Tether keeps, day by day, as lines in healthkit-<name>.log. An app may always read its own samples.
import Fit3Kit
import Foundation
import HealthKit

@MainActor
enum SimHealth {
    static func readBackIfAsked() {
        guard let name = SimStart.env["SIM_READ_HEALTH"] else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            await readBack(name)
        }
    }

    private static let health = HKHealthStore()

    private static func samples(_ type: HKSampleType) async -> [HKSample] {
        await withCheckedContinuation { done in
            let mine = HKQuery.predicateForObjects(from: HKSource.default())
            let order = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            health.execute(HKSampleQuery(sampleType: type, predicate: mine, limit: HKObjectQueryNoLimit,
                                         sortDescriptors: [order]) { _, found, error in
                if let error { print("SIMHEALTH \(type.identifier): \(error.localizedDescription)") }
                done.resume(returning: found ?? [])
            })
        }
    }

    private static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    static func readBack(_ name: String) async {
        let store = BandManager.shared.store
        var lines = ["\(name): read back at \(Date().formatted(.iso8601))"]
        func quantity(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit) async -> [(start: Int64, end: Int64, value: Double)] {
            await samples(HKQuantityType(id)).compactMap { $0 as? HKQuantitySample }
                .map { (ms($0.startDate), ms($0.endDate), $0.quantity.doubleValue(for: unit)) }
        }
        func twice(_ what: String, _ list: [(start: Int64, end: Int64, value: Double)]) {
            var overlaps = 0
            for (a, b) in zip(list, list.dropFirst()) where b.start < a.end || b.start == a.start { overlaps += 1 }
            lines.append("\(what): \(list.count) samples, \(overlaps) that overlap" + (overlaps > 0 ? "  <-- WRONG" : ""))
        }
        let steps = await quantity(.stepCount, .count())
        let distance = await quantity(.distanceWalkingRunning, .meter())
        let calories = await quantity(.activeEnergyBurned, .kilocalorie())
        let heart = await quantity(.heartRate, HKUnit.count().unitDivided(by: .minute()))
        let oxygen = await quantity(.oxygenSaturation, .percent())
        twice("steps", steps)
        twice("distance", distance)
        twice("calories", calories)
        twice("heart", heart)
        twice("oxygen", oxygen)

        // Days: what Apple Health adds up to, next to Tether's own totals.
        let now = Date()
        for day in store.recentDays(now: now, count: 30) {
            func sum(_ list: [(start: Int64, end: Int64, value: Double)]) -> Double {
                list.filter { store.dayKey(Date(timeIntervalSince1970: Double($0.start) / 1000)) == day.day }
                    .reduce(0) { $0 + $1.value }
            }
            let s = Int(sum(steps).rounded()), d = sum(distance), c = sum(calories)
            let same = s == day.steps && abs(d - day.distance) < 1 && abs(c - day.calories) < 1
            let hearts = heart.filter { store.dayKey(Date(timeIntervalSince1970: Double($0.start) / 1000)) == day.day }.count
            let kept = store.heartDay(day.day).buckets.count
            var line = "\(day.day): steps \(s) / \(day.steps), metres \(Int(d)) / \(Int(day.distance))"
            line += ", kcal \(Int(c)) / \(Int(day.calories)), heart \(hearts) / \(kept)"
            if !same || hearts != kept { line += "  <-- differs" }
            lines.append(line)
        }

        // Nights: every stretch once, none over another, and the same time asleep.
        let sleep = await samples(HKCategoryType(.sleepAnalysis)).compactMap { $0 as? HKCategorySample }
        var overlaps = 0, reached = Date.distantPast
        for one in sleep {
            if one.startDate < reached { overlaps += 1 }
            reached = max(reached, one.endDate)
        }
        lines.append("sleep: \(sleep.count) stretches, \(overlaps) that overlap" + (overlaps > 0 ? "  <-- WRONG" : ""))
        let awake = [HKCategoryValueSleepAnalysis.awake.rawValue, HKCategoryValueSleepAnalysis.inBed.rawValue]
        for night in store.sleepNights() {
            var spans: [(start: Int64, end: Int64, minutes: Int, kind: String)] = []
            spans.append((start: night.start, end: night.end, minutes: night.minutes, kind: night.isNight ? "night" : "nap"))
            for nap in night.naps { spans.append((start: nap.start, end: nap.end, minutes: nap.minutes, kind: "nap")) }
            for (start, end, minutes, kind) in spans {
                let here = sleep.filter { ms($0.startDate) < end && ms($0.endDate) > start }
                var seconds: TimeInterval = 0
                for one in here where !awake.contains(one.value) { seconds += one.endDate.timeIntervalSince(one.startDate) }
                let asleep = seconds / 60
                let first = here.first.map { ms($0.startDate) == start } ?? false
                let last = here.map { ms($0.endDate) }.max() == end
                let same = abs(asleep - Double(minutes)) <= 3 && first && last
                var line = "\(night.day) \(kind): \(Int(asleep)) / \(minutes) min asleep in \(here.count) stretches"
                if !first { line += ", other start" }
                if !last { line += ", other end" }
                if !same { line += "  <-- differs" }
                lines.append(line)
            }
        }

        let workouts = await samples(HKObjectType.workoutType()).compactMap { $0 as? HKWorkout }
        lines.append("workouts: \(workouts.count) / \(store.workouts.count)")
        for kept in store.workouts {
            let here = workouts.filter { abs(ms($0.startDate) - kept.start) < 1000 }
            let metres = here.first?.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
                ?? here.first?.totalDistance?.doubleValue(for: .meter())
            let same = here.count == 1 && abs((here.first?.duration ?? 0) - Double(kept.seconds)) < 2
            let day = store.dayKey(Date(timeIntervalSince1970: Double(kept.start) / 1000))
            var line = "workout \(day): \(here.count) there, \(Int(here.first?.duration ?? 0)) / \(kept.seconds) s"
            line += metres.map { ", \(Int($0)) m" } ?? ", no distance"
            if !same { line += "  <-- differs" }
            lines.append(line)
        }
        let defaults = UserDefaults.standard
        lines.append("settings: " + defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("appleHealth") }.sorted()
            .joined(separator: " "))
        lines.append("end")
        if let folder = HealthStore.defaultURL()?.deletingLastPathComponent() {
            try? Data((lines.joined(separator: "\n") + "\n").utf8)
                .write(to: folder.appendingPathComponent("healthkit-\(name).log"))
        }
        BandManager.shared.notice = "Read back: \(lines.filter { $0.contains("<--") }.count) differences"
    }
}
