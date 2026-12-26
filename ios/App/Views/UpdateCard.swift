// Shows on Today when a newer Tether build is on GitHub, or when this install stops opening within 2 days, with the
// button that has siboot install Tether again.
import SwiftUI

struct UpdateCard: View {
    @ObservedObject private var updates = UpdateCheck.shared
    @ObservedObject private var installer = UpdateInstaller.shared

    var body: some View {
        if let build = updates.available {
            card(title: "A new version is ready", icon: "arrow.down.circle.fill",
                 text: "Build \(build) of Tether is out. Installing it also lets Tether open for 7 more days.",
                 button: "Install build \(build)")
        } else if let until = UpdateCheck.signedUntil, UpdateCheck.endsSoon() {
            let when = UpdateInstaller.day(until)
            card(title: "Tether stops opening soon", icon: "calendar.badge.exclamationmark",
                 text: until > Date()
                    ? "This install opens until \(when). Renew it for 7 more days."
                    : "This install ended on \(when). Tether won't open again once iOS closes it. Renew it now.",
                 button: "Renew Tether")
        }
    }

    private func card(title: String, icon: String, text: String, button: String) -> some View {
        Card(tint: Palette.accent) {
            CardTitle(title: title, systemName: icon, tint: Palette.accent)
            Text(text + " First close a-Shell mini, and turn on Wi-Fi and Loopback in WireGuard.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            InstallButton(title: button)
            Button("All the steps") {
                installer.showVersion = true
            }
            .font(.subheadline.weight(.semibold))
        }
        .transition(.opacity)
    }
}
