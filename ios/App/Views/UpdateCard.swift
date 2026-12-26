// Shows on Today when a newer Tether build is on GitHub, or when this install stops opening within 2 days, with the
// button that opens siboot with Tether's link copied.
import SwiftUI

struct UpdateCard: View {
    @ObservedObject private var updates = UpdateCheck.shared
    @ObservedObject private var installer = UpdateInstaller.shared

    var body: some View {
        if let build = updates.available {
            card(title: "A new version is ready", icon: "arrow.down.circle.fill",
                 text: "Build \(build) of Tether is out.",
                 button: "Install build \(build)")
        } else if let until = UpdateCheck.signedUntil, UpdateCheck.endsSoon() {
            let when = UpdateInstaller.day(until)
            card(title: "Tether stops opening soon", icon: "calendar.badge.exclamationmark",
                 text: until > Date()
                    ? "This install opens until \(when). Installing it again gives it 7 more days."
                    : "This install ended on \(when). Tether won't open again once iOS closes it, so install it again now.",
                 button: "Install again")
        }
    }

    private func card(title: String, icon: String, text: String, button: String) -> some View {
        Card(tint: Palette.accent) {
            CardTitle(title: title, systemName: icon, tint: Palette.accent)
            Text(text + " Tap \(button) and a-Shell mini opens siboot with the link already copied. When siboot's page appears: Install › tap the app's name › Custom .ipa › paste the link into Paste a download link › Get › Install it.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            ShellButton(title: button)
            Button("All the steps") {
                installer.showVersion = true
            }
            .font(.subheadline.weight(.semibold))
        }
        .transition(.opacity)
    }
}
