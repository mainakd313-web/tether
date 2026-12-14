// One tap to give this install Apple Health's permission. Apple Health needs the HealthKit entitlement, which an
// app signed with a free Apple Account gets only when HealthKit is on for its App ID before siboot signs it. So
// Turn on Apple Health opens a-Shell mini with a line that runs Tether's siboot helper (tools/siboot): it starts
// siboot and, through siboot's own page, turns on HealthKit for Tether's App ID and installs Tether again, then
// opens tether-fit3://apple-health, where AppleHealth.opened(_:) asks for Apple Health's permission. If it stops,
// Tether opens with the reason instead. The helper's link names a commit, so the file can't change under this
// build.
import Foundation

@MainActor
enum AppleHealthSetup {
    /// The helper, at the commit that holds it: a link to a commit always gives the same file.
    static let script =
        "https://raw.githubusercontent.com/mainakd313-web/tether/c0d6b07f404920c7af5268285ce17334375a5869/tools/siboot/apple-health.sh"

    /// What a-Shell mini runs: Tether's link copied first (for siboot's Custom .ipa box, should the helper stop),
    /// then the helper, run by a-Shell's dash as siboot's own install line is.
    static var command: String {
        "pbcopy \(UpdateCheck.installLink) | curl -fsSL \(script) | sh"
    }

    /// Opens a-Shell mini with the line. False when neither a-Shell mini nor a-Shell opened.
    static func start() async -> Bool {
        AppleHealth.shared.setupStarted()
        return await UpdateInstaller.open(command: command)
    }
}
