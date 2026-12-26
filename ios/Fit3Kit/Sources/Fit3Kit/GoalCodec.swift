// Tether for iPhone. Daily activity goals (steps, active minutes, activity calories) sent to the band as a
// health SYNC_DATA message on SAP service 10.
// Port of Fit3ActivityGoalCodec.kt and its test from yuriyurin/Fit3-App (GPL-3.0-only). See NOTICE.md.
import Foundation

/// The three daily goals the band shows progress against (not exercise targets).
public struct ActivityGoals: Equatable, Codable, Sendable {
    public var steps: Int
    public var activeMinutes: Int
    public var calories: Int

    /// Fit3-App's defaults: 6000 steps, 90 active minutes, 500 kcal.
    public init(steps: Int = 6000, activeMinutes: Int = 90, calories: Int = 500) {
        self.steps = steps
        self.activeMinutes = activeMinutes
        self.calories = calories
    }

    /// Inside the ranges the band firmware accepts (GoalCodec.stepsRange and the others).
    public var isValid: Bool {
        GoalCodec.stepsRange.contains(steps) && GoalCodec.activeMinutesRange.contains(activeMinutes)
            && GoalCodec.caloriesRange.contains(calories)
    }

    /// One of the goals, by the kind the band's records use.
    public subscript(kind: GoalCodec.Observation.Kind) -> Int {
        get {
            switch kind {
            case .steps: return steps
            case .activeMinutes: return activeMinutes
            case .calories: return calories
            }
        }
        set {
            switch kind {
            case .steps: steps = newValue
            case .activeMinutes: activeMinutes = newValue
            case .calories: calories = newValue
            }
        }
    }
}

public enum GoalCodec {
    /// Ranges the firmware accepts (Fit3-App: "ranges follow AZA3 FUN_0c0e5ba8").
    public static let stepsRange = 1000...50_000
    public static let activeMinutesRange = 30...360
    public static let caloriesRange = 100...5000
    /// The UTC offset the packet can carry, in milliseconds (±14 h).
    public static let offsetRange = -50_400_000...50_400_000

    /// A goal the band reported in its own SYNC_DATA.
    public struct Observation: Equatable, Sendable {
        public enum Kind: Int, CaseIterable, Sendable {
            case steps = 0x09, calories = 0x7c, activeMinutes = 0x7d
        }
        public let kind: Kind
        public let value: Int
        /// When the goal was set.
        public let updated: Date

        public init(kind: Kind, value: Int, updated: Date) {
            self.kind = kind
            self.value = value
            self.updated = updated
        }
    }

    static let epoch1990: Int64 = 631_152_000
    /// The SYNC_DATA types that carry goals: steps, activity calories, active minutes, and A2 (sent with them).
    public static let goalTypes: Set<Int> = [0x09, 0x7c, 0x7d, 0xa2]

    /// The goals message: `82 05 E0 <sequence LE16>`, then four records, each
    /// `<type> 00 75 <record id, 16 bytes reversed> 05 <t> <start tag> <t>` (t = LE32 seconds since 1990 of
    /// this goal revision), followed by steps (09: 17 <steps> 03 <UTC offset ms>), activity calories
    /// (7C: 03 <offset> 2B <kcal>), active minutes (7D: 03 <offset> 2B <minutes>) and A2 (03 <offset> 10 00
    /// 11 00 12 00). No length prefixes (Samsung's generateTheSyncByte).
    /// `sequence` comes from the same counter as health data requests (1...65535) so acks can't be confused.
    /// `recordId` must be new for each revision of the goals and the same on every retry of it (Fit3-App
    /// stores a random UUID with each revision). Nil when anything is out of range.
    public static func packet(_ goals: ActivityGoals, sequence: Int, revision: Date, timeZone: TimeZone,
                              recordId: UUID) -> [UInt8]? {
        guard goals.isValid, (1...65_535).contains(sequence) else { return nil }
        let seconds = revision.timeIntervalSince1970
        guard seconds.isFinite, seconds >= Double(epoch1990),
              seconds < Double(epoch1990) + 4_294_967_296 else { return nil }
        let time = UInt32(Int64(seconds.rounded(.down)) - epoch1990)
        let offsetMillis = timeZone.secondsFromGMT(for: revision) * 1000
        guard offsetRange.contains(offsetMillis) else { return nil }
        let offset = UInt32(bitPattern: Int32(offsetMillis))
        // Bytes reversed, exactly like Samsung's add16ByteStringFromStringUUID.
        let id: [UInt8] = withUnsafeBytes(of: recordId.uuid) { Array($0.reversed()) }

        var out: [UInt8] = [0x82, 0x05, 0xe0, UInt8(sequence & 0xff), UInt8(sequence >> 8)]
        func record(_ type: UInt8, startTag: UInt8) {
            out += [type, 0x00, 0x75]
            out += id
            out += SAParams.intParam(0x05, time)
            out += SAParams.intParam(startTag, time)
        }
        record(0x09, startTag: 0x06)
        out += SAParams.intParam(0x17, UInt32(goals.steps)) + SAParams.intParam(0x03, offset)
        record(0x7c, startTag: 0x01)
        out += SAParams.intParam(0x03, offset) + SAParams.intParam(0x2b, UInt32(goals.calories))
        record(0x7d, startTag: 0x01)
        out += SAParams.intParam(0x03, offset) + SAParams.intParam(0x2b, UInt32(goals.activeMinutes))
        record(0xa2, startTag: 0x06)
        out += SAParams.intParam(0x03, offset) + [0x10, 0, 0x11, 0, 0x12, 0]
        return out
    }

    /// The band's answer to a goals message: the sequence it answers and whether it took the goals. Accepts
    /// only the exact forms Fit3-App knows: fixed `42 02 E0 <seq> 04 02 01 <ok>` (9 bytes), variable
    /// `C2 02 ...` (9 bytes), or variable `C2 03 ... 05 <n> <n bytes of device info>` (seen on AZA3).
    /// Compare the sequence with the one you sent: an ack for another sequence is not a success.
    public static func parseAck(_ message: [UInt8]) -> (sequence: Int, ok: Bool)? {
        guard message.count >= 9, message[2] == 0xe0, Array(message[5..<8]) == [4, 2, 1],
              let sequence = SAParams.readLE16(message, 3) else { return nil }
        let fixed = message[0] == 0x42 && message[1] == 2 && message.count == 9
        var variable = false
        if message[0] == 0xc2 {
            switch message[1] {
            case 2: variable = message.count == 9
            case 3: variable = message.count >= 11 && message[9] == 5 && message.count == 11 + Int(message[10])
            default: variable = false
            }
        }
        guard fixed || variable else { return nil }
        return (sequence, message[8] == 1)
    }

    /// Goals the band itself reports inside a SYNC_DATA message (`82` or `42`, `E0`). Walks only the known
    /// record layouts and gives up on anything else; values outside the firmware ranges are skipped.
    public static func observations(_ message: [UInt8]) -> [Observation] {
        guard message.count >= 6, message[0] == 0x82 || message[0] == 0x42, message[2] == 0xe0 else { return [] }
        var pos = 5
        var values: [Observation] = []
        let datasets = max(min(Int(message[1]), 32) - 1, 0)
        for _ in 0..<datasets {
            guard pos < message.count else { return [] }
            let type = message[pos]
            pos += 1
            guard [0x09, 0x7c, 0x7d, 0xa2].contains(type) else { return values }
            let widths: [UInt8: Int]
            switch type {
            case 0x09: widths = [0x75: 16, 0x05: 4, 0x06: 4, 0x17: 4, 0x03: 4]
            case 0xa2: widths = [0x75: 16, 0x05: 4, 0x06: 4, 0x03: 4, 0x10: 1, 0x11: 1, 0x12: 1]
            default: widths = [0x75: 16, 0x05: 4, 0x01: 4, 0x03: 4, 0x2b: 4]
            }
            var more: UInt8 = 1
            var records = 0
            while more == 1 {
                records += 1
                guard records <= 128, pos < message.count, message[pos] <= 1 else { return [] }
                more = message[pos]
                pos += 1
                var fields: [UInt8: [UInt8]] = [:]
                for _ in 0..<widths.count {
                    guard pos < message.count, let width = widths[message[pos]] else { return [] }
                    let tag = message[pos]
                    pos += 1
                    guard fields[tag] == nil, pos + width <= message.count else { return [] }
                    fields[tag] = Array(message[pos..<(pos + width)])
                    pos += width
                }
                guard type != 0xa2, let kind = Observation.Kind(rawValue: Int(type)),
                      let raw = fields[type == 0x09 ? 0x17 : 0x2b].flatMap({ SAParams.readLE32($0, 0) }),
                      let stamp = fields[0x05].flatMap({ SAParams.readLE32($0, 0) }) else { continue }
                let value = Int(Int32(bitPattern: raw))
                let allowed: ClosedRange<Int>
                switch kind {
                case .steps: allowed = stepsRange
                case .calories: allowed = caloriesRange
                case .activeMinutes: allowed = activeMinutesRange
                }
                if allowed.contains(value) {
                    let updated = Date(timeIntervalSince1970: TimeInterval(Int64(stamp) + epoch1990))
                    values.append(Observation(kind: kind, value: value, updated: updated))
                }
            }
        }
        return values
    }
}
