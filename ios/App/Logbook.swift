// Tether's diagnostics log: the latest lines for the Log screen, and a file the person can share.
// It records what Tether and the band said to each other, never the text of messages, what the band measured
// or its serial number. The file stays on this iPhone: it's left out of backups and can't be read before the
// first unlock after a restart.
import Fit3Kit
import Foundation

final class Logbook: ObservableObject {
    static let shared = Logbook()

    /// The newest 800 lines. Updated at most about four times a second.
    @Published private(set) var lines: [String] = []
    let fileURL: URL

    private let maxLines = 800
    private let maxFileBytes = 2_000_000
    private let stamp: DateFormatter
    private var handle: FileHandle?
    private var unpublished: [String] = []
    private var publishScheduled = false

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Tether", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("tether-log.txt")
        stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = .autoupdatingCurrent   // follows a flight while Tether runs
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        if FileManager.default.fileExists(atPath: fileURL.path) { protectFile() }
        removeReadings()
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
        unpublished.removeAll()
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func append(_ line: String) {
        write(line + "\n")
        unpublished.append(line)
        if unpublished.count > maxLines { unpublished.removeFirst(unpublished.count - maxLines) }
        guard !publishScheduled else { return }
        publishScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.publish() }
    }

    /// Hands the lines that came in since the last time to the screen, all at once.
    private func publish() {
        publishScheduled = false
        guard !unpublished.isEmpty else { return }
        var next = lines
        next.append(contentsOf: unpublished)
        unpublished.removeAll()
        if next.count > maxLines { next.removeFirst(next.count - maxLines) }
        lines = next
    }

    private func write(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if handle == nil {
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil,
                                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                protectFile()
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

    /// Keeps the newer half of the file once it grows past the limit, starting at a whole line.
    private func trim() {
        try? handle?.close()
        handle = nil
        guard let data = try? Data(contentsOf: fileURL) else { return }
        var tail = data.suffix(maxFileBytes / 2)
        if let newline = tail.firstIndex(of: 0x0A) { tail = tail[tail.index(after: newline)...] }
        try? Data(tail).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        protectFile()
    }

    /// Earlier builds wrote the start of every health message into the file, readings included, and the band's
    /// serial number. Takes them out, once for each install: one of those builds may have been put on in between. A file
    /// that can't be read yet, before the first unlock after a restart, waits for the next launch.
    private func removeReadings() {
        let key = "log.withoutReadings", install = Bundle.main.bundlePath
        guard UserDefaults.standard.string(forKey: key) != install else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL) else { return }
            let clean = BandSession.withoutReadings(String(decoding: data, as: UTF8.self))
            do {
                try Data(clean.utf8).write(to: fileURL,
                                           options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                return
            }
            protectFile()
        }
        UserDefaults.standard.set(install, forKey: key)
    }

    /// Out of backups, and locked until the first unlock after a restart. A rewritten file needs it again.
    private func protectFile() {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                               ofItemAtPath: fileURL.path)
        var url = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
