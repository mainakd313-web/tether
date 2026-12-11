// Rings the band for incoming calls, including calls from apps that use the iPhone's call screen.
// iOS doesn't tell apps who is calling, so the band shows "Incoming call". iOS only reports calls
// while Tether is running: in the foreground, or in the background after the band or a message
// automation woke it.
import CallKit
import Foundation

final class CallMonitor: NSObject, CXCallObserverDelegate {
    static let shared = CallMonitor()

    private let observer = CXCallObserver()
    private var ringing: Set<UUID> = []
    private var answered: Set<UUID> = []

    func start() {
        observer.setDelegate(self, queue: .main)
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let band = BandManager.shared
        if call.hasEnded {
            let wasRinging = ringing.remove(call.uuid) != nil
            let wasAnswered = answered.remove(call.uuid) != nil
            if wasRinging || wasAnswered { band.callEnded(missed: wasRinging && !wasAnswered) }
        } else if call.hasConnected {
            if ringing.remove(call.uuid) != nil {
                answered.insert(call.uuid)
                band.callAnswered()
            }
        } else if !call.isOutgoing && ringing.insert(call.uuid).inserted {
            band.callRinging()
        }
    }
}
