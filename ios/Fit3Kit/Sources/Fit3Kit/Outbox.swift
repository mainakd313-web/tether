// Tether for iPhone. Messages that wait for the band while it's out of reach, and the words of a message that
// comes without a text or without a sender.
import Foundation

/// Messages waiting for the band. In memory only: at most 20, each kept 10 minutes, oldest dropped first.
/// BandManager sends them in order as soon as the band is ready again, before a sync starts.
public struct Outbox {
    public struct Item: Equatable {
        public let title: String
        public let text: String
        public let app: ForwardedApp
        /// When it reached Tether. The band shows this time, and the item expires 10 minutes after it.
        public let at: Date
        /// It came from the Shortcuts action, so it counts in RelayStatus.
        public let fromShortcut: Bool
        /// It went out once already, on a link that dropped before the band answered.
        public var retried = false

        public init(title: String, text: String, app: ForwardedApp, at: Date, fromShortcut: Bool) {
            self.title = title
            self.text = text
            self.app = app
            self.at = at
            self.fromShortcut = fromShortcut
        }

        /// What the Shortcuts action handed over. In a chat, a message without a text is a picture or another
        /// attachment. From any other app it's a notification that is only a title, such as a reminder: the
        /// title is then what there is to read, under the app's name.
        public init(message: String, from sender: String, app: ForwardedApp, at: Date) {
            let chat = app.category == "msg"
            let title = sender.isEmpty || (message.isEmpty && !chat) ? app.displayName : sender
            var text = message
            if text.isEmpty { text = chat ? "Sent an attachment" : sender }
            if text.isEmpty { text = "New notification" }
            self.init(title: title, text: text, app: app, at: at, fromShortcut: true)
        }
    }

    public static let capacity = 20
    public static let lifetime: TimeInterval = 10 * 60

    /// Oldest first.
    public private(set) var items: [Item] = []

    public init() {}

    public var count: Int { items.count }

    /// Adds a message in time order. Returns the dropped ones: expired, then the oldest while more than 20 wait.
    @discardableResult
    public mutating func add(_ item: Item, now: Date) -> [Item] {
        var dropped = expire(now: now)
        let index = items.firstIndex { $0.at > item.at } ?? items.count
        items.insert(item, at: index)
        while items.count > Self.capacity {
            dropped.append(items.removeFirst())
        }
        return dropped
    }

    /// Drops the messages older than 10 minutes. Returns them, so the screen can say that they won't show.
    @discardableResult
    public mutating func expire(now: Date) -> [Item] {
        let expired = items.filter { now.timeIntervalSince($0.at) > Self.lifetime }
        items.removeAll { now.timeIntervalSince($0.at) > Self.lifetime }
        return expired
    }

    /// Everything still worth sending, oldest first. The outbox is empty afterwards.
    public mutating func takeAll(now: Date) -> [Item] {
        expire(now: now)
        let all = items
        items.removeAll()
        return all
    }

    public mutating func removeAll() {
        items.removeAll()
    }
}
