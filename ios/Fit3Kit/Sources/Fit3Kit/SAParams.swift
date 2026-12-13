// Tether for iPhone. Helpers for the id/value parameters of Samsung SAMessage packets, shared by the
// band-feature codecs (settings, tiles, quick panel, apps, weather, goals).
// Port of the parameter helpers in SaMessageCodec.kt from yuriyurin/Fit3-App (GPL-3.0-only). See NOTICE.md.
import Foundation

/// Builds and reads the parameters that follow the one-byte SAMessage header
/// (header = format << 7 | type << 6 | id). Nothing here traps on band data: every read is bounds-checked.
public enum SAParams {
    /// A fixed-format request: header (fixed, request, `id`), then the params.
    public static func fixedRequest(_ id: UInt8, _ params: [UInt8]...) -> [UInt8] {
        [id & 0x3f] + params.flatMap { $0 }
    }

    /// A fixed-format response: header (fixed, response, `id`), then the params. Samsung's plugin sends
    /// some writes this way (sleep and theatre mode), so the band reads them as state, not as a question.
    public static func fixedResponse(_ id: UInt8, _ params: [UInt8]...) -> [UInt8] {
        [0x40 | (id & 0x3f)] + params.flatMap { $0 }
    }

    public static func boolParam(_ id: UInt8, _ value: Bool) -> [UInt8] {
        [id, value ? 1 : 0]
    }

    /// id, then the value as little-endian 16 bits.
    public static func shortParam(_ id: UInt8, _ value: UInt16) -> [UInt8] {
        [id, UInt8(value & 0xff), UInt8(value >> 8)]
    }

    /// id, then the value as little-endian 32 bits.
    public static func intParam(_ id: UInt8, _ value: UInt32) -> [UInt8] {
        [id] + le32(value)
    }

    public static func le32(_ value: UInt32) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    public static func be32(_ value: UInt32) -> [UInt8] {
        (0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    public static func readLE16(_ bytes: [UInt8], _ offset: Int) -> Int? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    public static func readLE32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
    }

    /// Reads exactly `count` id/value pairs from `start`. Ids in `wide` carry a little-endian 16-bit value,
    /// every other id one byte. Returns nil for a truncated message, a repeated id or bytes left over at the
    /// end: a wrong width would shift every later value, so a message that doesn't fit is refused whole.
    public static func pairs(_ message: [UInt8], from start: Int, count: Int, wide: Set<Int>) -> [Int: Int]? {
        guard start >= 0, count >= 0 else { return nil }
        var out: [Int: Int] = [:]
        var i = start
        for _ in 0..<count {
            guard i < message.count else { return nil }
            let id = Int(message[i])
            i += 1
            let value: Int
            if wide.contains(id) {
                guard let v = readLE16(message, i) else { return nil }
                value = v
                i += 2
            } else {
                guard i < message.count else { return nil }
                value = Int(message[i])
                i += 1
            }
            guard out.updateValue(value, forKey: id) == nil else { return nil }
        }
        return i == message.count ? out : nil
    }

    /// Fit3-App's byteParams: one-byte values for the `accepted` ids, in order; any other byte is skipped
    /// one at a time until an accepted id lines up again. Use it only for short replies with a known schema.
    public static func byteParams(_ message: [UInt8], accepted: Set<Int>, from start: Int = 1) -> [(id: Int, value: Int)] {
        var out: [(id: Int, value: Int)] = []
        var i = max(start, 0)
        while i + 1 < message.count {
            let id = Int(message[i])
            if accepted.contains(id) {
                out.append((id, Int(message[i + 1])))
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    /// At most `maxBytes` of UTF-8, cut only between characters (never inside an emoji, a flag or a letter
    /// with combining marks).
    public static func utf8Prefix(_ text: String, maxBytes: Int) -> [UInt8] {
        guard maxBytes > 0 else { return [] }
        var out: [UInt8] = []
        for character in text {
            let bytes = Array(String(character).utf8)
            if out.count + bytes.count > maxBytes { break }
            out += bytes
        }
        return out
    }
}
