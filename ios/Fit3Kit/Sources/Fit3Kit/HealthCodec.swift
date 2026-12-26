// Tether for iPhone. Health (SAP service 10): a line-by-line port of the js/protocol/health.js of Tether's
// former web app (in the git history), which was checked against a real Galaxy Fit3 (firmware R390XXU0AZE2).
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
        /// Floors climbed. A real Fit3 sends one param per climb, over a hundred in one message.
        public static let floors = 141
        /// A workout recorded on the band: its summary, then a sample about every 10 seconds of moving.
        public static let exercise = 128
        /// The weather during a workout, sent right after it. Tether skips it.
        public static let exerciseWeather = 131

        /// The kinds whose batches stay on the band when they can't be read. Floors aren't among them:
        /// the band's floors batches were always confirmed, and that stays as it was.
        public static func name(_ type: Int) -> String? {
            switch type {
            case steps: return "steps"
            case heartRate: return "heart rate"
            case sleep: return "sleep"
            case sleepStage: return "sleep stage"
            case stress: return "stress"
            case spo2: return "blood oxygen"
            case sleepDetail: return "sleep detail"
            case exercise: return "workout"
            default: return nil
            }
        }

        /// A name for the log, for any type.
        public static func label(_ type: Int) -> String {
            name(type) ?? (type == floors ? "floors" : type == exerciseWeather ? "workout weather" : "type \(type)")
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
    /// The DeviceInfo param that closes a SYNC_DATA message: 05 <length> <bytes>.
    static let deviceInfoParam = 5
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

    /// REQUEST_DATA with the plugin's 25-byte DeviceInfo. Its two cursors (fields 4 and 5) say what the phone
    /// already has. Zero asks for a full exchange: everything the band keeps, its last 28 days, about 450 KB
    /// and 45 seconds on a real band. A time asks only for what came after it. The band's own REQUEST_DATA
    /// carries its cursors the same way, set to the moment it last had everything.
    public static func requestData(sequence: Int, now: Date, since: Date? = nil) -> [UInt8] {
        precondition((1...0xffff).contains(sequence), "bad sequence")
        let end = bandSeconds(now)
        let cursor = since.map { min(bandSeconds($0), end) } ?? 0
        var out: [UInt8] = [UInt8(Command.requestData), seqParam] + le16(sequence)
        out += [5, 25, 1, 0, 2, 0, 0, 3, 4, 51]
        out += [4] + le32(cursor)
        out += [5] + le32(cursor)
        out += [6] + le32(end)
        out += [7, 1]
        return out
    }

    /// Band time for a moment: seconds since 1990, kept inside what 32 bits hold.
    static func bandSeconds(_ date: Date) -> UInt32 {
        let seconds = Int64(date.timeIntervalSince1970.rounded(.down)) - epoch1990
        return UInt32(max(0, min(seconds, Int64(UInt32.max))))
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
        let type = h.id == Command.syncData && m.count > 5 && m[2] == seqParam ? " type \(m[5])" : ""
        return "\(name) \(h.type == 1 ? "response" : "request")\(type)"
    }

    /// How many bytes of a message come before what the band measured, for the log. A batch: up to the type of its
    /// data. The answer to one: up to its yes or no. A chunk: its kind and number, and in a transfer's first chunk also
    /// the start of the batch. Nil for a message without readings: a question, a capability, the answer to a chunk.
    /// Tether doesn't know what any other message holds, so of those only the first two bytes. The first 12 bytes of
    /// the message and whether more follow decide.
    static func lengthBeforeReadings(_ m: [UInt8]) -> Int? {
        guard let h = SAMessage.parseHeader(m) else { return nil }
        switch h.id {
        case Command.syncData:
            guard m.count > 2, m[2] == seqParam else { return 2 }
            let answer = h.type == SAMessage.typeResponse && m.count >= 9 && Array(m[5..<8]) == [4, 2, 1]
            return answer ? 9 : 6
        case largeDataChunk:
            let startsBatch = m.count > 8 && u32(m, 2) == 0 && Int(m[6] & 0x3f) == Command.syncData && m[8] == seqParam
            return startsBatch ? 12 : 6
        case Command.checkStatus, Command.requestData, Command.wearableRequestCapability,
             Command.mobileRequestCapability, Command.gmRequestCapability, Command.gmCapabilityNoti,
             Command.hostCapability, Int(largeDataAck):
            return nil
        default:
            return 2
        }
    }

    // MARK: Records

    static func isSync(_ m: [UInt8], _ type: Int) -> Bool {
        m.count >= 6 && m[0] == 0x82 && m[2] == seqParam && Int(m[5]) == type
    }

    /// Type 7: one-minute step intervals, a "more" byte then 12 fixed fields each.
    public static func parseStepBins(_ m: [UInt8]) -> [StepBin]? {
        guard m.count >= 8, isSync(m, DataType.steps) else { return nil }
        return stepRecords(m, from: 6)?.records
    }

    /// The step records of one type 7 param that starts at `offset`, and where the param ends.
    static func stepRecords(_ m: [UInt8], from offset: Int) -> (records: [StepBin], end: Int)? {
        let order: [UInt8] = [5, 1, 2, 3, 16, 17, 18, 19, 20, 21, 22, 23]
        var at = [Int](repeating: 0, count: 24)  // field id -> offset of its value
        var out: [StepBin] = []
        var i = offset
        for _ in 0..<maxRecords {
            if i >= m.count { return out.isEmpty ? nil : (out, i) }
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
            if more == 0 { return (out, i) }
        }
        return nil
    }

    /// Field widths: > 0 fixed, -1 a blob with a 4-byte length, 0 unknown (the record's later fields
    /// can't be found).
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

    static let vitalTypes: Set<Int> = [DataType.heartRate, DataType.sleep, DataType.stress, DataType.spo2]

    /// Types 10 (heart rate), 16 (sleep), 19 (stress), 112 (SpO2): length-prefixed records.
    public static func parseVitals(_ m: [UInt8]) -> [VitalRecord]? {
        guard m.count >= 12, m[0] == 0x82, m[2] == seqParam else { return nil }
        let type = Int(m[5])
        guard vitalTypes.contains(type) else { return nil }
        return vitalRecords(m, type: type, from: 6)?.records
    }

    /// The records of one vital param that starts at `offset`, where the param ends, and the fields that
    /// cut a record short. Every record carries its length, so a field Tether doesn't know (or one that
    /// runs past its record) only ends that record: the fields before it are kept and the next record is
    /// read as usual. One such field used to make the whole batch unreadable; it then stayed on the band,
    /// which sent it again and again and held back everything after it, a new night's sleep included.
    static func vitalRecords(_ m: [UInt8], type: Int, from offset: Int)
        -> (records: [VitalRecord], end: Int, unknown: [UInt8])? {
        var off = offset
        var out: [VitalRecord] = []
        var unknown: [UInt8] = []
        for _ in 0..<maxRecords {
            guard off + 5 <= m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            let length = i32(m, off)
            off += 4
            guard length > 0, length <= 65_536, off + length <= m.count else { return nil }
            var fields: [UInt8: [UInt8]] = [:]
            var minuteBlob: Range<Int>?
            var p = off
            let end = off + length
            fieldLoop: while p < end {
                let fid = m[p]
                p += 1
                let width = fieldWidth(type, fid)
                if width < 0 {
                    let blob = p + 4 <= end ? i32(m, p) : -1
                    guard blob >= 0, blob <= 65_536, p + 4 + blob <= end else {
                        unknown.append(fid)
                        break fieldLoop
                    }
                    p += 4
                    if type == DataType.heartRate && fid == 36 { minuteBlob = p..<(p + blob) }
                    p += blob
                } else {
                    guard width > 0, p + width <= end else {
                        unknown.append(fid)
                        break fieldLoop
                    }
                    fields[fid] = Array(m[p..<(p + width)])
                    p += width
                }
            }
            let ids = valueFields(type)
            let byte: (UInt8?) -> Int? = { fid in
                guard let fid, let value = fields[fid]?.first else { return nil }
                return Int(value)
            }
            let start = fields[1].map { bandTime($0) }
            let stop = fields[2].map { bandTime($0) }
            var minutes: [HeartMinute] = []
            if let minuteBlob, let start { minutes = heartMinutes(m, minuteBlob, start: start, end: stop) }
            out.append(VitalRecord(
                type: type,
                start: start,
                end: stop,
                value: byte(ids?.0), min: byte(ids?.1), max: byte(ids?.2),
                score: type == DataType.sleep ? byte(83) : nil,
                uuid: fields[117].map { $0.hex },
                minutes: minutes))
            off = end
            if more == 0 { return (out, off, unknown) }
        }
        return nil
    }

    /// Field 36 of an hourly heart-rate record: 4-byte entries of minute (0-59, counted from the record's
    /// start), average, lowest and highest bpm. Checked on a real Fit3 (firmware AZE2) against every
    /// hourly record in two captures: the minutes never go back, lowest <= average <= highest, all within
    /// 25-250, and the record's own lowest, highest and value match its entries. The band sometimes sends
    /// two entries for one minute; they become one. Anything unexpected and the minutes are left out (the
    /// record itself still counts, as before).
    static func heartMinutes(_ m: [UInt8], _ range: Range<Int>, start: Int64, end: Int64?) -> [HeartMinute] {
        guard !range.isEmpty, range.count % 4 == 0, range.lowerBound >= 0, range.upperBound <= m.count else {
            return []
        }
        var minutes: [Int] = []
        var sums: [Int] = []
        var counts: [Int] = []
        var lows: [Int] = []
        var highs: [Int] = []
        var i = range.lowerBound
        while i + 4 <= range.upperBound {
            let minute = Int(m[i]), average = Int(m[i + 1]), low = Int(m[i + 2]), high = Int(m[i + 3])
            guard minute <= 59, minute >= (minutes.last ?? 0), low >= 25, high <= 250, low <= average,
                  average <= high else { return [] }
            if minute == minutes.last, let last = minutes.indices.last {
                sums[last] += average
                counts[last] += 1
                lows[last] = Swift.min(lows[last], low)
                highs[last] = Swift.max(highs[last], high)
            } else {
                minutes.append(minute)
                sums.append(average)
                counts.append(1)
                lows.append(low)
                highs.append(high)
            }
            i += 4
        }
        if let end, let last = minutes.last, start + Int64(last) * 60_000 > end { return [] }
        return minutes.indices.map { k in
            HeartMinute(at: start + Int64(minutes[k]) * 60_000,
                        average: Int((Double(sums[k]) / Double(counts[k])).rounded()),
                        min: lows[k], max: highs[k])
        }
    }

    /// Type 17: sleep stages, eight fixed fields each, no length prefix.
    public static func parseSleepStages(_ m: [UInt8]) -> [SleepStageRecord]? {
        guard m.count >= 6, isSync(m, DataType.sleepStage) else { return nil }
        return stageRecords(m, from: 6)?.records
    }

    /// The records of one type 17 param that starts at `offset`, and where the param ends.
    static func stageRecords(_ m: [UInt8], from offset: Int) -> (records: [SleepStageRecord], end: Int)? {
        let widths: [UInt8: Int] = [1: 4, 2: 4, 3: 4, 5: 4, 82: 4, 151: 4, 153: 4, 85: 16]
        var off = offset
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
            if more == 0 { return (out, off) }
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
        return detailRecords(m, from: 6)?.records
    }

    /// The records of one type 139 param that starts at `offset`, and where the param ends.
    static func detailRecords(_ m: [UInt8], from offset: Int)
        -> (records: [SleepDetailInfo], data: [Range<Int>?], end: Int)? {
        var off = offset
        var out: [SleepDetailInfo] = []
        var ranges: [Range<Int>?] = []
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
            var data: Range<Int>?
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
                    data = p..<(p + blob)
                    p += blob
                default:
                    return nil  // unknown field: its width is unknown
                }
            }
            out.append(SleepDetailInfo(uuid: uuid, sleepId: sleepId, at: at, bytes: length))
            ranges.append(data)
            off = end
            if more == 0 { return (out, ranges, off) }
        }
        return nil
    }

    /// Type 141: floors climbed. No length prefix; each record has seven fixed fields in this order:
    /// 117 uuid (16 bytes), 1 time, 5 time, 2 time, 3 UTC offset (ms), 16 floors (float), 17 a blob
    /// (4-byte length) that repeats the floors and the time as one float + u32 pair. Checked against all
    /// 818 floors records in two captures from a real Fit3 (firmware AZE2): the same order every time,
    /// the three times equal, whole floors, and an 8-byte blob equal to fields 16 and 1.
    public static func parseFloors(_ m: [UInt8]) -> [FloorRecord]? {
        guard m.count >= 6, isSync(m, DataType.floors) else { return nil }
        return floorRecords(m, from: 6)?.records
    }

    /// The records of one type 141 param that starts at `offset`, and where the param ends.
    static func floorRecords(_ m: [UInt8], from offset: Int) -> (records: [FloorRecord], end: Int)? {
        var off = offset
        var out: [FloorRecord] = []
        for _ in 0..<10_000 {
            guard off < m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            guard off + 17 <= m.count, m[off] == 117 else { return nil }
            off += 17
            var at: Int64 = 0
            for fid: UInt8 in [1, 5, 2, 3, 16] {
                guard off + 5 <= m.count, m[off] == fid else { return nil }
                if fid == 1 { at = bandTime(m, off + 1) }
                off += 5
            }
            let floors = f32(m, off - 4)
            guard off + 5 <= m.count, m[off] == 17 else { return nil }
            let blob = i32(m, off + 1)
            off += 5
            guard blob >= 0, blob <= 65_536, off + blob <= m.count else { return nil }
            off += blob
            guard floors.isFinite, floors >= 0, floors <= 500 else { return nil }
            out.append(FloorRecord(at: at, floors: Double(floors)))
            if more == 0 { return (out, off) }
        }
        return nil
    }

    /// Type 128: workouts, length-prefixed records like the vitals. Fields seen on a real Fit3 (firmware AZE2),
    /// in this order: 117 uuid (16 bytes); 5, 1 start, 2 end, 151, 153, 3 UTC offset (ms); 17 (a float, not
    /// known yet), 18 active time (ms), 19 distance (m, float), 20 the kind of workout, 22 a count and 23 what it
    /// counts (30001: strides), 26 and 27 the highest and average speed (m/s, floats), 28 to 42 (34 and 35 the
    /// highest and average cadence, 36 and 37 the highest and lowest heart rate, floats), 52 to 57, 59, 60 and
    /// 65, all 4 bytes; 67 (10 bytes); 46 the samples and 63 their active times, each with a 4-byte length.
    /// A field Tether doesn't know ends that record: what came before it is kept, the record counts as cut
    /// short, and the next record is read as usual.
    static func exerciseRecords(_ m: [UInt8], from offset: Int)
        -> (records: [Workout], cut: Int, end: Int, unknown: [UInt8])? {
        var off = offset
        var out: [Workout] = []
        var cut = 0
        var unknown: [UInt8] = []
        for _ in 0..<1_000 {
            guard off + 5 <= m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            let length = i32(m, off)
            off += 4
            guard length > 0, length <= LargeDataReceiver.maxBytes, off + length <= m.count else { return nil }
            let end = off + length
            var fields: [UInt8: Int] = [:]  // field id -> where its value starts
            var blobs: [UInt8: Range<Int>] = [:]
            var complete = true
            var p = off
            while p < end {
                let fid = m[p]
                p += 1
                let width = exerciseWidth(fid)
                if width < 0 {
                    let size = p + 4 <= end ? i32(m, p) : -1
                    guard size >= 0, p + 4 + size <= end else {
                        unknown.append(fid)
                        complete = false
                        break
                    }
                    blobs[fid] = (p + 4)..<(p + 4 + size)
                    p += 4 + size
                } else {
                    guard width > 0, p + width <= end else {
                        unknown.append(fid)
                        complete = false
                        break
                    }
                    fields[fid] = p
                    p += width
                }
            }
            if let workout = workout(m, fields: fields, blobs: blobs, complete: complete) {
                out.append(workout)
                if !complete { cut += 1 }
            } else {
                cut += 1
            }
            off = end
            if more == 0 { return (out, cut, off, unknown) }
        }
        return nil
    }

    /// Field widths in a workout record: > 0 fixed, -1 a blob with a 4-byte length, 0 unknown.
    static func exerciseWidth(_ fid: UInt8) -> Int {
        switch fid {
        case 117: return 16
        case 67: return 10
        case 46, 63: return -1
        case 1, 2, 3, 5, 17, 18, 19, 20, 22, 23, 26, 27, 28...42, 52...57, 59, 60, 65, 151, 153: return 4
        default: return 0
        }
    }

    /// A workout from its fields (where each value starts) and blobs; nil without a start and an end. A value
    /// outside what a body can do is left out.
    static func workout(_ m: [UInt8], fields: [UInt8: Int], blobs: [UInt8: Range<Int>], complete: Bool) -> Workout? {
        guard let s = fields[1], let e = fields[2] else { return nil }
        let start = bandTime(m, s)
        func int(_ fid: UInt8, _ range: ClosedRange<Int>) -> Int? {
            guard let o = fields[fid] else { return nil }
            let value = i32(m, o)
            return range.contains(value) ? value : nil
        }
        func float(_ fid: UInt8, _ range: ClosedRange<Double>) -> Double? {
            guard let o = fields[fid] else { return nil }
            let value = Double(f32(m, o))
            return value.isFinite && range.contains(value) ? value : nil
        }
        func whole(_ value: Double?) -> Int? { value.map { Int($0.rounded()) } }
        let samples = workoutSamples(m, blobs[46], blobs[63], start: start)
        return Workout(
            id: fields[117].map { Array(m[$0..<($0 + 16)]).hex } ?? "at\(start)",
            kind: int(20, 0...Int(Int32.max)) ?? 0,
            start: start,
            end: bandTime(m, e),
            activeMs: int(18, 1...(7 * 86_400_000)),
            distance: float(19, 1...2_000_000),
            steps: int(23, 0...Int(Int32.max)) == 30_001 ? int(22, 1...2_000_000) : nil,
            maxSpeed: float(26, 0.01...100),
            meanSpeed: float(27, 0.01...100),
            maxCadence: whole(float(34, 1...400)),
            meanCadence: whole(float(35, 1...400)),
            maxHeart: whole(float(36, 25...250)),
            minHeart: whole(float(37, 25...250)),
            at: samples.at,
            heart: samples.heart,
            metres: samples.metres,
            complete: complete)
    }

    /// A workout with more samples has no curve. The band takes one about every 10 seconds of moving: this is 55 hours.
    static let maxSamples = 20_000

    /// A workout's samples (field 46, 28 bytes each: time, heart rate, cadence, two numbers, speed and the
    /// metres since the one before, the rates and metres as floats) and their active times (field 63, 17 bytes
    /// each: active ms, a count, the kilometre it's in, a byte and the sample's time). Returns the seconds moved
    /// by each sample, its heart rate (0 when none) and the metres covered by then. Without active times in
    /// step with the samples, the time between two samples counts up to 30 seconds.
    static func workoutSamples(_ m: [UInt8], _ samples: Range<Int>?, _ actives: Range<Int>?, start: Int64)
        -> (at: [Int], heart: [Int], metres: [Int]) {
        guard let samples, !samples.isEmpty, samples.count % 28 == 0, samples.upperBound <= m.count,
              samples.count / 28 <= maxSamples else { return ([], [], []) }
        let n = samples.count / 28
        var stamps: [Int64] = []
        var heart: [Int] = []
        var metres: [Int] = []
        var covered = 0.0
        for k in 0..<n {
            let o = samples.lowerBound + 28 * k
            stamps.append(bandTime(m, o))
            let bpm = Double(f32(m, o + 4))
            heart.append(bpm.isFinite && bpm >= 25 && bpm <= 250 ? Int(bpm.rounded()) : 0)
            let step = Double(f32(m, o + 24))
            if step.isFinite && step > 0 && step <= 1_000 { covered += step }
            metres.append(Int(covered.rounded()))
        }
        var at: [Int] = []
        if let actives, actives.count == 17 * n, actives.upperBound <= m.count {
            var last = 0
            for k in 0..<n {
                let ms = i32(m, actives.lowerBound + 17 * k)
                guard ms >= last, ms <= 7 * 86_400_000 else {
                    at = []
                    break
                }
                last = ms
                at.append((ms + 500) / 1000)
            }
        }
        if at.count != n {
            at = []
            var moved: Int64 = 0
            var previous = start
            for stamp in stamps {
                moved += min(max(0, stamp - previous), 30_000)
                previous = max(previous, stamp)
                at.append(Int((moved + 500) / 1000))
            }
        }
        return (at, heart, metres)
    }

    /// Records Tether skips, such as type 131, the weather during a workout: length-prefixed, like the vitals.
    /// Returns where the param ends.
    static func skipRecords(_ m: [UInt8], from offset: Int) -> Int? {
        var off = offset
        for _ in 0..<1_000 {
            guard off + 5 <= m.count else { return nil }
            let more = m[off]
            off += 1
            guard more == 0 || more == 1 else { return nil }
            let length = i32(m, off)
            off += 4
            guard length > 0, length <= 65_536, off + length <= m.count else { return nil }
            off += length
            if more == 0 { return off }
        }
        return nil
    }

    /// Everything Tether reads from one SYNC_DATA message. A message can carry several data params
    /// (floors come as one param per record), so every param is read, not only the first. Params carry
    /// no length, so the walk stops at the first one it can't read; what came before it still counts.
    public struct SyncData {
        public struct Param: Equatable {
            public let type: Int
            public let read: Bool
        }
        /// The data params in the order they came, without DeviceInfo, up to the first unreadable one.
        public var params: [Param] = []
        public var steps: [StepBin] = []
        public var vitals: [VitalRecord] = []
        public var stages: [SleepStageRecord] = []
        public var floors: [FloorRecord] = []
        /// Workouts (type 128), read in full or in part.
        public var workouts: [Workout] = []
        /// Workout records cut short by a field Tether doesn't know, or left out for having no times. The band
        /// sends each workout once, so such a batch is kept as it came.
        public var workoutsCut = 0
        public var sleepDetails: [SleepDetailInfo] = []
        /// Where each record's minute data (field 173) sits in the message, in step with `sleepDetails`.
        public var sleepDetailData: [Range<Int>?] = []
        /// True when the message had a type 139 param, read or not: the whole message is kept as it came.
        public var hasSleepDetail = false
        /// Fields that cut a heart rate, sleep, stress, blood oxygen or workout record short, for the log.
        public var unknownFields: [UnknownField] = []

        public struct UnknownField: Equatable {
            public let type: Int
            public let field: Int
        }

        public init() {}
    }

    public static func parseSyncData(_ m: [UInt8]) -> SyncData {
        var out = SyncData()
        guard m.count >= 5, m[0] == 0x82, m[2] == seqParam else { return out }
        let declared = Int(m[1]) - 1  // the count includes the E0 sequence
        var off = 5
        var seen = 0
        while seen < declared, off < m.count {
            seen += 1
            let type = Int(m[off])
            off += 1
            if type == deviceInfoParam {
                guard off < m.count else { break }
                off += 1 + Int(m[off])
                continue
            }
            var end: Int?
            switch type {
            case DataType.steps:
                if let r = stepRecords(m, from: off) { out.steps += r.records; end = r.end }
            case DataType.heartRate, DataType.sleep, DataType.stress, DataType.spo2:
                if let r = vitalRecords(m, type: type, from: off) {
                    out.vitals += r.records
                    out.unknownFields += r.unknown.map { SyncData.UnknownField(type: type, field: Int($0)) }
                    end = r.end
                }
            case DataType.sleepStage:
                if let r = stageRecords(m, from: off) { out.stages += r.records; end = r.end }
            case DataType.sleepDetail:
                out.hasSleepDetail = true
                if let r = detailRecords(m, from: off) {
                    out.sleepDetails += r.records
                    out.sleepDetailData += r.data
                    end = r.end
                }
            case DataType.floors:
                if let r = floorRecords(m, from: off) { out.floors += r.records; end = r.end }
            case DataType.exercise:
                if let r = exerciseRecords(m, from: off) {
                    out.workouts += r.records
                    out.workoutsCut += r.cut
                    out.unknownFields += r.unknown.map { SyncData.UnknownField(type: type, field: Int($0)) }
                    end = r.end
                }
            case DataType.exerciseWeather:
                end = skipRecords(m, from: off)
            default:
                break
            }
            out.params.append(SyncData.Param(type: type, read: end != nil))
            guard let end else { break }
            off = end
        }
        return out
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
    /// The minute-by-minute heart rate inside an hourly heart-rate record, oldest first; empty otherwise.
    public let minutes: [HeartMinute]

    /// When it was measured: the end of the interval, or its start.
    public var at: Int64? { end ?? start }

    public init(type: Int, start: Int64?, end: Int64?, value: Int?, min: Int? = nil, max: Int? = nil,
                score: Int? = nil, uuid: String? = nil, minutes: [HeartMinute] = []) {
        self.type = type
        self.start = start
        self.end = end
        self.value = value
        self.min = min
        self.max = max
        self.score = score
        self.uuid = uuid
        self.minutes = minutes
    }
}

/// One minute of heart rate from an hourly record: its average, lowest and highest bpm.
public struct HeartMinute: Equatable {
    /// Unix ms of the minute's start.
    public let at: Int64
    public let average: Int
    public let min: Int
    public let max: Int

    public init(at: Int64, average: Int, min: Int, max: Int) {
        self.at = at
        self.average = average
        self.min = min
        self.max = max
    }
}

/// Floors climbed at one moment (type 141).
public struct FloorRecord: Equatable {
    /// Unix ms.
    public let at: Int64
    public let floors: Double

    public init(at: Int64, floors: Double) {
        self.at = at
        self.floors = floors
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
        /// A chunk of a transfer that broke, let go without an answer (see `broken`).
        public var ignored = false
    }

    private var data: [UInt8] = []
    /// Number of the next chunk expected; 0 when no transfer is running.
    public private(set) var next = 0
    /// A transfer broke (a chunk went missing or came out of place) and was refused once: the rest of it is
    /// let go without answers until the band ends it or starts a new one. Refusing every chunk that followed
    /// (more than a hundred, once) left the band silent until the link dropped.
    public private(set) var broken = false
    /// Chunks let go since the transfer broke.
    public private(set) var letGo = 0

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
        if flag == 0 && number == 0 {
            reset()
            broken = false
        }
        if broken {
            letGo += 1
            if flag == 2 { broken = false }
            return Result(payload: nil, reply: nil, chunks: 0, bytes: 0, ignored: true)
        }
        if flag > 2 || (flag == 0) != (number == 0) || number != next ||
            next >= Self.maxChunks || data.count + m.count - 6 > Self.maxBytes {
            reset()
            // A last chunk out of place ends the transfer anyway; anything else leaves more of it to come.
            broken = flag != 2
            letGo = 0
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
