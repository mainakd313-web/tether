// Has siboot install Tether again, in one tap. An update, 7 more days and Apple Health's permission are all the same
// install: the newest build, signed again with HealthKit on. The button opens a-Shell mini with a line that a-Shell
// runs by itself: an ashellmini: link runs the command it carries, as if it were typed (a-Shell's SceneDelegate,
// openURLContexts). The line runs Tether's helper (tools/siboot/tether.sh), the same one as the button on Tether's
// web page. It comes from that page, so a fix to it reaches this build too. It brings siboot up to date, has it fetch
// Tether, turn on HealthKit for it and install it, then opens tether-fit3://siboot?done=1. When it stops, its page in
// a-Shell mini says why and what to do.
//
// a-Shell runs one command at a time, and iOS stops it while another app is in front. So the line carries the moment
// of the tap (a tap that waited too long behind another command is skipped), and while an install is under way,
// Tether says to go back to a-Shell mini rather than offering another start.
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
    /// Shows the Version pop-up over the app (ContentView): the reminder that this install ends was tapped.
    @Published var showVersion = false

    /// How long a hand-off is waited for. The helper skips a tap older than this (tools/siboot/tether.py, STALE).
    nonisolated static let wait: TimeInterval = 15 * 60
    /// How soon a start is offered again: an install takes 1 to 3 minutes, and a second tap only queues another run
    /// behind the first in a-Shell.
    nonisolated static let startAgainAfter: TimeInterval = 4 * 60

    private let defaults = UserDefaults.standard
    private static let handoffKey = "installer.handoff"
    /// The end of the install Tether last opened as (Unix seconds), and its build: a later end means a new install.
    private static let untilKey = "installer.until"
    private static let buildKey = "installer.build"
    /// The hand-off whose early return to Tether is in the log already.
    private var returnNoted: Date?
    /// This install's news was shown.
    private var told = false

    private init() {
        // Up to build 41 only Turn on Apple Health was waited for.
        defaults.removeObject(forKey: "appleHealth.handoff")
        if let at = defaults.object(forKey: Self.handoffKey) as? Date, Date().timeIntervalSince(at) < Self.wait {
            handoff = at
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
        handoff.map { now.timeIntervalSince($0) < Self.wait } ?? false
    }

    /// When a start may be offered again, while one is held back.
    func heldUntil(at now: Date) -> Date? {
        guard isWaiting(at: now), let again = handoff?.addingTimeInterval(Self.startAgainAfter), now < again else {
            return nil
        }
        return again
    }

    // MARK: - Coming back

    /// Tether came to the front: says so when it was installed again since it last opened, however that was done.
    func resume(now: Date = Date()) {
        if let until = UpdateCheck.signedUntil {
            let known = defaults.double(forKey: Self.untilKey), had = defaults.integer(forKey: Self.buildKey)
            if until.timeIntervalSince1970 > known + 60 {
                let build = UpdateCheck.installedBuild
                defaults.set(until.timeIntervalSince1970, forKey: Self.untilKey)
                defaults.set(build, forKey: Self.buildKey)
                endHandoff()
                Logbook.shared.add("install: build \(build), opens until \(Self.logDay(until))")
                if known > 0 {
                    AppleHealth.shared.installedAgain()
                    tell(until: until, updatedTo: build > had && had > 0 ? build : nil)
                }
            }
        }
        guard let handoff else { return }
        let waited = now.timeIntervalSince(handoff)
        if waited >= Self.wait {
            endHandoff()
            Logbook.shared.add("install: not installed again within \(Int(Self.wait / 60)) minutes")
        } else if returnNoted != handoff, waited > 1 {
            // Back before the install ended: a-Shell stops while Tether is in front, so it waits.
            returnNoted = handoff
            Logbook.shared.add("install: back in Tether \(Int(waited)) s after the hand-off, not installed again yet")
        }
    }

    /// tether-fit3://siboot?done=1, opened by the helper once siboot installed Tether again.
    func opened(_ url: URL) {
        guard url.scheme?.lowercased() == "tether-fit3", url.host?.lowercased() == "siboot" else { return }
        endHandoff()
        AppleHealth.shared.installedAgain()
        if let until = UpdateCheck.signedUntil { tell(until: until, updatedTo: nil) }
    }

    private func endHandoff() {
        handoff = nil
        defaults.removeObject(forKey: Self.handoffKey)
    }

    /// Says it once for each start of the app, unless Apple Health's page is about to say more.
    private func tell(until: Date, updatedTo build: Int?) {
        guard !told, !AppleHealth.shared.showSheet else { return }
        told = true
        BandManager.shared.notice = Self.news(until: until, updatedTo: build)
    }

    /// "Tether is renewed. It opens until Saturday 2 January at 14:05."
    nonisolated static func news(until: Date, updatedTo build: Int?) -> String {
        let end = until.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
        return (build.map { "Tether is updated to build \($0)." } ?? "Tether is renewed.") + " It opens until \(end)."
    }

    private static func logDay(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
    }
}
