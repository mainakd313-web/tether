// Tether for iPhone. Messages that wait for the band while it's out of reach, and the small helper that
// lets a task wait for an answer, a timeout or its own cancellation, whichever comes first.
import Fit3Kit
import Foundation

/// Messages waiting for the band. In memory only: at most 20, each kept 10 minutes, oldest dropped first.
/// BandManager sends them in order as soon as the band is ready again, before a sync starts.
struct Outbox {
    struct Item: Equatable {
        let title: String
        let text: String
        let app: ForwardedApp
        /// When it reached Tether. The band shows this time, and the item expires 10 minutes after it.
        let at: Date
        /// It came from the Shortcuts action, so it counts in RelayStatus.
        let fromShortcut: Bool
        /// It went out once already, on a link that dropped before the band answered.
        var retried = false
    }

    static let capacity = 20
    static let lifetime: TimeInterval = 10 * 60

    /// Oldest first.
    private(set) var items: [Item] = []

    var count: Int { items.count }

    /// Adds a message in time order. Returns how many were dropped: expired ones, then the oldest while
    /// more than 20 wait.
    @discardableResult
    mutating func add(_ item: Item, now: Date) -> Int {
        var dropped = expire(now: now)
        let index = items.firstIndex { $0.at > item.at } ?? items.count
        items.insert(item, at: index)
        while items.count > Self.capacity {
            items.removeFirst()
            dropped += 1
        }
        return dropped
    }

    /// Drops messages older than 10 minutes. Returns how many.
    @discardableResult
    mutating func expire(now: Date) -> Int {
        let before = items.count
        items.removeAll { now.timeIntervalSince($0.at) > Self.lifetime }
        return before - items.count
    }

    /// Everything still worth sending, oldest first. The outbox is empty afterwards.
    mutating func takeAll(now: Date) -> [Item] {
        expire(now: now)
        let all = items
        items.removeAll()
        return all
    }

    mutating func removeAll() {
        items.removeAll()
    }
}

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
