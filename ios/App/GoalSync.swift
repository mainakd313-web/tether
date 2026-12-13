// Tether for iPhone. Keeps the band's daily goals (steps, active time, activity calories) the same as Profile's:
// sends them when they change in Tether, and takes the band's own when they were set on the band more recently.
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
    private static let stepsKey = "goal.steps", activeMinutesKey = "goal.activeMinutes", caloriesKey = "goal.calories"
    /// Sends of one change the band doesn't answer before Tether stops trying until its next start.
    private static let maxTries = 3

    private let defaults: UserDefaults
    private var inFlight: (revision: Double, goals: ActivityGoals)?
    /// The goals the band is known to have since Tether started: the last it took, or the last it reported.
    private var bandGoals: ActivityGoals?
    private var tries: (revision: Double, count: Int)?
    private var refused: Double?
    private var settle = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Goals set in Profile before Tether sent goals to the band go to the band once.
        if defaults.object(forKey: Self.revisionKey) == nil,
           [Self.stepsKey, Self.activeMinutesKey, Self.caloriesKey].contains(where: { defaults.object(forKey: $0) != nil }) {
            markChanged()
        }
    }

    /// Profile's goals, inside what the band takes.
    var goals: ActivityGoals {
        func value(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            min(max(defaults.object(forKey: key) as? Int ?? fallback, range.lowerBound), range.upperBound)
        }
        return ActivityGoals(steps: value(Self.stepsKey, 6000, GoalCodec.stepsRange),
                             activeMinutes: value(Self.activeMinutesKey, 90, GoalCodec.activeMinutesRange),
                             calories: value(Self.caloriesKey, 500, GoalCodec.caloriesRange))
    }

    /// The change the band still has to take, if Tether may send it now.
    var pending: (goals: ActivityGoals, revision: Date, recordId: UUID)? {
        guard let revision = defaults.object(forKey: Self.revisionKey) as? Double else { return nil }
        if let sent = defaults.object(forKey: Self.sentKey) as? Double, sent >= revision { return nil }
        if refused == revision { return nil }
        if let tries, tries.revision == revision, tries.count >= Self.maxTries { return nil }
        let id = defaults.string(forKey: Self.recordKey).flatMap(UUID.init(uuidString:)) ?? newRecord()
        return (goals, Date(timeIntervalSince1970: revision), id)
    }

    /// The goals changed in Profile, or a backup put them back: send them to the band once the edits settle.
    /// Goals the band already has (just taken from it, say) aren't a change.
    func changed() {
        if let bandGoals, bandGoals == goals { return }
        markChanged()
        settle += 1
        let token = settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, token == self.settle else { return }
            BandManager.shared.sendGoalsIfNeeded()
        }
    }

    /// The change made at `revision` went to the band.
    func sent(_ goals: ActivityGoals, revision: Date) {
        let stamp = revision.timeIntervalSince1970
        inFlight = (stamp, goals)
        let count = tries?.revision == stamp ? (tries?.count ?? 0) + 1 : 1
        tries = (stamp, count)
    }

    /// The band's answer to the goals sent last.
    func answered(_ ok: Bool) {
        guard let flight = inFlight else { return }
        inFlight = nil
        if ok {
            defaults.set(flight.revision, forKey: Self.sentKey)
            bandGoals = flight.goals
        } else {
            refused = flight.revision
        }
    }

    /// Goals the band reports, taken when they were set on the band after the last change in Tether. True when
    /// Profile's goals changed.
    func bandReported(_ observations: [GoalCodec.Observation]) -> Bool {
        guard let newest = observations.map(\.updated).max() else { return false }
        let stamp = newest.timeIntervalSince1970
        if let revision = defaults.object(forKey: Self.revisionKey) as? Double, stamp <= revision { return false }
        for observation in observations {
            switch observation.kind {
            case .steps: defaults.set(observation.value, forKey: Self.stepsKey)
            case .activeMinutes: defaults.set(observation.value, forKey: Self.activeMinutesKey)
            case .calories: defaults.set(observation.value, forKey: Self.caloriesKey)
            }
        }
        defaults.set(stamp, forKey: Self.revisionKey)
        defaults.set(stamp, forKey: Self.sentKey)
        bandGoals = goals
        return true
    }

    private func markChanged() {
        defaults.set(Date().timeIntervalSince1970, forKey: Self.revisionKey)
        newRecord()
    }

    @discardableResult
    private func newRecord() -> UUID {
        let id = UUID()
        defaults.set(id.uuidString, forKey: Self.recordKey)
        return id
    }
}
