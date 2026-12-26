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

    private var ringing: Set<UUID> = []
    private var answered: Set<UUID> = []

    public init() {}

    /// What one report means for the band; nil when the band has nothing to do. `connected` is still true in the
    /// report of the end of a call that was answered, so such a call isn't missed, whether or not Tether was told
    /// when it was answered.
    public mutating func update(_ id: UUID, outgoing: Bool, connected: Bool, ended: Bool) -> Event? {
        if ended {
            let wasRinging = ringing.remove(id) != nil
            let wasAnswered = answered.remove(id) != nil
            guard wasRinging || wasAnswered else { return nil }
            return .ended(missed: wasRinging && !connected)
        }
        if connected {
            guard ringing.remove(id) != nil else { return nil }
            answered.insert(id)
            return .answered
        }
        return !outgoing && ringing.insert(id).inserted ? .ringing : nil
    }
}
