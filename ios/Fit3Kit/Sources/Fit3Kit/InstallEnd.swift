// Until when this install of Tether opens, as far as Tether can know, and when to remind its owner to renew it.
// An app signed with a free Apple Account opens for 7 days: until the end of the profile it was signed with, which
// lies inside the app. siboot's Refresh gives the iPhone a new profile and leaves the app as it is, so Tether can't
// see that end. The helper behind the Renew button knows it, and tells Tether (tether-fit3://siboot?done=<the end>).
// Pure, so the checks can live through weeks of it.
import Foundation

public struct InstallEnd: Equatable {
    /// The latest end Tether knows of.
    public let until: Date

    public enum State: Equatable {
        /// It opens until then.
        case open
        /// The same, with less than 2 days left.
        case soon
        /// It ended while Tether was running. Tether goes on until iOS closes it, and then won't open.
        case over
        /// It ended before Tether was last started. iOS starts no app whose profile has ended, so siboot renewed it
        /// meanwhile. Until when it opens now can't be seen.
        case renewed
    }

    /// `inside`: the end of the profile inside the app, nil when it carries none (the simulator). `told`: what the
    /// helper said last.
    public init?(inside: Date?, told: Date?) {
        guard let inside else { return nil }
        until = max(inside, told ?? inside)
    }

    /// The end the helper tells: Unix seconds. Any app can open Tether's address, so it counts only when it lies
    /// ahead, and by no more than 8 days: a renewal gives 7.
    public static func told(_ text: String?, now: Date) -> Date? {
        guard let text, let seconds = Int64(text) else { return nil }
        let end = Date(timeIntervalSince1970: TimeInterval(seconds)), ahead = end.timeIntervalSince(now)
        return ahead > 0 && ahead < 8 * 86_400 ? end : nil
    }

    /// `startedAt`: when iOS started Tether.
    public func state(now: Date, startedAt: Date) -> State {
        guard until > now else { return startedAt > until ? .renewed : .over }
        return until.timeIntervalSince(now) < 2 * 86_400 ? .soon : .open
    }

    // MARK: Reminders

    public struct Reminders: Equatable {
        public enum First: Equatable {
            /// It was planned for this end already.
            case none
            case now
            case at(Date)
        }

        /// The reminder a day before the end.
        public var first: First
        /// When to say that the install ended, a minute after it did; nil from then on.
        public var end: Date?
        /// The next two reminders after the first, six days apart. They are for a Tether that siboot's Refresh keeps
        /// open without its knowledge: who refreshes within a day of one has at least a day left at the next.
        public var later: [Date]
    }

    /// What to remind of, and when. `planned`: the end the first reminder was last planned or shown for. `inFront`:
    /// the owner has Tether open; otherwise iOS started it by itself, at any hour.
    public func reminders(planned: Date?, now: Date, inFront: Bool, calendar: Calendar = .current) -> Reminders {
        let moment = dayBefore(calendar)
        var first = Reminders.First.none
        if moment.timeIntervalSince(now) > 60 {
            first = .at(moment)
        } else if until.timeIntervalSince(now) > 15 * 60, planned.map({ abs($0.timeIntervalSince(until)) < 1 }) != true {
            // The last day began without one: Tether wasn't opened before, or wasn't allowed to notify. In the night
            // it waits for the morning, when the install lasts that long.
            first = .now
            if !inFront, !Self.daytime.contains(calendar.component(.hour, from: now)),
               let morning = calendar.nextDate(after: now, matching: DateComponents(hour: Self.daytime.lowerBound),
                                               matchingPolicy: .nextTime),
               until.timeIntervalSince(morning) > 3600 {
                first = .at(morning)
            }
        }
        var next = moment
        repeat { next = Self.sixDays(after: next, calendar) } while next.timeIntervalSince(now) <= 60
        let over = until.addingTimeInterval(60)
        return Reminders(first: first, end: over.timeIntervalSince(now) > 1 ? over : nil,
                         later: [next, Self.sixDays(after: next, calendar)])
    }

    /// Reminders that aren't bound to a minute come between 9:00 and 21:00.
    static let daytime = 9..<21

    /// A day before the end, kept to the daytime: a moment before 9:00 moves to 19:00 the evening before, one after
    /// 21:00 to 19:00 that evening. Either way it comes at least a day ahead.
    func dayBefore(_ calendar: Calendar) -> Date {
        let target = until.addingTimeInterval(-86_400)
        let hour = calendar.component(.hour, from: target)
        guard !Self.daytime.contains(hour) else { return target }
        let day = hour < Self.daytime.lowerBound ? (calendar.date(byAdding: .day, value: -1, to: target) ?? target) : target
        return calendar.date(bySettingHour: 19, minute: 0, second: 0, of: day) ?? target
    }

    private static func sixDays(after date: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 6, to: date) ?? date.addingTimeInterval(6 * 86_400)
    }
}
