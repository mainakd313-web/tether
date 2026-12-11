// Tether's diagnostics log: the latest lines for the Log screen, and a file the person can share.
// It records what Tether and the band said to each other, never the text of messages.
import Foundation

final class Logbook: ObservableObject {
    static let shared = Logbook()

    @Published private(set) var lines: [String] = []
    let fileURL: URL

    private let maxLines = 800
    private let maxFileBytes = 2_000_000
    private let stamp: DateFormatter
    private var handle: FileHandle?

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Tether", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("tether-log.txt")
        stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    }

    func add(_ text: String) {
        let line = "\(stamp.string(from: Date()))  \(text)"
        if Thread.isMainThread {
            append(line)
        } else {
            DispatchQueue.main.async { self.append(line) }
        }
    }

    /// The whole log as text, for sharing.
    func text() -> String {
        try? handle?.synchronize()
        return (try? String(contentsOf: fileURL, encoding: .utf8)) ?? lines.joined(separator: "\n")
    }

    func clear() {
        lines = []
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func append(_ line: String) {
        lines.append(line)
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
        write(line + "\n")
        LogRelay.shared.add(line)
    }

    private func write(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if handle == nil {
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            }
            handle = try? FileHandle(forWritingTo: fileURL)
            _ = try? handle?.seekToEnd()
        }
        guard let handle else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            try? handle.close()
            self.handle = nil
            return
        }
        if let size = try? handle.offset(), size > UInt64(maxFileBytes) { trim() }
    }

    /// Keeps the newer half of the file once it grows past the limit.
    private func trim() {
        try? handle?.close()
        handle = nil
        guard let data = try? Data(contentsOf: fileURL) else { return }
        try? data.suffix(maxFileBytes / 2).write(to: fileURL, options: .atomic)
    }
}
