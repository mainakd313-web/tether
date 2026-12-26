// Tether for iPhone. Decides which daily goals count, Profile's or the band's, and what the band still has to be told:
// the last change of each goal counts, wherever it was made. It works on plain values, so the checks can play any order
// of events; GoalSync in the app keeps them and talks to the band.
import Foundation

public struct GoalLedger: Sendable {
    public typealias Kind = GoalCodec.Observation.Kind

    /// Sends of one change the band doesn't answer before Tether stops trying until its next start.
    public static let maxTries = 3
    /// A time this many seconds ahead of now comes from a clock that was wrong.
    private static let farAhead: Double = 86_400

    // Kept from one start of Tether to the next. Times are seconds since 1970.

    /// When the goals last changed, in Profile or on the band. Nil while nobody has set any.
    public private(set) var revision: Double?
    /// A new id with each change, the same each time that change is sent.
    public private(set) var recordId: UUID?
    /// The change the band took.
    public private(set) var sentRevision: Double?
    /// When each goal was last changed, in Profile or on the band.
    public private(set) var editedAt: [Kind: Double]
    /// Profile's goals at the last step here. A goal that differs from them was edited since.
    public private(set) var seen: ActivityGoals?
    /// A band was chosen and hasn't answered Profile's goals yet.
    public private(set) var isNewBand: Bool

    // Since Tether started.

    private var inFlight: Double?
    private var tries: (revision: Double, count: Int)?
    private var refused: Double?

    /// `hasGoals`: somebody set goals in Profile. Those set before Tether sent goals to the band go to the band once.
    public init(revision: Double? = nil, recordId: UUID? = nil, sentRevision: Double? = nil,
                editedAt: [Kind: Double] = [:], seen: ActivityGoals? = nil, isNewBand: Bool = false,
                hasGoals: Bool, now: Date) {
        self.revision = revision
        self.recordId = recordId ?? (revision == nil ? nil : UUID())
        self.sentRevision = sentRevision
        self.editedAt = editedAt
        self.seen = seen
        self.isNewBand = isNewBand
        if revision == nil, hasGoals { mark(Kind.allCases, now: now) }
        // Earlier builds kept one time for all three goals. A goal that has none beside others that do was never set.
        if self.editedAt.isEmpty { for kind in Kind.allCases { self.editedAt[kind] = self.revision } }
    }

    /// The change the band still has to take, if Tether may send it now.
    public var pending: (revision: Date, recordId: UUID)? {
        guard isWaiting, let revision, let recordId, refused != revision else { return nil }
        if let tries, tries.revision == revision, tries.count >= Self.maxTries { return nil }
        return (Date(timeIntervalSince1970: revision), recordId)
    }

    /// The band hasn't taken the last change.
    private var isWaiting: Bool { (revision ?? 0) > (sentRevision ?? 0) }

    /// Profile's goals when Tether starts, for when nothing was kept of them. Without them the first edit would count
    /// for all three goals, and one set on the band before it would be lost.
    public mutating func started(with goals: ActivityGoals) {
        if seen == nil { seen = goals }
    }

    /// Profile's goals were changed, by hand or by a backup. Goals that are the same as at the last step, such as those
    /// just taken from the band, aren't an edit: then nothing happens and the answer is false.
    @discardableResult
    public mutating func edited(_ goals: ActivityGoals, now: Date) -> Bool {
        let changed = Kind.allCases.filter { seen?[$0] != goals[$0] }
        guard !changed.isEmpty else { return false }
        mark(changed, now: now)
        seen = goals
        return true
    }

    /// The goals went to the band, as the change made at `revision`.
    public mutating func sent(_ goals: ActivityGoals, revision: Date) {
        let stamp = revision.timeIntervalSince1970
        inFlight = stamp
        tries = (stamp, tries?.revision == stamp ? (tries?.count ?? 0) + 1 : 1)
        seen = goals
    }

    /// The band's answer to the goals sent last.
    public mutating func answered(_ ok: Bool) {
        guard let flight = inFlight else { return }
        inFlight = nil
        isNewBand = false
        guard ok else {
            refused = flight
            return
        }
        sentRevision = flight
        // It took all three. One that was set on it before that is gone from it, even if it still reports it.
        for kind in Kind.allCases { editedAt[kind] = max(editedAt[kind] ?? 0, flight) }
    }

    /// Goals the band reports. Each one set on the band after that goal's last change takes its place in Profile's
    /// `goals`, which come back with them. The band may report each goal by itself, in any order, and more than once.
    public mutating func reported(_ observations: [GoalCodec.Observation], to goals: ActivityGoals,
                                  now: Date) -> ActivityGoals {
        // An edit made a moment ago comes first: once the band's goals are in, it would pass for one of them.
        if seen != nil { edited(goals, now: now) }
        let limit = now.timeIntervalSince1970 + Self.farAhead
        let reports = observations.map { (kind: $0.kind, value: $0.value, at: $0.updated.timeIntervalSince1970) }
            .filter { $0.at <= limit }
            .sorted { $0.at < $1.at }

        if isNewBand, pending != nil {
            // The goals a new band has from its factory, or from its setup after a reset, don't replace Profile's,
            // which are on their way to it. They can be dated after the band was chosen: then Profile's get a later
            // date.
            if let own = reports.last(where: { $0.value != goals[$0.kind] }), own.at >= (revision ?? 0).rounded(.down) {
                mark(Kind.allCases, now: now, after: own.at)
            }
            return goals
        }

        var merged = goals
        var newest: Double?
        for report in reports {
            // A change made while the clock was ahead doesn't keep the band's goals out until that time comes.
            let last = editedAt[report.kind].map { $0 <= limit ? $0 : 0 } ?? 0
            guard report.at > last else { continue }
            merged[report.kind] = report.value
            editedAt[report.kind] = report.at
            newest = report.at
        }
        guard let newest else { return goals }
        isNewBand = false
        if !isWaiting {
            revision = max(revision ?? 0, newest)
            sentRevision = revision
        } else if merged != goals {
            // The band still has to hear of a change in Profile: it gets that one and its own goals together.
            mark([], now: now, after: newest)
        }
        seen = merged
        return merged
    }

    /// A band was chosen, a new one or the same after a reset: it gets Profile's goals, if anybody has set any.
    public mutating func bandForgotten(_ goals: ActivityGoals, now: Date) {
        if revision != nil {
            mark(Kind.allCases, now: now)
            seen = goals
            isNewBand = true
        }
        sentRevision = nil
        inFlight = nil
        tries = nil
        refused = nil
    }

    /// These goals change now, and the band has to be told. It gets the time in whole seconds, so a change always lies
    /// in a later second than everything the band knows, also when the iPhone's clock was set back.
    private mutating func mark(_ kinds: [Kind], now: Date, after known: Double = 0) {
        let last = max(sentRevision ?? 0, inFlight ?? 0, known).rounded(.down)
        let time = max(now.timeIntervalSince1970, last + 1)
        revision = time
        recordId = UUID()
        for kind in kinds { editedAt[kind] = time }
    }
}
