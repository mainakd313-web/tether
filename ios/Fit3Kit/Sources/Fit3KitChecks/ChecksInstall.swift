// Tether for iPhone. Checks for the end of an install and its reminders (InstallEnd), run by main.swift: weeks with the
// Renew button, weeks with siboot's Refresh, which Tether can't see, the last day at night, and what the helper tells.
import Foundation
import Fit3Kit

func runInstallChecks() {
    InstallChecks.ends()
    InstallChecks.told()
    InstallChecks.renewing()
    InstallChecks.refreshing()
    InstallChecks.forgetting()
    InstallChecks.lastDay()
}

private enum InstallChecks {
    static let hour: TimeInterval = 3600
    static let day: TimeInterval = 86_400
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        return c
    }()

    static func at(_ text: String) -> Date { iso.date(from: text.replacingOccurrences(of: " ", with: "T") + ":00+05:30")! }
    static func text(_ date: Date) -> String {
        let p = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%02d-%02d %02d:%02d", p.month!, p.day!, p.hour!, p.minute!)
    }

    /// The iPhone's notifications, as Reminders.swift plans them each time Tether starts or opens.
    struct Phone {
        var waiting: [String: Date] = [:]
        var shown: [(id: String, at: Date)] = []
        var planned: Date?

        mutating func pass(to now: Date) {
            for (id, date) in waiting.sorted(by: { $0.value < $1.value }) where date <= now {
                shown.append((id, date))
                waiting[id] = nil
            }
        }

        mutating func tether(_ end: InstallEnd, now: Date, inFront: Bool = true) {
            pass(to: now)
            let plan = end.reminders(planned: planned, now: now, inFront: inFront, calendar: calendar)
            switch plan.first {
            case .none: break
            case .now:
                shown.append(("first", now))
                planned = end.until
            case .at(let date):
                waiting["first"] = date
                planned = end.until
            }
            waiting["end"] = plan.end
            for (n, date) in plan.later.enumerated() { waiting["later\(n)"] = date }
        }

        func times(_ id: String? = nil) -> [String] { shown.filter { id == nil || $0.id == id }.map { text($0.at) } }
    }

    static func ends() {
        let inside = at("2027-01-02 14:00"), later = at("2027-01-08 15:00")
        check(InstallEnd(inside: nil, told: later) == nil, "an install without a profile has no end")
        check(InstallEnd(inside: inside, told: nil)?.until == inside && InstallEnd(inside: inside, told: later)?.until == later
              && InstallEnd(inside: later, told: inside)?.until == later, "the later end counts, the profile's or the one told")
        guard let end = InstallEnd(inside: inside, told: nil) else { return }
        let before = at("2026-12-26 14:00")
        check(end.state(now: at("2026-12-31 13:59"), startedAt: before) == .open
              && end.state(now: at("2026-12-31 14:01"), startedAt: before) == .soon, "an install ends soon in its last two days")
        check(end.state(now: at("2027-01-02 14:30"), startedAt: before) == .over,
              "a Tether that ran through the end won't open again")
        check(end.state(now: at("2027-01-03 09:00"), startedAt: at("2027-01-03 08:59")) == .renewed,
              "one that iOS started after the end was renewed by siboot")
    }

    static func told() {
        let now = at("2027-01-01 15:00"), end = at("2027-01-08 15:00")
        func tell(_ date: Date) -> Date? { InstallEnd.told(String(Int64(date.timeIntervalSince1970)), now: now) }
        check(tell(end) == end, "the end the helper tells")
        check([nil, "", "1", "-5", "soon", "99999999999999999999", "1.5", " 1799999999"].allSatisfy { InstallEnd.told($0, now: now) == nil }
              && tell(now) == nil && tell(now.addingTimeInterval(-60)) == nil && tell(now.addingTimeInterval(9 * day)) == nil,
              "anything but a moment in the next 8 days is ignored")
    }

    /// The owner taps the button some hours after each reminder: a new install, with a new end inside.
    static func renewing() {
        for hours in [0.1, 3, 20] {
            var phone = Phone(), installed = at("2026-12-26 14:00"), now = installed, seen = 0, notice = Double.infinity
            while now < at("2027-03-01 00:00") {
                phone.tether(InstallEnd(inside: installed.addingTimeInterval(7 * day), told: nil)!, now: now, inFront: true)
                if phone.shown.count > seen {
                    seen = phone.shown.count
                    let reminded = phone.shown[seen - 1].at
                    notice = min(notice, installed.addingTimeInterval(7 * day).timeIntervalSince(reminded))
                    installed = max(now, reminded.addingTimeInterval(hours * hour))
                    now = installed
                } else {
                    now = now.addingTimeInterval(0.4 * hour)
                }
            }
            let hoursOfDay = phone.shown.map { calendar.component(.hour, from: $0.at) }
            check(phone.shown.allSatisfy { $0.id == "first" } && phone.shown.count >= 9 && phone.shown.count <= 12
                  && hoursOfDay.allSatisfy { (9..<21).contains($0) } && notice >= day,
                  "renewed \(hours) hours after each reminder: one a week, by day, a day ahead (\(phone.times()), \(notice / hour) h)")
        }
    }

    /// The owner refreshes in siboot instead: Tether never sees the new end.
    static func refreshing() {
        for hours in [0.1, 3, 20] {
            var phone = Phone(), opens = at("2027-01-02 14:00"), now = at("2026-12-26 14:00"), seen = 0, notice = Double.infinity
            let end = InstallEnd(inside: opens, told: nil)!
            while now < at("2027-02-10 00:00") {
                phone.tether(end, now: now, inFront: true)
                let reminders = phone.shown.filter { $0.id != "end" }
                if reminders.count > seen {
                    seen = reminders.count
                    notice = min(notice, opens.timeIntervalSince(reminders[seen - 1].at))
                    let refreshed = reminders[seen - 1].at.addingTimeInterval(hours * hour)
                    opens = refreshed.addingTimeInterval(7 * day)
                    now = max(now, refreshed)
                } else {
                    now = now.addingTimeInterval(0.4 * hour)
                }
            }
            check(seen == 7 && phone.times("end") == ["01-02 14:01"] && notice >= day - 1,
                  "refreshed \(hours) hours after each reminder: every six days, a day ahead (\(phone.times()), \(notice / hour) h)")
        }
        // A refresh made by the Renew button's helper is told: the new end counts from then on.
        var phone = Phone()
        phone.tether(InstallEnd(inside: at("2027-01-02 14:00"), told: nil)!, now: at("2026-12-26 14:00"))
        phone.tether(InstallEnd(inside: at("2027-01-02 14:00"), told: at("2027-01-08 15:00"))!, now: at("2027-01-01 15:00"))
        phone.pass(to: at("2027-01-08 16:00"))
        check(phone.times() == ["01-01 14:00", "01-07 15:00", "01-08 15:01"] && phone.shown.map(\.id) == ["first", "first", "end"],
              "a refresh Tether is told about moves the reminders (\(phone.times()))")
    }

    /// Tether isn't opened any more after the install.
    static func forgetting() {
        var phone = Phone()
        phone.tether(InstallEnd(inside: at("2027-01-02 14:00"), told: nil)!, now: at("2026-12-26 14:00"))
        phone.pass(to: at("2027-06-01 00:00"))
        check(phone.shown.map(\.id) == ["first", "end", "later0", "later1"]
              && phone.times() == ["01-01 14:00", "01-02 14:01", "01-07 14:00", "01-13 14:00"],
              "a forgotten Tether: a day ahead, at the end, and twice after it (\(phone.times()))")
        for (until, expected) in [("2027-01-02 07:30", "12-31 19:00"), ("2027-01-02 09:00", "01-01 09:00"),
                                  ("2027-01-02 20:59", "01-01 20:59"), ("2027-01-02 23:10", "01-01 19:00")] {
            var phone = Phone()
            phone.tether(InstallEnd(inside: at(until), told: nil)!, now: at("2026-12-26 14:00"))
            phone.pass(to: at("2027-01-01 23:59"))
            check(phone.times() == [expected], "an install that ends \(until) reminds \(expected)")
        }
    }

    static func lastDay() {
        let end = InstallEnd(inside: at("2027-01-02 14:00"), told: nil)!
        var phone = Phone()
        phone.tether(end, now: at("2026-12-26 14:00"))
        for moment in ["2027-01-01 14:00", "2027-01-01 14:01", "2027-01-01 14:05", "2027-01-02 13:50"] { phone.tether(end, now: at(moment)) }
        phone.tether(end, now: at("2027-01-02 03:10"), inFront: false)
        check(phone.times() == ["01-01 14:00"], "opening Tether from the reminder, or at night, brings no second one (\(phone.times()))")

        func first(_ now: String, inFront: Bool, until: String = "2027-01-02 14:00") -> InstallEnd.Reminders.First {
            InstallEnd(inside: at(until), told: nil)!.reminders(planned: nil, now: at(now), inFront: inFront, calendar: calendar).first
        }
        check(first("2027-01-01 22:00", inFront: true) == .now, "never reminded and opened late in the evening: now")
        check(first("2027-01-02 03:10", inFront: false) == .at(at("2027-01-02 09:00")), "started by iOS at night: in the morning")
        check(first("2027-01-02 11:00", inFront: false) == .now, "started by iOS by day: now")
        check(first("2027-01-02 03:10", inFront: false, until: "2027-01-02 07:30") == .now, "too short for the morning: now")
        check(first("2027-01-02 13:50", inFront: true) == .none, "ten minutes before the end it is too late for a reminder")
        check(first("2027-01-02 15:00", inFront: true) == .none, "after the end the first reminder is over")
        let past = end.reminders(planned: nil, now: at("2027-01-05 10:00"), inFront: true, calendar: calendar)
        check(past.end == nil && past.later == [at("2027-01-07 14:00"), at("2027-01-13 14:00")],
              "a Tether that still opens after the end is reminded every six days")
    }
}
