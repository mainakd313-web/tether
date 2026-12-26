// Tether for iPhone. Keeps the band's daily goals (steps, active time, activity calories) the same as Profile's:
// sends them when they change in Tether, and takes the band's own when they were set on the band more recently.
// GoalLedger decides which of them count; this class keeps what it needs from one start to the next.
// Used on the main queue only, like the Bluetooth link.
import Foundation
import Fit3Kit

final class GoalSync {
    static let shared = GoalSync()

    /// When the goals last changed, in Tether or on the band: seconds since 1970.
    private static let revisionKey = "goal.revision"
    /// A new id with each change, the same each time that change is sent.
    private static let recordKey = "goal.recordId"
    /// The change the band took.
    private static let sentKey = "goal.sentRevision"
    /// When each goal was last changed, in Tether or on the band, under the goal's own key.
    private static let editedKey = "goal.editedAt"
    /// The goals as they were after the last change, to see which of them the next one changes.
    private static let seenKey = "goal.seen"
    /// A band was chosen and hasn't answered Profile's goals yet.
    private static let newBandKey = "goal.newBand"

    private let defaults: UserDefaults
    private var ledger: GoalLedger
    private var settle = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let edited = defaults.dictionary(forKey: Self.editedKey) ?? [:]
        var editedAt: [GoalLedger.Kind: Double] = [:]
        for kind in GoalLedger.Kind.allCases { editedAt[kind] = edited[Self.key(kind)] as? Double }
        let seen = defaults.data(forKey: Self.seenKey)
        ledger = GoalLedger(revision: defaults.object(forKey: Self.revisionKey) as? Double,
                            recordId: defaults.string(forKey: Self.recordKey).flatMap(UUID.init(uuidString:)),
                            sentRevision: defaults.object(forKey: Self.sentKey) as? Double,
                            editedAt: editedAt,
                            seen: seen.flatMap { try? JSONDecoder().decode(ActivityGoals.self, from: $0) },
                            isNewBand: defaults.bool(forKey: Self.newBandKey),
                            hasGoals: GoalLedger.Kind.allCases.contains {
                                defaults.object(forKey: Self.key($0)) != nil
                            },
                            now: Date())
        if ledger.revision != nil { keep() }
        guard ledger.seen == nil else { return }
        // A moment later: an edit in Profile may be what made this object, and that one comes first.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.ledger.started(with: self.goals)
            self.keep()
        }
    }

    /// Profile's goals, inside what the band takes.
    var goals: ActivityGoals {
        func value(_ kind: GoalLedger.Kind, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            min(max(defaults.object(forKey: Self.key(kind)) as? Int ?? fallback, range.lowerBound), range.upperBound)
        }
        return ActivityGoals(steps: value(.steps, 6000, GoalCodec.stepsRange),
                             activeMinutes: value(.activeMinutes, 90, GoalCodec.activeMinutesRange),
                             calories: value(.calories, 500, GoalCodec.caloriesRange))
    }

    /// The change the band still has to take, if Tether may send it now.
    var pending: (goals: ActivityGoals, revision: Date, recordId: UUID)? {
        guard let change = ledger.pending else { return nil }
        return (goals, change.revision, change.recordId)
    }

    /// The goals changed in Profile, or a backup put them back: send them to the band once the edits settle.
    /// Goals the band already has (just taken from it, say) aren't a change.
    func changed() {
        ledger.edited(goals, now: Date())
        keep()
        guard ledger.pending != nil else { return }
        settle += 1
        let token = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, token == self.settle, self.ledger.pending != nil else { return }
            // The band gets all three goals in one message, so one that was set on it since the last sync would be
            // lost. It's asked first, and gets Profile's goals when that sync is done. Without a link there is
            // nothing to do here: every link starts with a sync.
            if BandManager.shared.isReady { BandManager.shared.syncNow() }
        }
    }

    /// The change made at `revision` went to the band.
    func sent(_ goals: ActivityGoals, revision: Date) {
        ledger.sent(goals, revision: revision)
        keep()
    }

    /// The band's answer to the goals sent last.
    func answered(_ ok: Bool) {
        ledger.answered(ok)
        keep()
    }

    /// Goals the band reports, each taken when it was set on the band after its last change in Tether. True when
    /// Profile's goals changed.
    func bandReported(_ observations: [GoalCodec.Observation]) -> Bool {
        let before = goals
        let after = ledger.reported(observations, to: before, now: Date())
        for kind in GoalLedger.Kind.allCases where after[kind] != before[kind] {
            defaults.set(after[kind], forKey: Self.key(kind))
        }
        keep()
        return after != before
    }

    /// A band was chosen, a new one or the same after a reset: it gets Profile's goals at its first sync, and the ones
    /// it comes with don't replace them.
    func bandForgotten() {
        ledger.bandForgotten(goals, now: Date())
        keep()
    }

    /// Where Profile keeps a goal.
    private static func key(_ kind: GoalLedger.Kind) -> String {
        switch kind {
        case .steps: return "goal.steps"
        case .activeMinutes: return "goal.activeMinutes"
        case .calories: return "goal.calories"
        }
    }

    /// Saves what the ledger needs at the next start. Setting nil removes a key.
    private func keep() {
        var edited: [String: Double] = [:]
        for (kind, time) in ledger.editedAt { edited[Self.key(kind)] = time }
        defaults.set(ledger.revision, forKey: Self.revisionKey)
        defaults.set(ledger.recordId?.uuidString, forKey: Self.recordKey)
        defaults.set(ledger.sentRevision, forKey: Self.sentKey)
        defaults.set(edited, forKey: Self.editedKey)
        defaults.set(ledger.seen.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.seenKey)
        defaults.set(ledger.isNewBand, forKey: Self.newBandKey)
    }
}
