// Rings the band for incoming calls, including calls from apps that use the iPhone's call screen.
// iOS doesn't tell apps who is calling, so the band shows "Incoming call". iOS reports a call only while Tether is
// awake: on screen, with Keep Tether running on, or for the moment after the band or a message woke it. What happened
// meanwhile comes all at once then.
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
            band.callAnswered()   // the band stays quiet then, also when another call still rings
        case .ended(let missed, let rang)?:
            band.callEnded(missed: missed, rang: rang)
            ringForAnother(than: call, in: callObserver.calls)
        case nil:
            break
        }
    }

    /// Two calls can ring at once. When one of them is over, the band rings on for the other: iOS knows which there are.
    private func ringForAnother(than call: CXCall, in calls: [CXCall]) {
        let another = calls.contains { other in
            other.uuid != call.uuid && !other.isOutgoing && !other.hasConnected && !other.hasEnded
        }
        if another { BandManager.shared.callRinging() }
    }
}
