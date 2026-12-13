// Tether for iPhone. The order of tiles (SAP service 15), quick panel (19) and apps (24) on the band.
// Port of Fit3OrderCodecs.kt from yuriyurin/Fit3-App (GPL-3.0-only); English names translated from its
// Russian ones. See NOTICE.md.
import Foundation

/// A list the band reported (or one Tether wants to send), in order.
public struct BandOrder: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case tiles, quickPanel, apps

        /// The SAP service the list lives on (SapService.widgets, .quickPanel, .apps).
        public var service: Int {
            switch self {
            case .tiles: return 15
            case .quickPanel: return 19
            case .apps: return 24
            }
        }

        /// The most entries the band shows: 12 tiles (Fit3-App refuses more) and the 12-slot quick panel.
        /// Apps have no known limit.
        public var maximumShown: Int? {
            self == .apps ? nil : 12
        }
    }

    public struct Item: Equatable, Identifiable, Sendable {
        public let id: Int
        /// The position the band reported, from 1. `BandOrder.notShown` (0xff) marks an entry the band
        /// lists but doesn't show.
        public let order: Int
        public let name: String

        public init(id: Int, order: Int, name: String) {
            self.id = id
            self.order = order
            self.name = name
        }

        public var visible: Bool { order != BandOrder.notShown }
    }

    /// The order the band gives an entry it lists but doesn't show. Fit3-App doesn't interpret it (it sorts
    /// such entries last and never sends it). The owner's band lists 20 tiles: 12 with orders 1-12 (the
    /// 12-tile limit) and 8 with 0xff, so it reads as "not added". Not verified on the band.
    public static let notShown = 0xff

    public let kind: Kind
    /// Shown entries by position, then the rest.
    public let items: [Item]

    public init(kind: Kind, items: [Item]) {
        self.kind = kind
        self.items = items
    }

    /// The entries the band shows, in their order.
    public var shown: [Item] {
        items.filter(\.visible)
    }

    /// The same list with `ids` shown in that order and every other entry not shown. Nil unless each id is
    /// one this list has, none repeats, and the result is one the band can take: 1...12 tiles or quick
    /// panel entries; for apps, exactly the apps shown now (they can be reordered, never hidden).
    public func reordered(_ ids: [Int]) -> BandOrder? {
        guard !ids.isEmpty, Set(ids).count == ids.count else { return nil }
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard ids.allSatisfy({ byId[$0] != nil }) else { return nil }
        if let limit = kind.maximumShown {
            guard ids.count <= limit else { return nil }
        } else {
            guard Set(ids) == Set(shown.map(\.id)) else { return nil }
        }
        let picked = ids.enumerated().compactMap { index, id in
            byId[id].map { Item(id: id, order: index + 1, name: $0.name) }
        }
        let rest = items.filter { !ids.contains($0.id) }.map { Item(id: $0.id, order: BandOrder.notShown, name: $0.name) }
        return BandOrder(kind: kind, items: picked + rest)
    }
}

/// Tiles, quick panel and apps lists (services 15, 19, 24).
public enum OrderCodec {
    /// Asks for the list. The band also sends its tile and app lists by itself on every connect.
    public static func request(_ kind: BandOrder.Kind) -> [UInt8] {
        SAParams.fixedRequest(0)
    }

    /// The band's list. Tiles and quick panel: header 00 (the band uses the request form), `01 <total>`, then
    /// `03 <id> 02 <order>` pairs. Apps: header C0, `02 01` (version), `03 <total>`, then `00 <id> 01 <order>`.
    /// Like Fit3-App this keys on the message id, not the direction bit, and skips pairs it doesn't know.
    public static func parse(_ kind: BandOrder.Kind, _ message: [UInt8]) -> BandOrder? {
        guard let header = SAMessage.parseHeader(message), header.id == 0 else { return nil }
        let (totalParam, itemParam, orderParam) = kind == .apps ? (3, 0, 1) : (1, 3, 2)
        var expected: Int?
        var pending: Int?
        var found: [(id: Int, order: Int)] = []
        var i = 1
        while i + 1 < message.count {
            let param = Int(message[i]), value = Int(message[i + 1])
            switch param {
            case totalParam: expected = value
            case itemParam: pending = value
            case orderParam:
                if let id = pending {
                    found.append((id, value))
                    pending = nil
                }
            default: break
            }
            i += 2
        }
        if found.isEmpty, (expected ?? 0) > 0 { return nil }
        // Tether: a bare header (nothing list-like at all) is not an empty list.
        if found.isEmpty, expected == nil { return nil }
        var sorted = found.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
        if let limit = expected { sorted = Array(sorted.prefix(limit)) }
        return BandOrder(kind: kind, items: sorted.map { BandOrder.Item(id: $0.id, order: $0.order, kind: kind) })
    }

    /// The message that sets the band's list to the shown entries of `order`, by their order, numbered from 1.
    /// Tiles and quick panel: `01 01 <n>` then `03 <id> 02 <position>`; apps: `01 02 01 03 <n>` then
    /// `00 <id> 01 <position>`. Nil for an empty list, more entries than the band shows, a repeated id or
    /// position, or an id outside 1...255. Writes are not verified on the band yet: send only lists built
    /// with BandOrder.reordered(_:) from the band's own list, and read the list again afterwards.
    public static func setRequest(_ order: BandOrder) -> [UInt8]? {
        let shown = order.items.enumerated().filter { $0.element.visible }
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
        guard !shown.isEmpty, shown.count <= (order.kind.maximumShown ?? 255) else { return nil }
        guard Set(shown.map(\.id)).count == shown.count, Set(shown.map(\.order)).count == shown.count,
              shown.allSatisfy({ (1...255).contains($0.id) && (1...254).contains($0.order) }) else { return nil }
        var out: [UInt8]
        switch order.kind {
        case .tiles, .quickPanel:
            out = SAParams.fixedRequest(1, [1, UInt8(shown.count)])
            for (index, item) in shown.enumerated() { out += [3, UInt8(item.id), 2, UInt8(index + 1)] }
        case .apps:
            // Samsung's constructAppsPacketSetInfo: app version 1, the count, then one-based positions.
            out = SAParams.fixedRequest(1, [2, 1], [3, UInt8(shown.count)])
            for (index, item) in shown.enumerated() { out += [0, UInt8(item.id), 1, UInt8(index + 1)] }
        }
        return out
    }

    /// The English name of an entry, or a plain fallback with its number.
    public static func name(kind: BandOrder.Kind, id: Int) -> String {
        switch kind {
        case .tiles: return tileNames[id] ?? "Tile \(id)"
        case .quickPanel: return quickPanelNames[id] ?? "Quick setting \(id)"
        case .apps: return appNames[id] ?? "App \(id)"
        }
    }

    static let tileNames: [Int: String] = [
        1: "Alarm", 2: "Weather", 3: "Calendar", 4: "Timer", 5: "World clock", 6: "Music",
        7: "Weather forecast", 8: "Events", 9: "Battery", 20: "Steps", 21: "Exercise", 22: "Stress",
        23: "Activity", 24: "Cycle tracking", 25: "Heart rate", 26: "Water", 27: "Food", 28: "Sleep",
        29: "Health", 30: "Blood oxygen", 31: "Together",
    ]

    /// Fit3-App: "matches Samsung's 12-item Fit3 quick panel and the id order returned by AZA3".
    static let quickPanelNames: [Int: String] = [
        1: "Always on display", 2: "Brightness", 3: "Do not disturb", 4: "Find my phone",
        5: "Sound and vibration", 6: "Water lock", 10: "Sleep mode", 13: "Power", 14: "Settings",
        15: "Torch", 16: "Theatre mode", 17: "Airplane mode",
    ]

    /// Fit3-App: ids 2-5 are confirmed on a real band; the rest follow Samsung's stock Fit3 apps.
    static let appNames: [Int: String] = [
        1: "Timer", 2: "Media controller", 3: "Find my phone", 4: "Weather", 5: "Calendar", 6: "Camera",
        7: "Alarm", 8: "Stopwatch", 9: "World clock", 12: "Calculator",
    ]
}

private extension BandOrder.Item {
    init(id: Int, order: Int, kind: BandOrder.Kind) {
        self.init(id: id, order: order, name: OrderCodec.name(kind: kind, id: id))
    }
}
