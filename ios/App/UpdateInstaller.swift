// Has siboot install Tether again, in one tap. An update, 7 more days and Apple Health's permission are all the same
// install: the newest build, signed again with HealthKit on. The button opens a-Shell mini with a line that a-Shell
// runs by itself: an ashellmini: link runs the command it carries, as if it were typed (a-Shell's SceneDelegate,
// openURLContexts). The line runs Tether's helper (tools/siboot/tether.sh), the same one as the button on Tether's
// web page. It comes from that page, so a fix to it reaches this build too. It brings siboot up to date, has it fetch
// Tether, turn on HealthKit for it and install it, then opens tether-fit3://siboot?done=<until when Tether opens now>.
// When it stops, its page in a-Shell mini says why and what to do.
//
// a-Shell runs one command at a time, and iOS stops it while another app is in front. So the line carries the moment
// of the tap: a second tap waits behind the first run and is skipped once that run went well, and one that waited too
// long is skipped too. While an install is under way, Tether says to go back to a-Shell mini.
import Fit3Kit
import Foundation
import UIKit

@MainActor
final class UpdateInstaller: ObservableObject {
    static let shared = UpdateInstaller()

    /// Tether's web page: its Renew button works even when this install no longer opens.
    static let webPage = URL(string: "https://mainakd313-web.github.io/tether/")!
    nonisolated static let script = "https://mainakd313-web.github.io/tether/tether.sh"

    /// When an install was last handed to a-Shell mini, until Tether was installed again or it's too old to wait for.
    @Published private(set) var handoff: Date?
    /// Shows the Version pop-up over the app (ContentView). Every way to it sets this, so there is only ever one.
    @Published var showVersion = false

    /// How long a hand-off is waited for. The helper skips a tap older than this (tools/siboot/tether.py, STALE).
    nonisolated static let wait: TimeInterval = 15 * 60

    private let defaults = UserDefaults.standard
    private static let handoffKey = "installer.handoff"
    /// The end of the install Tether last opened as (Unix seconds), and its build: a later end means a new install.
    private static let untilKey = "installer.until"
    private static let buildKey = "installer.build"
    /// The hand-off whose early return to Tether is in the log already.
    private var returnNoted: Date?
    /// This install is another one than Tether last opened as: nil until it was compared. Once is enough, because an
    /// install starts Tether anew.
    private var isNew: Bool?
    /// The build this install updated Tether to, when it did.
    private var updatedTo: Int?
    /// This install's news was said.
    private var said = false

    private init() {
        // Up to build 41 only Turn on Apple Health was waited for.
        defaults.removeObject(forKey: "appleHealth.handoff")
        if let at = defaults.object(forKey: Self.handoffKey) as? Date, Elapsed.seconds(since: at) < Self.wait {
            handoff = at
        } else {
            // One noted while the iPhone's date was ahead would be waited for again once that date comes.
            defaults.removeObject(forKey: Self.handoffKey)
        }
    }

    // MARK: - Starting

    /// What a-Shell mini runs: the helper, by a-Shell's dash as siboot's own install line is, with the tap's Unix time.
    nonisolated static func command(at tap: Date = Date()) -> String {
        "curl -fsSL \(script) | sh -s \(Int(tap.timeIntervalSince1970))"
    }

    /// a-Shell mini answers to ashellmini and ashell, the full a-Shell only to ashell. Mini comes first, so it
    /// is the one that opens when both are installed.
    nonisolated static let schemes = ["ashellmini", "ashell"]

    /// "ashellmini:curl%20-fsSL%20https://…%20%7C%20sh…": the command, percent-encoded, after the scheme.
    nonisolated static func link(scheme: String, command: String) -> URL? {
        guard let encoded = command.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: scheme + ":" + encoded)
    }

    /// Opens a-Shell mini (or a-Shell), which runs the helper as if it were typed. False when neither is installed.
    func start() async -> Bool {
        let tap = Date()
        for scheme in Self.schemes {
            guard let url = Self.link(scheme: scheme, command: Self.command(at: tap)) else { continue }
            if await UIApplication.shared.open(url) {
                handoff = tap
                defaults.set(tap, forKey: Self.handoffKey)
                Logbook.shared.add("install: handed to \(scheme == "ashellmini" ? "a-Shell mini" : "a-Shell")")
                return true
            }
        }
        Logbook.shared.add("install: a-Shell mini didn't open")
        return false
    }

    /// An install is under way, as far as Tether knows.
    func isWaiting(at now: Date) -> Bool {
        Elapsed.seconds(since: handoff, now: now) < Self.wait
    }

    // MARK: - Coming back

    /// Tether came to the front: says so when it was installed again since it last opened, however that was done.
    func resume(now: Date = Date()) {
        let first = defaults.object(forKey: Self.untilKey) == nil
        if isNew == nil, compareInstall() {
            let waiting = handoff != nil
            endHandoff()
            // The first time there is nothing to compare with, so only an install that was waited for is news.
            if waiting || !first { say() }
        }
        guard let handoff else { return }
        let waited = Elapsed.seconds(since: handoff, now: now)
        if waited >= Self.wait {
            endHandoff()
            Logbook.shared.add("install: not installed again within \(Int(Self.wait / 60)) minutes")
        } else if returnNoted != handoff, waited > 1 {
            // Back before the install ended: a-Shell stops while Tether is in front, so it waits.
            returnNoted = handoff
            Logbook.shared.add("install: back in Tether \(Int(waited)) s after the hand-off, not installed again yet")
        }
    }

    /// tether-fit3://siboot?done=1767340000, opened by the helper once siboot installed Tether again or, when that
    /// failed, refreshed it: until when Tether opens now, 1 when the helper can't tell. Any app can open such an
    /// address, so nothing is said unless Tether was waiting for an install, this one is new, or it opens for longer.
    func opened(_ url: URL) {
        guard url.scheme?.lowercased() == "tether-fit3", url.host?.lowercased() == "siboot" else { return }
        let waiting = handoff != nil
        endHandoff()
        let new = compareInstall()
        let done = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "done" }?.value
        let longer = UpdateCheck.shared.tell(done)
        if longer, let until = UpdateCheck.signedUntil {
            // Refreshed, not installed: the same Tether goes on, perhaps one that has said its news already.
            said = false
            updatedTo = nil
            Logbook.shared.add("install: renewed without a new install, opens until \(Self.logDay(until))")
            Reminders.refreshInstall()
        }
        if new || waiting || longer { say() }
    }

    /// Whether this install is another one than Tether last opened as: a later end, or another build.
    private func compareInstall() -> Bool {
        if let isNew { return isNew }
        guard let until = UpdateCheck.profileEnd else { return false }
        let known = defaults.double(forKey: Self.untilKey), had = defaults.integer(forKey: Self.buildKey)
        let build = UpdateCheck.installedBuild
        let new = until.timeIntervalSince1970 > known + 60 || build != had
        isNew = new
        if new {
            updatedTo = had > 0 && build > had ? build : nil
            defaults.set(until.timeIntervalSince1970, forKey: Self.untilKey)
            defaults.set(build, forKey: Self.buildKey)
            Logbook.shared.add("install: build \(build), opens until \(Self.logDay(until))")
        }
        return new
    }

    private func endHandoff() {
        handoff = nil
        defaults.removeObject(forKey: Self.handoffKey)
    }

    /// Says once that Tether was installed again. When Turn on Apple Health was waiting for it, that page comes up
    /// instead and says more.
    private func say() {
        guard !said, let until = UpdateCheck.signedUntil else { return }
        said = true
        AppleHealth.shared.installedAgain()
        guard !AppleHealth.shared.showSheet else { return }
        BandManager.shared.notice = Self.sentence(until: until, updatedTo: updatedTo)
    }

    /// "Tether is renewed. It opens until Saturday 2 January at 14:05."
    nonisolated static func sentence(until: Date, updatedTo build: Int?) -> String {
        (build.map { "Tether is updated to build \($0)." } ?? "Tether is renewed.") + " It opens until \(day(until))."
    }

    /// "Saturday 2 January at 14:05", in the iPhone's own order and clock.
    nonisolated static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }

    private static func logDay(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
    }
}
