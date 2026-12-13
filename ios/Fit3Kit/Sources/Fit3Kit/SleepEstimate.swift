import Foundation

/// Tether's own estimate of a night's sleep stages, worked out from the band's minute-by-minute sleep
/// record (type 139).
///
/// The band shows its stages on its own screen but sends no stage records (type 17) to Tether: for each
/// night it sends that night's span (type 16) and this record of heart and movement readings, which
/// Samsung Health turns into stages with a method it doesn't publish. So Tether reads stages from the
/// same readings its own way. The screens say the stages are Tether's estimate: they won't match the
/// band's screen minute for minute.
///
/// The record, as a real Fit3 sends it (firmware AZE2): field 5 is when the night started; field 173 holds
/// one entry per minute from then on: seven 16-bit numbers (all zero in a minute without readings), a
/// 32-bit count, and that many 4-byte slots (blood oxygen readings, it seems: always empty while blood
/// oxygen during sleep is off). What the numbers mean isn't published. Read across three real nights:
/// - the 2nd is the time between heartbeats, in milliseconds (900 is 67 beats a minute);
/// - the 1st, 3rd and 6th move with the heart's rhythm: as the heart slows and steadies, the 3rd and 6th
///   rise and the 1st falls, which is how the heart behaves in deep sleep, and they swing the other way
///   in REM sleep, when the heart speeds up while the body lies still;
/// - the 7th rises when you move;
/// - the 4th and 5th aren't used.
/// The record runs a few minutes past the night's end; those minutes are left out.
public enum SleepEstimate {
    /// Bump when the method changes.
    public static let version = 1

    /// Fewer usable minutes than this and there's too little to go on: no estimate.
    static let minUsableMinutes = 30

    /// One minute of the record.
    public struct Minute: Equatable {
        /// The seven numbers, in the order they came.
        public let values: [Int]

        public init(_ values: [Int]) {
            self.values = values.count == 7 ? values : Array((values + Array(repeating: 0, count: 7)).prefix(7))
        }

        var empty: Bool { values.allSatisfy { $0 == 0 } }
        var movement: Int { values[6] }

        /// The heart readings can be trusted: a heartbeat every 0.45 to 1.5 seconds (40 to 133 a minute),
        /// and the other numbers in the range they keep while the band sits still on the wrist. Minutes
        /// when the sensor lost your pulse fall outside it.
        var heartUsable: Bool {
            !empty && (450...1500).contains(values[1]) && values[4] <= 4000
                && (1500...6000).contains(values[5]) && values[6] <= 5000
        }
    }

    /// One night of a kept type 139 message.
    public struct Night: Equatable {
        public let info: SleepDetailInfo
        public let minutes: [Minute]
    }

    /// Every night in a kept type 139 message whose minutes could be read.
    public static func nights(in message: [UInt8]) -> [Night] {
        let batch = HealthCodec.parseSyncData(message)
        return zip(batch.sleepDetails, batch.sleepDetailData).compactMap { info, range in
            guard let range, range.upperBound <= message.count,
                  let minutes = minutes(message[range]) else { return nil }
            return Night(info: info, minutes: minutes)
        }
    }

    /// The minutes in a record's field 173; nil when they don't fill it exactly.
    public static func minutes(_ data: ArraySlice<UInt8>) -> [Minute]? {
        var out: [Minute] = []
        var p = data.startIndex
        while p < data.endIndex {
            guard p + 18 <= data.endIndex else { return nil }
            var values: [Int] = []
            for k in 0..<7 { values.append(Int(data[p + 2 * k]) | Int(data[p + 2 * k + 1]) << 8) }
            p += 14
            let count = Int(data[p]) | Int(data[p + 1]) << 8 | Int(data[p + 2]) << 16 | Int(data[p + 3]) << 24
            p += 4
            guard count <= 64, p + 4 * count <= data.endIndex else { return nil }
            p += 4 * count
            out.append(Minute(values))
        }
        return out
    }

    /// One stage per minute, as band stage codes (`HealthCodec.SleepStageKind`); empty when too few
    /// minutes have usable heart readings to tell.
    ///
    /// - Awake: you moved in at least 3 of 5 minutes, or the sensor lost your pulse in 4 of 5 and you moved.
    /// - Deep: the heart slow and steady for the night, measured against your own night, not a fixed rate.
    /// - REM: the heart quicker and less steady while you lie still, and only from 45 minutes after you
    ///   fell asleep (REM sleep doesn't come sooner).
    /// - Light: the rest.
    /// Deep and REM stretches last at least 5 minutes, and a wake-up at least 3; shorter ones are light sleep.
    public static func stages(_ minutes: [Minute]) -> [Int] {
        typealias Kind = HealthCodec.SleepStageKind
        let n = minutes.count
        let usable = minutes.map(\.heartUsable)
        let usableIndices = minutes.indices.filter { usable[$0] }
        guard usableIndices.count >= minUsableMinutes, usableIndices.count * 5 >= n * 2 else { return [] }

        // Movement, against how still you were through the night.
        let still = median(usableIndices.map { Double(minutes[$0].movement) })
        let moveLimit = max(still * 1.8, still + 350)
        let moving = minutes.map { !$0.empty && Double($0.movement) > moveLimit }
        let lost = usable.map { !$0 }
        func around(_ flags: [Bool], _ i: Int) -> Int {
            (max(0, i - 2)...min(n - 1, i + 2)).reduce(0) { $0 + (flags[$1] ? 1 : 0) }
        }
        let awake = (0..<n).map { i in
            minutes[i].empty || around(moving, i) >= 3 || (around(lost, i) >= 4 && around(moving, i) >= 1)
        }

        // How deep: the heart's slowness and steadiness, each measured against your own night.
        func scores(_ k: Int) -> [Double?] {
            let values = usableIndices.map { Double(minutes[$0].values[k]) }
            let middle = median(values)
            let spread = max(median(values.map { abs($0 - middle) }) * 1.4826, 1)
            return minutes.indices.map { usable[$0] ? (Double(minutes[$0].values[k]) - middle) / spread : nil }
        }
        let rhythm = scores(0), beat = scores(1), steady = scores(2), calm = scores(5)
        let depth: [Double?] = (0..<n).map { i in
            guard let a = rhythm[i], let b = beat[i], let c = steady[i], let d = calm[i] else { return nil }
            return (b + c + d - a) / 4
        }
        let smooth: [Double?] = (0..<n).map { i in
            let near = (max(0, i - 3)...min(n - 1, i + 3)).compactMap { depth[$0] }
            return near.count >= 3 ? near.reduce(0, +) / Double(near.count) : nil
        }

        let asleepFrom = awake.firstIndex(of: false) ?? n
        var kinds: [Int] = (0..<n).map { i in
            if awake[i] { return Kind.awake }
            guard let d = smooth[i] else { return Kind.light }
            if d >= 0.6 && !moving[i] { return Kind.deep }
            if d <= -0.35 && i - asleepFrom >= 45 && !moving[i] { return Kind.rem }
            return Kind.light
        }
        for run in runs(kinds) where (run.kind == Kind.deep || run.kind == Kind.rem) && run.range.count < 5 {
            for i in run.range { kinds[i] = Kind.light }
        }
        for run in runs(kinds) where run.kind == Kind.awake && run.range.count < 3
            && run.range.lowerBound > 0 && run.range.upperBound < n {
            for i in run.range { kinds[i] = Kind.light }
        }
        return kinds
    }

    /// A night's estimated stages as stretches for the store: minute `i` starts `i` minutes after `start`,
    /// and nothing runs outside `start...end` (the night as the band recorded it).
    static func stretches(_ kinds: [Int], sleepId: String, from start: Int64, clippedTo span: ClosedRange<Int64>)
        -> [HealthStore.Stage] {
        runs(kinds).compactMap { run in
            let a = max(start + Int64(run.range.lowerBound) * 60_000, span.lowerBound)
            let b = min(start + Int64(run.range.upperBound) * 60_000, span.upperBound)
            return b > a ? HealthStore.Stage(sleepId: sleepId, start: a, end: b, kind: run.kind) : nil
        }
    }

    static func runs(_ kinds: [Int]) -> [(kind: Int, range: Range<Int>)] {
        var out: [(kind: Int, range: Range<Int>)] = []
        var i = 0
        while i < kinds.count {
            var j = i
            while j < kinds.count && kinds[j] == kinds[i] { j += 1 }
            out.append((kind: kinds[i], range: i..<j))
            i = j
        }
        return out
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }
}
