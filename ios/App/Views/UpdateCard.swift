// Shows on Today when a newer Tether build is on GitHub, with the button that installs it through siboot.
import SwiftUI

struct UpdateCard: View {
    @ObservedObject private var updates = UpdateCheck.shared
    @State private var showVersion = false

    var body: some View {
        if let build = updates.available {
            Card(tint: Palette.accent) {
                CardTitle(title: "A new version is ready", systemName: "arrow.down.circle.fill", tint: Palette.accent)
                Text("Build \(build) of Tether is out. Tap Install and a-Shell mini opens siboot with the link already copied. When siboot's page appears: Install › tap the app's name › Custom .ipa › paste the link into Paste a download link › Get › Install it.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                InstallUpdateButton(title: "Install build \(build)")
                Button("All the steps") {
                    showVersion = true
                }
                .font(.subheadline.weight(.semibold))
            }
            .sheet(isPresented: $showVersion) {
                VersionSheet()
            }
            .transition(.opacity)
        }
    }
}
