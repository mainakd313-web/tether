// Tether for iPhone: keeps a Samsung Galaxy Fit3 connected in the background, syncs its health data,
// and shows the phone's messages and calls on the band. Free software under GPL-3.0; see NOTICE.md.
import SwiftUI
import UIKit

@main
struct TetherApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(BandManager.shared)
                .onOpenURL { BandManager.shared.open($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                BandManager.shared.appBecameActive()
                UpdateCheck.shared.checkIfDue()
            case .background: BackgroundRefresh.schedule()
            default: break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // iOS relaunches Tether in the background for its band: the Bluetooth manager must exist before
        // this method returns, so iOS can hand back the link it kept.
        let relaunched = (launchOptions?[.bluetoothCentrals] as? [String])?.isEmpty == false
        BackgroundRefresh.register()
        BandManager.shared.start(relaunchedForBluetooth: relaunched)
        CallMonitor.shared.start()
        return true
    }
}
