// Tether for iPhone. Checks for what goes into Apple Health and what is taken out again (AppleHealthPlan), run by
// main.swift: every night there once and whole over months with naps, nights in two parts and flights, after a
// deletion, a new install and an update from build 41; time awake in a night; how far back a copy goes; ten minutes
// of steps and heart rate; pauses in workouts; and when copying turns on, stops and says so.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

func runChecksApple() {
    AppleChecks.months()
    AppleChecks.nightThirtyDaysOld()
    AppleChecks.timeAwake()
    AppleChecks.measuredStages()
    AppleChecks.napAfterADeletion()
    AppleChecks.correctedTimes()
    AppleChecks.lockedIPhone()
    AppleChecks.updateFromBuild41()
    AppleChecks.updateAtNight()
    AppleChecks.updateBrokenOff()
    AppleChecks.newInstall()
    AppleChecks.sleepsOutOfReach()
    AppleChecks.howFarBack()
    AppleChecks.lateHours()
    AppleChecks.tenMinutes()
    AppleChecks.deletionInTenMinutes()
    AppleChecks.workouts()
    AppleChecks.settings()
    AppleChecks.words()
}

/// One stretch of time, Unix ms.
private struct Part: Equatable {
    let start: Int64
    let end: Int64

    init(_ start: Int64, _ end: Int64) {
        self.start = start
        self.end = end
    }
}

/// Stands in for Apple Health: a sample saved under a name that is there takes its place, and samples are removed by
/// name, or by name and time.
private struct Shelf {
    struct Sample: Equatable {
        let start: Int64
        let end: Int64
        let value: Double
    }

    private(set) var samples: [String: Sample] = [:]

    mutating func save(_ name: String, _ start: Int64, _ end: Int64, _ value: Double) {
        samples[name] = Sample(start: start, end: end, value: value)
    }

    mutating func remove(_ names: [String], from: Int64 = .min, to: Int64 = .max) {
        for name in names {
            guard let sample = samples[name], sample.end >= from, sample.start < to else { continue }
            samples[name] = nil
        }
    }

    /// The samples whose name begins with `kind`, oldest first.
    func all(_ kind: String) -> [Sample] {
        samples.filter { $0.key.hasPrefix(kind + ".") }.map(\.value).sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// The minutes of all stretches asleep that share time with `start` to `end`.
    func asleep(_ start: Int64, _ end: Int64) -> Int64 {
        all("sleep").filter { $0.value == AppleChecks.asleep && $0.end > start && $0.start < end }
            .reduce(0) { $0 + $1.end - $1.start } / AppleChecks.minute
    }
}

/// Copies sleep as AppleHealth.swift does: writes, takes out, then remembers.
private struct SleepCopier {
    var written: [String: String] = [:]
    var since: Int64?

    @discardableResult
    mutating func copy(_ store: HealthStore, to shelf: inout Shelf, now: Int64,
                       locked: Bool = false) -> AppleHealthPlan.SleepCopy {
        let since = self.since ?? now
        self.since = since
        let plan = AppleHealthPlan.sleepCopy(AppleHealthPlan.sleeps(in: store), written: written, namedSince: since,
                                             canRemove: !locked, now: now)
        if locked, !plan.remove.isEmpty || !plan.earlier.isEmpty {
            check(false, "nothing is taken out while the iPhone is locked")
        }
        for s in plan.write { shelf.save(s.name, s.start, s.end, Double(s.kind)) }
        shelf.remove(plan.remove)
        for old in plan.earlier { shelf.remove(old.names, from: old.start, to: old.end) }
        written = plan.written
        return plan
    }
}

/// Copies sleep as builds up to 41 did: each sleep whole, named by the day it ended on in the time zone the iPhone is
/// in, the day's longest first.
private struct Build41 {
    var written: [String: [Part]] = [:]

    mutating func copy(_ store: HealthStore, to shelf: inout Shelf, now: Int64, zone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var days: [String: [Part]] = [:]
        for sleep in AppleHealthPlan.sleeps(in: store) {
            let ended = calendar.dateComponents([.year, .month, .day], from: AppleChecks.date(sleep.end))
            let day = String(format: "%04d-%02d-%02d", ended.year ?? 0, ended.month ?? 0, ended.day ?? 0)
            days[day, default: []].append(Part(sleep.start, sleep.end))
        }
        for (day, sleeps) in days {
            guard let night = sleeps.max(by: { $0.end - $0.start < $1.end - $1.start }),
                  night.end >= now - 30 * AppleChecks.day else { continue }
            let all = [night] + sleeps.filter { $0 != night }.sorted { $0.start < $1.start }
            let before = written[day] ?? []
            guard before != all else { continue }
            for (i, sleep) in all.enumerated() {
                shelf.save("sleep.\(day).\(i)", sleep.start, sleep.end, AppleChecks.asleep)
            }
            if before.count > all.count { shelf.remove((all.count..<before.count).map { "sleep.\(day).\($0)" }) }
            written[day] = all
        }
    }
}

private enum AppleChecks {
    static let minute: Int64 = 60_000
    static let hour: Int64 = 3_600_000
    static let day: Int64 = 86_400_000
    static let india = TimeZone(identifier: "Asia/Kolkata") ?? .current
    static let newYork = TimeZone(identifier: "America/New_York") ?? .current
    static let asleep = Double(AppleHealthPlan.asleep)
    static let awake = Double(HealthCodec.SleepStageKind.awake)

    // MARK: Helpers

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(ms) / 1000) }

    /// Unix ms of a wall-clock time in India ("2026-12-26 07:30"), which has no daylight saving.
    static func ist(_ text: String) -> Int64 { ms(text.replacingOccurrences(of: " ", with: "T") + ":00+05:30") }

    static func store() -> HealthStore { HealthStore(fileURL: nil, timeZone: india) }

    /// A sleep record as the band sends it. Sent again with the same `id` it has new times.
    static func record(_ part: Part, _ id: String? = nil) -> VitalRecord {
        VitalRecord(type: 16, start: part.start, end: part.end, value: nil, uuid: id ?? "\(part.start)")
    }

    static func steps(_ at: Int64, _ count: Int) -> StepBin {
        StepBin(start: at, count: count, walk: count, run: 0, distance: Double(count) * 0.75,
                calories: Double(count) * 0.25, duration: 60_000)
    }

    /// A single heart rate: the band takes one about every ten minutes.
    static func pulse(_ at: Int64, _ value: Int) -> VitalRecord {
        VitalRecord(type: 10, start: at, end: at, value: value, min: value, max: value)
    }

    // MARK: Months

    static let firstDay = ist("2026-09-01 00:00")

    /// The sleeps of `days` days from 1 September 2026, each as the parts the band records: a night from 23:30 to
    /// 06:30, every sixth in two parts, and a nap every fifth day. From day `away` on the person is in New York for a
    /// week, and on the day they come back there's no time for a nap.
    static func life(days: Int, away: Int) -> [[Part]] {
        func at(_ day: Int, _ hour: Int, _ minute: Int) -> Int64 {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = (away..<away + 7).contains(day) ? newYork : india
            let parts = DateComponents(year: 2026, month: 9, day: 1 + day, hour: hour, minute: minute)
            return Int64((calendar.date(from: parts)?.timeIntervalSince1970 ?? 0) * 1000)
        }
        return (0..<days).flatMap { day -> [[Part]] in
            let nap = at(day, 14, 0), bed = at(day, 23, 30), up = bed + 7 * hour
            let night = day % 6 == 3 ? [Part(bed, bed + 50 * minute), Part(bed + 2 * hour, up)] : [Part(bed, up)]
            return (day % 5 == 2 && day != away + 7 ? [[Part(nap, nap + hour)]] : []) + [night]
        }
    }

    /// Lives through `sleeps` with a copy every 4 hours, two of three of them with the iPhone locked. `copy` gets the
    /// store, the time, whether the iPhone is locked, and the time zone it's in.
    static func live(_ sleeps: [[Part]], away: Int, copy: (HealthStore, Int64, Bool, TimeZone) -> Void) {
        let s = store(), parts = sleeps.flatMap { $0 }
        guard let last = parts.last?.end else { return }
        // In New York from the evening of day `away`, and back in India a week later.
        let landed = firstDay + Int64(away) * day + 20 * hour
        var given = 0
        for (round, now) in stride(from: firstDay, through: last + 4 * hour, by: Int(4 * hour)).enumerated() {
            let zone = (landed..<landed + 7 * day).contains(now) ? newYork : india
            s.timeZone = zone
            var fresh: [VitalRecord] = []
            while given < parts.count, parts[given].end <= now {
                fresh.append(record(parts[given]))
                given += 1
            }
            s.addStepBins([steps(now - minute, 20)], now: date(now))
            s.addVitals(fresh, now: date(now))
            copy(s, now, round % 3 != 0, zone)
        }
    }

    /// What is wrong with the sleep on the shelf: each of `sleeps` is to be there once, its parts asleep and the time
    /// between them awake, and nothing else over it.
    static func wrong(_ shelf: Shelf, _ sleeps: [[Part]]) -> [String] {
        let there = shelf.all("sleep")
        return sleeps.compactMap { parts in
            guard let first = parts.first, let last = parts.last else { return nil }
            var expected = parts.map { Shelf.Sample(start: $0.start, end: $0.end, value: asleep) }
            for (a, b) in zip(parts, parts.dropFirst()) {
                expected.append(Shelf.Sample(start: a.end, end: b.start, value: awake))
            }
            let found = there.filter { $0.end > first.start && $0.start < last.end }
            expected.sort { $0.start < $1.start }
            guard found != expected else { return nil }
            return "\(date(first.start)): \(found.count) stretches, not \(expected.count)"
        }
    }

    static func months() {
        let sleeps = life(days: 100, away: 40)
        var shelf = Shelf(), copier = SleepCopier()
        live(sleeps, away: 40) { store, now, locked, _ in copier.copy(store, to: &shelf, now: now, locked: locked) }
        let faults = wrong(shelf, sleeps)
        check(sleeps.count == 119 && faults.isEmpty,
              "100 days with naps, nights in two parts and a week in New York: each sleep once, whole (\(faults))")
        check(shelf.all("sleep").count == sleeps.reduce(0) { $0 + $1.count * 2 - 1 }, "and nothing else is")
        check(copier.written.count < 80, "what was written is remembered for 40 days, not for ever")
    }

    /// The store drops the night when it's 30 days old and keeps that day's nap for some hours more.
    static func nightThirtyDaysOld() {
        let s = store(), night = Part(ist("2026-11-25 23:00"), ist("2026-11-26 07:00"))
        let nap = Part(ist("2026-11-26 14:00"), ist("2026-11-26 15:00")), evening = ist("2026-11-26 20:00")
        s.addVitals([record(night), record(nap)], now: date(evening))
        var shelf = Shelf(), copier = SleepCopier(), touched = 0
        copier.copy(s, to: &shelf, now: evening)
        check(wrong(shelf, [[night], [nap]]).isEmpty, "a night and a nap")
        for hours in 1...(40 * 24) {
            let now = evening + Int64(hours) * hour
            s.addStepBins([steps(now - minute, 10)], now: date(now))
            let plan = copier.copy(s, to: &shelf, now: now)
            if !plan.write.isEmpty || !plan.remove.isEmpty || !plan.earlier.isEmpty { touched += 1 }
        }
        check(s.sleepNights().isEmpty && touched == 0 && wrong(shelf, [[night], [nap]]).isEmpty,
              "40 days on, hour by hour: nothing is written or taken out, though the store has forgotten both")
    }

    // MARK: One night

    /// The band splits a night where the person woke up. Apple Health has to say as much sleep as Tether does.
    static func timeAwake() {
        let s = store(), now = ist("2026-12-20 20:00")
        s.addVitals([record(Part(ist("2026-12-19 23:00"), ist("2026-12-20 02:00"))),
                     record(Part(ist("2026-12-20 03:20"), ist("2026-12-20 07:00"))),
                     record(Part(ist("2026-12-20 14:00"), ist("2026-12-20 14:30"))),
                     record(Part(ist("2026-12-20 14:45"), ist("2026-12-20 15:15")))], now: date(now))
        var shelf = Shelf(), copier = SleepCopier()
        copier.copy(s, to: &shelf, now: now)
        check(shelf.samples["sleep.\(ist("2026-12-20 02:00"))"]
              == Shelf.Sample(start: ist("2026-12-20 02:00"), end: ist("2026-12-20 03:20"), value: awake),
              "the time between two parts of a night is time awake")
        check(s.latestSleep()?.minutes == 400 && shelf.asleep(ist("2026-12-19 23:00"), ist("2026-12-20 07:00")) == 400,
              "a night in two parts is as long as in Tether")
        check(s.latestSleep()?.totalMinutes == 460 && shelf.asleep(0, now) == 460, "and so is a nap in two parts")

        // A record over another, one that touches it, and a minute lost to rounding.
        s.addVitals([record(Part(ist("2026-12-18 23:00"), ist("2026-12-19 02:00"))),
                     record(Part(ist("2026-12-19 01:30"), ist("2026-12-19 03:00"))),
                     record(Part(ist("2026-12-19 03:00"), ist("2026-12-19 04:00"))),
                     record(Part(ist("2026-12-19 04:01"), ist("2026-12-19 06:00")))], now: date(now))
        copier.copy(s, to: &shelf, now: now)
        let noon = ist("2026-12-19 12:00"), parts = shelf.all("sleep").filter { $0.end <= noon }
        check(parts.map(\.start) == [ist("2026-12-18 23:00"), ist("2026-12-19 04:01")]
              && parts.allSatisfy { $0.value == asleep } && shelf.asleep(0, noon) == 419
              && s.sleepNight("2026-12-19")?.minutes == 419,
              "parts that overlap or touch are one, and a minute between two isn't time awake")
    }

    static func measuredStages() {
        let s = store(), from = ist("2026-12-19 23:00"), now = ist("2026-12-20 09:00"), length = 90 * minute
        s.addVitals([record(Part(from, from + 4 * length), "night")], now: date(now))
        let kinds = [HealthCodec.SleepStageKind.light, HealthCodec.SleepStageKind.deep,
                     HealthCodec.SleepStageKind.awake, HealthCodec.SleepStageKind.rem]
        s.addSleepStages(kinds.enumerated().map { i, kind in
            let start = from + Int64(i) * length
            return SleepStageRecord(sleepId: "night", start: start, end: start + length, kind: kind)
        }, now: date(now))
        let stretches = AppleHealthPlan.sleeps(in: s).first?.stretches ?? []
        check(stretches.map(\.kind) == kinds && stretches.map(\.end) == (1...4).map { from + $0 * length },
              "a night with stages the band measured goes in stage by stage")
    }

    static func napAfterADeletion() {
        let s = store(), night = Part(ist("2026-12-19 23:00"), ist("2026-12-20 07:00"))
        let nap = Part(ist("2026-12-20 14:00"), ist("2026-12-20 14:50"))
        var shelf = Shelf(), copier = SleepCopier()
        s.addVitals([record(night)], now: date(ist("2026-12-20 08:00")))
        copier.copy(s, to: &shelf, now: ist("2026-12-20 08:00"))
        s.clear(now: date(ist("2026-12-20 12:00")))
        copier.copy(s, to: &shelf, now: ist("2026-12-20 12:20"))
        check(wrong(shelf, [[night]]).isEmpty, "Delete health data takes nothing out of Apple Health")
        s.addVitals([record(nap)], now: date(ist("2026-12-20 16:00")))
        copier.copy(s, to: &shelf, now: ist("2026-12-20 16:00"))
        check(wrong(shelf, [[night], [nap]]).isEmpty, "and a nap later that day goes beside the night")
    }

    static func correctedTimes() {
        let s = store(), doze = Part(ist("2026-12-19 21:30"), ist("2026-12-19 22:10"))
        let evening = ist("2026-12-19 22:20"), now = ist("2026-12-20 09:00")
        var shelf = Shelf(), copier = SleepCopier()
        s.addVitals([record(doze)], now: date(evening))
        copier.copy(s, to: &shelf, now: evening)
        let times = [Part(ist("2026-12-19 23:00"), ist("2026-12-20 06:00")),
                     Part(ist("2026-12-19 23:00"), ist("2026-12-20 07:00")),
                     Part(ist("2026-12-19 23:10"), ist("2026-12-20 06:50"))]
        let names = ["a doze the evening before becomes part of the night, once",
                     "a night the band sends again with a later end is there once, with that",
                     "and one with another start too"]
        for (night, name) in zip(times, names) {
            s.addVitals([record(night, "night")], now: date(now))
            copier.copy(s, to: &shelf, now: now)
            check(wrong(shelf, [[doze, night]]).isEmpty, name)
        }
        let quiet = copier.copy(s, to: &shelf, now: now + minute)
        check(quiet.write.isEmpty && quiet.remove.isEmpty && quiet.earlier.isEmpty,
              "the same sleep again writes nothing")
    }

    static func lockedIPhone() {
        let s = store(), first = Part(ist("2026-12-18 23:00"), ist("2026-12-19 07:00"))
        let second = Part(ist("2026-12-19 23:00"), ist("2026-12-20 07:00"))
        let later = Part(ist("2026-12-19 23:10"), ist("2026-12-20 07:00"))
        var shelf = Shelf(), copier = SleepCopier()
        s.addVitals([record(first)], now: date(ist("2026-12-19 08:00")))
        let before = copier.copy(s, to: &shelf, now: ist("2026-12-19 08:00"), locked: true)
        check(before.waiting == 1 && shelf.samples.isEmpty,
              "a sleep an earlier build may have written waits for an unlocked iPhone")
        copier.copy(s, to: &shelf, now: ist("2026-12-19 09:00"))
        s.addVitals([record(second, "night")], now: date(ist("2026-12-20 08:00")))
        copier.copy(s, to: &shelf, now: ist("2026-12-20 08:00"), locked: true)
        check(wrong(shelf, [[first], [second]]).isEmpty, "a new night goes in while the iPhone is locked")
        s.addVitals([record(later, "night")], now: date(ist("2026-12-20 09:00")))
        let waits = copier.copy(s, to: &shelf, now: ist("2026-12-20 09:00"), locked: true)
        check(waits.waiting == 1 && wrong(shelf, [[first], [second]]).isEmpty,
              "corrected times wait until something can be taken out")
        let done = copier.copy(s, to: &shelf, now: ist("2026-12-20 10:00"))
        check(done.waiting == 0 && wrong(shelf, [[first], [later]]).isEmpty, "and go in once the iPhone is unlocked")
    }

    // MARK: Written before

    /// Builds up to 41 wrote for 60 days, a week of them in New York, then this one takes over.
    static func updateFromBuild41() {
        let update = firstDay + 60 * day
        for (name, away, locked) in [("at home", 20, 0), ("after a flight", 50, 0), ("while locked", 50, 5)] {
            let sleeps = life(days: 100, away: away)
            var shelf = Shelf(), before = Shelf(), old = Build41(), copier = SleepCopier(), copies = 0
            live(sleeps, away: away) { store, now, isLocked, zone in
                if now < update {
                    old.copy(store, to: &shelf, now: now, zone: zone)
                    before = shelf
                } else {
                    copies += 1
                    copier.copy(store, to: &shelf, now: now, locked: copies <= locked || isLocked)
                }
            }
            func ended(_ parts: [Part]) -> Int64 { parts.last?.end ?? 0 }
            // What an earlier build lost more than four weeks back stays lost: Tether has it no more either.
            let reached = sleeps.filter { ended($0) >= update - 27 * day }
            let older = sleeps.filter { ended($0) < update - 29 * day }
            check(!wrong(before, reached.filter { ended($0) < update }).isEmpty, "updated \(name): build 41 had faults")
            let faults = wrong(shelf, reached)
            check(faults.isEmpty, "updated \(name): each sleep of the last four weeks once, whole (\(faults))")
            check(older.allSatisfy { parts in
                guard let from = parts.first?.start else { return false }
                return shelf.asleep(from, ended(parts)) == before.asleep(from, ended(parts))
            }, "updated \(name): what is older stays as it was")
        }
    }

    /// The update comes in the middle of a night that the band records in two parts, while the iPhone is locked.
    static func updateAtNight() {
        let s = store(), first = Part(ist("2026-12-19 23:00"), ist("2026-12-20 02:00"))
        let second = Part(ist("2026-12-20 03:00"), ist("2026-12-20 07:00"))
        var shelf = Shelf(), old = Build41(), copier = SleepCopier()
        s.addVitals([record(first)], now: date(ist("2026-12-20 02:20")))
        old.copy(s, to: &shelf, now: ist("2026-12-20 02:20"), zone: india)
        copier.copy(s, to: &shelf, now: ist("2026-12-20 02:40"), locked: true)
        s.addVitals([record(second)], now: date(ist("2026-12-20 07:20")))
        copier.copy(s, to: &shelf, now: ist("2026-12-20 07:20"), locked: true)
        copier.copy(s, to: &shelf, now: ist("2026-12-20 07:40"))
        let faults = wrong(shelf, [[first, second]])
        check(faults.isEmpty, "updated between the two parts of a night: it's there once, whole (\(faults))")
    }

    /// iOS stops Tether in the first copy after the update, when all is written and nothing taken out yet. By the next
    /// copy the oldest night is more than 28 days old.
    static func updateBrokenOff() {
        let update = ist("2026-12-20 06:00")
        let nights = [Part(ist("2026-11-21 23:30"), ist("2026-11-22 07:30")),
                      Part(ist("2026-12-18 23:00"), ist("2026-12-19 07:00"))]
        let s = store()
        s.addVitals(nights.map { record($0) }, now: date(update))
        var shelf = Shelf(), old = Build41()
        old.copy(s, to: &shelf, now: update - hour, zone: india)
        let first = AppleHealthPlan.sleepCopy(AppleHealthPlan.sleeps(in: s), written: [:], namedSince: update,
                                              canRemove: true, now: update)
        for stretch in first.write { shelf.save(stretch.name, stretch.start, stretch.end, Double(stretch.kind)) }
        check(wrong(shelf, nights.map { [$0] }).count == 2, "a first copy that breaks off leaves each night twice")
        var copier = SleepCopier(since: update)
        copier.copy(s, to: &shelf, now: update + 4 * hour)
        let faults = wrong(shelf, nights.map { [$0] })
        check(faults.isEmpty, "and the next copy puts that right, also for the oldest (\(faults))")
        let quiet = copier.copy(s, to: &shelf, now: update + 5 * hour)
        check(quiet.write.isEmpty && quiet.earlier.isEmpty, "after which there is nothing left to do")
    }

    /// Tether deleted and installed again: Apple Health still holds what it wrote, but Tether doesn't know what.
    static func newInstall() {
        let sleeps = life(days: 70, away: 20), again = firstDay + 60 * day
        for byBuild41 in [true, false] {
            var shelf = Shelf(), old = Build41(), first = SleepCopier(), second = SleepCopier()
            live(sleeps, away: 20) { store, now, locked, zone in
                if now >= again {
                    second.copy(store, to: &shelf, now: now, locked: locked)
                } else if byBuild41 {
                    old.copy(store, to: &shelf, now: now, zone: zone)
                } else {
                    first.copy(store, to: &shelf, now: now, locked: locked)
                }
            }
            let faults = wrong(shelf, sleeps.filter { !byBuild41 || ($0.last?.end ?? 0) >= again - 27 * day })
            let name = byBuild41 ? "build 41" : "this build"
            check(faults.isEmpty, "a new install with a backup writes nothing twice, after \(name) (\(faults))")
        }

        // Without a backup it knows only what comes from then on. Build 41 named the night as it would have named a nap
        // that is the day's only sleep.
        let night = Part(ist("2026-12-19 23:00"), ist("2026-12-20 07:00"))
        let nap = Part(ist("2026-12-20 14:00"), ist("2026-12-20 15:00"))
        let gone = store(), s = store()
        var shelf = Shelf(), old = Build41(), copier = SleepCopier()
        gone.addVitals([record(night)], now: date(ist("2026-12-20 08:00")))
        old.copy(gone, to: &shelf, now: ist("2026-12-20 08:00"), zone: india)
        s.addVitals([record(nap)], now: date(ist("2026-12-20 16:00")))
        let first = copier.copy(s, to: &shelf, now: ist("2026-12-20 16:00"))
        check(first.earlier.count == 1 && wrong(shelf, [[night], [nap]]).isEmpty,
              "a new install without a backup leaves last night where it is")

        copier.written = AppleHealthPlan.writtenAgain(copier.written)
        let all = copier.copy(s, to: &shelf, now: ist("2026-12-20 17:00"))
        check(all.write.count == 1 && all.earlier.isEmpty && wrong(shelf, [[night], [nap]]).isEmpty,
              "stopped and turned on again, everything is written again, under the same names")
    }

    static func sleepsOutOfReach() {
        let s = store(), now = ist("2026-12-20 08:00")
        // The iPhone's clock is a few minutes behind the band's.
        s.addVitals([record(Part(now - 7 * hour, now + 3 * minute))], now: date(now))
        var shelf = Shelf(), copier = SleepCopier()
        check(copier.copy(s, to: &shelf, now: now).write.isEmpty, "a sleep that ends ahead of the iPhone's time waits")
        check(copier.copy(s, to: &shelf, now: now + 5 * minute).write.count == 1, "until it's over")
        // The store keeps a sleep for 30 days. What is about to go there is left alone here.
        let old = store(), limit = now - 28 * day
        old.addVitals([record(Part(limit - day - 7 * hour, limit - day)), record(Part(limit - 7 * hour, limit))],
                      now: date(now))
        copier = SleepCopier()
        let kept = copier.copy(old, to: &shelf, now: now)
        check(old.sleepNights().count == 2 && kept.write.map(\.end) == [limit], "sleeps up to 28 days back are copied")
        let odd = AppleHealthPlan.sleepCopy([], written: ["x": "y", "1": "", "": "5:0"], namedSince: now,
                                            canRemove: true, now: now)
        check(odd.written.isEmpty, "notes that can't be read are dropped")
    }

    // MARK: How far back

    static func howFarBack() {
        let now = ist("2026-12-26 18:00")
        func start(_ mark: Int64?) -> Int64 { AppleHealthPlan.start(mark: mark, now: now) }
        func mark(_ mark: Int64?, _ change: Int64?, isFirst: Bool = false) -> Int64? {
            AppleHealthPlan.mark(mark, change: change, isFirst: isFirst, now: now)
        }
        check(start(nil) == now - 30 * day && start(now - 100 * day) == now - 30 * day,
              "a first copy sends the last 30 days")
        check(start(now - 20 * minute) == now - 80 * minute, "the next one starts an hour before the end of the last")
        check(mark(now, nil) == now && mark(now, now - 10 * minute) == now, "the last hour's data moves nothing")
        check(start(mark(now, now - 5 * hour)) == now - 5 * hour, "hours that came late go in from their first minute")
        check(mark(nil, now - 5 * hour) == nil, "and don't cut a first copy short")
        check(start(mark(now, nil, isFirst: true)) == now - day && mark(nil, nil, isFirst: true) == nil
              && start(mark(now, now - 3 * day, isFirst: true)) == now - 3 * day,
              "after a start of Tether a copy goes back a day, in case such hours were forgotten with it")
        check(mark(now + day, nil) == nil, "a mark ahead of now, from a clock that was wrong, counts for nothing")
        check(AppleHealthPlan.mark(copiedFrom: nil, asked: nil) == nil
              && AppleHealthPlan.mark(copiedFrom: now - day, asked: now) == now,
              "a copy before the first sync leaves the last 30 days still to come")
        func adds(_ allowed: [String], _ before: [String]?) -> Bool { AppleHealthPlan.addsKind(allowed, to: before) }
        check(adds(["heart", "steps"], ["steps"]) && adds(["steps"], nil), "a kind of data allowed later is new")
        check(!adds(["steps"], ["heart", "steps"]) && !adds(["steps"], ["steps"]), "one switched off isn't")
    }

    /// Copies as a whole: turned on before the first sync, then five hours of steps that get lost on the way and come
    /// after the next sync has ended.
    static func lateHours() {
        let s = store(), noon = ist("2026-12-26 12:00"), evening = noon + 5 * hour
        var shelf = Shelf(), mark: Int64?
        func copy(_ now: Int64) {
            mark = AppleHealthPlan.mark(mark, change: s.takeOldestChange(), isFirst: false, now: now)
            for r in AppleHealthPlan.readings(in: s, from: AppleHealthPlan.start(mark: mark, now: now), now: now) {
                shelf.save(r.name, r.start, r.end, r.value)
            }
            let asked = s.lastAsked.map { Int64($0.timeIntervalSince1970 * 1000) }
            mark = AppleHealthPlan.mark(copiedFrom: mark, asked: asked)
        }
        func sum(_ kind: String) -> Double { shelf.all(kind).reduce(0) { $0 + $1.value } }
        copy(noon - 10 * minute)
        check(shelf.samples.isEmpty && mark == nil, "turned on before the first sync, there is nothing to copy")
        // Four weeks with a minute of 100 steps every ten minutes from 7 to noon.
        for back in Int64(0)..<28 {
            s.addStepBins((1...30).map { steps(noon - back * day - $0 * 10 * minute, 100) }, now: date(noon))
        }
        s.markSynced(date(noon), asked: date(noon), full: true)
        copy(noon)
        check(sum("steps") == 84_000 && sum("distance") == 63_000 && sum("calories") == 21_000,
              "the four weeks the first sync brings all go in")
        s.markSynced(date(evening), asked: date(evening))
        copy(evening)
        s.addStepBins((0..<30).map { steps(noon + Int64($0) * 10 * minute, 50) }, now: date(evening + 2 * minute))
        copy(evening + 2 * minute)
        check(sum("steps") == 85_500 && mark == evening, "hours that come after a copy went past them go in too")
        copy(evening + 20 * minute)
        check(sum("steps") == 85_500 && shelf.all("steps").count == 870, "and nothing counts twice")
    }

    static func tenMinutes() {
        let s = store(), at = ist("2026-12-26 12:30"), measured = at + 9 * minute + 30_000, now = measured + 10_000
        s.addVitals([pulse(measured, 72), pulse(at - 2 * minute, 64),
                     VitalRecord(type: 112, start: nil, end: at - hour, value: 97)], now: date(now))
        s.addStepBins([steps(at + 2 * minute, 40), steps(at + 5 * minute, 30)], now: date(now))
        func readings(_ kind: AppleHealthPlan.Reading.Kind, _ now: Int64) -> [AppleHealthPlan.Reading] {
            AppleHealthPlan.readings(in: s, from: at - 2 * hour, now: now).filter { $0.kind == kind }
        }
        let heart = readings(.heart, now)
        check(heart.map(\.name) == ["heart.\(at - 10 * minute)", "heart.\(at)"] && heart.map(\.value) == [64, 72],
              "heart rates keep the names earlier builds gave them")
        check(heart.map(\.start) == [at - 10 * minute, at] && heart.map(\.end) == [at, now] && now > measured,
              "each covers the ten minutes it was measured in, up to now")
        check(readings(.heart, now + hour).map(\.end) == [at, at + 10 * minute], "a later copy writes them whole")
        let steps = readings(.steps, now)
        check(steps.map(\.name) == ["steps.\(at)"] && steps.map(\.value) == [70] && steps.map(\.end) == [now],
              "the steps of ten minutes go in as one")
        check(readings(.distance, now).map(\.value) == [52.5] && readings(.calories, now).map(\.value) == [17.5],
              "distance and calories go with them")
        let oxygen = readings(.spo2, now)
        check(oxygen.map(\.name) == ["spo2.\(at - hour)"] && oxygen.map(\.value) == [97]
              && oxygen.map(\.end) == [at - hour], "blood oxygen has its own moment")
    }

    /// After Delete health data the store holds only the end of the ten minutes it happened in.
    static func deletionInTenMinutes() {
        let at = ist("2026-12-26 10:00")
        for (name, moment, goesIn) in [("in the middle", 5 * minute + 30_000, false), ("at the start", 0, false),
                                       ("just before", -1, true)] {
            let s = store()
            s.addStepBins((0..<5).map { steps(at + $0 * minute, 100) }, now: date(at + 5 * minute))
            s.clear(now: date(at + moment))
            s.addStepBins((6..<14).map { steps(at + $0 * minute, 10) }, now: date(at + 14 * minute))
            s.addVitals([pulse(at + 7 * minute, 80), pulse(at + 11 * minute, 90)], now: date(at + 14 * minute))
            let names = Set(AppleHealthPlan.readings(in: s, from: at - hour, now: at + 14 * minute).map(\.name))
            check(names.contains("steps.\(at)") == goesIn && names.contains("heart.\(at)") == goesIn,
                  "ten minutes with a deletion \(name) " + (goesIn ? "go in" : "aren't written over with what is left"))
            check(names.isSuperset(of: ["steps.\(at + 10 * minute)", "heart.\(at + 10 * minute)"]), "the next ten do")
        }
    }

    // MARK: Workouts

    static func workouts() {
        let start = ist("2026-12-26 07:05"), now = ist("2026-12-26 12:00")
        func run(_ id: String, _ start: Int64, _ end: Int64, moving: Int? = nil) -> Workout {
            Workout(id: id, kind: 1002, start: start, end: end, activeMs: moving)
        }
        // The first: 17 minutes of running in almost 4 hours.
        let paused: [(length: Int64, moving: Int)] = [(14_145_000, 1_001_000), (5_400_000, 1_800_000),
                                                      (5_400_700, 1_800_499), (2_000, 900)]
        for (length, moving) in paused {
            let workout = run("paused", start, start + length, moving: moving)
            guard let pause = AppleHealthPlan.pause(of: workout) else {
                check(false, "a workout that was paused has a pause")
                continue
            }
            check(start < pause.start && pause.start < pause.end && pause.end == workout.end
                  && (length - (pause.end - pause.start)) / 1000 == Int64(workout.seconds),
                  "a workout without its pause is as long as the time moving")
        }
        for moving in [1_800_000, nil, 0] {
            check(AppleHealthPlan.pause(of: run("plain", start, start + 30 * minute, moving: moving)) == nil,
                  "never paused, or no time moving known: the workout counts whole")
        }

        let s = store()
        s.addWorkouts([run("old", now - 31 * day, now - 31 * day + hour),
                       run("month", now - 29 * day, now - 29 * day + hour),
                       run("today", now - 2 * hour, now - hour), run("empty", now - hour, now - hour),
                       run("ahead", now - hour, now + 2 * minute)], now: date(now))
        func ids(_ now: Int64) -> Set<String> { Set(AppleHealthPlan.workouts(in: s, now: now).map(\.id)) }
        check(ids(now) == ["month", "today"] && ids(now + 3 * minute) == ["month", "today", "ahead"],
              "the workouts of the last 30 days go in, each once it's over")

        func leftOut(_ invalid: Bool, _ since: Int64?) -> Bool {
            AppleHealthPlan.leavesOut(isInvalid: invalid, failingSince: since, now: now)
        }
        check(leftOut(true, nil), "a workout Apple Health calls invalid is left out at once")
        check(!leftOut(false, nil) && !leftOut(false, now - 3 * day) && leftOut(false, now - 3 * day - 1),
              "one that fails for another reason is tried again for 3 days")

        func mayBeThere(_ end: Int64, lastCopy: Int64?) -> Bool {
            AppleHealthPlan.mayBeThere(run("again", end - hour, end), lastCopy: lastCopy)
        }
        check(!mayBeThere(now - minute, lastCopy: now - hour), "a workout since the last copy can't be there yet")
        check(mayBeThere(now - hour, lastCopy: now - hour) && mayBeThere(now - 20 * day, lastCopy: now - hour)
              && mayBeThere(now - minute, lastCopy: nil),
              "one that was over when it began may be, and so may any before this install's first copy")
    }

    // MARK: On and off

    static func settings() {
        typealias Setting = AppleHealthPlan.Setting
        /// What is kept, as the next install reads it.
        func opened(_ kept: Setting, allowed: Bool) -> Setting {
            Setting(on: kept.on, wanted: kept.wanted, allowed: allowed)
        }
        var s = Setting(on: false, wanted: false, allowed: false)
        s.wanted = true
        check(!s.asks && !s.stopped, "set up: this install may not, so there is nothing to ask")
        s = opened(s, allowed: true)
        check(s.asks, "the one that may asks by itself")
        s.turnOn()
        check(s.on && !s.wanted && !s.asks && !s.stopped, "allowed: it copies")

        s = opened(s, allowed: false)
        check(s.stopped && s.on && !s.asks, "an install that may not: copying has stopped, but it's still turned on")
        s.wanted = true
        s = opened(s, allowed: true)
        check(s.on && !s.wanted && !s.stopped, "set up again: it goes on without asking")
        s.turnOff()
        s = opened(s, allowed: true)
        check(!s.on && !s.asks, "Stop copying holds when Tether opens again")

        s = Setting(on: true, wanted: true, allowed: false)
        s.turnOff()
        s = opened(s, allowed: true)
        check(!s.on && !s.asks, "also when it was tapped while a second set-up was under way")
        s = Setting(on: true, wanted: false, allowed: true)
        s.askAgain()
        check(!s.on && opened(s, allowed: true).asks, "an install Apple Health was never asked about asks by itself")

        let gone = Setting(on: true, wanted: false, allowed: false)
        let first = "44 1790000000", second = "44 1790600000"
        check(AppleHealthPlan.tellsStopped(gone, install: first, toldFor: nil)
              && !AppleHealthPlan.tellsStopped(gone, install: first, toldFor: first)
              && AppleHealthPlan.tellsStopped(gone, install: second, toldFor: first),
              "one notification for each install that can't copy")
        let off = Setting(on: false, wanted: true, allowed: false)
        let works = Setting(on: true, wanted: false, allowed: true)
        check(!AppleHealthPlan.tellsStopped(off, install: first, toldFor: nil)
              && !AppleHealthPlan.tellsStopped(works, install: first, toldFor: nil), "none when it's off, or works")
    }

    static func words() {
        check(AppleHealthPlan.list([]) == "" && AppleHealthPlan.list(["sleep"]) == "sleep"
              && AppleHealthPlan.list(["steps", "sleep"]) == "steps and sleep"
              && AppleHealthPlan.list(["steps", "heart rate", "sleep"]) == "steps, heart rate and sleep",
              "a list reads like a sentence")

        let s = store(), home = ist("2026-12-20 12:00")
        let night = Part(ist("2026-12-19 23:00"), ist("2026-12-20 07:00"))
        s.addVitals([record(night)], now: date(home))
        s.timeZone = newYork
        let there = Part(ms("2026-12-22T04:00:00Z"), ms("2026-12-22T12:00:00Z"))
        s.addVitals([record(there)], now: date(there.end + hour))
        check(AppleHealthPlan.sleeps(in: s).map { $0.stretches.map(\.zone) } == [["Asia/Kolkata"], ["America/New_York"]]
              && s.timeZoneName(at: home) == "Asia/Kolkata", "each sleep goes in with the time zone it was slept in")
    }
}
