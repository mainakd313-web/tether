// Sends Tether's log to the owner's computer while a problem is being looked into, like the web page's
// diagnostics relay (tools/serve.mjs). It is off unless a private link turned it on:
//   tether://relay?to=<https address of /__log>&key=<relay key>   turns it on
//   tether://relay?off                                             turns it off
// The published app holds no address and no key. The log never contains message text.
import Foundation

final class LogRelay {
    static let shared = LogRelay()

    private let defaults = UserDefaults.standard
    private static let urlKey = "relay.url"
    private static let keyKey = "relay.key"
    private var pending: [String] = []
    private var timer: Timer?
    private var sending = false

    var isOn: Bool { endpoint != nil }

    private var endpoint: (url: URL, key: String)? {
        guard let text = defaults.string(forKey: Self.urlKey), let url = URL(string: text), url.scheme == "https",
              let key = defaults.string(forKey: Self.keyKey), !key.isEmpty else { return nil }
        return (url, key)
    }

    /// Handles a tether://relay link. Returns a note for the screen, or nil for any other link.
    func configure(from url: URL) -> String? {
        guard url.scheme == "tether", url.host == "relay" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if items.contains(where: { $0.name == "off" }) {
            defaults.removeObject(forKey: Self.urlKey)
            defaults.removeObject(forKey: Self.keyKey)
            pending.removeAll()
            return "Tether no longer sends its log."
        }
        guard let to = items.first(where: { $0.name == "to" })?.value, let target = URL(string: to),
              target.scheme == "https",
              let key = items.first(where: { $0.name == "key" })?.value, key.count >= 20 else {
            return "That link isn't complete."
        }
        defaults.set(target.absoluteString, forKey: Self.urlKey)
        defaults.set(key, forKey: Self.keyKey)
        return "Tether now sends its log to your computer."
    }

    /// Each new log line, on the main thread.
    func add(_ line: String) {
        guard isOn else { return }
        pending.append(line)
        if pending.count > 3000 { pending.removeFirst(pending.count - 3000) }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.flush() }
        }
    }

    private func flush() {
        guard !sending, !pending.isEmpty, let endpoint else { return }
        let lines = pending
        pending.removeAll()
        var request = URLRequest(url: endpoint.url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue(endpoint.key, forHTTPHeaderField: "X-Relay-Key")
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((lines.joined(separator: "\n") + "\n").utf8)
        sending = true
        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.sending = false
                // No connection or a server error: keep the lines for the next try. A refusal (wrong key,
                // log full) drops them.
                if error != nil || status >= 500 {
                    self.pending.insert(contentsOf: lines, at: 0)
                    if self.pending.count > 3000 { self.pending.removeFirst(self.pending.count - 3000) }
                }
            }
        }.resume()
    }
}
