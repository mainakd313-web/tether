// Rings the band for incoming calls, including calls from apps that use the iPhone's call screen.
// iOS doesn't tell apps who is calling, so the band shows "Incoming call". iOS only reports calls
// while Tether is running: in the foreground, or in the background after the band or a message
// automation woke it.
import CallKit
import Fit3Kit
import Foundation

final class CallMonitor: NSObject, CXCallObserverDelegate {
    static let shared = CallMonitor()

    private let observer = CXCallObserver()
    private var calls = CallTracker()

    func start() {
        observer.setDelegate(self, queue: .main)
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let band = BandManager.shared
        switch calls.update(call.uuid, outgoing: call.isOutgoing, connected: call.hasConnected, ended: call.hasEnded) {
        case .ringing?:
            band.callRinging()
        case .answered?:
            band.callAnswered()
        case .ended(let missed)?:
            band.callEnded(missed: missed)
        case nil:
            break
        }
    }
}
