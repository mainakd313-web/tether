// Tether for iPhone. Health (SAP service 10): a line-by-line port of Tether's
// js/protocol/health.js, which was checked against a real Galaxy Fit3 (firmware R390XXU0AZE2).
// That code ports yuriyurin/Fit3-App (GPL-3.0-only): Fit3HealthCodec, Fit3VitalCodec, Fit3Sleep
// and Fit3HealthLargeDataReceiver.
//
// Exchange:
//   band  A2 (GM capability)       -> phone E2 (Samsung Health "installed")
//   phone 34 (host capability)     -> band  A0 (wearable capability)
//   phone E0 (capability 4.51)     -> phone 03 (request data)
//   band  82 (sync data, often in 3F chunks) -> phone 42 ... (and 3E per chunked batch)
// Without the exact sequence-numbered acknowledgement the band replays the same batch.
import Foundation

public enum HealthCodec {
    /// Band times are seconds since 1990-01-01 UTC.
    public static let epoch1990: Int64 = 631_152_000

    public enum Command {
        public static let checkStatus = 1
        public static let syncData = 2
        public static let requestData = 3
        public static let wearableMessage = 4
        public static let pedometerBackSync = 7
        public static let wearableRequestCapability = 32
        public static let mobileRequestCapability = 33
        public static let gmRequestCapability = 34
        public static let gmCapabilityNoti = 35
        public static let hostCapability = 52
    }

    public enum DataType {
        public static let steps = 7
        public static let heartRate = 10
        public static let sleep = 16
        public static let sleepStage = 17
        public static let stress = 19
        public static let spo2 = 112
        /// A night's minute-by-minute sleep sensor data, sent once after the night's type 16 record.
        public static let sleepDetail = 139

        /// The kinds Tether stores. A batch of one of these that can't be read stays on the band.
        public static func name(_ type: Int) -> String? {
            switch type {
            case steps: return "steps"
            case heartRate: return "heart rate"
            case sleep: return "sleep"
            case sleepStage: return "sleep stage"
            case stress: return "stress"
            case spo2: return "blood oxygen"
            case sleepDetail: return "sleep detail"
            default: return nil
            }
        }
    }

    public enum SleepStageKind {
        public static let awake = 40001
        public static let light = 40002
        public static let deep = 40003
        public static let rem = 40004
    }

    static let seqParam: UInt8 = 0xe0
    static let protoParam: UInt8 = 0xe1
    static let largeDataChunk = 63
    static let largeDataAck: UInt8 = 62
    static let shealthVersion: UInt32 = 7_006_011  // Samsung Health 7.0.6.011, as emulated by Fit3-App
    static let fit3MinVersion: UInt32 = 6_040_000  // minimum Samsung Health version the Fit3 accepts
    static let maxRecords = 200_000

    static func header(_ format: Int, _ type: Int, _ id: Int) -> UInt8 {
        UInt8((format << 7) | (type << 6) | id)
    }

    // MARK: Little-endian helpers. Callers check bounds before reading.

    static func u16(_ b: [UInt8], _ o: Int) -> Int? {
        guard o >= 0, o + 2 <= b.count else { return nil }
        return Int(b[o]) | (Int(b[o + 1]) << 8)
    }

    static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    static func i32(_ b: [UInt8], _ o: Int) -> Int {
        Int(Int32(bitPattern: u32(b, o)))
    }

    static func f32(_ b: [UInt8], _ o: Int) -> Float {
        Float(bitPattern: u32(b, o))
    }

    static func le16(_ v: Int) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)]
    }

    static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    /// Band time (u32 LE seconds since 1990) at `o` -> Unix milliseconds.
    public static func bandTime(_ b: [UInt8], _ o: Int = 0) -> Int64 {
        (Int64(u32(b, o)) + epoch1990) * 1000
    }

    // MARK: Phone -> band

    public static let hostCapabilityRequest: [UInt8] = [UInt8(Command.hostCapability)]  // 0x34

    /// REQUEST_DATA with the plugin's 25-byte DeviceInfo. A zero cursor asks for a full exchange.
    public static func requestData(sequence: Int, now: Date) -> [UInt8] {
        precondition((1...0xffff).contains(sequence), "bad sequence")
        let seconds = Int64(now.timeIntervalSince1970.rounded(.down)) - epoch1990
        let end = UInt32(max(0, min(seconds, Int64(UInt32.max))))
        var out: [UInt8] = [UInt8(Command.requestData), seqParam] + le16(sequence)
        out += [5, 25, 1, 0, 2, 0, 0, 3, 4, 51]
        out += [4] + le32(0)
        out += [5] + le32(0)
        out += [6] + le32(end)
        out += [7, 1]
        return out
    }

    /// The E0 sequence number carried by a health message.
    public static func sequenceOf(_ m: [UInt8]) -> Int? {
        guard let h = SAMessage.parseHeader(m) else { return nil }
        let off: Int
        if h.id == Command.pedometerBackSync {
            off = 1
        } else if h.id == Command.syncData || h.format == 1 {
            off = 2
        } else {
            off = 1
        }
        guard m.count > off, m[off] == seqParam else { return nil }
        return u16(m, off + 1)
    }

    public static func isRequestDataSuccess(_ m: [UInt8], expectedSequence: Int) -> Bool {
        m.count >= 8 && m[0] == 0x43 && sequenceOf(m) == expectedSequence &&
            m[4] == 4 && m[5] == 2 && m[6] == 1 && m[7] == 1
    }

    static func parseGmRequest(_ m: [UInt8]) -> (seq: Int, proto: Int)? {
        guard let h = SAMessage.parseHeader(m), h.id == Command.gmRequestCapability, h.format == 1,
              m.count >= 2 else { return nil }
        var seq: Int?
        var proto: Int?
        var i = 2
        for _ in 0..<Int(m[1]) {
            if i >= m.count { break }
            let pid = m[i]
            i += 1
            if pid == seqParam || pid == protoParam {
                let v = u16(m, i)
                i += 2
                if pid == seqParam { seq = v } else { proto = v }
            } else if pid == 0xd0 || pid == 0xd1 {
                i += 1
            } else if pid == 0xd2 || pid == 0xd3 {
                i += 4
            } else {
                break  // unknown parameter: its width is unknown, stop rather than desynchronise
            }
        }
        guard let s = seq, let p = proto else { return nil }
        return (s, p)
    }

    static func gmCapabilityResponse(seq: Int, proto: Int) -> [UInt8] {
        var out: [UInt8] = [header(1, 1, Command.gmRequestCapability), 6]
        out += [0xd0, 2]  // Samsung Health installed
        out += [0xd1, 0]  // success
        out += [0xd2] + le32(shealthVersion)
        out += [0xd3] + le32(fit3MinVersion)
        out += [seqParam] + le16(seq)
        out += [protoParam] + le16(proto)
        return out
    }

    static func capabilitySequence(_ m: [UInt8]) -> Int? {
        if m.count >= 5 && m[2] == seqParam { return u16(m, 3) }
        var i = 2
        while i < m.count - 2 {
            if m[i] == seqParam { return u16(m, i + 1) }
            i += 1
        }
        return nil
    }

    /// Capability strings generated by Samsung Health 7.0.6.011 (protocol 4.51), in the plugin's order.
    static let capabilityStrings: [(UInt8, String)] = [
        (0xc0, "com.samsung.android.app.shealth.RESPONSE_CAPABILITY"),
        (0xc1, "shealth"),
        (0xc2, "wearable"),
        (0xae, #"{"pedometer":4}"#),
        (0xaf, #"{"wearable_messaging":true,"compression":true,"wm_chunk_size":10000,"sync_duration":30,"blob_compression":true}"#),
        (0xb1, #"{"common_sync":"com.samsung.android.app.shealth.wearable.syncmanager"}"#),
        (0xb3, #"{"pedometer_sync":{"support_wearable_all_step":true},"goal_support":{"pedometer":1,"floor":1,"water":0},"daily_activity":{"support":false},"dashboard_config_sync":{"version":1000,"is_support":true}}"#),
        (0xac, #"{"os":"android","os_version":"16","country_iso":"","one_ui_version":-1}"#),
        (0xc3, #"{"message_version":5.18,"message_support":true,"message_compression":true,"message_compression_format":"gzip","message_size":10000}"#),
        (0xad, #"{"support":false,"target_list":"settings.band.manage_exercises"}"#),
    ]

    static func wearableCapabilityResponse(seq: Int) -> [UInt8] {
        var params: [[UInt8]] = [
            [seqParam] + le16(seq),
            [0xa1, 4, 0x51],
            [0xa2] + le32(shealthVersion),
        ]
        for (pid, text) in capabilityStrings {
            let raw = Array(text.utf8)
            params.append([pid, UInt8(truncatingIfNeeded: raw.count)] + raw)
        }
        return [header(1, 1, Command.wearableRequestCapability), UInt8(params.count)] + params.flatMap { $0 }
    }

    static let success: [UInt8] = [0x04, 0x02, 0x01, 0x01]

    /// 42 02 E0 <seq LE> 04 02 01 01: acknowledges exactly the batch received.
    static func syncDataSuccess(_ m: [UInt8]) -> [UInt8]? {
        guard m.count >= 5, m[2] == seqParam else { return nil }
        return [0x42, 0x02, seqParam, m[3], m[4]] + success
    }

    /// 43 E0 <seq LE> 04 02 01 01: "the phone has no records for you".
    static func requestDataSuccess(_ m: [UInt8]) -> [UInt8]? {
        guard m.count >= 4, m[1] == seqParam else { return nil }
        return [0x43, seqParam, m[2], m[3]] + success
    }

    public enum Event: Equatable {
        case invalid
        case gmCapability
        case wearableCapability
        case capability
        case checkStatus
        case syncData
        case requestData
        case wearableMessage
        case other(Int)
    }

    public struct Reply {
        public let event: Event
        public let reply: [UInt8]?
    }

    /// Classifies a band health message and builds the answer the band expects, if any.
    public static func replyFor(_ m: [UInt8]) -> Reply {
        guard let h = SAMessage.parseHeader(m) else { return Reply(event: .invalid, reply: nil) }
        let request = h.type == 0
        switch h.id {
        case Command.gmRequestCapability:
            if request, let gm = parseGmRequest(m) {
                return Reply(event: .gmCapability, reply: gmCapabilityResponse(seq: gm.seq, proto: gm.proto))
            }
            return Reply(event: .capability, reply: nil)
        case Command.wearableRequestCapability:
            if request, let seq = capabilitySequence(m) {
                return Reply(event: .wearableCapability, reply: wearableCapabilityResponse(seq: seq))
            }
            return Reply(event: .capability, reply: nil)
        case Command.gmCapabilityNoti, Command.mobileRequestCapability, Command.hostCapability:
            return Reply(event: .capability, reply: nil)
        case Command.checkStatus:
            return Reply(event: .checkStatus, reply: request ? [header(0, 1, Command.checkStatus)] : nil)
        case Command.syncData:
            return Reply(event: .syncData, reply: request ? syncDataSuccess(m) : nil)
        case Command.requestData:
            return Reply(event: .requestData, reply: request ? requestDataSuccess(m) : nil)
        case Command.wearableMessage:
            return Reply(event: .wearableMessage, reply: request ? [header(0, 1, Command.wearableMessage)] : nil)
        default:
            return Reply(event: .other(h.id), reply: nil)
        }
    }

    /// Short label for the log.
    public static func describe(_ m: [UInt8]) -> String? {
        guard let h = SAMessage.parseHeader(m) else { return nil }
        let names: [Int: String] = [
            1: "CHECK_STATUS", 2: "SYNC_DATA", 3: "REQUEST_DATA", 4: "WEARABLE_MSG", 7: "PEDOMETER_BACK_SYNC",
            32: "WEARABLE_CAPABILITY", 33: "MOBILE_CAPABILITY", 34: "GM_CAPABILITY", 35: "GM_CAPABILITY_NOTI",
            52: "HOST_CAPABILITY", 62: "CHUNK_ACK", 63: "CHUNK",
        ]
        let name = names[h.id] ?? "id \(h.id)"
        let type = h.id == Command.syncData && m.count > 5 ? " type \(m[5])" : ""
        return "\(name) \(h.type == 1 ? "response" : "request")\(type)"
    }

    // MARK: Records

    static func isSync(_ m: [UInt8], _ type: Int) -> Bool {
        m.count >= 6 && m[0] == 0x82 && m[2] == seqParam && Int(m[5]) == type
    }

    /// Type 7: one-minute step intervals, a "more" byte then 12 fixed fields each.
    public static func parseStepBins(_ m: [UInt8]) -> [StepBin]? {
        guard m.count >= 8, isSync(m, DataType.steps) else { return nil }
        let order: [UInt8] = [5, 1, 2, 3, 16, 17, 18, 19, 20, 21, 22, 23]
        var at = [Int](repeating: 0, count: 24)  // field id -> offset of its value
        var out: [StepBin] = []
        var i = 6
        for _ in 0..<maxRecords {
            if i >= m.count { return out.isEmpty ? nil : out }
            let more = m[i]
            i += 1
            guard more == 0 || more == 1 else { return nil }
            for fid in order {
                let width = fid == 23 ? 1 : 4
                guard i < m.count, m[i] == fid, i + 1 + width <= m.count else { return nil }
                at[Int(fid)] = i + 1
                i += 1 + width
            }
            let start = bandTime(m, at[1])
            let count = i32(m, at[16])
            let distance = f32(m, at[17])
            let calories = f32(m, at[19])
            let run = i32(m, at[20])
            let walk = i32(m, at[21])
            let duration = i32(m, at[22])
            guard count >= 0, count <= 100_000, walk >= 0, walk <= count, run >= 0, run <= count,
                  distance.isFinite, distance >= 0, distance <= 100_000,
                  calories.isFinite, calories >= 0, calories <= 10_000,
                  duration >= 0, duration <= 86_400_000 else { return nil }
            out.append(StepBin(start: start, count: count, walk: walk, run: run,
                               distance: Double(distance), calories: Double(calories), duration: duration))
            if more == 0 { return out }
        }
        return nil
    }

    /// Field widths: > 0 fixed, -1 a blob with a 4-byte length, 0 unknown (reject the record).
    static func fieldWidth(_ type: Int, _ fid: UInt8) -> Int {
        switch fid {
        case 1, 2, 3, 5, 151, 153: return 4
        default: break
        }
        switch type {
        case DataType.heartRate:
            switch fid {
            case 32, 33, 34, 35: return 1
            case 36: return -1
            case 37: return 2
            default: return 0
            }
        case DataType.stress:
            switch fid {
            case 96, 102, 103: return 1
            case 97: return 4
            case 98: return -1
            default: return 0
            }
        case DataType.spo2:
            switch fid {
            case 117: return 16
            case 169, 170, 171, 172: return 1
            case 173: return 2
            case 174: return 4
            case 175: return -1
            default: return 0
            }
        case DataType.sleep:
            if (28...37).contains(fid) { return 2 }
            switch fid {
            case 40, 80: return 4
            case 81, 83, 86: return 1
            case 82, 117: return 16
            default: return 0
            }
        default:
            return 0
        }
    }

    /// Value, minimum and maximum field ids per type.
    static func valueFields(_ type: Int) -> (UInt8, UInt8, UInt8)? {
        switch type {
        case DataType.heartRate: return (32, 33, 34)
        case DataType.stress: return (96, 102, 103)
        case DataType.spo2: return (169, 171, 172)
        default: return nil
        }
    }

    /// Types 10 (heart rate), 16 (sleep), 19 (stress), 112 (SpO2): length-prefixed records.
    public static func parseVitals(_ m: [UInt8]) -> [VitalRecord]? {
        guard m.count >= 12, m[0] == 0x82, m[2] == seqParam else { return nil }
        let type = Int(m[5])
        guard [DataType.heartRate, DataType.sleep, DataType.stress, DataType.spo2].contains(type) else { return nil }
        var off = 6
        var out: [VitalRecord] = []
        for _ in 0..<maxRecords {
            guard off + 5 <= m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            let length = i32(m, off)
            off += 4
            guard length > 0, length <= 65_536, off + length <= m.count else { return nil }
            var fields: [UInt8: [UInt8]] = [:]
            var p = off
            let end = off + length
            while p < end {
                let fid = m[p]
                p += 1
                let width = fieldWidth(type, fid)
                if width == 0 { return nil }
                if width < 0 {
                    guard p + 4 <= end else { return nil }
                    let blob = i32(m, p)
                    p += 4
                    guard blob >= 0, blob <= 65_536, p + blob <= end else { return nil }
                    p += blob
                } else {
                    guard p + width <= end else { return nil }
                    fields[fid] = Array(m[p..<(p + width)])
                    p += width
                }
            }
            let ids = valueFields(type)
            let byte: (UInt8?) -> Int? = { fid in
                guard let fid, let value = fields[fid]?.first else { return nil }
                return Int(value)
            }
            out.append(VitalRecord(
                type: type,
                start: fields[1].map { bandTime($0) },
                end: fields[2].map { bandTime($0) },
                value: byte(ids?.0), min: byte(ids?.1), max: byte(ids?.2),
                score: type == DataType.sleep ? byte(83) : nil,
                uuid: fields[117].map { $0.hex }))
            off = end
            if more == 0 { return out }
        }
        return nil
    }

    /// Type 17: sleep stages, eight fixed fields each, no length prefix.
    public static func parseSleepStages(_ m: [UInt8]) -> [SleepStageRecord]? {
        guard m.count >= 6, isSync(m, DataType.sleepStage) else { return nil }
        let widths: [UInt8: Int] = [1: 4, 2: 4, 3: 4, 5: 4, 82: 4, 151: 4, 153: 4, 85: 16]
        var off = 6
        var out: [SleepStageRecord] = []
        for _ in 0..<10_000 {
            guard off < m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            var fields: [UInt8: [UInt8]] = [:]
            for _ in 0..<8 {
                guard off < m.count else { return nil }
                let fid = m[off]
                off += 1
                guard let width = widths[fid], fields[fid] == nil, off + width <= m.count else { return nil }
                fields[fid] = Array(m[off..<(off + width)])
                off += width
            }
            guard let start = fields[1], let end = fields[2], let kind = fields[82], let id = fields[85] else {
                return nil
            }
            out.append(SleepStageRecord(sleepId: id.hex, start: bandTime(start), end: bandTime(end),
                                        kind: i32(kind, 0)))
            if more == 0 { return out }
        }
        return nil
    }

    /// Type 139: a night's minute-by-minute sleep sensor data, one record per night, sent once after
    /// the night's type 16 record. Samsung Health turns it into sleep stages with its own method, which
    /// isn't public, so Tether keeps the record as it came instead of losing it.
    /// Fields seen on a real Fit3 (firmware AZE2): 117 uuid (16 bytes), 5 time, 151, 153, 83 the uuid of
    /// the type 16 night it belongs to (16 bytes), 173 the data (4-byte length, about 42 bytes a minute).
    /// nil when the layout differs.
    public static func parseSleepDetail(_ m: [UInt8]) -> [SleepDetailInfo]? {
        guard m.count >= 12, isSync(m, DataType.sleepDetail) else { return nil }
        var off = 6
        var out: [SleepDetailInfo] = []
        for _ in 0..<64 {
            guard off + 5 <= m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            let length = i32(m, off)
            off += 4
            guard length > 0, length <= LargeDataReceiver.maxBytes, off + length <= m.count else { return nil }
            let end = off + length
            var uuid: String?
            var sleepId: String?
            var at: Int64?
            var p = off
            while p < end {
                let fid = m[p]
                p += 1
                switch fid {
                case 117, 83:
                    guard p + 16 <= end else { return nil }
                    let id = Array(m[p..<(p + 16)]).hex
                    if fid == 117 { uuid = id } else { sleepId = id }
                    p += 16
                case 1, 2, 3, 5, 151, 153:
                    guard p + 4 <= end else { return nil }
                    if fid == 5 { at = bandTime(m, p) }
                    p += 4
                case 173:
                    guard p + 4 <= end else { return nil }
                    let blob = i32(m, p)
                    p += 4
                    guard blob >= 0, p + blob <= end else { return nil }
                    p += blob
                default:
                    return nil  // unknown field: its width is unknown
                }
            }
            out.append(SleepDetailInfo(uuid: uuid, sleepId: sleepId, at: at, bytes: length))
            off = end
            if more == 0 { return out }
        }
        return nil
    }
}

/// What Tether reads from a type 139 record; the record itself is kept byte for byte.
public struct SleepDetailInfo: Equatable {
    public let uuid: String?
    /// The uuid of the type 16 night it belongs to.
    public let sleepId: String?
    /// Unix ms.
    public let at: Int64?
    public let bytes: Int

    public init(uuid: String?, sleepId: String?, at: Int64?, bytes: Int) {
        self.uuid = uuid
        self.sleepId = sleepId
        self.at = at
        self.bytes = bytes
    }
}

/// One minute of steps.
public struct StepBin: Equatable {
    public let start: Int64        // Unix ms
    public let count: Int
    public let walk: Int
    public let run: Int
    public let distance: Double    // metres
    public let calories: Double    // kcal
    public let duration: Int       // active ms

    public init(start: Int64, count: Int, walk: Int, run: Int, distance: Double, calories: Double, duration: Int) {
        self.start = start
        self.count = count
        self.walk = walk
        self.run = run
        self.distance = distance
        self.calories = calories
        self.duration = duration
    }
}

/// A heart rate, stress, SpO2 or sleep record.
public struct VitalRecord: Equatable {
    public let type: Int
    public let start: Int64?
    public let end: Int64?
    public let value: Int?
    public let min: Int?
    public let max: Int?
    public let score: Int?
    public let uuid: String?

    /// When it was measured: the end of the interval, or its start.
    public var at: Int64? { end ?? start }

    public init(type: Int, start: Int64?, end: Int64?, value: Int?, min: Int? = nil, max: Int? = nil,
                score: Int? = nil, uuid: String? = nil) {
        self.type = type
        self.start = start
        self.end = end
        self.value = value
        self.min = min
        self.max = max
        self.score = score
        self.uuid = uuid
    }
}

public struct SleepStageRecord: Equatable {
    public let sleepId: String
    public let start: Int64
    public let end: Int64
    public let kind: Int

    public init(sleepId: String, start: Int64, end: Int64, kind: Int) {
        self.sleepId = sleepId
        self.start = start
        self.end = end
        self.kind = kind
    }
}

/// Large batches arrive as 3F chunks: 3F <flag 0 first / 1 middle / 2 last> <n LE32> <data>.
/// A complete batch is acknowledged with 3E 09 <count LE32>; 3E 08 refuses it.
/// A band that has not synced for weeks sends its whole backlog as one transfer: a real Fit3
/// with a month of steps sent 270 chunks (~260 KB). Fit3-App stops at 256 chunks; allow far more.
public final class LargeDataReceiver {
    public static let maxChunks = 16_384
    public static let maxBytes = 8 * 1024 * 1024

    public struct Result {
        /// The complete batch, once the last chunk arrived.
        public let payload: [UInt8]?
        /// 3E acknowledgement to send, if any.
        public let reply: [UInt8]?
        public let chunks: Int
        public let bytes: Int
    }

    private var data: [UInt8] = []
    /// Number of the next chunk expected; 0 when no transfer is running.
    public private(set) var next = 0

    public init() {}

    public func reset() {
        data = []
        next = 0
    }

    public static func ack(count: Int, accepted: Bool) -> [UInt8] {
        [HealthCodec.largeDataAck, accepted ? 0x09 : 0x08] + HealthCodec.le32(UInt32(truncatingIfNeeded: count))
    }

    /// nil when `m` is not a chunk.
    public func accept(_ m: [UInt8]) -> Result? {
        guard let first = m.first, Int(first & 0x3f) == HealthCodec.largeDataChunk else { return nil }
        guard m.count >= 6 else {
            reset()
            return Result(payload: nil, reply: Self.ack(count: 0, accepted: false), chunks: 0, bytes: 0)
        }
        let flag = Int(m[1] & 0x03)
        let number = Int(HealthCodec.u32(m, 2))
        if flag == 0 && number == 0 { reset() }
        if flag > 2 || (flag == 0) != (number == 0) || number != next ||
            next >= Self.maxChunks || data.count + m.count - 6 > Self.maxBytes {
            reset()
            return Result(payload: nil, reply: Self.ack(count: number, accepted: false), chunks: 0, bytes: 0)
        }
        data.append(contentsOf: m[6...])
        next += 1
        guard flag == 2 else {
            return Result(payload: nil, reply: nil, chunks: next, bytes: data.count)
        }
        let payload = data
        let count = next
        reset()
        return Result(payload: payload, reply: Self.ack(count: count, accepted: true), chunks: count,
                      bytes: payload.count)
    }
}
