// Tether for iPhone. Weeks of life with a made-up band, run by main.swift: the band records steps, heart rate, sleep and
// workouts, and everything that can go wrong on the way to the iPhone does, at random but the same in every run: transfers
// that lose a piece, links that drop in the middle, Tether closed by iOS and started again, an iPhone too full to save,
// health data deleted, a backup put back, flights to other time zones. In the end the store must hold exactly what the band
// recorded, no more and no less.
// Synthetic data only: made-up times and values, nothing taken from a real band.
import Foundation
import Fit3Kit

/// One short life with every build. LIFE_SEEDS=100-139 lives other and longer ones, for a wider search.
func runLifeChecks() {
    let wide = ProcessInfo.processInfo.environment["LIFE_SEEDS"]
    let asked = (wide ?? "1").split(separator: "-").compactMap { Int($0) }
    guard let first = asked.first, let last = asked.last, first <= last else { return }
    let zones = ["Asia/Kolkata", "America/New_York", "Europe/London"]
    for seed in first...last {
        let zone = zones[seed % zones.count]
        let life = Life(seed: UInt64(seed), zone: TimeZone(identifier: zone) ?? .current)
        life.live(days: wide == nil ? 16 : 40)
        let wrong = life.wrong()
        check(wrong.isEmpty, "life \(seed) in \(zone): \(life.story); wrong: \(wrong.count) \(wrong.prefix(8))")
    }
}

/// The same numbers in every run.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &self) < percent }
}

private final class LifeClock {
    var now: Date
    private var queue: [(at: Date, order: Int, work: () -> Void)] = []
    private var order = 0
    init(_ now: Date) { self.now = now }
    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        order += 1
        queue.append((now.addingTimeInterval(delay), order, work))
    }
    func advance(_ seconds: TimeInterval) {
        let target = now.addingTimeInterval(seconds)
        while let i = queue.indices.filter({ queue[$0].at <= target })
            .min(by: { (queue[$0].at, queue[$0].order) < (queue[$1].at, queue[$1].order) }) {
            let next = queue.remove(at: i)
            now = max(now, next.at)
            next.work()
        }
        now = max(now, target)
    }
}

/// What the band recorded, and what it still has to hand over: on one link it sends each thing once, on a new one the
/// last 28 days again, and a sleep only until it was confirmed once. The newest workouts come again on every new link.
private final class LifeBand {
    struct Minute { let at: Int64, steps: Int }
    struct Pulse { let at: Int64, value: Int }
    struct Sleep { let id: Int, start: Int64, end: Int64; var gone = false }
    struct Exercise { let id: Int, start: Int64, end: Int64, metres: Int; var gone = false, sent = false }
    /// What a batch holds: places in the lists below.
    enum Part { case minutes(Range<Int>), pulses(Range<Int>), sleep(Int), exercise(Int) }
    struct Batch { let sequence: Int, payload: [UInt8], part: Part }

    var minutes: [Minute] = [], pulses: [Pulse] = [], sleeps: [Sleep] = [], exercises: [Exercise] = []
    private var sentMinutes = 0, sentPulses = 0
    private var sequence = 100
    var queue: [Batch] = []
    /// What it still has to hand over on this link.
    func left(now: Int64) -> Int {
        minutes.count - sentMinutes + pulses.count - sentPulses + sleeps.filter { !$0.gone && $0.end <= now }.count
            + exercises.filter { !$0.gone && $0.end <= now }.count
    }

    func confirmed(_ batch: Batch) {
        switch batch.part {
        case .minutes(let r): sentMinutes = r.upperBound
        case .pulses(let r): sentPulses = r.upperBound
        case .sleep(let i): sleeps[i].gone = true
        case .exercise(let i):
            exercises[i].gone = true
            exercises[i].sent = true
        }
    }

    func newLink(now: Int64) {
        let from = now - 28 * 86_400_000
        sentMinutes = minutes.firstIndex { $0.at >= from } ?? minutes.count
        sentPulses = pulses.firstIndex { $0.at >= from } ?? pulses.count
        for i in exercises.indices { exercises[i].sent = exercises[i].gone && i < exercises.count - 3 }
        queue = []
    }

    /// Everything it hasn't handed over on this link, in batches. A sleep only once it is over.
    func fill(now: Int64) {
        queue = []
        for start in stride(from: sentMinutes, to: minutes.count, by: 250) {
            let end = min(start + 250, minutes.count)
            add(7, minutes[start..<end].map { LifeBand.stepFields($0) }, .minutes(start..<end))
        }
        for start in stride(from: sentPulses, to: pulses.count, by: 250) {
            let end = min(start + 250, pulses.count)
            add(10, pulses[start..<end].map { LifeBand.pulseFields($0) }, .pulses(start..<end))
        }
        for (i, sleep) in sleeps.enumerated() where !sleep.gone && sleep.end <= now {
            add(16, [LifeBand.sleepFields(sleep)], .sleep(i))
        }
        for (i, exercise) in exercises.enumerated() where !exercise.sent && exercise.end <= now {
            add(128, [LifeBand.exerciseFields(exercise)], .exercise(i))
        }
    }

    private func add(_ type: UInt8, _ records: [[UInt8]], _ part: Part) {
        sequence = sequence % 60_000 + 1
        var m: [UInt8] = [0x82, 3, 0xe0] + LifeBand.le2(sequence) + [type]
        for (i, fields) in records.enumerated() {
            m.append(i == records.count - 1 ? 0 : 1)
            // Steps come without a length, the rest with one.
            m += type == 7 ? fields : le4(fields.count) + fields
        }
        queue.append(Batch(sequence: sequence, payload: m + [5, 0], part: part))
    }

    static func le2(_ n: Int) -> [UInt8] { [UInt8(n & 0xff), UInt8((n >> 8) & 0xff)] }
    static func uuid(_ n: Int) -> [UInt8] { le4(n) + le4(n ^ 0x5a5a) + le4(n) + le4(7) }
    static func stepFields(_ m: Minute) -> [UInt8] {
        let t = Int(m.at / 1000 - HealthCodec.epoch1990)
        var r: [UInt8] = []
        for (field, value) in [(5, t + 60), (1, t), (2, t + 60), (3, 0), (16, m.steps)] { r.append(UInt8(field)); r += le4(value) }
        r.append(17)
        r += f32le(Float(m.steps) * 0.75)
        for (field, value) in [(18, 0), (19, 0), (20, 0), (21, m.steps), (22, 60_000)] { r.append(UInt8(field)); r += le4(value) }
        return r + [23, 3]
    }
    static func pulseFields(_ p: Pulse) -> [UInt8] {
        [1] + bandSeconds(p.at) + [2] + bandSeconds(p.at) + [3] + le4(0) + [5] + bandSeconds(p.at)
            + [32, UInt8(p.value), 33, UInt8(p.value), 34, UInt8(p.value), 35, 0, 37, 0, 0] + [151] + le4(1) + [153] + le4(1)
    }
    static func sleepFields(_ s: Sleep) -> [UInt8] {
        [117] + uuid(s.id) + [5] + bandSeconds(s.start) + [1] + bandSeconds(s.start) + [2] + bandSeconds(s.end) + [3] + le4(0)
            + [80] + le4(0x40400000) + [81, 0xff, 86, 1] + [151] + le4(100_032) + [153] + le4(100_032)
    }
    static func exerciseFields(_ e: Exercise) -> [UInt8] {
        [117] + uuid(e.id + 100_000) + [5] + bandSeconds(e.end) + [1] + bandSeconds(e.start) + [2] + bandSeconds(e.end)
            + [151] + le4(100_000) + [153] + le4(100_000) + [3] + le4(0) + [18] + le4(Int(e.end - e.start))
            + [19] + f32le(Float(e.metres)) + [20] + le4(1002)
    }
}

/// An iPhone with Tether, its owner and a band.
private final class Life {
    static let minute: Int64 = 60_000, hour: Int64 = 3_600_000, day: Int64 = 86_400_000

    private var dice: Dice
    /// Where the owner was, and since when.
    private var stays: [(from: Int64, calendar: Calendar)]
    private let clock: LifeClock
    private let band = LifeBand()
    private let folder: URL
    private var store: HealthStore
    private var sync: HealthSync!
    private var logged: [String] = []
    /// What this link's transfer does wrong next: nothing, a lost chunk, or a link that ends after this many messages.
    private var trouble: (lose: Int?, cut: Int?) = (nil, nil)
    private var linked = false
    private var confirmations = 0

    /// What Tether must hold: places in the band's lists. Everything it was given, minus what was deleted, plus what a
    /// backup brought back.
    private struct Held {
        var minutes = Set<Int>(), pulses = Set<Int>(), sleeps = Set<Int>(), exercises = Set<Int>()
        /// What the band recorded until then was deleted, and stays out when it comes again.
        var deletedAt: Int64 = 0
    }
    private var held = Held()
    /// Given to Tether but not saved, and so not confirmed: gone when Tether is closed now.
    private var unsaved: [LifeBand.Part] = []
    private var backup: (health: HealthBackup, held: Held)?
    private var counts: [String: Int] = [:]

    var story: String { counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ") }

    init(seed: UInt64, zone: TimeZone) {
        dice = Dice(state: seed)
        stays = [(0, Life.calendar(zone))]
        clock = LifeClock(Date(timeIntervalSince1970: 1_791_000_000))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tether-life-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = HealthStore(fileURL: folder.appendingPathComponent("health.json"), timeZone: zone)
        start()
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private var zone: TimeZone { stays[stays.count - 1].calendar.timeZone }

    private var now: Int64 { Int64(clock.now.timeIntervalSince1970 * 1000) }
    private func count(_ what: String) { counts[what, default: 0] += 1 }

    /// Tether starts: what it knows comes from its file.
    private func start() {
        store = HealthStore(fileURL: folder.appendingPathComponent("health.json"), timeZone: zone)
        let clock = clock
        sync = HealthSync(store: store, clock: { clock.now }, schedule: { clock.schedule($0, $1) },
                          send: { [weak self] in self?.fromTether($0) }, log: { [weak self] in self?.logged.append($0) })
    }

    // MARK: The link

    private func connect() {
        sync.reset()
        band.newLink(now: now)
        linked = true
        toTether([0xa2, 2, 0xe0, 0x17, 0x27, 0xe1, 0x2d, 1])
        clock.advance(0.5)
        sync.sessionDidBecomeReady()
        clock.advance(1.3)
    }

    private func drop() {
        linked = false
        band.queue = []
        sync.reset()
    }

    private func toTether(_ message: [UInt8]) { if linked { sync.handle(message) } }

    /// Tether's messages: the band answers its question, sends what it has when asked, and goes on when told it was kept.
    private func fromTether(_ message: [UInt8]) {
        guard linked, let first = message.first else { return }
        if first == 0x03 {
            clock.schedule(0.3) { [weak self] in
                guard let self, self.linked else { return }
                self.toTether([0x43, message[1], message[2], message[3], 4, 2, 1, 1, 5, 25] + [UInt8](repeating: 1, count: 25))
                self.band.fill(now: self.now)
                self.sendNext()
            }
        } else if first == 0x42, let batch = band.queue.first, message.count >= 9,
                  Array(message[3...4]) == LifeBand.le2(batch.sequence), Array(message[5...8]) == [4, 2, 1, 1] {
            confirmations += 1
            unsaved.append(batch.part)
            keepUnsaved()
            band.confirmed(batch)
            band.queue.removeFirst()
            clock.schedule(0.1) { [weak self] in self?.sendNext() }
        } else if message == HealthCodec.hostCapabilityRequest {
            clock.schedule(0.2) { [weak self] in
                self?.toTether([0xa0, 0x17, 0xe0, 0x3a, 0x27, 0xa0, 1, 0xa1, 4, 0x33, 0xa3, 0x11])
            }
        }
    }

    private func sendNext() {
        guard linked, let batch = band.queue.first else { return }
        let size = 956
        guard batch.payload.count > size else {
            if cutHere() { return }
            toTether(batch.payload)
            given(batch)
            return
        }
        let parts = stride(from: 0, to: batch.payload.count, by: size).map { Array(batch.payload[$0..<min($0 + size, batch.payload.count)]) }
        send(parts, from: 0, of: batch.sequence)
    }

    /// The pieces of a long transfer, one after the other.
    private func send(_ parts: [[UInt8]], from i: Int, of sequence: Int) {
        guard linked, i < parts.count, band.queue.first?.sequence == sequence, !cutHere() else { return }
        var lost = false
        if let lose = trouble.lose {
            trouble.lose = lose > 0 ? lose - 1 : nil
            lost = lose == 0
        }
        if lost { whole = false }
        if i == 0 { whole = !lost }
        if !lost { toTether([0x3f, i == 0 ? 8 : i == parts.count - 1 ? 10 : 9] + le4(i) + parts[i]) }
        if i == parts.count - 1, whole, let batch = band.queue.first, batch.sequence == sequence { given(batch) }
        clock.schedule(0.02) { [weak self] in self?.send(parts, from: i + 1, of: sequence) }
    }

    private var whole = false

    /// Tether has the whole batch, but didn't confirm it: it couldn't be saved.
    private func given(_ batch: LifeBand.Batch) {
        if band.queue.first?.sequence == batch.sequence { unsaved.append(batch.part) }
    }

    /// Saved now, with everything given before.
    private func keepUnsaved() {
        for part in unsaved {
            switch part {
            case .minutes(let r): held.minutes.formUnion(r.filter { band.minutes[$0].at > held.deletedAt })
            case .pulses(let r): held.pulses.formUnion(r.filter { band.pulses[$0].at > held.deletedAt })
            case .sleep(let i): if band.sleeps[i].end > held.deletedAt { held.sleeps.insert(i) }
            case .exercise(let i): if band.exercises[i].end > held.deletedAt { held.exercises.insert(i) }
            }
        }
        unsaved = []
    }

    /// The link ends now, in the middle of what it was sending.
    private func cutHere() -> Bool {
        guard let left = trouble.cut else { return false }
        trouble.cut = left > 0 ? left - 1 : nil
        guard left == 0 else { return false }
        drop()
        return true
    }

    // MARK: Living

    func live(days: Int) {
        connect()
        clock.advance(60)
        let end = now + Int64(days) * Life.day
        while now < end {
            wear(until: now + Int64.random(in: 20...600, using: &dice) * Life.minute)
            event()
        }
        // Whatever happened last: one more hour, one good sync on the link there is, and it must all be there.
        trouble = (nil, nil)
        repairDisk()
        if !linked { connect() }
        wear(until: now + Life.hour)
        settle()
        settle()
    }

    /// The band records until then: some steps in the day, a heart rate every ten minutes, the nights and a few naps.
    private func wear(until end: Int64) {
        while now < end {
            let at = now / Life.minute * Life.minute
            let clockTime = stays[stays.count - 1].calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(at) / 1000))
            let hour = clockTime.hour ?? 0, minute = clockTime.minute ?? 0
            let asleep = band.sleeps.last.map { $0.end > at } ?? false
            if hour == 23, minute == 10, !asleep, dice.chance(90) {
                let from = at + Int64.random(in: 0...50, using: &dice) * Life.minute
                band.sleeps.append(.init(id: band.sleeps.count + 1, start: from,
                                         end: from + Int64.random(in: 330...520, using: &dice) * Life.minute))
            } else if hour == 14, minute == 5, !asleep, dice.chance(12) {
                band.sleeps.append(.init(id: band.sleeps.count + 1, start: at, end: at + 40 * Life.minute))
            } else if hour == 18, minute == 30, !asleep, dice.chance(30) {
                band.exercises.append(.init(id: band.exercises.count + 1, start: at,
                                            end: at + Int64.random(in: 12...70, using: &dice) * Life.minute,
                                            metres: Int.random(in: 900...12_000, using: &dice)))
            } else if !asleep, hour >= 8, dice.chance(8) {
                band.minutes.append(.init(at: at, steps: Int.random(in: 5...130, using: &dice)))
            }
            if minute % 20 == 0 {
                band.pulses.append(.init(at: at, value: Int.random(in: asleep ? 48...62 : 66...120, using: &dice)))
            }
            clock.advance(60)
        }
    }

    /// A sync, and time for it to end.
    private func settle() {
        sync.sync()
        clock.advance(120)
    }

    private func event() {
        switch Int.random(in: 0..<100, using: &dice) {
        case 0..<56:
            count("syncs")
            if !linked { connect() }
            settle()
        case 56..<58:
            count("flights")
            // Hours without a band in reach, or with one on the wrist all the way, and another clock on arrival.
            if dice.chance(50) { drop() }
            wear(until: now + Int64.random(in: 60...700, using: &dice) * Life.minute)
            let places = ["Asia/Kolkata", "Asia/Dubai", "Europe/London", "America/New_York", "America/Los_Angeles", "Pacific/Auckland"]
            let place = places.filter { $0 != zone.identifier }.randomElement(using: &dice) ?? "Asia/Dubai"
            stays.append((now, Life.calendar(TimeZone(identifier: place) ?? .current)))
            store.timeZone = zone
            if !linked { connect() }
            settle()
        case 58..<68:
            count("new links")
            drop()
            clock.advance(TimeInterval.random(in: 5...3000, using: &dice))
            connect()
            clock.advance(120)
        case 68..<75:
            count("lost pieces")
            trouble.lose = Int.random(in: 0...30, using: &dice)
            if !linked || dice.chance(50) { drop(); connect() }
            settle()
            trouble.lose = nil
        case 75..<82:
            count("links cut")
            trouble.cut = Int.random(in: 0...40, using: &dice)
            drop()
            connect()
            settle()
            trouble.cut = nil
        case 82..<90:
            count("restarts")
            // iOS ends Tether at any moment, also in the middle of a sync: what it confirmed is in its file.
            if linked, dice.chance(60) {
                sync.sync()
                clock.advance(TimeInterval.random(in: 0...3, using: &dice))
            }
            linked = false
            band.queue = []
            unsaved = []
            start()
            clock.advance(TimeInterval.random(in: 1...600, using: &dice))
            connect()
            clock.advance(120)
        case 90..<95:
            count("full disks")
            breakDisk()
            if !linked { connect() }
            settle()
            repairDisk()
            // Closed right then, or it goes on and saves at the next chance.
            if dice.chance(40) {
                linked = false
                band.queue = []
                unsaved = []
                start()
                connect()
            } else if store.save() {
                keepUnsaved()
            }
            clock.advance(60)
        case 95..<96:
            count("deletions")
            if store.clear(now: clock.now) {
                sync.dataReplaced()
                held = Held(deletedAt: now)
                unsaved = []
            }
        case 96..<98:
            count("backups")
            if !linked { connect() }
            settle()
            backup = (store.backupHealth(now: clock.now), held)
        default:
            guard let kept = backup else { return }
            count("restores")
            if store.restore(kept.health, now: clock.now) {
                sync.dataReplaced()
                // Joined with what is there. A deletion after the backup was made no longer keeps anything out.
                held.minutes.formUnion(kept.held.minutes)
                held.pulses.formUnion(kept.held.pulses)
                held.sleeps.formUnion(kept.held.sleeps)
                held.exercises.formUnion(kept.held.exercises)
                held.deletedAt = kept.held.deletedAt
                // As in the app: only a fresh link brings the days between the two again.
                drop()
                connect()
                clock.advance(120)
            }
        }
    }

    /// A folder in the health file's place: nothing can be written.
    private func breakDisk() {
        let file = folder.appendingPathComponent("health.json"), aside = folder.appendingPathComponent("aside")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.moveItem(at: file, to: aside)
        try? FileManager.default.createDirectory(at: file.appendingPathComponent("x"), withIntermediateDirectories: true)
    }

    private func repairDisk() {
        let file = folder.appendingPathComponent("health.json"), aside = folder.appendingPathComponent("aside")
        guard FileManager.default.fileExists(atPath: aside.path) else { return }
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.moveItem(at: aside, to: file)
    }

    // MARK: What must be there

    private var days: [Int64: String] = [:]

    /// The day on the owner's clock then.
    private func day(_ ms: Int64) -> String {
        let quarter = ms / 900_000
        if let known = days[quarter] { return known }
        let key = day(ms, (stays.last { $0.from <= ms } ?? stays[0]).calendar)
        days[quarter] = key
        return key
    }

    private func day(_ ms: Int64, _ calendar: Calendar) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000))
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    /// What the store says that isn't so, or doesn't say that is.
    func wrong() -> [String] {
        var out: [String] = []
        // Tether learns of another time zone only at the next sync, so the days around a flight may be cut elsewhere.
        // All days together must still add up.
        var unsure = Set<String>()
        for (i, stay) in stays.enumerated() where i > 0 {
            for hours in stride(from: Int64(-60), through: 36, by: 6) {
                unsure.insert(day(stay.from + hours * Life.hour, stay.calendar))
                unsure.insert(day(stay.from + hours * Life.hour, stays[i - 1].calendar))
            }
        }
        // Nothing may be left on the band after a good sync, and Tether must hold all it recorded since a deletion.
        if band.left(now: now) > 0 { out.append("\(band.left(now: now)) records still on the band") }
        let since = max(held.deletedAt, now - 27 * Life.day)
        let missed = band.minutes.indices.filter { band.minutes[$0].at > since && !held.minutes.contains($0) }.count
            + band.pulses.indices.filter { band.pulses[$0].at > since && !held.pulses.contains($0) }.count
        if missed > 0 { out.append("\(missed) records never reached Tether") }
        var steps: [String: Int] = [:]
        for i in held.minutes { steps[day(band.minutes[i].at), default: 0] += band.minutes[i].steps }
        let have = store.daySummaries().filter { $0.value.steps > 0 }.mapValues(\.steps)
        let sums = (steps.values.reduce(0, +), have.values.reduce(0, +))
        if sums.0 != sums.1 { out.append("steps together: \(sums.1) instead of \(sums.0)") }
        for key in Set(steps.keys).union(have.keys).sorted() where steps[key] != have[key] && !unsure.contains(key) {
            out.append("steps \(key): \(have[key] ?? 0) instead of \(steps[key] ?? 0)")
        }
        // Nights: the last 30 days in full, all of them as numbers.
        var nights: [String: LifeBand.Sleep] = [:]
        for s in held.sleeps.map({ band.sleeps[$0] }) where s.end - s.start > 3 * Life.hour { nights[day(s.end)] = s }
        let full = Dictionary(store.sleepNights().filter(\.isNight).map { ($0.day, $0) }) { a, _ in a }
        let numbers = store.restDays()
        for (key, s) in nights.sorted(by: { $0.key < $1.key }) where !unsure.contains(key) {
            let length = Int((s.end - s.start) / Life.minute)
            if numbers[key]?.minutes != length { out.append("night \(key): \(numbers[key]?.minutes ?? -1) min instead of \(length)") }
            if now - s.end < 28 * Life.day, full[key]?.minutes != length || full[key]?.start != s.start {
                out.append("last nights \(key): \(full[key]?.minutes ?? -1) min instead of \(length)")
            }
        }
        for key in numbers.keys.sorted() where nights[key] == nil && (numbers[key]?.minutes ?? 0) > 180 && !unsure.contains(key) {
            out.append("a night too many \(key)")
        }
        // Workouts: each once, as it was.
        let mine = store.workouts.map { "\($0.start) \($0.end) \(Int($0.distance ?? 0))" }.sorted()
        let real = held.exercises.map { band.exercises[$0] }.map { "\($0.start) \($0.end) \($0.metres)" }.sorted()
        if mine != real { out.append("\(mine.count) workouts instead of \(real.count)") }
        // Heart rate: the last 28 whole days.
        let pulses = Dictionary(grouping: held.pulses.map { band.pulses[$0] }) { day($0.at) }
        for back in 1..<28 {
            let key = day(now - Int64(back) * Life.day)
            if unsure.contains(key) { continue }
            let values = (pulses[key] ?? []).map(\.value)
            let d = store.heartDay(key)
            if d.lowest != values.min() || d.highest != values.max() {
                out.append("heart rate \(key): \(d.lowest ?? 0) to \(d.highest ?? 0) instead of \(values.min() ?? 0) to \(values.max() ?? 0)")
            }
        }
        if confirmations == 0 { out.append("nothing was ever confirmed: \(logged.suffix(5))") }
        return out
    }
}
