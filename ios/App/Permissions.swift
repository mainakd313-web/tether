// Tether for iPhone. The three permissions Tether asks for inside the app: Bluetooth for the band,
// notifications for the self-test and Tether's own notes, and location while in use for the weather on
// the band. The screens show their state and ask for them one after another on first launch.
import CoreBluetooth
import CoreLocation
import UIKit
import UserNotifications

@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()

    enum State: Equatable { case notAsked, allowed, denied }

    @Published private(set) var bluetooth: State
    @Published private(set) var notifications: State
    @Published private(set) var location: State

    private let locationManager: CLLocationManager
    private let locationDelegate = LocationAuthorizationDelegate()
    private var bluetoothWaiters: [Waiter<Bool>] = []
    private var locationWaiters: [Waiter<Bool>] = []
    /// The longest a request waits for its system prompt to be answered before carrying on.
    private static let promptTimeout: TimeInterval = 120

    private init() {
        let manager = CLLocationManager()
        locationManager = manager
        bluetooth = Permissions.bluetoothNow()
        notifications = .notAsked
        location = Permissions.state(of: manager.authorizationStatus)
        manager.delegate = locationDelegate
        Task { await self.refresh() }
    }

    /// Reads all three again. Tether calls this whenever it comes to the front.
    func refresh() async {
        bluetoothDidChange()
        locationDidChange()
        let status = await LocalNotifier.shared.status()
        notifications = Self.state(of: status)
    }

    /// Starts Tether's Bluetooth if it isn't running yet, which shows the system prompt the first time.
    /// Returns once the person has answered, or at once if they already did.
    func requestBluetooth() async -> State {
        bluetoothDidChange()
        guard bluetooth == .notAsked else { return bluetooth }
        let waiter = Waiter<Bool>()
        bluetoothWaiters.append(waiter)
        BandManager.shared.start(relaunchedForBluetooth: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.promptTimeout) { waiter.finish(false) }
        _ = await waiter.wait(cancelled: false)
        bluetoothDidChange()
        return bluetooth
    }

    /// Alerts, sounds and badges.
    func requestNotifications() async -> State {
        var status = await LocalNotifier.shared.status()
        if status == .notDetermined {
            _ = await LocalNotifier.shared.requestAuthorization()
            status = await LocalNotifier.shared.status()
        }
        notifications = Self.state(of: status)
        return notifications
    }

    /// Location while Tether is in use, for the weather on the band.
    func requestLocation() async -> State {
        locationDidChange()
        guard location == .notAsked else { return location }
        let waiter = Waiter<Bool>()
        locationWaiters.append(waiter)
        locationManager.requestWhenInUseAuthorization()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.promptTimeout) { waiter.finish(false) }
        _ = await waiter.wait(cancelled: false)
        locationDidChange()
        return location
    }

    /// Opens Tether's page in the Settings app.
    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// BandManager calls this when Bluetooth's state changes, which is also when the prompt is answered.
    func bluetoothDidChange() {
        let now = Self.bluetoothNow()
        if bluetooth != now { bluetooth = now }
        if now != .notAsked { finish(&bluetoothWaiters) }
    }

    func locationDidChange() {
        let now = Self.state(of: locationManager.authorizationStatus)
        if location != now { location = now }
        if now != .notAsked { finish(&locationWaiters) }
    }

    private func finish(_ waiters: inout [Waiter<Bool>]) {
        let answered = waiters
        waiters.removeAll()
        for waiter in answered { waiter.finish(true) }
    }

    nonisolated static func bluetoothNow() -> State {
        switch CBManager.authorization {
        case .allowedAlways: return .allowed
        case .denied, .restricted: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    nonisolated static func state(of status: CLAuthorizationStatus) -> State {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: return .allowed
        case .denied, .restricted: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    nonisolated static func state(of status: UNAuthorizationStatus) -> State {
        switch status {
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }
}

/// CoreLocation's delegate. CoreLocation calls it on the main thread but outside Swift's main actor, so it
/// hops onto it.
private final class LocationAuthorizationDelegate: NSObject, CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in Permissions.shared.locationDidChange() }
    }
}
