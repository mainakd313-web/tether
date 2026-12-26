// Tether for iPhone. The reminders Tether posts itself on the iPhone: a day before this install stops opening (the
// end of the profile siboot signed it with, 7 days after installing with a free Apple Account), when it has, every six
// days after that, for a Tether that siboot's Refresh keeps open unseen, and, once an evening, when the band's battery
// is low, so it can charge before bed and track the night. InstallEnd says when the ones about the install are due.
import Fit3Kit
import Foundation

enum Reminders {
    // MARK: The install's end

    static let installID = "reminder.install"
    /// Posted a minute after this install ends. iOS shows it by itself, so Tether needn't open for it.
    static let endedID = "reminder.ended"
    private static let laterIDs = ["reminder.install.0", "reminder.install.1"]
    /// A tap on one of these opens the Version pop-up.
    static let installIDs = [installID, endedID] + laterIDs
    /// The end date the reminder a day ahead was last planned or posted for, so it comes once per end.
    private static let plannedKey = "reminder.installPostedFor"
    /// Plans are made one after the other, so an older one can't replace a newer one.
    @MainActor private static var planning: Task<Void, Never>?

    /// Plans the reminders for the end Tether knows now. Run at launch (`inFront` false: iOS may have started Tether for
    /// the band, at any hour) and whenever the app comes to the front. A new install or a told end replaces them all.
    @MainActor
    static func refreshInstall(now: Date = Date(), inFront: Bool = true) {
        guard let end = UpdateCheck.end else { return }
        let defaults = UserDefaults.standard, stamp = end.until.timeIntervalSince1970
        let known = defaults.double(forKey: plannedKey)
        let plan = end.reminders(planned: known > 0 ? Date(timeIntervalSince1970: known) : nil, now: now, inFront: inFront)
        let notifier = LocalNotifier.shared
        // Tether opens, so an install that ended was renewed. One that ended while Tether was running wasn't.
        if end.state(now: now, startedAt: UpdateCheck.startedAt) != .over { notifier.clearShown(id: endedID) }
        if known != stamp { ([installID] + laterIDs).forEach { notifier.clearShown(id: $0) } }
        let before = planning
        planning = Task {
            await before?.value
            var planned = false
            switch plan.first {
            case .none: break
            case .now:
                planned = await notifier.post(id: installID, title: renewTitle, body: installBody(end.until), after: 2)
            case .at(let moment):
                planned = await notifier.schedule(id: installID, title: renewTitle, body: installBody(end.until), at: moment)
            }
            // Not when iOS refused it: Tether may be allowed to notify later.
            if planned { defaults.set(stamp, forKey: plannedKey) }
            if let moment = plan.end {
                _ = await notifier.schedule(id: endedID, title: "Tether may have stopped opening", body: endedBody, at: moment)
            }
            for (id, moment) in zip(laterIDs, plan.later) {
                _ = await notifier.schedule(id: id, title: renewTitle, body: laterBody, at: moment)
            }
        }
    }

    static let renewTitle = "Renew Tether"

    /// "This install stops opening on Tuesday at 14:30. Tap here for the button that gives it 7 more days."
    static func installBody(_ until: Date) -> String {
        let day = until.formatted(.dateTime.weekday(.wide))
        let time = until.formatted(date: .omitted, time: .shortened)
        return "This install stops opening on \(day) at \(time). Tap here for the button that gives it 7 more days."
    }

    /// Tether can't open any more, unless siboot refreshed it. So this names its web page, which has the same button.
    static let endedBody = "If Tether no longer opens, don't delete it: your data is safe. Open mainakd313-web.github.io/tether in Safari and tap Renew Tether."

    /// Also true for who lets siboot refresh Tether every day.
    static let laterBody = "Unless siboot renewed Tether in the last few days, it stops opening soon. Tap here for the button, or open mainakd313-web.github.io/tether in Safari."

    // MARK: The band's battery

    static let batteryID = "reminder.battery"
    /// The day the battery reminder was last posted, "YYYY-MM-DD".
    private static let batteryDayKey = "reminder.batteryDay"
    /// At or under this the reminder comes, in the evening, unless the band is charging.
    static let lowBattery = 20
    /// The evening: from 18:00 until 23:00.
    static let evening = 18..<23

    /// Posts "Charge your band" once a day when an evening reading is 20% or less and the band isn't charging.
    /// Once the band charges, or has charged, the reminder is taken back. Only a reading from the last hour counts.
    static func checkBattery(_ reading: BatteryCodec.Reading?, at: Date?, now: Date = Date(),
                             calendar: Calendar = .current) {
        guard let reading, let at, now.timeIntervalSince(at) < 3600 else { return }
        if reading.charging || reading.percent > lowBattery {
            LocalNotifier.shared.cancel(id: batteryID)
            return
        }
        guard evening.contains(calendar.component(.hour, from: now)) else { return }
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let day = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        guard UserDefaults.standard.string(forKey: batteryDayKey) != day else { return }
        UserDefaults.standard.set(day, forKey: batteryDayKey)
        let body = "Your band's battery is at \(reading.percent)%. Charge it before bed so it can track tonight's sleep."
        Task { _ = await LocalNotifier.shared.post(id: batteryID, title: "Charge your band", body: body, after: 1) }
    }
}
