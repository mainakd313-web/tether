// Tether for iPhone. What the screens may say about messages and notifications on the band: what became of the
// last message, how the Shortcuts automations are doing, and Tether's own test of them. Two things are proven
// separately, and the words keep them apart: that the shortcut works, and that something showed on the band.
import Foundation

/// What became of a message for the band.
public enum DeliveryState: Equatable {
    case shown         // the band confirmed it
    case unconfirmed   // it was sent, and the band didn't answer in time
    case refused       // the band answered, but didn't show it
    case dropped       // the link went away before the band answered
    case waiting       // the band is out of reach: it's in the Outbox
    case expired       // it waited there for its 10 minutes, and the band didn't come back
    case noBand        // no band is chosen

    /// The band has it, as far as Tether knows.
    public var onBand: Bool { self == .shown || self == .unconfirmed }

    /// For the notifications screen, after "Last message 5 minutes ago:".
    public var words: String {
        switch self {
        case .shown: return "Shown on the band."
        case .unconfirmed: return "Sent. The band didn't confirm it."
        case .refused: return "The band didn't show it."
        case .dropped: return "Not confirmed: the connection dropped."
        case .waiting: return "Waiting for the band. It shows if the band is back within 10 minutes."
        case .expired: return "Not shown: the band was out of reach for more than 10 minutes."
        case .noBand: return "Not shown: choose your band in Tether first."
        }
    }
}

/// How the Shortcuts automations are doing, for the notifications screen. The app saves it as JSON.
public struct RelayStatus: Equatable, Codable {
    /// The last time a Shortcuts automation got something to the band.
    public var lastAt: Date?
    public var lastApp: ForwardedApp?
    /// How many today (local day).
    public var today: Int = 0
    /// When the self-test last passed.
    public var verifiedAt: Date?
    /// When the last self-test ran out of time without an answer; nil once Band notifications has proven since
    /// then that it works. Saved, so that a restart doesn't turn "Not working" back into "Working".
    public var failedAt: Date?

    public init() {}

    /// Counts a message from the Shortcuts action that reached the band. One from another app came through Band
    /// notifications, so that works. Messages come through a shortcut of their own and say nothing about it.
    public mutating func reachedBand(from app: ForwardedApp, at now: Date, calendar: Calendar = .current) {
        let sameDay = lastAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        today = sameDay ? today + 1 : 1
        lastAt = now
        lastApp = app
        if app != .messages { failedAt = nil }
    }

    public mutating func testPassed(at now: Date) {
        verifiedAt = now
        failedAt = nil
    }

    /// The self-test's time ran out at `end`. The app sees to this before it counts anything that comes later, so
    /// when something has reached the band since then, it's a second look at a test that `reachedBand` has already
    /// had its say about.
    public mutating func testFailed(at end: Date) {
        if let lastAt, lastAt >= end { return }
        failedAt = end
    }
}

/// The self-test: Tether sends itself a notification and waits for the "Band notifications" shortcut to
/// bring it back.
public enum RelayTest: Equatable {
    case idle
    case waiting(until: Date)
    /// It came back, so the shortcut works. `onBand` is what became of it on the band; nil while it's on its way.
    case passed(Date, onBand: DeliveryState?)
    case failed(String)

    public static let noAnswer = "The test didn't come back. Check that Band notifications has a trigger for Tether and Allow Running When Locked is on."

    /// The test once a message that reached Tether at `at` has come to `state`. Any message but this test's own
    /// changes nothing.
    public func delivered(_ state: DeliveryState, messageAt at: Date, now: Date) -> RelayTest {
        guard case .passed(let date, let before) = self, date == at else { return self }
        // It went out once, on a link that dropped, and may have shown. That its second try never came says no more.
        if before == .dropped && (state == .expired || state == .noBand) { return self }
        // One that waited for the band reached it when it showed there, not when it came back to Tether.
        return .passed(state == .shown ? now : date, onBand: state)
    }

    /// The test once a message from `app` has reached the band through Shortcuts. One from another app shows
    /// that Band notifications works, whatever the last test said. Messages come through a shortcut of their
    /// own and say nothing about it. A test that is running, or still on its way to the band, stays.
    public func after(messageFrom app: ForwardedApp) -> RelayTest {
        guard app != .messages else { return self }
        switch self {
        case .failed: return .idle
        case .passed(_, let state): return state == nil || state == .shown || state == .waiting ? self : .idle
        case .idle, .waiting: return self
        }
    }
}

/// What Tether can say about notifications reaching the band, from the test and from what the shortcuts last
/// delivered. The set-up screen, the Band tab and the last page of the guide use it.
public struct NotificationSetupSummary: Equatable {
    /// Band notifications is known to work: the card is green, and the guide goes on.
    public let isWorking: Bool
    /// It has worked at least once: a test passed, or it got something to the band.
    public let isSetUp: Bool
    /// "Working", "Shortcut works" or "Not working", when there's a clear answer.
    public let chip: String?
    /// The status card's sentence.
    public let line: String
    /// The short version, under Notifications in the Band tab.
    public let short: String
    /// The last test passed, whatever became of it on the band. Ticks the guide's last page.
    public let isTested: Bool
    /// What the guide's last page says.
    public let guideLine: String

    /// `ago` words how long ago something was: "5 minutes ago".
    public init(test: RelayTest, relay: RelayStatus, hasBand: Bool, now: Date = Date(),
                calendar: Calendar = .current, ago: (Date) -> String) {
        let fromShortcut = Self.cameFromNotificationsShortcut(relay)
        let setUp = relay.verifiedAt != nil || fromShortcut
        isSetUp = setUp
        var tested = relay.verifiedAt != nil && relay.failedAt == nil
        var reachesBand = relay.lastAt != nil
        switch test {
        case .waiting:
            isWorking = setUp && relay.failedAt == nil
            chip = nil
            line = "Waiting for the test…"
            short = "Waiting for the test…"
        case .passed(let date, let state):
            tested = true
            isWorking = true
            if state == .shown {
                reachesBand = true
                chip = "Working"
                line = "The test reached your band \(ago(date))."
                short = "Working"
            } else {
                chip = "Shortcut works"
                line = Self.shortcutWorks(state, hasBand: hasBand)
                short = "The shortcut works"
            }
        case .failed(let reason):
            isWorking = false
            chip = "Not working"
            line = reason
            short = "Not working"
        case .idle:
            if relay.failedAt != nil {
                isWorking = false
                chip = "Not working"
                line = RelayTest.noAnswer
                short = "Not working"
            } else if let verified = relay.verifiedAt {
                isWorking = true
                if hasBand {
                    chip = "Working"
                    line = "Last tested \(ago(verified))."
                    short = "Working. Last tested \(ago(verified))."
                } else {
                    chip = "Shortcut works"
                    line = Self.shortcutWorks(.noBand, hasBand: false)
                    short = "The shortcut works"
                }
            } else if let last = relay.lastAt {
                isWorking = fromShortcut
                chip = nil
                line = Self.lastSent(last, app: relay.lastApp,
                                     today: calendar.isDate(last, inSameDayAs: now) ? relay.today : 0, ago: ago)
                short = "Last sent to your band \(ago(last))."
            } else {
                isWorking = false
                chip = nil
                line = "Not set up yet."
                short = "Not set up yet."
            }
        }
        isTested = tested
        if tested {
            guideLine = reachesBand ? "Notifications reach your band." : "The shortcut for notifications works."
        } else if relay.failedAt != nil {
            guideLine = "The notification test didn't come back. You can try again any time in Band."
        } else {
            guideLine = "Notifications aren't tested yet. Set them up any time in Band."
        }
    }

    /// The test came back, but it hasn't shown on the band: the shortcut is fine, and this says what the band is
    /// still missing.
    private static func shortcutWorks(_ state: DeliveryState?, hasBand: Bool) -> String {
        switch state {
        case nil, .shown:
            return "The shortcut works. Sending the test to your band…"
        case .unconfirmed:
            return "The shortcut works. The test went to your band, but the band didn't confirm it."
        case .refused:
            return "The shortcut works, but your band didn't show the test."
        case .dropped:
            return "The shortcut works, but the connection to your band dropped before it confirmed the test."
        case .waiting:
            return "The shortcut works. The test shows on your band if it's back within 10 minutes."
        case .expired:
            return "The shortcut works, but your band was out of reach for more than 10 minutes, so it didn't show the test."
        case .noBand:
            return hasBand ? "The shortcut works. Send another test to see it on your band."
                : "The shortcut works. Connect your band next."
        }
    }

    /// Texts come from Band texts as Messages; anything else came through Band notifications.
    private static func cameFromNotificationsShortcut(_ relay: RelayStatus) -> Bool {
        guard relay.lastAt != nil, let app = relay.lastApp else { return false }
        return app != .messages
    }

    /// "Last sent to your band 5 minutes ago, from WhatsApp. 12 today."
    private static func lastSent(_ at: Date, app: ForwardedApp?, today: Int, ago: (Date) -> String) -> String {
        var text = "Last sent to your band \(ago(at))"
        if let app, app != .other {
            text += ", from \(app.displayName)"
        }
        text += "."
        if today > 0 { text += " \(today) today." }
        return text
    }
}
