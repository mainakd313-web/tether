// Tether for iPhone. The small helper that lets a task wait for an answer, a timeout or its own cancellation,
// whichever comes first.
import Foundation

/// One waiting task and the value that ends its wait: an answer, a timeout or the task's cancellation,
/// whichever comes first. Later values are ignored. Safe to use from any thread.
final class Waiter<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var result: Value?

    /// Waits for the first value. If the task is cancelled first, the wait ends with `cancelled`.
    func wait(cancelled: Value) async -> Value {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value, Never>) in
                self.install(continuation)
            }
        } onCancel: {
            self.finish(cancelled)
        }
    }

    /// Ends the wait with `value`, unless it has already ended.
    func finish(_ value: Value) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = value
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }

    private func install(_ waiting: CheckedContinuation<Value, Never>) {
        lock.lock()
        if let result {
            lock.unlock()
            waiting.resume(returning: result)
            return
        }
        continuation = waiting
        lock.unlock()
    }
}
