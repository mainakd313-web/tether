// Tether for iPhone: keeps a Samsung Galaxy Fit3 connected in the background, syncs its health data,
// and shows the phone's messages, notifications and calls on the band. Free software under GPL-3.0; see
// NOTICE.md.
import SwiftUI
import UIKit

@main
struct TetherApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() { SimStart.prepare() }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(BandManager.shared)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                BandManager.shared.appBecameActive()
                WeatherService.shared.appBecameActive()
                MusicService.shared.appBecameActive()
                KeepAlive.shared.reconcile()
                UpdateCheck.shared.checkIfDue()
                Reminders.refreshInstall()
                BackupManager.shared.runIfDue()
                UpdateInstaller.shared.resume()
                AppleHealth.shared.resumeIfWanted()
                Task { await Permissions.shared.refresh() }
            case .background:
                BackgroundRefresh.schedule()
            default:
                break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Before this returns: the notification delegate, so Tether's banners show while it's open, and
        // the Bluetooth manager with its restoration identifier, so iOS can hand back the link it kept
        // when it brings Tether back for its band. Creating the manager also shows the Bluetooth prompt
        // the first time.
        LocalNotifier.shared.install()
        BackgroundRefresh.register()
        if SimStart.fakeBand {
            BandManager.shared.simulate()
        } else {
            BandManager.shared.start(relaunchedForBluetooth: application.applicationState == .background)
        }
        SimHealth.readBackIfAsked()
        CallMonitor.shared.start()
        KeepAlive.shared.reconcile()
        BackgroundRefresh.schedule()
        Reminders.refreshInstall(inFront: false)
        return true
    }
}
