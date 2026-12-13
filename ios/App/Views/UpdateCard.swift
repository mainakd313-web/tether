// Shows when a newer Tether build is on GitHub, and how to install it with siboot.
import SwiftUI
import UIKit

struct UpdateCard: View {
    @ObservedObject private var updates = UpdateCheck.shared
    @State private var copied = false

    var body: some View {
        if let build = updates.available {
            Card(tint: Palette.accent) {
                CardTitle(title: "A new version is ready", systemName: "arrow.down.circle.fill", tint: Palette.accent)
                Text("Build \(build) of Tether is out. To install it, copy the link, open siboot, tap Install, choose Custom .ipa and paste the link.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    UIPasteboard.general.string = UpdateCheck.installLink
                    withMotion(Motion.snappy) { copied = true }
                } label: {
                    Label(copied ? "Link copied" : "Copy install link", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.glassProminent)
                .sensoryFeedback(.success, trigger: copied) { _, isCopied in isCopied }
            }
            .transition(.opacity)
        }
    }
}
