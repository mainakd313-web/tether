// Tether for iPhone. Workouts recorded on the band (type 128): what Tether keeps of each, and what it works
// out from it: the average heart rate, the time in each heart rate zone, the pace and the time each kilometre
// took. The record's layout was read from a real Galaxy Fit3 (firmware AZE2): see HealthCodec.exerciseRecords.
import Foundation

/// A workout recorded on the band, as Tether keeps it.
public struct Workout: Codable, Equatable, Identifiable, Sendable {
    /// The record's uuid, or "at" and its start time when it has none.
    public var id: String
    /// Samsung Health's kind of workout: 1001 walking, 1002 running and so on (`kindName`).
    public var kind: Int
    /// Unix ms. Pauses fall between them too.
    public var start: Int64
    public var end: Int64
    /// The time spent moving, without pauses, in ms.
    public var activeMs: Int?
    /// Metres.
    public var distance: Double?
    public var steps: Int?
    /// Metres a second.
    public var maxSpeed: Double?
    public var meanSpeed: Double?
    /// Steps a minute.
    public var maxCadence: Int?
    public var meanCadence: Int?
    /// Beats a minute, as the band worked them out.
    public var maxHeart: Int?
    public var minHeart: Int?
    /// A sample about every 10 seconds of moving, oldest first: the seconds moved by then, the heart rate
    /// (0 when there was none) and the metres covered by then. The three always have the same length.
    public private(set) var at: [Int]
    public private(set) var heart: [Int]
    public private(set) var metres: [Int]
    /// False when a field Tether doesn't know cut the record short, so what came after it is missing.
    public var complete: Bool

    public init(id: String, kind: Int, start: Int64, end: Int64, activeMs: Int? = nil, distance: Double? = nil,
                steps: Int? = nil, maxSpeed: Double? = nil, meanSpeed: Double? = nil, maxCadence: Int? = nil,
                meanCadence: Int? = nil, maxHeart: Int? = nil, minHeart: Int? = nil, at: [Int] = [],
                heart: [Int] = [], metres: [Int] = [], complete: Bool = true) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.activeMs = activeMs
        self.distance = distance
        self.steps = steps
        self.maxSpeed = maxSpeed
        self.meanSpeed = meanSpeed
        self.maxCadence = maxCadence
        self.meanCadence = meanCadence
        self.maxHeart = maxHeart
        self.minHeart = minHeart
        let n = min(at.count, heart.count, metres.count)
        self.at = Array(at.prefix(n))
        self.heart = Array(heart.prefix(n))
        self.metres = Array(metres.prefix(n))
        self.complete = complete
    }

    /// Lets go of the samples: no curve, no zones and no split times then. The numbers stay.
    mutating func dropSamples() {
        at = []
        heart = []
        metres = []
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, start, end, activeMs, distance, steps, maxSpeed, meanSpeed, maxCadence, meanCadence
        case maxHeart, minHeart, at, heart, metres, complete
    }

    /// Only the id, kind and times must be there: anything else that is missing or can't be read is left out. In a
    /// backup, read strictly (`HealthStore.Snapshot.strict`), what can't be read refuses the file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let strict = HealthStore.Snapshot.strict.flatMap { decoder.userInfo[$0] as? Bool } ?? false
        func optional<T: Decodable>(_ key: CodingKeys) throws -> T? {
            guard strict else { return (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
            return try c.decodeIfPresent(T.self, forKey: key)
        }
        self.init(id: try c.decode(String.self, forKey: .id),
                  kind: try c.decode(Int.self, forKey: .kind),
                  start: try c.decode(Int64.self, forKey: .start),
                  end: try c.decode(Int64.self, forKey: .end),
                  activeMs: try optional(.activeMs), distance: try optional(.distance), steps: try optional(.steps),
                  maxSpeed: try optional(.maxSpeed), meanSpeed: try optional(.meanSpeed),
                  maxCadence: try optional(.maxCadence), meanCadence: try optional(.meanCadence),
                  maxHeart: try optional(.maxHeart), minHeart: try optional(.minHeart),
                  at: try optional(.at) ?? [], heart: try optional(.heart) ?? [], metres: try optional(.metres) ?? [],
                  complete: try optional(.complete) ?? true)
    }

    // MARK: Kinds

    /// Names for Samsung Health's kinds of workout (its predefined exercise types), shortened.
    static let kindNames: [Int: String] = [
        1001: "Walking", 1002: "Running", 2003: "Cricket", 4003: "Basketball", 4004: "Football",
        6002: "Tennis", 6003: "Badminton", 6004: "Table tennis", 8002: "Dancing", 9001: "Pilates", 9002: "Yoga",
        10001: "Stretching", 10002: "Jump rope", 10003: "Hula-hooping", 10007: "Circuit training",
        10012: "Squats", 10025: "Plank", 11007: "Cycling", 12001: "Aerobics", 13001: "Hiking",
        13004: "Mountain biking", 14001: "Swimming", 14010: "Rowing machine", 15001: "Step machine",
        15002: "Weight machine", 15003: "Exercise bike", 15004: "Rowing machine", 15005: "Treadmill",
        15006: "Elliptical",
    ]

    /// "Running", or "Workout" for a kind Tether has no name for.
    public static func kindName(_ kind: Int) -> String { kindNames[kind] ?? "Workout" }

    public var kindName: String { Self.kindName(kind) }

    /// How the workout's pace reads best.
    public enum PaceStyle: Equatable, Sendable {
        /// Minutes a kilometre: on foot.
        case pace
        /// Kilometres an hour: on wheels, and anything else that covers ground.
        case speed
        /// Neither: no distance worth a pace.
        case neither
    }

    static let onFoot: Set<Int> = [1001, 1002, 13001, 15005]
    static let noPace: Set<Int> = [14001]

    public var paceStyle: PaceStyle {
        guard let distance, distance >= 100, !Self.noPace.contains(kind) else { return .neither }
        return Self.onFoot.contains(kind) || (steps ?? 0) > 0 ? .pace : .speed
    }

    // MARK: Times

    /// Seconds moved: the band's active time, else start to end.
    public var seconds: Int {
        let ms = activeMs.map(Int64.init) ?? max(0, end - start)
        return Int((ms + 500) / 1000)
    }

    /// Seconds of working out in whole minutes, rounded the same way on every screen and in the report.
    public static func minutes(_ seconds: Int) -> Int { (seconds + 30) / 60 }

    /// Seconds paused: start to end, less the time moving, when the band says how long it moved.
    public var pausedSeconds: Int {
        guard activeMs != nil else { return 0 }
        return max(0, Int(max(0, end - start) / 1000) - seconds)
    }

    /// The seconds sample `k` stands for: from the one before it, or the start, to it.
    func weight(_ k: Int) -> Int { max(0, at[k] - (k > 0 ? at[k - 1] : 0)) }

    // MARK: Heart rate

    /// The average heart rate over the time moving, from the samples; nil without any.
    public var meanHeart: Int? {
        var sum = 0, time = 0, plain = 0, count = 0
        for k in heart.indices where heart[k] > 0 {
            let w = weight(k)
            sum += heart[k] * w
            time += w
            plain += heart[k]
            count += 1
        }
        guard count > 0 else { return nil }
        let mean = time > 0 ? Double(sum) / Double(time) : Double(plain) / Double(count)
        return Int(mean.rounded())
    }

    /// The highest heart rate: the band's, else the samples'.
    public var peakHeart: Int? { maxHeart ?? heart.filter { $0 > 0 }.max() }

    /// True when there are heart rate samples to chart and to count zones from.
    public var hasHeartSamples: Bool { heart.contains { $0 > 0 } }

    /// The time spent below the first heart rate zone and in each zone, from the samples.
    public struct ZoneTimes: Equatable, Sendable {
        /// Seconds below the first zone.
        public let below: Int
        /// Seconds in each zone, in the zones' order.
        public let seconds: [Int]

        public init(below: Int, seconds: [Int]) {
            self.below = below
            self.seconds = seconds
        }

        public var total: Int { below + seconds.reduce(0, +) }
    }

    /// Seconds in each of `zones` (HeartZone.zones), and below the first, from the samples.
    public func zoneTimes(_ zones: [HeartZone]) -> ZoneTimes {
        var below = 0
        var seconds = [Int](repeating: 0, count: zones.count)
        for k in heart.indices where heart[k] > 0 {
            let w = weight(k)
            if let i = zones.lastIndex(where: { heart[k] >= $0.low }) {
                seconds[i] += w
            } else {
                below += w
            }
        }
        return ZoneTimes(below: below, seconds: seconds)
    }

    // MARK: Pace and splits

    /// Seconds each `length` metres took on average over the time moving (1000 for a pace a kilometre), when
    /// the workout covered at least 100 m.
    public func pace(per length: Double = 1000) -> Int? {
        guard let distance, distance >= 100, seconds > 0, length > 0 else { return nil }
        return Int((Double(seconds) * length / distance).rounded())
    }

    /// The fastest pace, from the highest speed.
    public func bestPace(per length: Double = 1000) -> Int? {
        guard let maxSpeed, maxSpeed >= 0.3, length > 0 else { return nil }
        return Int((length / maxSpeed).rounded())
    }

    /// Kilometres an hour over the time moving, when the workout covered at least 100 m.
    public var speedKmh: Double? {
        guard let distance, distance >= 100, seconds > 0 else { return nil }
        return distance / Double(seconds) * 3.6
    }

    /// One stretch of `length` metres and the time moving it took.
    public struct Split: Equatable, Sendable, Identifiable {
        /// 1, 2, 3…
        public let number: Int
        /// Its length: the stretch's, or what was left over for the last one.
        public let metres: Double
        public let seconds: Double

        public init(number: Int, metres: Double, seconds: Double) {
            self.number = number
            self.metres = metres
            self.seconds = seconds
        }

        public var id: Int { number }
    }

    /// The time each `length` metres took (1000 for kilometres), from the samples, where the metres covered
    /// pass each mark; then what was left over, when it is at least a tenth of a stretch.
    public func splits(every length: Double = 1000) -> [Split] {
        guard length > 0, !at.isEmpty else { return [] }
        var out: [Split] = []
        var mark = length
        var markTime = 0.0
        var lastTime = 0.0
        var lastMetres = 0.0
        for k in at.indices {
            let time = Double(at[k])
            let covered = Double(metres[k])
            while covered >= mark, out.count < 1_000 {
                let gained = covered - lastMetres
                let crossed = gained > 0 ? lastTime + (time - lastTime) * (mark - lastMetres) / gained : time
                out.append(Split(number: out.count + 1, metres: length, seconds: crossed - markTime))
                markTime = crossed
                mark += length
            }
            lastTime = max(lastTime, time)
            lastMetres = max(lastMetres, covered)
        }
        let rest = lastMetres - (mark - length)
        if rest >= length / 10 {
            out.append(Split(number: out.count + 1, metres: rest, seconds: lastTime - markTime))
        }
        return out
    }
}
