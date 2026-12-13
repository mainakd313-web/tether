// Tether for iPhone. From Fit3Bridge by Gokul Arumugam (GPL-3.0), which ports
// yuriyurin/Fit3-App (GPL-3.0-only). See NOTICE.md.
// Port of the watch-face parts of Fit3SapCodec.kt and Fit3FacePolicy.kt from yuriyurin/Fit3-App (GPL-3.0-only).
import Foundation

/// Watch faces (service 6). Only faces already installed on the band can be selected over BLE;
/// installing new faces needs Bluetooth Classic RFCOMM, which iOS apps cannot use. Tether never deletes
/// faces, so there is deliberately no sender for the delete message (05).
public enum WatchFaceCodec {
    public static let allFacesInfoRequest: [UInt8] = [0x00]
    public static let installedFacesRequest: [UInt8] = [0x01]
    public static let currentFaceRequest: [UInt8] = [0x02]

    public struct Face: Equatable, Identifiable, Sendable {
        public let id: Int          // full id (may be > 255, from the wf_name-NNNNN name)
        public let wireId: Int      // low byte the band uses on the wire
        public let sampler: Int     // style
        public let name: String?    // as the band sent it
        public let current: Bool

        public init(id: Int, wireId: Int, sampler: Int, name: String?, current: Bool) {
            self.id = id
            self.wireId = wireId
            self.sampler = sampler
            self.name = name
            self.current = current
        }

        /// Whether Tether can make this face current. The select message carries one byte, so only faces
        /// whose full id is 1...255 can be addressed (Fit3-App's remotelyAddressable). A face whose id is
        /// larger shares its low byte with another face, so it is never picked by `wireId`.
        public var selectable: Bool { (1...255).contains(id) && wireId == id }

        /// The face's name: Samsung's store name when the catalogue has it, else the band's own name.
        public var label: String {
            if let known = FaceCatalog.name(id: id) { return known }
            if let name, !name.hasPrefix("wf_name-") { return name }
            return "Face \(id)"
        }

        /// The store picture of this face in its current style, when the catalogue has one.
        public var previewURL: URL? { FaceCatalog.previewURL(id: id, style: sampler) }
    }

    public struct FacesInfo: Equatable, Sendable {
        public let currentId: Int
        public let maximum: Int?
        public let faces: [Face]

        public init(currentId: Int, maximum: Int?, faces: [Face]) {
            self.currentId = currentId
            self.maximum = maximum
            self.faces = faces
        }

        public var current: Face? { faces.first(where: \.current) }
    }

    public static func setCurrentFaceRequest(id: Int, sampler: Int) -> [UInt8]? {
        guard (1...255).contains(id), (0...9).contains(sampler) else { return nil }
        return [0x03, 0x04, UInt8(id), 0x1d, UInt8(sampler)]
    }

    /// The message that makes `face` current (`03 04 <id> 1D <sampler>`, confirmed by `43`), or nil when
    /// the face can't be addressed remotely.
    public static func selectRequest(_ face: Face) -> [UInt8]? {
        guard face.selectable else { return nil }
        return setCurrentFaceRequest(id: face.id, sampler: face.sampler)
    }

    static func parseEntries(_ m: [UInt8], start: Int, count: Int) -> [Face]? {
        guard count <= 100 else { return nil }
        var off = start
        var out: [Face] = []
        for _ in 0..<count {
            guard off + 2 <= m.count, m[off] == 24 else { return nil }
            off += 1
            let fields = Int(m[off]); off += 1
            guard (1...32).contains(fields) else { return nil }
            var seen = Set<UInt8>()
            var id: Int?, sampler: Int?, name: String?, current = false
            for _ in 0..<fields {
                guard off + 2 <= m.count else { return nil }
                let field = m[off]; off += 1
                guard seen.insert(field).inserted else { return nil }
                let value = Int(m[off]); off += 1
                switch field {
                case 5, 6, 7, 17, 19:   // version, name, description, widget options, background: length + bytes
                    guard off + value <= m.count else { return nil }
                    if field == 6 {
                        let text = String(decoding: m[off..<(off + value)], as: UTF8.self)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespaces))
                        name = text.isEmpty ? nil : text
                    }
                    off += value
                case 4, 8...16, 18, 29, 30:
                    if field == 4 { id = value }
                    if field == 8 || field == 29 {   // AZA3 lists use STYLE_ID (8), not WF_SAMPLER_ID (29)
                        if let s = sampler, s != value { return nil }
                        sampler = value
                    }
                    if field == 11 {
                        guard value <= 1 else { return nil }
                        current = value == 1
                    }
                default:
                    return nil   // unknown width: fail closed rather than scan for ids
                }
            }
            guard let wire = id, let style = sampler else { return nil }
            var fullId = wire
            // The band sends the low byte as the id, but the generated name keeps all five digits.
            // Both must agree; a face is never identified by its low byte alone.
            if let n = namedId(name) {
                guard n >= 1, n & 255 == wire else { return nil }
                fullId = n
            }
            out.append(Face(id: fullId, wireId: wire, sampler: style, name: name, current: current))
        }
        guard off == m.count, out.filter(\.current).count <= 1,
              Set(out.map { "\($0.id).\($0.sampler)" }).count == out.count else { return nil }
        return out
    }

    /// The number in "wf_name-NNNNN" (exactly five digits), or nil for any other name.
    static func namedId(_ name: String?) -> Int? {
        guard let name, name.hasPrefix("wf_name-") else { return nil }
        let digits = name.utf8.dropFirst(8)
        guard digits.count == 5, digits.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return digits.reduce(0) { $0 * 10 + Int($1 - 0x30) }
    }

    /// Response to `allFacesInfoRequest`: `C0 00 <current wire id> 01 <max> 02 <n> 03 <n>` then the entries.
    public static func parseAllFacesInfo(_ m: [UInt8]) -> FacesInfo? {
        guard m.count >= 9, let h = SAMessage.parseHeader(m), h.type == SAMessage.typeResponse, h.id == 0,
              m[1] == 0, m[3] == 1, m[5] == 2, m[7] == 3, m[6] == m[8] else { return nil }
        let maximum = Int(m[4]), count = Int(m[8])
        guard maximum > 0, count <= maximum, let faces = parseEntries(m, start: 9, count: count) else { return nil }
        let current = faces.first(where: \.current)
        if !faces.isEmpty { guard let c = current, c.wireId == Int(m[2]) else { return nil } }
        return FacesInfo(currentId: current?.id ?? Int(m[2]), maximum: maximum, faces: faces)
    }

    /// Response to `installedFacesRequest`.
    public static func parseInstalledFaces(_ m: [UInt8]) -> [Face]? {
        guard m.count >= 3, m[0] & 0x7f == 0x41, m[1] == 3 else { return nil }
        return parseEntries(m, start: 3, count: Int(m[2]))
    }

    /// Response to current-face (0x42) or set-face (0x43): [hdr, 4, wire id, 29, sampler]. The id is the
    /// low byte only; use resolveCurrent(wireId:sampler:in:) to find the full id.
    public static func parseSelection(_ m: [UInt8]) -> (id: Int, sampler: Int, changed: Bool)? {
        guard m.count == 5, let h = SAMessage.parseHeader(m), h.type == SAMessage.typeResponse,
              h.id == 2 || h.id == 3 else { return nil }
        var id: Int?, sampler: Int?
        for i in stride(from: 1, to: 5, by: 2) {
            switch m[i] {
            case 4: id = Int(m[i + 1])
            case 29: sampler = Int(m[i + 1])
            default: return nil
            }
        }
        guard let id, let sampler else { return nil }
        return (id, sampler, h.id == 3)
    }

    /// The full identity of the face a current-face or set-face reply names. One face in `faces` with that
    /// low byte and style gives its full id; several (ambiguous) give nil; none gives the reply's values.
    public static func resolveCurrent(wireId: Int, sampler: Int, in faces: [Face]) -> (id: Int, sampler: Int)? {
        let candidates = faces.filter { $0.wireId == wireId && $0.sampler == sampler }
        switch candidates.count {
        case 1: return (candidates[0].id, sampler)
        case 0: return (wireId, sampler)
        default: return nil
        }
    }
}
