// Asks iOS to run Tether now and then in the background to sync the band, on top of the times the band
// itself wakes Tether. iOS decides when: usually a few times a day, more often for apps used often.
import BackgroundTasks
import Foundation

enum BackgroundRefresh {
    /// Read from Info.plist rather than written here: SideStore may rename the app's identifiers when it
    /// installs Tether, and iOS only runs tasks whose name is listed there.
    static let identifier: String = {
        let listed = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        return listed.first { $0.hasSuffix(".refresh") } ?? listed.first ?? "app.tether.fit3.refresh"
    }()

    static func register() {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
        if !registered { Logbook.shared.add("background refresh not available (\(identifier))") }
    }

    /// Asks for the next run in 15 minutes or later. Tether asks at launch, when it goes to the background
    /// and at the start of every run.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Logbook.shared.add("background refresh not scheduled: \(error.localizedDescription)")
        }
    }

    /// BandManager.backgroundRefresh keeps within about 24 seconds, inside the time iOS gives.
    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        let work = Task { @MainActor in
            let synced = await BandManager.shared.backgroundRefresh()
            task.setTaskCompleted(success: synced)
        }
        task.expirationHandler = { work.cancel() }
    }
}
