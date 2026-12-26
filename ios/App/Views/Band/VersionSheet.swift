// The Version pop-up, opened from the Band tab, from Today's card and from the reminder that this install ends: this
// build, whether a newer one is on GitHub, until when this install opens, and the button that opens siboot in a-Shell
// mini with Tether's link copied.
import Fit3Kit
import SwiftUI
import UIKit

struct VersionSheet: View {
    @ObservedObject private var updates = UpdateCheck.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.cards) {
                    statusCard
                    installCard
                }
                .padding(.horizontal, Spacing.page)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .navigationTitle("Version")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await updates.checkNow() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await updates.checkNow() }
    }

    // MARK: - This build and the newest one

    private var statusCard: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        return Card {
            layout {
                GlowIcon(systemName: updates.available == nil ? "checkmark.seal.fill" : "arrow.down.circle.fill",
                         tint: Palette.accent, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tether \(BandManager.appVersion)")
                        .font(.title3.weight(.semibold))
                    Text(status.text)
                        .font(.subheadline)
                        .foregroundStyle(status.style)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if updates.checking {
                    ProgressView()
                }
            }
            .accessibilityElement(children: .combine)
            // Not one noted while the iPhone's date was set ahead: nobody knows how long ago that was.
            if let checked = updates.checkedAt, Elapsed.seconds(since: checked).isFinite {
                Text("Checked GitHub \(BandFormat.ago(checked)).")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
            }
            if let until = UpdateCheck.signedUntil, let state = UpdateCheck.endState() {
                expiry(UpdateInstaller.day(until), state)
            }
            if updates.available == nil && !updates.checking {
                Button("Check again") {
                    Task { await updates.checkNow() }
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var status: (text: String, style: AnyShapeStyle) {
        if let build = updates.available {
            return ("Build \(build) is ready to install.", AnyShapeStyle(Palette.accent.ink))
        }
        if updates.lastCheckFailed && !updates.checking {
            return updates.latest == nil
                ? ("GitHub couldn't be reached, so Tether can't tell whether a newer build is out. Check the internet connection and try again.", AnyShapeStyle(Color.orange.ink))
                : ("GitHub couldn't be reached just now. At the last check this was the newest build.", AnyShapeStyle(Color.orange.ink))
        }
        if updates.latest != nil {
            return ("This is the newest build.", AnyShapeStyle(Palette.quiet))
        }
        return ("Looking for a newer build…", AnyShapeStyle(Palette.quiet))
    }

    /// The day a free Apple Account's 7 days run out, orange in the last 2.
    private func expiry(_ when: String, _ state: InstallEnd.State) -> some View {
        let soon = state == .soon || state == .over
        let text: String
        switch state {
        case .open, .soon:
            text = "This install opens until \(when). Tether reminds you a day before. Installing again, even the same build, renews it."
        case .over:
            text = "This install ended on \(when). Tether runs until iOS closes it, and then it won't open. Install again to renew it."
        case .renewed:
            text = "This install was made to open until \(when). It still opens, so siboot has refreshed it since. Tether can't see for how long. The button below gives it 7 days from now."
        }
        return Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: soon ? "exclamationmark.triangle.fill" : "calendar")
        }
        .font(.footnote)
        .foregroundStyle(soon ? AnyShapeStyle(Color.orange.ink) : AnyShapeStyle(Palette.quiet))
    }

    // MARK: - Installing

    private var installTitle: String {
        updates.available.map { "Install build \($0)" } ?? "Install again"
    }

    private var installCard: some View {
        Card(tint: updates.available == nil ? nil : Palette.accent) {
            CardTitle(title: updates.available == nil ? "Install again" : "Install the update",
                      systemName: "arrow.down.app.fill", tint: Palette.accent)
            ShellButton(title: installTitle, prominent: updates.available != nil || UpdateCheck.endsSoon())
            VStack(alignment: .leading, spacing: 10) {
                NumberedStep(1, "Have Wi-Fi on, and Loopback on in WireGuard.")
                NumberedStep(2, "Tap \(installTitle). a-Shell mini opens and starts siboot by itself, with Tether's link already copied.")
                NumberedStep(3, "Wait a few seconds for siboot's page. Then: Install › tap the app's name › Custom .ipa › paste the link into Paste a download link › Get › Install it.")
                NumberedStep(4, "Tether closes while siboot installs it. Open it again afterwards: your band and health data stay.")
            }
            Text("The link goes only in siboot's box. a-Shell's text screen takes commands, and answers \"command not found\" to a link. siboot doesn't come up? Swipe a-Shell mini away in the app switcher, then tap \(installTitle) again.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                UIPasteboard.general.string = UpdateCheck.installLink
                withMotion(Motion.snappy) { copied = true }
            } label: {
                Label(copied ? "Link copied" : "Copy the link instead", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .font(.subheadline.weight(.semibold))
            .sensoryFeedback(.success, trigger: copied) { _, isCopied in isCopied }
        }
    }
}
