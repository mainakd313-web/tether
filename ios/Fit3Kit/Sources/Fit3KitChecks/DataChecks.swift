// Tether for iPhone. Checks for the health store (file version 2) and the health sync (run by main.swift):
// the step replay window, the version-1 migration, saving and loading, how each sync ends, confirmations
// held back when a save fails, heart-rate buckets, stress and blood oxygen logs, naps and nights, wake-ups
// and efficiency, hourly steps, floors, recent days and day keys across clock changes.
// Synthetic data only: made-up times and values, nothing taken from a real band's captures.
// A check whose name starts with "LIBRARY BUG" fails because of a bug in Fit3Kit that was reported with a
// proposed fix but not fixed here (other work owns those files); it passes once the fix is in.
import Foundation
import Fit3Kit

func runDataChecks() {
    DataCheckSuite.stepReplayWindow()
    DataCheckSuite.versionOneMigration()
    DataCheckSuite.saving()
    DataCheckSuite.loading()
    DataCheckSuite.syncOutcomes()
    DataCheckSuite.heldBackConfirmations()
    DataCheckSuite.heartBuckets()
    DataCheckSuite.stressAndOxygen()
    DataCheckSuite.napsAndNights()
    DataCheckSuite.sleepThroughTheSync()
    DataCheckSuite.wakeUpsAndEfficiency()
    DataCheckSuite.hourlyStepsAndFloors()
    DataCheckSuite.daysAndZones()
    DataCheckSuite.everythingReadsBack()
}

private enum DataCheckSuite {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000

    // MARK: Helpers

    static func zone(_ id: String) -> TimeZone {
        if let found = TimeZone(identifier: id) { return found }
        check(false, "time zone \(id) is available")
        return TimeZone(secondsFromGMT: 0) ?? .current
    }

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// Unix ms of a wall-clock time in India ("2026-12-13 07:30"), which has no daylight saving.
    static func ist(_ text: String) -> Int64 { ms(text.replacingOccurrences(of: " ", with: "T") + ":00+05:30") }

    /// One minute of steps. Distance and calories are quarters, so their sums are exact in any order.
    static func bin(_ at: Int64, _ steps: Int) -> StepBin {
        StepBin(start: at, count: steps, walk: steps, run: 0, distance: Double(steps) * 0.75,
                calories: Double(steps) * 0.25, duration: 60_000)
    }

    /// A minute of steps every day from `start` to `end`, as from a band still worn: how long things are kept counts
    /// back from the newest records.
    static func wear(_ store: HealthStore, from start: Int64, to end: Int64) {
        store.addStepBins(stride(from: start, through: end, by: Int(day)).map { bin($0, 1) }, now: date(end))
    }

    static func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tether-data-\(UUID().uuidString)", isDirectory: true)
        makeFolder(dir)
        return dir
    }

    static func makeFolder(_ url: URL) { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }
    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    static func names(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    static func writeJSON<T: Encodable>(_ value: T, to url: URL) {
        if let raw = try? JSONEncoder().encode(value) { try? raw.write(to: url) }
    }

    struct VersionOnly: Decodable { let version: Int? }

    /// The "version" written in a health file.
    static func fileVersion(_ url: URL) -> Int? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return (try? JSONDecoder().decode(VersionOnly.self, from: raw))?.version
    }

    /// A health file as version 1 of the store wrote it: minutes keyed by their start in ms (as text,
    /// the way JSONEncoder writes an [Int: Bin]), folded day totals, the latest readings and sleep.
    struct V1File: Encodable {
        struct Bin: Encodable { var c: Int; var w: Int; var r: Int; var d: Double; var k: Double; var t: Int }
        struct Day: Encodable { var steps: Int; var distance: Double; var calories: Double; var active: Int }
        struct Reading: Encodable { var value: Int; var min: Int?; var max: Int?; var at: Int64 }
        struct Episode: Encodable { var id: String; var start: Int64; var end: Int64; var score: Int? }
        struct Stage: Encodable { var sleepId: String; var start: Int64; var end: Int64; var kind: Int }
        var version = 1
        var bins: [String: Bin]
        var days: [String: Day]
        var heartRate: Reading?
        var stress: Reading?
        var spo2: Reading?
        var episodes: [Episode]
        var stages: [Stage]
        var lastSync: Int64?
    }

    // MARK: Band messages (synthetic, in the layouts HealthCodec reads)

    static func le2(_ n: Int) -> [UInt8] { [UInt8(n & 0xff), UInt8((n >> 8) & 0xff)] }

    static func stepRecord(_ start: Int64, steps: Int, last: Bool) -> [UInt8] {
        let t = Int(start / 1000 - HealthCodec.epoch1990)
        var r: [UInt8] = [last ? 0 : 1]
        for (fid, v) in [(5, t), (1, t), (2, t + 60), (3, 0), (16, steps)] { r.append(UInt8(fid)); r += le4(v) }
        r.append(17)
        r += f32le(Float(steps) * 0.75)
        for (fid, v) in [(18, 0), (19, 0), (20, 0), (21, steps), (22, 60_000)] { r.append(UInt8(fid)); r += le4(v) }
        r += [23, 3]
        return r
    }

    /// SYNC_DATA with one steps param: (start ms, steps) per minute.
    static func stepBatch(seq n: Int, _ minutes: [(Int64, Int)]) -> [UInt8] {
        var m: [UInt8] = [0x82, 3, 0xe0]
        m += le2(n)
        m.append(7)
        for (i, x) in minutes.enumerated() { m += stepRecord(x.0, steps: x.1, last: i == minutes.count - 1) }
        m += [5, 0]
        return m
    }

    /// A batch cut into 3F chunks of `size` bytes: first, middle and last. Keep it longer than two chunks.
    static func chunked(_ payload: [UInt8], size: Int) -> [[UInt8]] {
        var out: [[UInt8]] = []
        var off = 0
        while off < payload.count {
            let take = min(size, payload.count - off)
            let flag: UInt8 = out.isEmpty ? 0x08 : (off + take >= payload.count ? 0x0a : 0x09)
            var chunk: [UInt8] = [0x3f, flag]
            chunk += le4(out.count)
            chunk += payload[off..<(off + take)]
            out.append(chunk)
            off += take
        }
        return out
    }

    /// SYNC_DATA with one vital param (types 10, 16, 19, 112) holding length-prefixed records.
    static func vitalBatch(seq n: Int, type: UInt8, _ records: [[UInt8]]) -> [UInt8] {
        var m: [UInt8] = [0x82, 3, 0xe0]
        m += le2(n)
        m.append(type)
        for (i, fields) in records.enumerated() {
            m.append(i == records.count - 1 ? 0 : 1)
            m += le4(fields.count)
            m += fields
        }
        m += [5, 0]
        return m
    }

    /// The fields of a heart-rate record; `minutes` are field 36 entries: minute, average, lowest, highest.
    static func heartFields(start: Int64, end: Int64, value: UInt8, low: UInt8, high: UInt8, minutes: [[UInt8]]) -> [UInt8] {
        var f: [UInt8] = [1]
        f += bandSeconds(start)
        f.append(2)
        f += bandSeconds(end)
        f += [32, value, 33, low, 34, high]
        if !minutes.isEmpty {
            let blob = Array(minutes.joined())
            f.append(36)
            f += le4(blob.count)
            f += blob
        }
        return f
    }

    /// SYNC_DATA with one floors param per climb, as a real Fit3 sends them.
    static func floorsBatch(seq n: Int, _ climbs: [(Int64, Float)]) -> [UInt8] {
        var m: [UInt8] = [0x82, UInt8(climbs.count + 2), 0xe0]
        m += le2(n)
        for (i, climb) in climbs.enumerated() {
            m += [141, 0, 117]
            m += [UInt8](repeating: UInt8(i + 1), count: 16)
            for fid: UInt8 in [1, 5, 2] {
                m.append(fid)
                m += bandSeconds(climb.0)
            }
            m.append(3)
            m += le4(19_800_000)
            m.append(16)
            m += f32le(climb.1)
            m.append(17)
            m += le4(8)
            m += f32le(climb.1)
            m += bandSeconds(climb.0)
        }
        m += [5, 0]
        return m
    }

    // MARK: Step replay window

    static func stepReplayWindow() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 12:00")
        let store = HealthStore(fileURL: nil, timeZone: india)
        let today = [bin(now - 3 * hour, 100), bin(now - 3 * hour + minute, 120), bin(now - 2 * hour, 80)]
        check(store.addStepBins(today, now: date(now)) == 3, "three new minutes are reported as new")
        let before = store.changes
        check(store.addStepBins(today, now: date(now)) == 0 && store.changes == before,
              "an unchanged replay adds nothing and leaves the store unchanged")
        check(store.daySummary("2026-12-13").steps == 300, "a replayed minute is counted once")
        check(store.addStepBins([bin(now - 2 * hour, 95)], now: date(now)) == 0 && store.daySummary("2026-12-13").steps == 315,
              "a minute sent again with a new count replaces the old one")

        // Every new link resends four weeks. Version 1 counted days 15-28 back again each time.
        var month: [StepBin] = []
        for back in 1...28 {
            let nine = now - Int64(back) * day - 3 * hour
            for m in 0..<10 { month.append(bin(nine + Int64(m) * minute, 10)) }
        }
        let replays = HealthStore(fileURL: nil, timeZone: india)
        replays.addStepBins(month, now: date(now))
        let days = (1...28).map { replays.dayKey(daysBack: $0, from: date(now)) }
        check(days.allSatisfy { replays.daySummary($0).steps == 100 }, "four weeks of minutes stored, 100 steps a day")
        for later in Int64(1)...3 { replays.addStepBins(month + [bin(now + later * day, 1)], now: date(now + later * day)) }
        check(days.allSatisfy { replays.daySummary($0).steps == 100 },
              "three more four-week replays on the next days add nothing to any day")
        let oldest = days[27]
        check(replays.hourlySteps(oldest) == nil && replays.daySummary(oldest).steps == 100,
              "a day that left the 30-day window is folded whole, with the same total")
        replays.addStepBins(month, now: date(now + 10 * day))
        check(days.allSatisfy { replays.daySummary($0).steps == 100 }, "replayed minutes of folded days are left out")

        // The window is whole local days: the day 30 days back is kept, the day before it isn't.
        let edge = HealthStore(fileURL: nil, timeZone: india)
        let kept = ist("2026-11-13 00:30"), dropped = ist("2026-11-12 23:30")
        check(edge.addStepBins([bin(kept, 50), bin(dropped, 70)], now: date(now)) == 1, "only the minute inside the window is new")
        check(edge.daySummary("2026-11-13").steps == 50 && !edge.daySummary("2026-11-12").hasData,
              "a minute on the 30th day back is kept, one from the day before is skipped")
        let junk = [bin(now + 6 * minute, 10), bin(now - minute, 1_001), bin(now - minute, -1), bin(ms("1999-12-31T12:00:00Z"), 10)]
        check(edge.addStepBins(junk, now: date(now)) == 0 && !edge.daySummary("2026-12-13").hasData,
              "minutes from the future, impossible counts and times before 2000 are skipped")
        edge.addStepBins([bin(now - hour, 1)], now: date(now))
        edge.addStepBins([bin(now + day - minute, 1)], now: date(now + day))
        check(edge.hourlySteps("2026-11-13") == nil && edge.daySummary("2026-11-13").steps == 50,
              "the 30th day folds once it leaves the window")
        edge.addStepBins([bin(kept, 50)], now: date(now + day))
        check(edge.daySummary("2026-11-13").steps == 50, "a replay of the folded day isn't counted again")
    }

    // MARK: Version-1 migration

    static func versionOneMigration() {
        let india = zone("Asia/Kolkata")
        let dir = tempDir()
        defer { remove(dir) }
        let url = dir.appendingPathComponent("health.json")
        let now = ist("2026-12-13 12:00")
        // Version 1 last saved at 2026-12-10 09:00 and folded minutes older than exactly 14 days, so
        // 2026-11-26 is split: 1,200 steps before 09:00 in a folded total, 800 after it still minutes.
        let savedAt = ist("2026-12-10 09:00")
        let afternoon = [ist("2026-11-26 10:00"), ist("2026-11-26 15:00")]
        let nightStart = ist("2026-12-09 23:00"), nightEnd = ist("2026-12-10 06:30")
        let light = HealthCodec.SleepStageKind.light, deep = HealthCodec.SleepStageKind.deep
        let file = V1File(
            bins: [
                "\(afternoon[0])": V1File.Bin(c: 300, w: 300, r: 0, d: 225, k: 75, t: 60_000),
                "\(afternoon[1])": V1File.Bin(c: 500, w: 500, r: 0, d: 375, k: 125, t: 60_000),
                "\(ist("2026-12-09 08:00"))": V1File.Bin(c: 100, w: 100, r: 0, d: 75, k: 25, t: 60_000),
                "\(ist("2026-12-09 18:00"))": V1File.Bin(c: 150, w: 150, r: 0, d: 112.5, k: 37.5, t: 60_000),
            ],
            days: [
                "2026-11-26": V1File.Day(steps: 1200, distance: 900, calories: 300, active: 720_000),
                "2026-11-20": V1File.Day(steps: 3000, distance: 2250, calories: 750, active: 1_800_000),
                "2026-09-01": V1File.Day(steps: 7000, distance: 5250, calories: 1750, active: 4_200_000),
            ],
            heartRate: V1File.Reading(value: 64, min: 58, max: 71, at: savedAt - 10 * minute),
            stress: V1File.Reading(value: 33, min: nil, max: nil, at: savedAt - 3 * day),
            spo2: V1File.Reading(value: 97, min: nil, max: nil, at: savedAt - 5 * day),
            episodes: [V1File.Episode(id: "night-v1", start: nightStart, end: nightEnd, score: 81)],
            stages: [
                V1File.Stage(sleepId: "night-v1", start: nightStart, end: nightEnd - 30 * minute, kind: light),
                V1File.Stage(sleepId: "night-v1", start: nightEnd - 30 * minute, end: nightEnd, kind: deep),
            ],
            lastSync: savedAt)
        writeJSON(file, to: url)

        let store = HealthStore(fileURL: url, timeZone: india)
        check(!store.loadFailed && store.lastError == nil, "a version-1 file loads")
        check(store.lastSync == date(savedAt), "its last sync time is kept")
        check(store.heartRate == HealthStore.Reading(value: 64, min: 58, max: 71, at: savedAt - 10 * minute) &&
              store.stress?.value == 33 && store.spo2?.value == 97, "its latest readings are kept")
        check(store.daySummary("2026-09-01").steps == 7000, "a day it folded long ago is kept")
        check(store.daySummary("2026-11-20").steps == 3000 && store.daySummary("2026-11-20").activeMinutes == 30,
              "a day it folded inside the new 30-day window is kept")
        check(store.daySummary("2026-12-09").steps == 250 && store.hourlySteps("2026-12-09")?[18] == 150, "its minutes are kept")
        check(store.latestSleep().map { $0.day == "2026-12-10" && $0.minutes == 450 && $0.score == 81 && $0.stages?.deep == 30 } == true,
              "its sleep is kept")
        let split = store.daySummary("2026-11-26").steps
        check(split == 2000, "LIBRARY BUG (v1 split day): the day version 1 split at its 14-day edge counts both parts, " +
              "as version 1 showed: 2000 (got \(split))")

        store.addStepBins([bin(ist("2026-12-12 10:00"), 40)], now: date(now))
        check(store.save() && fileVersion(url) == 2, "saved again, the file says version 2")
        let reread = HealthStore(fileURL: url, timeZone: india)
        check(reread.daySummary("2026-09-01").steps == 7000 && reread.daySummary("2026-11-20").steps == 3000 &&
              reread.daySummary("2026-12-12").steps == 40 && reread.lastSync == date(savedAt), "and reads back the same")

        // The band resends both days as minutes (the very same steps); weeks later they leave the window.
        let morning = (0..<12).map { bin(ist("2026-11-26 06:00") + Int64($0) * minute, 100) }
        let twentieth = (0..<30).map { bin(ist("2026-11-20 08:00") + Int64($0) * minute, 100) }
        reread.addStepBins(twentieth + morning + [bin(afternoon[0], 300), bin(afternoon[1], 500)], now: date(now))
        check(reread.daySummary("2026-11-20").steps == 3000 && reread.daySummary("2026-11-26").steps == 2000,
              "version-1 days sent again as minutes count once")
        reread.addStepBins([], now: date(ist("2026-12-27 12:00")))
        let folded20 = reread.daySummary("2026-11-20").steps, folded26 = reread.daySummary("2026-11-26").steps
        check(folded20 == 3000, "LIBRARY BUG (v1 fold): a version-1 day that came back as minutes isn't added to its old " +
              "total when it folds: 3000 (got \(folded20))")
        check(folded26 == 2000, "LIBRARY BUG (v1 fold): nor is the split day: 2000 (got \(folded26))")

        let bare = dir.appendingPathComponent("bare", isDirectory: true).appendingPathComponent("health.json")
        makeFolder(bare.deletingLastPathComponent())
        try? Data(#"{"days":{"2026-10-05":{"steps":4321,"distance":10,"calories":5,"active":0}}}"#.utf8).write(to: bare)
        check(HealthStore(fileURL: bare, timeZone: india).daySummary("2026-10-05").steps == 4321,
              "a file without a version number reads as version 1")
    }

    // MARK: Saving

    static func saving() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 12:00")
        let dir = tempDir()
        defer { remove(dir) }
        let url = dir.appendingPathComponent("health.json")
        let detail = dir.appendingPathComponent("sleepdetail.json")
        let store = HealthStore(fileURL: url, timeZone: india)
        check(store.save() && !exists(url), "a new store with nothing in it writes nothing")

        let minutes = [bin(now - hour, 60), bin(now - 30 * minute, 40)]
        let stress = VitalRecord(type: HealthCodec.DataType.stress, start: now - hour, end: nil, value: 40)
        let stages = [SleepStageRecord(sleepId: "s1", start: ist("2026-12-13 01:00"), end: ist("2026-12-13 02:00"),
                                       kind: HealthCodec.SleepStageKind.light)]
        let climb = [FloorRecord(at: now - hour, floors: 2)]
        store.addStepBins(minutes, now: date(now))
        store.addVitals([stress], now: date(now))
        store.addSleepStages(stages, now: date(now))
        store.addFloors(climb, now: date(now))
        check(!exists(url), "adding records never writes the file by itself")
        check(store.save() && exists(url), "save writes what changed")
        check(names(dir) == ["health.json"], "and leaves no temporary file behind (\(names(dir)))")

        remove(url)  // with the file gone, a save that writes would bring it back
        check(store.save() && !exists(url), "a second save with nothing new is skipped")
        store.addStepBins(minutes, now: date(now))
        store.addVitals([stress], now: date(now))
        store.addSleepStages(stages, now: date(now))
        store.addFloors(climb, now: date(now))
        check(store.save() && !exists(url), "replayed records don't make the store write")
        store.addStepBins([bin(now - 10 * minute, 5)], now: date(now))
        check(store.save() && exists(url), "one new minute does")
        let reopened = HealthStore(fileURL: url, timeZone: india)
        check(reopened.daySummary("2026-12-13").steps == 105 && reopened.daySummary("2026-12-13").floors == 2 &&
              reopened.stress?.value == 40, "what was saved reads back")

        let syncedAt = now + minute
        check(store.markSynced(date(syncedAt)) && HealthStore(fileURL: url, timeZone: india).lastSync == date(syncedAt),
              "markSynced saves at once")
        store.addSleepDetail([1, 2, 3], info: SleepDetailInfo(uuid: "n1", sleepId: nil, at: now, bytes: 3), now: date(now))
        check(exists(detail) && store.sleepDetailCount == 1, "a night's sleep detail goes in its own file")
        check(store.clear(now: date(now)) && !exists(detail), "clear deletes the sleep detail")
        check(store.daySummaries().isEmpty && store.lastSync == nil && store.stress == nil && store.sleepDetailCount == 0,
              "and all the data")
        check(HealthStore(fileURL: url, timeZone: india).backupHealth(now: Date()).isEmpty, "and what's left of the file has no data in it")
        remove(url)
        check(store.save() && !exists(url), "a cleared store has nothing more to save")
    }

    // MARK: Loading

    static func loading() {
        let utc = zone("UTC")
        let now = ms("2026-12-13T12:00:00Z")
        let dir = tempDir()
        defer { remove(dir) }
        let url = dir.appendingPathComponent("health.json")

        let fresh = HealthStore(fileURL: url, timeZone: utc)
        check(!fresh.loadFailed && fresh.lastError == nil && fresh.reloadIfNeeded(), "a missing file starts an empty store that works")

        // Unreadable: the path exists but reading fails. A folder stands in for a file that is still locked.
        makeFolder(url)
        let locked = HealthStore(fileURL: url, timeZone: utc)
        check(locked.loadFailed && locked.lastError != nil, "a file that exists but can't be read sets loadFailed")
        locked.addStepBins([bin(now - hour, 10)], now: date(now))
        check(!locked.save() && isFolder(url), "saving is refused, so the unreadable file isn't replaced")
        check(!locked.markSynced(date(now)) && !locked.addSleepDetail([1], info: nil, now: date(now)),
              "markSynced and sleep detail are refused too")
        check(!locked.reloadIfNeeded() && locked.loadFailed, "reloading fails while it still can't be read")
        check(!names(dir).contains { $0.contains(".bad-") }, "an unreadable file is never moved aside")
        remove(url)
        let other = HealthStore(fileURL: url, timeZone: utc)
        other.addStepBins([bin(now - 2 * hour, 77)], now: date(now))
        other.save()
        check(locked.reloadIfNeeded() && !locked.loadFailed && locked.daySummary("2026-12-13").steps == 77,
              "once it can be read, reloadIfNeeded loads it and drops what was never saved")
        locked.addStepBins([bin(now - 3 * hour, 3)], now: date(now))
        check(locked.save() && HealthStore(fileURL: url, timeZone: utc).daySummary("2026-12-13").steps == 80,
              "and saving works again")
        locked.addStepBins([bin(now - 4 * hour, 1)], now: date(now))
        check(locked.reloadIfNeeded() && locked.daySummary("2026-12-13").steps == 81,
              "a store that loaded fine keeps its unsaved changes on reloadIfNeeded")

        // Corrupt: it reads but won't decode. Kept as health.json.bad-<unix time>; the store starts empty.
        let damagedDir = tempDir()
        defer { remove(damagedDir) }
        let damagedURL = damagedDir.appendingPathComponent("health.json")
        let garbage = Data(#"{"version": 2, "bins": [oops"#.utf8)
        try? garbage.write(to: damagedURL)
        let before = Int(Date().timeIntervalSince1970)
        let damaged = HealthStore(fileURL: damagedURL, timeZone: utc)
        let after = Int(Date().timeIntervalSince1970)
        let aside = names(damagedDir).filter { $0.hasPrefix("health.json.bad-") }
        let stamp = aside.first.flatMap { Int($0.dropFirst("health.json.bad-".count)) }
        check(!damaged.loadFailed && damaged.daySummaries().isEmpty && damaged.lastError != nil,
              "a corrupt file starts an empty store and says why")
        check(aside.count == 1 && (try? Data(contentsOf: damagedURL)) != garbage, "the corrupt file is moved aside (\(names(damagedDir)))")
        check(stamp.map { $0 >= before && $0 <= after } == true, "as health.json.bad-<unix time>")
        check(aside.first.flatMap { try? Data(contentsOf: damagedDir.appendingPathComponent($0)) } == garbage,
              "with its bytes untouched")
        damaged.addStepBins([bin(now - hour, 5)], now: date(now))
        check(damaged.save() && HealthStore(fileURL: damagedURL, timeZone: utc).daySummary("2026-12-13").steps == 5,
              "and a fresh file is saved in its place")

        let oddFiles = [("a file from a newer version", #"{"version":3,"days":{"2026-12-01":{"steps":9}}}"#),
                        ("valid JSON of the wrong shape", #"{"version":2,"bins":5}"#)]
        for (label, text) in oddFiles {
            let oddDir = tempDir()
            let oddURL = oddDir.appendingPathComponent("health.json")
            try? Data(text.utf8).write(to: oddURL)
            let odd = HealthStore(fileURL: oddURL, timeZone: utc)
            check(!odd.loadFailed && odd.daySummaries().isEmpty && (try? Data(contentsOf: oddURL)) != Data(text.utf8) &&
                  names(oddDir).contains { $0.hasPrefix("health.json.bad-") }, "\(label) is kept aside and the store starts empty")
            remove(oddDir)
        }

        // sleepdetail.json: a corrupt one is moved aside too; an unreadable one is never overwritten.
        let detailDir = tempDir()
        defer { remove(detailDir) }
        let withDetail = HealthStore(fileURL: detailDir.appendingPathComponent("health.json"), timeZone: utc)
        try? Data("[1,2".utf8).write(to: detailDir.appendingPathComponent("sleepdetail.json"))
        check(withDetail.sleepDetailCount == 0, "a corrupt sleep detail file reads as empty")
        let night = SleepDetailInfo(uuid: "n1", sleepId: nil, at: now, bytes: 2)
        check(withDetail.addSleepDetail([9, 9], info: night, now: date(now)) && withDetail.sleepDetail("n1") == [9, 9],
              "a night's detail is stored in place of a corrupt file")
        check(names(detailDir).contains { $0.hasPrefix("sleepdetail.json.bad-") }, "which is kept aside")
        let lockedDir = tempDir()
        defer { remove(lockedDir) }
        let lockedDetail = lockedDir.appendingPathComponent("sleepdetail.json")
        makeFolder(lockedDetail)
        let detailStore = HealthStore(fileURL: lockedDir.appendingPathComponent("health.json"), timeZone: utc)
        check(!detailStore.addSleepDetail([1], info: nil, now: date(now)) && isFolder(lockedDetail),
              "an unreadable sleep detail file is left alone and the night isn't confirmed")
    }

    // MARK: How syncs end

    static func syncOutcomes() {
        let india = zone("Asia/Kolkata")
        let start = ist("2026-12-13 12:00")

        do {  // everything arrives and is stored
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            let request = rig.handshake()
            rig.sync.handle(stepBatch(seq: 0x0101, [(start - 2 * hour, 40), (start - 2 * hour + minute, 60)]))
            check(rig.acked(0x0101), "a stored batch is confirmed")
            rig.bandDone(request)
            rig.clock.advance(5)
            check(rig.outcomes == [.completed] && !rig.sync.syncing, "a sync that got everything ends completed (\(rig.outcomes))")
            check(rig.order.suffix(2) == ["final", "finished"], "the outcome comes right after the last status")
            check(rig.lastStatus == "Up to date." && rig.store.lastSync != nil, "it says so and remembers the time")
            rig.clock.advance(300)
            check(rig.outcomes.count == 1, "it ends once")
        }
        do {  // nothing new on the band
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            rig.bandDone(rig.handshake())
            rig.clock.advance(5)
            check(rig.outcomes.isEmpty, "with nothing yet, the sync waits for the band to start sending")
            rig.clock.advance(HealthSync.firstDataWait)
            check(rig.outcomes == [.completed] && rig.lastStatus == "Up to date. No new data on the band.",
                  "a sync with nothing new ends completed: \(rig.lastStatus)")
        }
        do {  // the band pushes on its own, before anything asked
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            rig.sync.handle(stepBatch(seq: 0x0102, [(start - hour, 10)]))
            rig.clock.advance(3)
            check(rig.acked(0x0102) && rig.outcomes == [.completed], "a sync the band starts by itself also ends once, completed")
        }
        do {  // the band never answers
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            rig.sync.sessionDidBecomeReady()
            rig.clock.advance(2)
            check(rig.sync.syncing && rig.outcomes.isEmpty, "a sync waits for the band")
            rig.clock.advance(HealthSync.quietTimeout + 1)
            check(rig.outcomes == [.wentQuiet] && !rig.sync.syncing, "a band that never answers ends wentQuiet")
            rig.clock.advance(300)
            check(rig.outcomes.count == 1, "once")
        }
        do {  // a transfer that stops half-way, then comes again whole
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            rig.handshake()
            let parts = chunked(stepBatch(seq: 0x0103, (0..<40).map { (start - 3 * hour + Int64($0) * minute, 10) }), size: 200)
            rig.sync.handle(parts[0])
            rig.clock.advance(0.1)
            rig.sync.handle(parts[1])
            check(parts.count > 3 && rig.sync.isTransferring, "a chunked transfer is arriving")
            rig.clock.advance(HealthSync.quietTimeout + 1)
            check(!rig.sync.isTransferring && rig.outcomes == [.wentQuiet],
                  "a transfer that stops half-way is dropped and the sync ends wentQuiet (\(rig.outcomes))")
            check(!rig.sent.contains { $0.first == 0x3e } && !rig.acked(0x0103) && rig.store.daySummaries().isEmpty,
                  "none of it is confirmed or stored")
            for part in parts {
                rig.sync.handle(part)
                rig.clock.advance(0.05)
            }
            check(!rig.sync.isTransferring && rig.sent.contains([0x3e, 0x09] + le4(parts.count)) && rig.acked(0x0103),
                  "sent again whole, it is confirmed")
            rig.clock.advance(5)
            check(rig.outcomes == [.wentQuiet, .completed] && rig.store.daySummary("2026-12-13").steps == 400,
                  "and that sync completes with every step (\(rig.outcomes))")
        }
        do {  // a chunk out of order
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            let parts = chunked(stepBatch(seq: 0x0106, (0..<40).map { (start - hour + Int64($0) * minute, 1) }), size: 200)
            rig.sync.handle(parts[0])
            rig.sync.handle(parts[2])
            check(rig.sent.contains([0x3e, 0x08] + le4(2)) && !rig.sync.isTransferring && !rig.acked(0x0106),
                  "a chunk out of order is refused and the transfer dropped")
            rig.clock.advance(HealthSync.quietTimeout + 1)
            check(rig.outcomes == [.wentQuiet], "LIBRARY BUG (refused transfer): a sync whose transfer was refused, so the band " +
                  "still has it, isn't called complete; it ends wentQuiet, once (got \(rig.outcomes), \"\(rig.lastStatus)\")")
        }
        do {  // a night's sleep detail can't be stored, though the main file saves
            let dir = tempDir()
            defer { remove(dir) }
            makeFolder(dir.appendingPathComponent("sleepdetail.json"))  // exists but can't be read
            let rig = DataSyncRig(store: HealthStore(fileURL: dir.appendingPathComponent("health.json"), timeZone: india),
                                  start: start)
            rig.sync.handle(sleepDetailPayload())
            rig.clock.advance(5)
            check(!rig.acked(0x0010), "a night's sleep detail that can't be stored isn't confirmed")
            check(rig.outcomes == [.storeFailed], "LIBRARY BUG (detail outcome): a sync whose sleep detail couldn't be stored " +
                  "ends storeFailed, not completed (got \(rig.outcomes), \"\(rig.lastStatus)\")")
        }
        do {  // the link drops while a sync runs
            let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: start)
            rig.handshake()
            check(rig.sync.syncing, "a sync is running")
            rig.sync.reset()
            check(rig.outcomes == [.linkLost] && !rig.sync.syncing, "a link that drops mid-sync ends it linkLost")
            rig.clock.advance(300)
            rig.sync.reset()
            check(rig.outcomes == [.linkLost], "the old link's timers and a second reset end nothing more (\(rig.outcomes))")
            let parts = chunked(stepBatch(seq: 0x0104, (0..<40).map { (start - hour + Int64($0) * minute, 1) }), size: 200)
            rig.sync.handle(parts[0])
            check(rig.sync.isTransferring && rig.sync.syncing, "a transfer on the next link starts a sync")
            rig.sync.reset()
            check(!rig.sync.isTransferring && rig.outcomes == [.linkLost, .linkLost],
                  "a reset mid-transfer drops the transfer and ends that sync linkLost")
        }
        do {  // the health file can't be opened yet when a sync starts
            let dir = tempDir()
            defer { remove(dir) }
            let url = dir.appendingPathComponent("health.json")
            makeFolder(url)
            let rig = DataSyncRig(store: HealthStore(fileURL: url, timeZone: india), start: start)
            rig.sync.sessionDidBecomeReady()
            rig.clock.advance(1.3)
            check(rig.outcomes == [.storeFailed] && !rig.sync.syncing, "a sync that can't open the health file ends storeFailed")
            check(rig.lastStatus == "Unlock your iPhone so Tether can open your health data. The band keeps it until then.",
                  "and says to unlock the phone: \(rig.lastStatus)")
            check(!rig.sent.contains([0x34]) && !rig.sent.contains { $0.first == 0x03 },
                  "without asking the band for data it couldn't keep")
            rig.sync.handle(stepBatch(seq: 0x0105, [(start - hour, 10)]))
            rig.clock.advance(60)
            check(!rig.acked(0x0105) && rig.outcomes == [.storeFailed],
                  "what the band pushes anyway isn't confirmed, and the outcome isn't repeated")
            remove(url)
            rig.sync.sync()
            check(rig.sent.contains([0x34]) && rig.sync.syncing, "once the file opens, the next sync asks the band")
        }
    }

    // MARK: Confirmations held back when a save fails

    static func heldBackConfirmations() {
        let india = zone("Asia/Kolkata")
        let start = ist("2026-12-13 12:00")
        let dir = tempDir()
        defer { remove(dir) }
        let url = dir.appendingPathComponent("not-yet", isDirectory: true).appendingPathComponent("health.json")
        let store = HealthStore(fileURL: url, timeZone: india)
        let rig = DataSyncRig(store: store, start: start)
        rig.sync.handle(stepBatch(seq: 0x0301, [(start - hour, 30)]))
        check(!rig.acked(0x0301), "a batch that can't be saved isn't confirmed, so the band keeps it")
        check(rig.outcomes == [.storeFailed] && !rig.sync.syncing, "the sync ends storeFailed")
        check(rig.lastStatus == "Couldn't save your health data. The band keeps it. Tap Sync now to try again.",
              "and says so: \(rig.lastStatus)")
        rig.sync.handle(stepBatch(seq: 0x0302, [(start - 50 * minute, 20)]))
        let parts = chunked(stepBatch(seq: 0x0303, (0..<40).map { (start - 45 * minute + Int64($0) * minute, 1) }), size: 200)
        for part in parts { rig.sync.handle(part) }
        check(!rig.acked(0x0302) && !rig.acked(0x0303) && !rig.sent.contains { $0.first == 0x3e },
              "later batches aren't confirmed either, chunk confirmations included")
        rig.clock.advance(60)
        check(rig.outcomes == [.storeFailed] && rig.sync.saved.total == 0,
              "storeFailed is reported once, and nothing counts as saved (\(rig.outcomes))")

        // Storage works again: the band's next batch is saved first, then confirmed, and that sync completes.
        makeFolder(url.deletingLastPathComponent())
        var onDiskAtConfirmation: Int?
        rig.onSend = { message in
            if message.first == 0x42 {
                onDiskAtConfirmation = HealthStore(fileURL: url, timeZone: india).daySummary("2026-12-13").steps
            }
        }
        rig.sync.handle(stepBatch(seq: 0x0301, [(start - hour, 30)]))
        check(rig.acked(0x0301), "once a save works the batch is confirmed")
        check(onDiskAtConfirmation == store.daySummary("2026-12-13").steps && (onDiskAtConfirmation ?? 0) >= 30,
              "after it was on disk")
        rig.clock.advance(5)
        check(rig.outcomes == [.storeFailed, .completed], "and that sync completes (\(rig.outcomes))")
    }

    // MARK: Heart rate

    static func heartBuckets() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 12:00")
        let store = HealthStore(fileURL: nil, timeZone: india)
        let nine = ist("2026-12-13 09:00"), ten = ist("2026-12-13 10:00")
        let half = ist("2026-12-13 10:30"), eleven = ist("2026-12-13 11:00")
        let early = (0..<10).map { HeartMinute(at: nine + Int64($0) * minute, average: 70, min: 65, max: 75) }
        let late = (10..<20).map { HeartMinute(at: nine + Int64($0) * minute, average: 80, min: 78, max: 90) }
        let hourly = VitalRecord(type: HealthCodec.DataType.heartRate, start: nine, end: ten, value: 74, min: 65, max: 90,
                                 minutes: early + late)
        store.addVitals([hourly], now: date(now))
        check(store.heartDay("2026-12-13").buckets == [
            HealthStore.Reading(value: 70, min: 65, max: 75, at: nine, fromMinutes: true),
            HealthStore.Reading(value: 80, min: 78, max: 90, at: nine + 10 * minute, fromMinutes: true),
        ], "an hourly record's minutes fill 10-minute buckets with their average, lowest and highest")
        store.addVitals([VitalRecord(type: 10, start: nine, end: nine + 10 * minute, value: 99, min: 90, max: 110)], now: date(now))
        check(store.heartRates(from: nine, to: nine + 10 * minute).first?.value == 70,
              "a plain record never replaces a bucket worked out from minutes")
        let plain = VitalRecord(type: 10, start: half, end: half + 10 * minute, value: 66, min: 60, max: 72)
        store.addVitals([plain], now: date(now))
        check(store.heartRates(from: half, to: half + 10 * minute) == [HealthStore.Reading(value: 66, min: 60, max: 72, at: half)],
              "a plain 10-minute record fills an empty bucket")
        let laterMinutes = (30..<35).map { HeartMinute(at: ten + Int64($0) * minute, average: 58, min: 55, max: 61) }
        store.addVitals([VitalRecord(type: 10, start: ten, end: eleven, value: 60, minutes: laterMinutes)], now: date(now))
        check(store.heartRates(from: half, to: half + 10 * minute) ==
              [HealthStore.Reading(value: 58, min: 55, max: 61, at: half, fromMinutes: true)],
              "minutes that come later replace a plain record's bucket")
        store.addVitals([VitalRecord(type: 10, start: eleven, end: eleven + 30 * minute, value: 88)], now: date(now))
        check(store.heartRates(from: eleven, to: eleven + hour).isEmpty,
              "a record longer than 20 minutes without minutes fills no bucket")
        check(store.heartRate?.value == 88 && store.heartRate?.at == eleven + 30 * minute, "but it is the latest heart rate")
        let summary = store.heartDay("2026-12-13")
        check(summary.buckets.count == 3 && summary.lowest == 55 && summary.highest == 90, "the day's lowest and highest")
        check(summary.resting == nil && summary.average == 69, "the day's average; no resting heart rate without a night")
        store.addVitals([VitalRecord(type: 16, start: nine - 4 * hour, end: half + 10 * minute, value: nil, uuid: "late")], now: date(now))
        check(store.heartDay("2026-12-13").resting == 58, "the resting heart rate is the lowest 10-minute average of the night")
        store.addVitals([VitalRecord(type: 16, start: nine - 4 * hour, end: half, value: nil, uuid: "late")], now: date(now))
        check(store.heartDay("2026-12-13").resting == 70, "and leaves out what came after it")
        let before = store.changes
        store.addVitals([hourly, plain], now: date(now))
        check(store.changes == before, "replayed heart-rate records change nothing")
        let old = now - 40 * day
        store.addVitals([VitalRecord(type: 10, start: old, end: old + 10 * minute, value: 70),
                         VitalRecord(type: 10, start: now - 10 * minute, end: now - 5 * minute, value: 251)], now: date(now))
        check(store.heartRates(from: old - hour, to: old + hour).isEmpty && store.heartRates(from: now - hour, to: now).isEmpty &&
              store.heartRate?.value == 88, "a 40-day-old record fills no bucket, and an impossible value is ignored")
        wear(store, from: now + day, to: now + 32 * day)
        check(store.heartDay("2026-12-13").buckets.isEmpty && store.heartRate?.value == 88,
              "buckets are kept 30 days; the latest reading stays")

        // Through the sync: field 36 of a band record (minute, average, lowest, highest) becomes buckets.
        let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: now)
        let entries: [[UInt8]] = (0..<12).map { m in m < 10 ? [UInt8(m), 72, 70, 75] : [UInt8(m), 84, 80, 88] }
        rig.sync.handle(vitalBatch(seq: 0x0401, type: 10,
                                   [heartFields(start: ten, end: eleven, value: 76, low: 70, high: 88, minutes: entries)]))
        check(rig.acked(0x0401) && rig.store.heartRates(from: ten, to: eleven) == [
            HealthStore.Reading(value: 72, min: 70, max: 75, at: ten, fromMinutes: true),
            HealthStore.Reading(value: 84, min: 80, max: 88, at: ten + 10 * minute, fromMinutes: true),
        ], "minute data in a band record arrives as buckets through the sync")
    }

    // MARK: Stress and blood oxygen

    static func stressAndOxygen() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 12:00")
        func stress(_ back: Int64, _ value: Int, min: Int? = nil, max: Int? = nil) -> VitalRecord {
            VitalRecord(type: HealthCodec.DataType.stress, start: now - back, end: nil, value: value, min: min, max: max)
        }
        let store = HealthStore(fileURL: nil, timeZone: india)
        store.addVitals([stress(day, 30, min: 10, max: 101), stress(10 * day, 50), stress(100 * day, 70),
                         stress(130 * day, 90), stress(-day, 10), stress(2 * day, 101)], now: date(now))
        check(store.stressReadings(now: date(now), days: 7).map(\.value) == [30], "the last 7 days of stress")
        check(store.stressReadings(now: date(now), days: 30).map(\.value) == [50, 30], "oldest first")
        check(store.stressReadings(now: date(now), days: 365).map(\.value) == [70, 50, 30],
              "readings over 120 days old, from the future or out of range are left out")
        check(store.stress == HealthStore.Reading(value: 30, min: 10, max: nil, at: now - day),
              "the latest stress keeps a valid lowest and drops an impossible highest")
        let before = store.changes
        store.addVitals([stress(day, 30, min: 10, max: 101), stress(10 * day, 50)], now: date(now))
        check(store.changes == before, "replayed stress readings change nothing")
        wear(store, from: now + day, to: now + 25 * day)
        check(store.stressReadings(now: date(now + 25 * day), days: 365).map(\.value) == [50, 30],
              "a reading leaves the log once it is 120 days old")

        func oxygen(_ back: Int64, _ value: Int) -> VitalRecord {
            VitalRecord(type: HealthCodec.DataType.spo2, start: now - back, end: nil, value: value)
        }
        let ox = HealthStore(fileURL: nil, timeZone: india)
        ox.addVitals([oxygen(3 * hour, 96), oxygen(2 * day, 98), oxygen(day + hour, 49), oxygen(hour, 101),
                      oxygen(50 * day, 95)], now: date(now))
        check(ox.spo2Readings(now: date(now), days: 7).map(\.value) == [98, 96], "the last 7 days of blood oxygen")
        check(ox.spo2Readings(now: date(now), days: 120).map(\.value) == [95, 98, 96], "values outside 50-100 % are left out")
        check(ox.spo2 == HealthStore.Reading(value: 96, at: now - 3 * hour), "the latest blood oxygen")

        let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: now)
        var fields: [UInt8] = [1]
        fields += bandSeconds(now - 2 * hour)
        fields += [96, 42, 102, 20, 103, 70]
        rig.sync.handle(vitalBatch(seq: 0x0601, type: 19, [fields]))
        check(rig.acked(0x0601) && rig.store.stressReadings(now: date(now), days: 1) ==
              [HealthStore.Reading(value: 42, min: 20, max: 70, at: now - 2 * hour)], "a stress record reaches the log through the sync")
    }

    // MARK: Sleep through the sync

    /// Made-up sleep records laid out like a real Fit3's (fields 117, 5, 1, 2, 3, 80, 81, 86, 151, 153),
    /// through the sync. The band sends each sleep once and drops it when confirmed, so each one is either
    /// saved or, when Tether can't use it, kept as a copy before it is confirmed.
    static func sleepThroughTheSync() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 07:00")
        func fields(_ uuid: String, _ from: String, _ to: String, before: [UInt8] = [], after: [UInt8] = []) -> [UInt8] {
            var f: [UInt8] = [117] + Array(uuid.utf8.prefix(16))
            f += [UInt8](repeating: 0, count: 16 - min(16, uuid.utf8.count))
            f += [5] + bandSeconds(ist(from))
            f += before
            f += [1] + bandSeconds(ist(from)) + [2] + bandSeconds(ist(to))
            f += [3] + le4(19_800_000) + [80] + le4(0x4040_0000) + [81, 0xff, 86, 1]
            f += [151] + le4(100_000) + [153] + le4(100_000)
            return f + after
        }

        let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: now)
        rig.sync.handle(vitalBatch(seq: 0x0701, type: 16, [fields("1796782247719850", "2026-12-12 23:20", "2026-12-13 06:35")]))
        check(rig.acked(0x0701) && rig.store.latestSleep().map { $0.day == "2026-12-13" && $0.minutes == 435 } == true,
              "a night laid out like the band's reaches the Today screen through the sync")
        check(rig.logs.contains("sleep from the band, 2026-12-12 23:20 to 2026-12-13 06:35 (7 h 15 min): saved"),
              "the log says when the night was and that it was saved (\(rig.logs.filter { $0.hasPrefix("sleep") }))")
        check(rig.store.unreadBatchCount == 0, "a night read in full keeps no copy")

        // A field Tether doesn't know, before the start and end times: the sleep can't be used yet.
        rig.sync.handle(vitalBatch(seq: 0x0702, type: 16, [fields("1796869999999999", "2026-12-12 13:00", "2026-12-12 14:00",
                                                                  before: [84, 1, 2])]))
        check(rig.acked(0x0702) && rig.store.unreadBatchCount == 1,
              "a sleep cut short before its times is confirmed only once a copy is kept, for a later Tether to read")
        check(rig.logs.contains { $0.hasPrefix("sleep from the band, with no start or end time: not kept") } &&
              rig.logs.contains { $0.hasPrefix("kept a copy of the sleep batch as it came") }, "and the log says so")
        check(rig.store.rereadUnread(now: date(now)) == 0 && rig.store.unreadBatchCount == 1,
              "reading the copies again keeps the one this Tether still can't read in full")

        // A field Tether doesn't know after the times: the night is saved, and a copy kept for the rest.
        rig.sync.handle(vitalBatch(seq: 0x0703, type: 16, [fields("1796950000000001", "2026-12-11 23:00", "2026-12-12 05:30",
                                                                  after: [84, 9])]))
        check(rig.acked(0x0703) && rig.store.sleepNight("2026-12-12")?.minutes == 390 && rig.store.unreadBatchCount == 2,
              "a field Tether doesn't know after the times: the night is saved, and a copy is kept")

        // A sleep that ends after the iPhone's time (the band's clock running ahead, say).
        rig.sync.handle(vitalBatch(seq: 0x0704, type: 16, [fields("1796960000000002", "2026-12-13 06:00", "2026-12-13 09:00")]))
        check(rig.acked(0x0704) && rig.store.unreadBatchCount == 3 && rig.store.latestSleep()?.minutes == 435,
              "a sleep that ends after the iPhone's time is kept as a copy, not as sleep")
        check(rig.logs.contains { $0.contains("not kept, it ends after the iPhone's time") }, "and the log says why")

        // A later launch reads the copies again: that one is in once its time has come, and its copy goes.
        let dir = tempDir()
        defer { remove(dir) }
        let url = dir.appendingPathComponent("health.json")
        let fileRig = DataSyncRig(store: HealthStore(fileURL: url, timeZone: india), start: now)
        fileRig.sync.handle(vitalBatch(seq: 0x0705, type: 16, [fields("1796960000000003", "2026-12-13 06:00", "2026-12-13 09:00")]))
        check(fileRig.acked(0x0705) && fileRig.store.unreadBatchCount == 1, "the copy is kept in its file")
        let later = HealthStore(fileURL: url, timeZone: india)
        check(later.rereadUnread(now: date(ist("2026-12-13 10:00"))) == 1 && later.unreadBatchCount == 0 &&
              later.latestSleep().map { $0.minutes == 180 && $0.end == ist("2026-12-13 09:00") } == true,
              "a later launch reads it once its time has come, and drops the copy")
    }

    // MARK: Naps and nights

    static func napsAndNights() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 21:00")
        let store = HealthStore(fileURL: nil, timeZone: india)
        func episode(_ id: String, _ from: String, _ to: String, score: Int? = nil) -> VitalRecord {
            VitalRecord(type: HealthCodec.DataType.sleep, start: ist(from), end: ist(to), value: nil, score: score, uuid: id)
        }
        store.addVitals([
            episode("night", "2026-12-12 23:00", "2026-12-13 07:00", score: 84),
            episode("nap", "2026-12-13 13:00", "2026-12-13 14:30"),
            episode("early", "2026-12-11 07:00", "2026-12-11 09:59"),
            episode("nap10", "2026-12-09 07:01", "2026-12-09 10:00"),
            episode("nap1959", "2026-12-07 17:00", "2026-12-07 19:59"),
            episode("three", "2026-12-05 12:00", "2026-12-05 15:00"),
            episode("evening", "2026-12-03 18:00", "2026-12-03 20:30"),
        ], now: date(now))
        let night = store.sleepNight("2026-12-13")
        check(night.map { $0.minutes == 480 && $0.start == ist("2026-12-12 23:00") && $0.end == ist("2026-12-13 07:00") } == true &&
              night?.score == 84 && night?.isNight == true, "the day's night, with its own times and score")
        check(night.map { $0.naps.count == 1 && $0.naps[0].start == ist("2026-12-13 13:00") && $0.naps[0].end == ist("2026-12-13 14:30") &&
                          $0.naps[0].minutes == 90 && $0.napMinutes == 90 && $0.totalMinutes == 570 } == true,
              "an afternoon nap shows with the night it follows, and the day's total counts both")
        check(store.latestSleep()?.day == "2026-12-13", "the latest sleep is the day's, with the nap in it, not a day of its own")
        check(store.sleepNight("2026-12-11")?.minutes == 179, "a short sleep that ends in the morning is that day's night")
        check(store.sleepNight("2026-12-09").map { $0.minutes == 179 && $0.naps.isEmpty } == true &&
              store.sleepNight("2026-12-07").map { $0.minutes == 179 && $0.end == ist("2026-12-07 19:59") } == true,
              "a short daytime sleep on a day without a night still shows: nothing the band measured is left out")
        check(store.sleepNight("2026-12-05")?.minutes == 180, "a 3-hour midday sleep shows")
        check(store.sleepNight("2026-12-03").map { $0.start == ist("2026-12-03 18:00") && $0.end == ist("2026-12-03 20:30") && $0.minutes == 150 } == true,
              "an evening sleep counts for the day it ended on, not the next")
        let days = store.sleepNights().map(\.day)
        check(days == days.sorted() && days.count == Set(days).count, "sleep comes one entry per day, newest last")

        // The owner's day: a night of 7 h 15 min that ends in the morning, then an evening sleep that the
        // band sends later. The night shows in the morning; the evening sleep joins that day once it ends.
        let owner = HealthStore(fileURL: nil, timeZone: india)
        owner.addVitals([episode("o-night", "2026-12-12 23:20", "2026-12-13 06:35")], now: date(ist("2026-12-13 07:00")))
        let ended = owner.latestSleep()
        check(ended.map { $0.day == "2026-12-13" && $0.minutes == 435 && $0.naps.isEmpty } == true,
              "the night shows the morning it ends: 7 h 15 min")
        owner.addVitals([episode("o-evening", "2026-12-13 16:40", "2026-12-13 18:10")], now: date(ist("2026-12-13 18:30")))
        let evening = owner.latestSleep()
        check(evening.map { $0.day == "2026-12-13" && $0.minutes == 435 && $0.napMinutes == 90 && $0.totalMinutes == 525 } == true,
              "an evening sleep the band sends later joins the same day (got \(evening?.minutes ?? -1) + \(evening?.napMinutes ?? -1) min)")

        // Parts closer than 90 minutes are one sleep; further apart, two.
        let parts = HealthStore(fileURL: nil, timeZone: india)
        parts.addVitals([episode("p1", "2026-12-08 23:00", "2026-12-09 02:00"),
                         episode("p2", "2026-12-09 03:15", "2026-12-09 07:00"),
                         episode("q1", "2026-12-09 23:00", "2026-12-10 02:00"),
                         episode("q2", "2026-12-10 03:45", "2026-12-10 07:00"),
                         episode("r1", "2026-12-10 23:00", "2026-12-11 06:30"),
                         episode("r2", "2026-12-11 08:15", "2026-12-11 09:00")], now: date(now))
        let joined = parts.sleepNight("2026-12-09"), split = parts.sleepNight("2026-12-10")
        let morning = parts.sleepNight("2026-12-11")
        check(joined.map { $0.minutes == 405 && $0.start == ist("2026-12-08 23:00") && $0.awakenings == 1 && $0.naps.isEmpty } == true,
              "waking for 75 minutes in the night keeps one night, with one wake-up")
        check(split.map { $0.minutes == 375 && $0.start == ist("2026-12-09 23:00") && $0.wakes.map(\.minutes) == [105]
                          && $0.awakeMinutes == 105 && $0.naps.isEmpty } == true,
              "lying awake for 105 minutes in the small hours doesn't end the night (got \(split?.minutes ?? -1) min)")
        check(morning.map { $0.minutes == 450 && $0.awakenings == 0 && $0.napMinutes == 45 } == true,
              "being up for 105 minutes in the morning does: what comes after is a nap (got \(morning?.minutes ?? -1) min)")

        // The band may send a sleep again with new times (the same uuid): the newest version counts.
        let moved = HealthStore(fileURL: nil, timeZone: india)
        moved.addVitals([episode("m", "2026-12-12 23:00", "2026-12-13 05:00")], now: date(now))
        let changes = moved.changes
        moved.addVitals([episode("m", "2026-12-12 23:00", "2026-12-13 06:40", score: 77)], now: date(now))
        check(moved.changes != changes && moved.latestSleep().map { $0.minutes == 460 && $0.score == 77 } == true &&
              moved.sleepNights().count == 1, "a sleep sent again with a later end and a score is updated, not added twice")
        let same = moved.changes
        moved.addVitals([episode("m", "2026-12-12 23:00", "2026-12-13 06:40")], now: date(now))
        check(moved.changes == same && moved.latestSleep()?.score == 77, "the same sleep again, without its score, changes nothing")

        // Sleep is kept 30 days: an older night isn't stored, and a kept one leaves once it ended 30 days ago.
        let kept = HealthStore(fileURL: nil, timeZone: india)
        kept.addVitals([episode("old", "2026-11-12 23:00", "2026-11-13 06:00"),
                        episode("kept", "2026-11-14 23:00", "2026-11-15 06:00")], now: date(now))
        check(kept.sleepNights().map(\.day) == ["2026-11-15"], "a night that ended over 30 days ago isn't stored")
        wear(kept, from: now + day, to: now + 3 * day)
        check(kept.sleepNights().isEmpty && kept.restDays()["2026-11-15"]?.minutes == 420,
              "a kept night leaves once it ended 30 days ago, and its length stays")

        // A night with a wake-up before midnight: both parts belong to the night that ends the next morning.
        store.addVitals([
            episode("n29", "2026-11-28 23:00", "2026-11-29 07:00"),
            episode("n30a", "2026-11-29 22:00", "2026-11-29 23:30"),
            episode("n30b", "2026-11-30 00:00", "2026-11-30 07:00"),
        ], now: date(now))
        let first = store.sleepNight("2026-11-29"), second = store.sleepNight("2026-11-30")
        check(first.map { $0.end == ist("2026-11-29 07:00") && $0.minutes == 480 } == true,
              "LIBRARY BUG (night grouping): the part of a night before midnight isn't glued onto the night before: " +
              "480 min ending 07:00 (got \(first?.minutes ?? -1) min ending \(store.timeLabel(ms: first?.end ?? 0)))")
        check(second.map { $0.start == ist("2026-11-29 22:00") && $0.minutes == 510 && $0.awakenings == 1 } == true,
              "LIBRARY BUG (night grouping): a night split before midnight is one night: 510 min from 22:00 " +
              "(got \(second?.minutes ?? -1) min from \(store.timeLabel(ms: second?.start ?? 0)))")
    }

    // MARK: Wake-ups and efficiency

    static func wakeUpsAndEfficiency() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 21:00")
        let store = HealthStore(fileURL: nil, timeZone: india)
        let awake = HealthCodec.SleepStageKind.awake, light = HealthCodec.SleepStageKind.light
        let deep = HealthCodec.SleepStageKind.deep, rem = HealthCodec.SleepStageKind.rem
        func episode(_ id: String, _ from: String, _ to: String, score: Int? = nil) -> VitalRecord {
            VitalRecord(type: HealthCodec.DataType.sleep, start: ist(from), end: ist(to), value: nil, score: score, uuid: id)
        }
        func stage(_ id: String, _ from: String, _ to: String, _ kind: Int) -> SleepStageRecord {
            SleepStageRecord(sleepId: id, start: ist(from), end: ist(to), kind: kind)
        }
        store.addVitals([
            episode("one", "2026-11-25 23:00", "2026-11-26 07:00"),
            episode("rows", "2026-11-23 23:00", "2026-11-24 07:00"),
            episode("partA", "2026-11-21 23:00", "2026-11-22 03:00", score: 70),
            episode("partB", "2026-11-22 03:30", "2026-11-22 07:00", score: 85),
            episode("plainA", "2026-11-19 23:00", "2026-11-20 02:00"),
            episode("plainB", "2026-11-20 02:30", "2026-11-20 07:00"),
            episode("plain", "2026-11-17 23:30", "2026-11-18 06:30"),
        ], now: date(now))
        store.addSleepStages([
            stage("one", "2026-11-25 23:00", "2026-11-25 23:15", awake),
            stage("one", "2026-11-25 23:15", "2026-11-26 01:00", light),
            stage("one", "2026-11-26 01:00", "2026-11-26 01:20", awake),
            stage("one", "2026-11-26 01:20", "2026-11-26 03:00", deep),
            stage("one", "2026-11-26 03:00", "2026-11-26 05:00", rem),
            stage("one", "2026-11-26 05:00", "2026-11-26 06:45", light),
            stage("one", "2026-11-26 06:45", "2026-11-26 07:00", awake),
            stage("rows", "2026-11-23 23:00", "2026-11-24 02:00", light),
            stage("rows", "2026-11-24 02:00", "2026-11-24 02:10", awake),
            stage("rows", "2026-11-24 02:10", "2026-11-24 02:30", awake),
            stage("rows", "2026-11-24 02:30", "2026-11-24 07:00", deep),
            stage("partA", "2026-11-21 23:00", "2026-11-22 02:50", light),
            stage("partA", "2026-11-22 02:50", "2026-11-22 03:00", awake),
            stage("partB", "2026-11-22 03:30", "2026-11-22 03:40", awake),
            stage("partB", "2026-11-22 03:40", "2026-11-22 07:00", deep),
        ], now: date(now))

        let one = store.sleepNight("2026-11-26")
        check(one.map { $0.minutes == 430 && $0.inBedMinutes == 480 && $0.efficiency == 90 } == true,
              "efficiency is the time asleep over the time in bed")
        check(one?.stages.map { $0.light == 210 && $0.deep == 100 && $0.rem == 120 && $0.awake == 50 && $0.asleep == 430 } == true,
              "stage minutes add up")
        check(one.map { $0.blocks.count == 7 && $0.blocks.map(\.start) == $0.blocks.map(\.start).sorted() } == true,
              "the night's timeline is in time order")
        check(one?.awakenings == 1, "awake at the very start and end isn't a wake-up, awake in between is (got \(one?.awakenings ?? -1))")
        let rows = store.sleepNight("2026-11-24")
        check(rows?.awakenings == 1,
              "LIBRARY BUG (wake-ups): one wake-up stored as two touching awake rows counts once (got \(rows?.awakenings ?? -1))")
        let parts = store.sleepNight("2026-11-22")
        check(parts.map { $0.minutes == 430 && $0.efficiency == 90 && $0.score == 85 } == true,
              "a night in two parts adds up, with the latest score")
        check(parts?.awakenings == 1, "LIBRARY BUG (wake-ups): waking between two parts of a night counts once, not once for " +
              "each awake edge and again for the gap (got \(parts?.awakenings ?? -1))")
        let plain = store.sleepNight("2026-11-20")
        check(plain.map { $0.stages == nil && $0.minutes == 450 && $0.efficiency == 94 && $0.awakenings == 1 } == true,
              "a night in two parts without stages: the gap is one wake-up and isn't sleep")
        let single = store.sleepNight("2026-11-18")
        check(single.map { $0.awakenings == 0 && $0.minutes == 420 && $0.awakeMinutes == nil && $0.efficiency == nil } == true,
              "a night without stages counts all of it as sleep, and says nothing about the time awake")
    }

    // MARK: Hourly steps and floors

    static func hourlyStepsAndFloors() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 12:00")
        let store = HealthStore(fileURL: nil, timeZone: india)
        store.addStepBins([bin(ist("2026-12-13 00:05"), 10), bin(ist("2026-12-13 07:30"), 20), bin(ist("2026-12-13 07:45"), 30),
                           bin(ist("2026-12-12 23:59"), 40)], now: date(now))
        let hours = store.hourlySteps("2026-12-13") ?? []
        check(hours.count == 24 && hours[0] == 10 && hours[7] == 50 && hours.reduce(0, +) == store.daySummary("2026-12-13").steps,
              "hourly steps fall in their local hour and add up to the day")
        check(store.hourlySteps("2026-12-12")?[23] == 40, "a minute before midnight belongs to the day before")
        check(store.hourlySteps("2026-12-10") == [Int](repeating: 0, count: 24), "a day without minutes has 24 empty hours")
        check(store.hourlySteps("12-10") == nil, "a malformed day has no hours")

        let york = zone("America/New_York")
        let spring = HealthStore(fileURL: nil, timeZone: york)
        spring.addStepBins([bin(ms("2026-03-08T00:10:00-05:00"), 5), bin(ms("2026-03-08T01:30:00-05:00"), 10),
                            bin(ms("2026-03-08T03:30:00-04:00"), 20), bin(ms("2026-03-08T23:30:00-04:00"), 40)],
                           now: date(ms("2026-03-09T12:00:00-04:00")))
        let springHours = spring.hourlySteps("2026-03-08") ?? []
        check(springHours.count == 24 && springHours[1] == 10 && springHours[2] == 0 && springHours[3] == 20 && springHours[23] == 40,
              "the day clocks go forward: no 2 o'clock, every minute in its hour")
        check(spring.daySummary("2026-03-08").steps == 75 && spring.span(ofDay: "2026-03-08").map { $0.end - $0.start } == 23 * hour,
              "and that day has 23 hours")
        let fall = HealthStore(fileURL: nil, timeZone: york)
        fall.addStepBins([bin(ms("2026-11-01T01:30:00-04:00"), 10), bin(ms("2026-11-01T01:30:00-05:00"), 20),
                          bin(ms("2026-11-01T23:30:00-05:00"), 40)], now: date(ms("2026-11-02T12:00:00-05:00")))
        let fallHours = fall.hourlySteps("2026-11-01") ?? []
        check(fallHours.count == 24 && fallHours[1] == 30 && fallHours[23] == 40 && fall.daySummary("2026-11-01").steps == 70,
              "the day clocks go back: the repeated hour holds both")
        check(fall.span(ofDay: "2026-11-01").map { $0.end - $0.start } == 25 * hour, "and that day has 25 hours")

        let floors = HealthStore(fileURL: nil, timeZone: india)
        let eight = ist("2026-12-13 08:00"), nine = ist("2026-12-13 09:00")
        check(floors.addFloors([FloorRecord(at: eight, floors: 3), FloorRecord(at: nine, floors: 2), FloorRecord(at: eight, floors: 3)],
                               now: date(now)) == 2, "two climbs are new, the repeat isn't")
        let onlyFloors = floors.daySummary("2026-12-13")
        check(onlyFloors.floors == 5 && onlyFloors.hasData && onlyFloors.steps == 0, "floors count toward a day even without steps")
        let before = floors.changes
        check(floors.addFloors([FloorRecord(at: eight, floors: 3)], now: date(now)) == 0 && floors.changes == before,
              "a replayed climb changes nothing")
        let junk = [FloorRecord(at: now - 31 * day, floors: 4), FloorRecord(at: now - hour, floors: 501),
                    FloorRecord(at: now - hour, floors: -1), FloorRecord(at: now + hour, floors: 1)]
        check(floors.addFloors(junk, now: date(now)) == 0, "climbs older than the window, impossible or in the future are left out")
        floors.addStepBins([bin(eight, 100)], now: date(now))
        let point = floors.recentDays(now: date(now), count: 1).first
        check(point.map { $0.floors == 5 && $0.steps == 100 && $0.distance == 75 && $0.day == "2026-12-13" } == true,
              "a day's point carries steps, distance and floors")
        wear(floors, from: now + day, to: now + 31 * day)
        let folded = floors.daySummary("2026-12-13")
        check(folded.floors == 5 && folded.steps == 100 && floors.hourlySteps("2026-12-13") == nil, "floors fold with their day's steps")
        floors.addFloors([FloorRecord(at: eight, floors: 3)], now: date(now + 31 * day))
        check(floors.daySummary("2026-12-13").floors == 5, "a replayed climb of a folded day is left out")

        let rig = DataSyncRig(store: HealthStore(fileURL: nil, timeZone: india), start: now)
        rig.sync.handle(floorsBatch(seq: 0x0501, [(ist("2026-12-13 10:00"), 2), (ist("2026-12-13 10:05"), 1)]))
        check(rig.acked(0x0501) && rig.store.daySummary("2026-12-13").floors == 3, "floors arrive through the sync, one param per climb")
    }

    // MARK: Days and time zones

    static func daysAndZones() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 12:00")
        let store = HealthStore(fileURL: nil, timeZone: india)
        store.addStepBins([bin(ist("2026-12-13 08:00"), 10), bin(ist("2026-12-11 08:00"), 30)], now: date(now))
        let week = store.recentDays(now: date(now))
        check(week.map(\.day) == ["2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13"],
              "recent days: seven, oldest first, ending today")
        check(week.map(\.steps) == [0, 0, 0, 0, 30, 0, 10] && week.map(\.hasData) == [false, false, false, false, true, false, true],
              "days without data are there, empty")
        check(store.recentDays(now: date(now), count: 0).map(\.day) == ["2026-12-13"], "asking for no days still gives today")
        check(store.dayKey(date(ms("2026-12-12T18:29:59Z"))) == "2026-12-12" && store.dayKey(date(ms("2026-12-12T18:30:00Z"))) == "2026-12-13",
              "a day starts at local midnight")
        check(store.date(ofDay: "2026-12-13").map { store.dayKey($0) } == "2026-12-13" && store.date(ofDay: "2026-13") == nil,
              "a day key turns back into a time on that day")

        let york = HealthStore(fileURL: nil, timeZone: zone("America/New_York"))
        check(york.recentDays(now: date(ms("2026-03-10T12:00:00-04:00")), count: 5).map(\.day) ==
              ["2026-03-06", "2026-03-07", "2026-03-08", "2026-03-09", "2026-03-10"], "recent days across the clocks going forward")
        check(york.dayKey(daysBack: 1, from: date(ms("2026-03-09T00:30:00-04:00"))) == "2026-03-08" &&
              york.dayKey(daysBack: 1, from: date(ms("2026-11-01T23:30:00-05:00"))) == "2026-10-31",
              "the day before, just after midnight and late on a 25-hour day")
        let year = (0..<400).map { york.dayKey(daysBack: $0, from: date(ms("2026-12-13T12:00:00-05:00"))) }
        check(Set(year).count == 400 && zip(year, year.dropFirst()).allSatisfy { $0.0 > $0.1 },
              "400 days back across clock changes: each day once, in order")

        let moving = HealthStore(fileURL: nil, timeZone: zone("UTC"))
        let evening = ms("2026-12-12T20:00:00Z")
        moving.addStepBins([bin(evening, 25)], now: date(now))
        check(moving.daySummary("2026-12-12").steps == 25 && moving.hourlySteps("2026-12-12")?[20] == 25,
              "in UTC the minute is on the 12th at 20:00")
        moving.timeZone = india
        check(moving.daySummary("2026-12-12").steps == 25 && !moving.daySummary("2026-12-13").hasData &&
              moving.hourlySteps("2026-12-12")?[20] == 25, "it stays there when the iPhone comes to another time zone")
        moving.addStepBins([bin(ist("2026-12-13 14:05"), 40)], now: date(ist("2026-12-13 15:00")))
        check(moving.hourlySteps("2026-12-13")?[14] == 40 && moving.daySummary("2026-12-12").steps == 25,
              "steps from then on count by the new clock")
        check(HealthStore(fileURL: nil, timeZone: nil).dayKey(date(evening)) == HealthStore(fileURL: nil, timeZone: .current).dayKey(date(evening)),
              "no time zone means the phone's own")

        // The store finds days a quarter hour at a time; check that against the calendar minute by minute,
        // in zones with half- and quarter-hour offsets and across their clock changes.
        let zones = [("America/New_York", "2026-03-07T00:00:00Z"), ("Europe/London", "2026-03-28T00:00:00Z"),
                     ("Australia/Lord_Howe", "2026-10-02T12:00:00Z"), ("Pacific/Chatham", "2026-09-25T12:00:00Z"),
                     ("Asia/Kathmandu", "2026-12-10T00:00:00Z"), ("America/St_Johns", "2026-03-07T00:00:00Z")]
        for (id, from) in zones {
            let local = HealthStore(fileURL: nil, timeZone: zone(id))
            let begin = ms(from)
            let count = 3 * 24 * 60 / 7
            let minutes = (0..<count).map { (i: Int) -> StepBin in bin(begin + Int64(i) * 7 * minute, 1) }
            local.addStepBins(minutes, now: date(begin + 3 * day + hour))
            var expected: [String: Int] = [:]
            for b in minutes { expected[local.dayKey(date(b.start)), default: 0] += 1 }
            check(local.daySummaries().mapValues(\.steps) == expected, "day totals in \(id) match the calendar across its clock change")
        }
    }

    // MARK: Everything reads back

    static func everythingReadsBack() {
        let india = zone("Asia/Kolkata")
        let now = ist("2026-12-13 21:00")
        let dir = tempDir()
        defer { remove(dir) }
        let url = dir.appendingPathComponent("health.json")
        let a = HealthStore(fileURL: url, timeZone: india)
        a.addStepBins([bin(ist("2026-11-14 08:00"), 300), bin(ist("2026-12-13 08:00"), 120), bin(ist("2026-12-13 08:01"), 80)],
                      now: date(now))
        a.addFloors([FloorRecord(at: ist("2026-12-13 09:00"), floors: 2)], now: date(now))
        let ten = ist("2026-12-13 10:00")
        a.addVitals([
            VitalRecord(type: 10, start: ten, end: ten + hour, value: 70,
                        minutes: (0..<5).map { HeartMinute(at: ten + Int64($0) * minute, average: 68, min: 60, max: 75) }),
            VitalRecord(type: 10, start: ist("2026-12-13 12:00"), end: ist("2026-12-13 12:10"), value: 81, min: 77, max: 85),
            VitalRecord(type: 19, start: ist("2026-12-12 15:00"), end: nil, value: 35),
            VitalRecord(type: 112, start: ist("2026-12-12 15:05"), end: nil, value: 97),
            VitalRecord(type: 16, start: ist("2026-12-12 23:00"), end: ist("2026-12-13 06:00"), value: nil, score: 77, uuid: "rt"),
        ], now: date(now))
        a.addSleepStages([
            SleepStageRecord(sleepId: "rt", start: ist("2026-12-12 23:00"), end: ist("2026-12-13 03:00"), kind: HealthCodec.SleepStageKind.light),
            SleepStageRecord(sleepId: "rt", start: ist("2026-12-13 03:00"), end: ist("2026-12-13 06:00"), kind: HealthCodec.SleepStageKind.deep),
        ], now: date(now))
        a.markSynced(date(now))
        wear(a, from: now + day, to: now + 2 * day)  // 2026-11-14 leaves the window and folds
        check(a.hourlySteps("2026-11-14") == nil && a.daySummary("2026-11-14").steps == 300, "a folded day is part of the data")
        check(a.save() && fileVersion(url) == 2, "everything saves, as version 2")
        let b = HealthStore(fileURL: url, timeZone: india)
        check(b.daySummaries() == a.daySummaries(), "day totals read back, folded and minutes, floors included")
        check(b.hourlySteps("2026-12-13") == a.hourlySteps("2026-12-13"), "hourly steps read back")
        check(b.heartDay("2026-12-13") == a.heartDay("2026-12-13") && b.heartDay("2026-12-13").buckets.count == 2,
              "heart-rate buckets read back")
        check(b.heartRate == a.heartRate && b.stress == a.stress && b.spo2 == a.spo2 && b.lastSync == date(now),
              "latest readings and the sync time read back")
        check(b.stressReadings(now: date(now), days: 30) == a.stressReadings(now: date(now), days: 30) &&
              b.spo2Readings(now: date(now), days: 30).count == 1, "stress and blood oxygen logs read back")
        check(b.sleepNights() == a.sleepNights() && b.latestSleep()?.stages?.deep == 180, "sleep reads back with its stages")
    }
}

/// A HealthSync on the fake clock that records what it sends, its statuses and how each sync ended.
private final class DataSyncRig {
    let clock: FakeClock
    let store: HealthStore
    private(set) var sent: [[UInt8]] = []
    private(set) var outcomes: [HealthSync.Outcome] = []
    /// "status" while running, "final" for a status that ends the sync, "finished" for the outcome.
    private(set) var order: [String] = []
    private(set) var lastStatus = ""
    /// Everything the sync wrote to the log.
    private(set) var logs: [String] = []
    var onSend: (([UInt8]) -> Void)?
    lazy var sync: HealthSync = makeSync()

    init(store: HealthStore, start: Int64) {
        clock = FakeClock(Date(timeIntervalSince1970: TimeInterval(start) / 1000))
        self.store = store
    }

    private func makeSync() -> HealthSync {
        let clock = self.clock
        let made = HealthSync(store: store, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                              send: { [unowned self] message in
                                  self.sent.append(message)
                                  self.onSend?(message)
                              }, log: { [unowned self] line in self.logs.append(line) })
        made.onStatus = { [unowned self] text, running in
            self.lastStatus = text
            self.order.append(running ? "status" : "final")
        }
        made.onFinished = { [unowned self] outcome in
            self.outcomes.append(outcome)
            self.order.append("finished")
        }
        return made
    }

    /// The band's side of the start of a sync: capabilities, then the phone's data request. Returns its sequence.
    @discardableResult
    func handshake() -> Int {
        sync.handle([0xa2, 0x02, 0xe0, 0x17, 0x27, 0xe1, 0x2d, 0x01])
        clock.advance(0.5)
        sync.sessionDidBecomeReady()
        clock.advance(1.3)
        sync.handle([0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 0x01, 0xa1, 0x04, 0x33, 0xa3, 0x11])
        clock.advance(0.3)
        return sent.last(where: { $0.first == 0x03 }).flatMap { HealthCodec.sequenceOf($0) } ?? -1
    }

    /// The band says it has nothing more for request `seq`.
    func bandDone(_ seq: Int) {
        var message: [UInt8] = [0x43, 0xe0]
        message += DataCheckSuite.le2(seq)
        message += [4, 2, 1, 1]
        sync.handle(message)
    }

    /// The phone confirmed the SYNC_DATA batch with this sequence.
    func acked(_ seq: Int) -> Bool {
        var confirmation: [UInt8] = [0x42, 2, 0xe0]
        confirmation += DataCheckSuite.le2(seq)
        confirmation += [4, 2, 1, 1]
        return sent.contains(confirmation)
    }
}
