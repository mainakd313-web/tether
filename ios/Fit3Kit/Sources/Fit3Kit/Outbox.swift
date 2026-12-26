// Tether for iPhone. Messages that wait for the band while it's out of reach, and the words of a message that
// comes without a text or without a sender.
import Foundation

/// Messages waiting for the band. In memory only: at most `capacity`, each kept 10 minutes, oldest dropped first.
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
            // Where a picture was, there may be a character that stands for it and that the band can't draw.
            var text = message.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = sender.isEmpty || (text.isEmpty && !chat) ? app.displayName : sender
            if text.isEmpty { text = chat ? "Sent an attachment" : sender }
            if text.isEmpty { text = "New notification" }
            self.init(title: title, text: text, app: app, at: at, fromShortcut: true)
        }
    }

    /// More than a busy group writes in those 10 minutes. The band shows that many in about 8 seconds.
    public static let capacity = 50
    public static let lifetime: TimeInterval = 10 * 60

    /// Oldest first.
    public private(set) var items: [Item] = []

    public init() {}

    public var count: Int { items.count }

    /// Adds a message in time order. Returns the dropped ones: expired, then the oldest while too many wait.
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

/// Tells a message that comes twice from two that say the same. A text comes twice when both shortcuts bring it, and any
/// message when its shortcut ran twice. Three pictures in a row, or "ok" once more, are new messages.
public struct RecentMessages {
    /// Through the other shortcut the same message comes a little later.
    public static let window: TimeInterval = 30
    /// The same words again through the same shortcut are a new message, unless they come as quickly as this.
    public static let repeatWindow: TimeInterval = 3

    /// What the messages said is only kept as a number.
    private var seen: [(words: Int, app: ForwardedApp, at: Date)] = []

    public init() {}

    /// Whether this one is on the band already. Remembers it when it isn't.
    public mutating func isDuplicate(_ item: Outbox.Item, now: Date) -> Bool {
        var hasher = Hasher()
        hasher.combine(item.title)
        hasher.combine(item.text)
        let words = hasher.finalize()
        seen.removeAll { Elapsed.seconds(since: $0.at, now: now) > Self.window }
        for other in seen where other.words == words {
            if other.app == item.app {
                if Elapsed.seconds(since: other.at, now: now) < Self.repeatWindow { return true }
            } else if other.app == .messages || item.app == .messages {
                return true
            }
        }
        seen.append((words: words, app: item.app, at: now))
        return false
    }
}
