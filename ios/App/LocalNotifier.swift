// Tether for iPhone. Tether's own notifications on the iPhone: the permission, the self-test's notification,
// the reminders (Reminders.swift), and showing Tether's banners while the app is open. It remembers what it posted in
// the last 10 minutes: the "Band notifications" shortcut also brings Tether's own notifications back, and only the
// self-test's code may go through. The rest are dropped, so nothing goes round in a loop.
import Foundation
import UserNotifications

final class LocalNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LocalNotifier()

    private let center = UNUserNotificationCenter.current()
    private let lock = NSLock()
    private static let recentKey = "notifier.recent"
    private static let memory: TimeInterval = 10 * 60

    /// Makes Tether the notification center's delegate. Must run before launching finishes.
    func install() {
        center.delegate = self
    }

    func status() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Asks for alerts, sounds and badges. True when allowed.
    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            Logbook.shared.add("notifications: the permission request failed (\(error.localizedDescription))")
            return false
        }
    }

    /// Schedules a notification `seconds` from now (at least 1). False when iOS refused it.
    func post(id: String, title: String, body: String, after seconds: TimeInterval) async -> Bool {
        remember(body)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            return true
        } catch {
            Logbook.shared.add("notifications: couldn't schedule one (\(error.localizedDescription))")
            return false
        }
    }

    /// Schedules a notification for a moment ahead, such as a reminder. Nothing is remembered: it comes long
    /// after the 10 minutes. False when iOS refused it or the moment has passed.
    func schedule(id: String, title: String, body: String, at moment: Date) async -> Bool {
        let seconds = moment.timeIntervalSinceNow
        guard seconds >= 1 else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            return true
        } catch {
            Logbook.shared.add("notifications: couldn't schedule a reminder (\(error.localizedDescription))")
            return false
        }
    }

    /// Takes a notification that was shown out of Notification Center. One still waiting stays.
    func clearShown(id: String) {
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Takes back a notification, whether it's still waiting or already shown.
    func cancel(id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// True when `text` holds the body of a notification Tether posted in the last 10 minutes.
    func postedRecently(in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return recentBodies().contains { text.contains($0) }
    }

    private func remember(_ body: String) {
        lock.lock()
        defer { lock.unlock() }
        var recent = recentLocked()
        recent[body] = Date().timeIntervalSince1970
        UserDefaults.standard.set(recent, forKey: Self.recentKey)
    }

    private func recentBodies() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(recentLocked().keys)
    }

    /// The remembered bodies still inside the 10 minutes. Kept in UserDefaults, because Shortcuts may bring
    /// one back after iOS has restarted Tether. Call with the lock held.
    private func recentLocked() -> [String: Double] {
        let saved = UserDefaults.standard.dictionary(forKey: Self.recentKey) as? [String: Double] ?? [:]
        let cutoff = Date().timeIntervalSince1970 - Self.memory
        return saved.filter { $0.value > cutoff }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Shows Tether's banners while the app is open, too.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    /// A tap on a reminder about this install opens the Version pop-up, which has the button. The one that copying to
    /// Apple Health has stopped opens that page.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let id = response.notification.request.identifier
            if Reminders.installIDs.contains(id) {
                Task { @MainActor in UpdateInstaller.shared.showVersion = true }
            } else if id == AppleHealth.stoppedID {
                Task { @MainActor in AppleHealth.shared.showSheet = true }
            }
        }
        completionHandler()
    }
}
