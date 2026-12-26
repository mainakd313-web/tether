// The phone's tilt, for the glints on the cards' edges (PrismRim): tipping the phone towards you or away slides
// each glint along its edge, as the scroll does, as if the lamp stayed put in the room while the phone moved.
// Core Motion's device motion needs no permission. It runs only while a card is on screen and Tether is in
// front, and never under Reduce Motion or in Low Power Mode.
import Combine
import CoreMotion
import Foundation
import UIKit

@MainActor
final class TiltSource: ObservableObject {
    static let shared = TiltSource()

    /// How far to move the glints along their path, from -maxShift to maxShift (the whole path is 1).
    @Published private(set) var shift: Double = 0

    /// The most the tilt moves a glint, as a share of its path.
    static let maxShift = 0.3
    /// Degrees of tilt from where the phone rests that give the whole shift.
    static let fullTilt = 18.0
    /// How quickly the resting angle follows the phone at 60 updates a second: held still at any angle, the
    /// glints drift back to where the scroll puts them in about two seconds.
    static let settle = 0.008

    private let motion = CMMotionManager()
    private var users = 0
    private var resting: Double?
    private var smoothed = 0.0
    private var observers: [NSObjectProtocol] = []
    /// Tether is in front, as iOS last announced it. The app's own state can't be asked instead: when iOS announces
    /// that Tether is about to leave the front, it still reads active.
    private var front: Bool

    private init() {
        front = UIApplication.shared.applicationState == .active
        // What each notice says about being in front. The last two say nothing about it.
        let notices: [(name: Notification.Name, front: Bool?)] = [
            (UIApplication.didBecomeActiveNotification, true),
            (UIApplication.willResignActiveNotification, false),
            (UIApplication.didEnterBackgroundNotification, false),
            (Notification.Name.NSProcessInfoPowerStateDidChange, nil),
            (UIAccessibility.reduceMotionStatusDidChangeNotification, nil),
        ]
        let center = NotificationCenter.default
        for notice in notices {
            let isFront = notice.front
            observers.append(center.addObserver(forName: notice.name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.heard(front: isFront) }
            })
        }
    }

    private func heard(front: Bool?) {
        if let front { self.front = front }
        update()
    }

    /// A glint came on screen.
    func retain() {
        users += 1
        update()
    }

    /// A glint went off screen.
    func release() {
        users = max(0, users - 1)
        update()
    }

    private var wanted: Bool {
        users > 0 && front && motion.isDeviceMotionAvailable
            && !UIAccessibility.isReduceMotionEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func update() {
        if wanted {
            guard !motion.isDeviceMotionActive else { return }
            resting = nil
            smoothed = 0
            motion.deviceMotionUpdateInterval = 1.0 / 60
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let gravity = data?.gravity else { return }
                MainActor.assumeIsolated { self?.take(gravity) }
            }
        } else if motion.isDeviceMotionActive {
            motion.stopDeviceMotionUpdates()
            resting = nil
            smoothed = 0
            if shift != 0 { shift = 0 }
        }
    }

    /// One reading: how far the phone has tipped from its resting angle, as a shift.
    private func take(_ gravity: CMAcceleration) {
        // Degrees tipped back: 0 held upright, 90 lying face up.
        let pitch = atan2(-gravity.z, -gravity.y) * 180 / .pi
        let rest = resting ?? pitch
        var change = pitch - rest
        if change > 180 { change -= 360 }
        if change < -180 { change += 360 }
        resting = rest + change * Self.settle
        let tipped = min(max(change, -Self.fullTilt), Self.fullTilt)
        // Tipping the top towards you moves the glints on, as a card rising up the screen does.
        let target = -tipped / Self.fullTilt * Self.maxShift
        smoothed += (target - smoothed) * 0.25
        if abs(smoothed - shift) > 0.002 { shift = smoothed }
    }
}
