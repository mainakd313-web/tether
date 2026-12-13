// Tether for iPhone. A notification's app icon as the band takes it: the picture, the band's pixel
// formats, and the chunked transfer that carries a large icon answer. The formats port
// encodeNotificationIcon from Fit3BleClient.kt, and the sender ports Fit3NotificationIconSender.kt
// (with its tests), both from yuriyurin/Fit3-App (GPL-3.0-only), written against a real Galaxy Fit3.
// See NOTICE.md.
import Foundation

/// A square app icon: `size` x `size` pixels of 4 bytes (red, green, blue, alpha), rows top to bottom,
/// straight (not premultiplied) alpha.
public struct NotificationIcon: Equatable, Sendable {
    /// Pixels per side.
    public let size: Int
    /// size * size * 4 bytes.
    public let rgba: [UInt8]

    /// nil unless `size` is 1...256 and `rgba` holds exactly size * size * 4 bytes.
    public init?(size: Int, rgba: [UInt8]) {
        guard (1...256).contains(size), rgba.count == size * size * 4 else { return nil }
        self.size = size
        self.rgba = rgba
    }

    /// The same picture at another size. Each new pixel averages the old pixels it covers, weighted by
    /// how much of it they cover and by their alpha, so transparent edges don't turn dark. nil outside
    /// 1...256.
    public func resized(to newSize: Int) -> NotificationIcon? {
        guard (1...256).contains(newSize) else { return nil }
        if newSize == size { return self }
        let scale = Double(size) / Double(newSize)
        var out = [UInt8](repeating: 0, count: newSize * newSize * 4)
        for dy in 0..<newSize {
            let top = Double(dy) * scale, bottom = Double(dy + 1) * scale
            for dx in 0..<newSize {
                let left = Double(dx) * scale, right = Double(dx + 1) * scale
                var red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0, area = 0.0
                var sy = Int(top)
                while sy < size && Double(sy) < bottom {
                    let wy = min(bottom, Double(sy + 1)) - max(top, Double(sy))
                    var sx = Int(left)
                    while sx < size && Double(sx) < right {
                        let weight = wy * (min(right, Double(sx + 1)) - max(left, Double(sx)))
                        if weight > 0 {
                            let i = (sy * size + sx) * 4
                            let a = Double(rgba[i + 3]) * weight
                            red += Double(rgba[i]) * a
                            green += Double(rgba[i + 1]) * a
                            blue += Double(rgba[i + 2]) * a
                            alpha += a
                            area += weight
                        }
                        sx += 1
                    }
                    sy += 1
                }
                let o = (dy * newSize + dx) * 4
                if alpha > 0 {
                    out[o] = Self.byte(red / alpha)
                    out[o + 1] = Self.byte(green / alpha)
                    out[o + 2] = Self.byte(blue / alpha)
                }
                if area > 0 { out[o + 3] = Self.byte(alpha / area) }
            }
        }
        return NotificationIcon(size: newSize, rgba: out)
    }

    private static func byte(_ value: Double) -> UInt8 {
        UInt8(max(0, min(255, value.rounded())))
    }

    /// The pixels in one of the band's icon formats, as its capability reply names them:
    /// 1 = a 1-bit mask (alpha over 128), each row padded to whole bytes, high bit first;
    /// 2 = RGB565, low byte first; 3 = red, green, blue, 255 - alpha (the Fit3);
    /// 5 = a transparency byte (0 shown, 255 clear) then RGB565 high byte first.
    /// A fully transparent pixel counts as black, as Android reports it. nil for any other format.
    public func bandPixels(format: Int) -> [UInt8]? {
        switch format {
        case 1:
            let rowBytes = (size + 7) / 8
            var bits = [UInt8](repeating: 0, count: size * rowBytes)
            for y in 0..<size {
                for x in 0..<size where rgba[(y * size + x) * 4 + 3] > 128 {
                    bits[y * rowBytes + x / 8] |= UInt8(0x80 >> (x % 8))
                }
            }
            return bits
        case 2, 3, 5:
            var out: [UInt8] = []
            out.reserveCapacity(size * size * (format == 3 ? 4 : format == 5 ? 3 : 2))
            for p in 0..<(size * size) {
                let alpha = Int(rgba[p * 4 + 3])
                let shown = alpha > 0
                let red = shown ? Int(rgba[p * 4]) : 0
                let green = shown ? Int(rgba[p * 4 + 1]) : 0
                let blue = shown ? Int(rgba[p * 4 + 2]) : 0
                switch format {
                case 2:
                    let rgb565 = ((red & 0xf8) << 8) | ((green & 0xfc) << 3) | (blue >> 3)
                    out += [UInt8(rgb565 & 0xff), UInt8(rgb565 >> 8)]
                case 3:
                    out += [UInt8(red), UInt8(green), UInt8(blue), UInt8(255 - alpha)]
                default:
                    out += [alpha > 127 ? 0 : 0xff, UInt8((red & 0xf8) | (green >> 5)),
                            UInt8(((green << 3) & 0xe0) | (blue >> 3))]
                }
            }
            return out
        default:
            return nil
        }
    }
}

/// Large agent-7 messages, such as an icon answer over 980 bytes: neither SAP fragmentation nor the
/// health dialect. Samsung's OutgoingDataHandler sends `3F`, version << 3 | flag (0 first, 1 middle,
/// 2 last), the chunk number (LE32) and up to 974 bytes per packet. The band answers the whole transfer
/// once with `3E`, version << 3 | result, and 4 more bytes; a nonzero result means it kept it. One
/// transfer runs at a time and the rest wait (at most 32). A transfer that fails or isn't answered is
/// sent again with a new version, three tries in all.
public final class NotificationIconSender {
    public struct Batch: Equatable {
        public let key: String
        public let version: Int
        /// 0 for the first try, then 1 and 2.
        public let attempt: Int
        public let packets: [[UInt8]]
    }

    /// What to do next: send a batch, and which transfer just succeeded or finally failed.
    public struct Update: Equatable {
        public var batch: Batch?
        public var acceptedKey: String?
        public var failedKey: String?
        public init(batch: Batch? = nil, acceptedKey: String? = nil, failedKey: String? = nil) {
            self.batch = batch
            self.acceptedKey = acceptedKey
            self.failedKey = failedKey
        }
    }

    /// Largest packet, header included; anything up to this size goes as one plain message instead.
    public static let maxPacket = 980
    public static let maxWaiting = 32
    public static let maxAttempts = 3

    private struct Job {
        let key: String
        let payload: [UInt8]
        var attempt = 0
    }

    private var pending: [Job] = []
    private var current: Job?
    private var version = 0

    public init() {}

    /// Packets needed for a payload of this many bytes.
    public static func packetCount(for bytes: Int) -> Int {
        (bytes + maxPacket - 7) / (maxPacket - 6)
    }

    /// Transfers running or waiting.
    public var count: Int { pending.count + (current == nil ? 0 : 1) }

    /// Drops the running transfer and every waiting one.
    public func reset() {
        pending.removeAll()
        current = nil
    }

    /// True while the transfer with this version is the running one.
    public func isCurrent(_ expectedVersion: Int) -> Bool {
        current != nil && version == expectedVersion
    }

    /// Queues a payload of 981...65536 bytes. A key already running or waiting is ignored. Refused (failed
    /// at once) when it is out of range or 32 are waiting.
    public func enqueue(key: String, payload: [UInt8]) -> Update {
        guard payload.count > Self.maxPacket, payload.count <= 65_536 else { return Update(failedKey: key) }
        if current?.key == key || pending.contains(where: { $0.key == key }) { return Update() }
        if pending.count >= Self.maxWaiting { return Update(failedKey: key) }
        pending.append(Job(key: key, payload: payload))
        return current == nil ? startNext() : Update()
    }

    /// The band's `3E` answer. Anything else, or an answer for another version, changes nothing.
    public func acknowledge(_ message: [UInt8]) -> Update {
        guard message.count == 6, message[0] == 0x3e else { return Update() }
        let flag = Int(message[1])
        guard flag >> 3 == version, current != nil else { return Update() }
        return finish(accepted: flag & 3 != 0)
    }

    /// No answer in time for this version.
    public func timeout(_ expectedVersion: Int) -> Update {
        isCurrent(expectedVersion) ? finish(accepted: false) : Update()
    }

    private func finish(accepted: Bool) -> Update {
        guard let job = current else { return Update() }
        current = nil
        let finalFailure = !accepted && job.attempt >= Self.maxAttempts - 1
        if !accepted && !finalFailure {
            var again = job
            again.attempt += 1
            pending.insert(again, at: 0)
        }
        var next = startNext()
        next.acceptedKey = accepted ? job.key : nil
        next.failedKey = finalFailure ? job.key : nil
        return next
    }

    private func startNext() -> Update {
        guard !pending.isEmpty else { return Update() }
        let job = pending.removeFirst()
        current = job
        version = (version + 1) % 32
        let capacity = Self.maxPacket - 6
        var packets: [[UInt8]] = []
        var offset = 0
        var number = 0
        while offset < job.payload.count {
            let count = min(capacity, job.payload.count - offset)
            let flag = number == 0 ? 0 : (offset + count == job.payload.count ? 2 : 1)
            packets.append([0x3f, UInt8((version << 3) | flag)] + SAMessage.le(UInt32(number))
                + job.payload[offset..<(offset + count)])
            offset += count
            number += 1
        }
        return Update(batch: Batch(key: job.key, version: version, attempt: job.attempt, packets: packets))
    }
}
