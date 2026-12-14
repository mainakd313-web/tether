// Hands an update to siboot. It copies Tether's install link, then opens a-Shell mini with siboot's install
// line, which a-Shell runs by itself: an ashellmini: link runs the command it carries, as if it were typed
// (a-Shell's SceneDelegate, openURLContexts). The line updates siboot and opens it, and the owner pastes the
// copied link into Custom .ipa. The line is fixed text in this file, never anything downloaded.
import Foundation
import UIKit

@MainActor
enum UpdateInstaller {
    /// The line the owner would otherwise paste into a-Shell mini: copy the link, then install or update
    /// siboot and open it.
    static var command: String {
        "pbcopy \(UpdateCheck.installLink) | curl -fsSL https://raw.githubusercontent.com/FrizzleM/siboot/main/ashell/install.sh | sh"
    }

    /// a-Shell mini answers to ashellmini and ashell, the full a-Shell only to ashell. Mini comes first, so it
    /// is the one that opens when both are installed.
    static let schemes = ["ashellmini", "ashell"]

    /// "ashellmini:pbcopy%20https://…%20%7C%20curl…": the command, percent-encoded, after the scheme.
    nonisolated static func link(scheme: String, command: String) -> URL? {
        guard let encoded = command.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: scheme + ":" + encoded)
    }

    /// Copies the link, then opens a-Shell mini (or a-Shell) with the line. False when neither is installed.
    static func start() async -> Bool {
        await open(command: command)
    }

    /// Copies Tether's link, then opens a-Shell mini (or a-Shell), which runs `command` as if it were typed.
    /// False when neither is installed. Turn on Apple Health uses it too (AppleHealthSetup).
    static func open(command: String) async -> Bool {
        UIPasteboard.general.string = UpdateCheck.installLink
        for scheme in schemes {
            guard let url = link(scheme: scheme, command: command) else { continue }
            if await UIApplication.shared.open(url) { return true }
        }
        return false
    }
}
