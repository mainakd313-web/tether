// Tether for iPhone. Follows the iPhone's calls from what iOS reports about them, and says what the band has to do.
// The reports are only about calls that ring while Tether runs, and some may be missing: iOS can suspend Tether in
// the middle of a call and then tell it no more than how the call ended.
import Foundation

public struct CallTracker {
    public enum Event: Equatable {
        case ringing
        case answered
        /// `rang` is when a missed call rang, when Tether hears so much later that it's over that nobody would have let
        /// it ring that long. Nil: it's over now.
        case ended(missed: Bool, rang: Date? = nil)
    }

    /// Nobody lets a call ring longer than this. When Tether hears of the end later, iOS had suspended it meanwhile.
    public static let longestUnanswered: TimeInterval = 90

    /// A call's place in the order they came in, and when Tether heard that it rings.
    private struct Heard {
        let place: Int
        let at: Date
    }

    private var ringing: [UUID: Heard] = [:]
    private var answered: [UUID: Heard] = [:]
    private var count = 0

    public init() {}

    /// What one report means for the band; nil when the band has nothing to do. `connected` is still true in the
    /// report of the end of a call that was answered, so such a call isn't missed, whether or not Tether was told
    /// when it was answered. When such a call ends while a later one rings, the band rings on for that one.
    public mutating func update(_ id: UUID, outgoing: Bool, connected: Bool, ended: Bool, now: Date = Date()) -> Event? {
        if ended {
            let rang = ringing.removeValue(forKey: id)
            guard let call = rang ?? answered.removeValue(forKey: id) else { return nil }
            let missed = rang != nil && !connected
            if !missed && ringing.values.contains(where: { $0.place > call.place }) { return nil }
            let late = missed && now.timeIntervalSince(call.at) > Self.longestUnanswered
            return .ended(missed: missed, rang: late ? call.at : nil)
        }
        if connected {
            guard let call = ringing.removeValue(forKey: id) else { return nil }
            answered[id] = call
            return .answered
        }
        guard !outgoing, ringing[id] == nil else { return nil }
        count += 1
        ringing[id] = Heard(place: count, at: now)
        return .ringing
    }
}
