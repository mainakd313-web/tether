// Tether for iPhone. The reminders Tether posts itself on the iPhone: a day before this install stops opening (the
// end of the profile siboot signed it with, 7 days after installing with a free Apple Account) and once it has, and,
// once an evening, when the band's battery is low, so it can charge before bed and track the night.
import Fit3Kit
import Foundation

enum Reminders {
    // MARK: The install's end

    static let installID = "reminder.install"
    /// Posted the minute this install ends. iOS shows it by itself, so Tether needn't open for it.
    static let endedID = "reminder.ended"
    /// The end date the "less than a day left" reminder was last posted for, so it comes once per install.
    private static let installPostedKey = "reminder.installPostedFor"

    /// Schedules the reminder about a day before this install stops opening, in the daytime. With less than
    /// that left, it comes now, once per install. Another one is ready for the end itself. Run at launch and
    /// whenever the app comes to the front: a fresh install has a new end date and replaces both.
    @MainActor
    static func refreshInstall(now: Date = Date()) {
        guard let until = UpdateCheck.signedUntil else { return }
        let notifier = LocalNotifier.shared
        guard until > now else {
            notifier.cancelPending(id: installID)
            return
        }
        // Tether opens, so an install that ended was renewed.
        notifier.clearShown(id: endedID)
        Task {
            _ = await notifier.schedule(id: endedID, title: "Tether has stopped opening", body: endedBody,
                                        at: until.addingTimeInterval(60))
        }
        let title = "Renew Tether"
        let body = installBody(until)
        let moment = installMoment(until: until)
        if moment.timeIntervalSince(now) > 60 {
            notifier.clearShown(id: installID)
            Task { _ = await notifier.schedule(id: installID, title: title, body: body, at: moment) }
        } else if until.timeIntervalSince(now) > 15 * 60,
                  UserDefaults.standard.double(forKey: installPostedKey) != until.timeIntervalSince1970 {
            UserDefaults.standard.set(until.timeIntervalSince1970, forKey: installPostedKey)
            Task { _ = await notifier.post(id: installID, title: title, body: body, after: 2) }
        }
    }

    /// A day before the end, kept to the daytime: a moment before 9:00 moves to 19:00 the evening before, one
    /// after 21:00 to 19:00 that evening. Either way the reminder comes at least a day ahead.
    static func installMoment(until: Date, calendar: Calendar = .current) -> Date {
        let target = until.addingTimeInterval(-24 * 3600)
        let hour = calendar.component(.hour, from: target)
        guard hour < 9 || hour >= 21 else { return target }
        let day = hour < 9 ? (calendar.date(byAdding: .day, value: -1, to: target) ?? target) : target
        return calendar.date(bySettingHour: 19, minute: 0, second: 0, of: day) ?? target
    }

    /// Tether can't open any more, so this names its web page, which has the same button.
    static let endedBody = "Your data is safe, so don't delete Tether. To renew it, open mainakd313-web.github.io/tether in Safari and tap Renew Tether."

    /// "This install stops opening on Tuesday at 14:30. Tap here for the button that gives it 7 more days."
    static func installBody(_ until: Date) -> String {
        let day = until.formatted(.dateTime.weekday(.wide))
        let time = until.formatted(date: .omitted, time: .shortened)
        return "This install stops opening on \(day) at \(time). Tap here for the button that gives it 7 more days."
    }

    // MARK: The band's battery

    static let batteryID = "reminder.battery"
    /// The day the battery reminder was last posted, "YYYY-MM-DD".
    private static let batteryDayKey = "reminder.batteryDay"
    /// At or under this the reminder comes, in the evening, unless the band is charging.
    static let lowBattery = 20
    /// The evening: from 18:00 until 23:00.
    static let evening = 18..<23

    /// Posts "Charge your band" once a day when an evening reading is 20% or less and the band isn't charging.
    /// Once the band charges, the reminder is taken back. Only a reading from the last hour counts.
    static func checkBattery(_ reading: BatteryCodec.Reading?, at: Date?, now: Date = Date(),
                             calendar: Calendar = .current) {
        guard let reading, let at, now.timeIntervalSince(at) < 3600 else { return }
        if reading.charging {
            LocalNotifier.shared.cancel(id: batteryID)
            return
        }
        guard reading.percent <= lowBattery, evening.contains(calendar.component(.hour, from: now)) else { return }
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let day = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        guard UserDefaults.standard.string(forKey: batteryDayKey) != day else { return }
        UserDefaults.standard.set(day, forKey: batteryDayKey)
        let body = "Your band's battery is at \(reading.percent)%. Charge it before bed so it can track tonight's sleep."
        Task { _ = await LocalNotifier.shared.post(id: batteryID, title: "Charge your band", body: body, after: 1) }
    }
}
