// Tether for iPhone. Follows the iPhone's calls from what iOS reports about them, and says what the band has to do.
// The reports are only about calls that ring while Tether runs, and some may be missing: iOS can suspend Tether in
// the middle of a call and then tell it no more than how the call ended.
import Foundation

public struct CallTracker {
    public enum Event: Equatable {
        case ringing
        case answered
        case ended(missed: Bool)
    }

    /// The calls that ring and the answered ones, each with its place in the order they came in.
    private var ringing: [UUID: Int] = [:]
    private var answered: [UUID: Int] = [:]
    private var count = 0

    public init() {}

    /// What one report means for the band; nil when the band has nothing to do. `connected` is still true in the
    /// report of the end of a call that was answered, so such a call isn't missed, whether or not Tether was told
    /// when it was answered. When such a call ends while a later one rings, the band rings on for that one.
    public mutating func update(_ id: UUID, outgoing: Bool, connected: Bool, ended: Bool) -> Event? {
        if ended {
            let rang = ringing.removeValue(forKey: id)
            guard let place = rang ?? answered.removeValue(forKey: id) else { return nil }
            let missed = rang != nil && !connected
            if !missed && ringing.values.contains(where: { $0 > place }) { return nil }
            return .ended(missed: missed)
        }
        if connected {
            guard let place = ringing.removeValue(forKey: id) else { return nil }
            answered[id] = place
            return .answered
        }
        guard !outgoing, ringing[id] == nil else { return nil }
        count += 1
        ringing[id] = count
        return .ringing
    }
}
