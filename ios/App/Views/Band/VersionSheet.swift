// The Version pop-up, opened from the Band tab (and from Today's update card): this build, whether a newer one
// is on GitHub, until when this install opens, and the button that hands the install to siboot in a-Shell mini.
import SwiftUI
import UIKit

struct VersionSheet: View {
    @ObservedObject private var updates = UpdateCheck.shared
    @Environment(\.dismiss) private var dismiss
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
        Card {
            HStack(spacing: 14) {
                GlowIcon(systemName: updates.available == nil ? "checkmark.seal.fill" : "arrow.down.circle.fill",
                         tint: Palette.accent, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tether \(BandManager.appVersion)")
                        .font(.title3.weight(.semibold))
                    Text(status.text)
                        .font(.subheadline)
                        .foregroundStyle(status.tint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if updates.checking {
                    ProgressView()
                }
            }
            .accessibilityElement(children: .combine)
            if let checked = updates.checkedAt {
                Text("Checked GitHub \(Self.ago(checked)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let until = UpdateCheck.signedUntil {
                expiry(until)
            }
            if updates.available == nil && !updates.checking {
                Button("Check again") {
                    Task { await updates.checkNow() }
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var status: (text: String, tint: Color) {
        if let build = updates.available {
            return ("Build \(build) is ready to install.", Palette.accent)
        }
        if updates.lastCheckFailed && !updates.checking {
            return updates.latest == nil
                ? ("GitHub couldn't be reached, so Tether can't tell whether a newer build is out. Check the internet connection and try again.", Color.orange)
                : ("GitHub couldn't be reached just now. At the last check this was the newest build.", Color.orange)
        }
        if updates.latest != nil {
            return ("This is the newest build.", Color.secondary)
        }
        return ("Looking for a newer build…", Color.secondary)
    }

    /// The day a free Apple Account's 7 days run out, orange in the last 2.
    private func expiry(_ until: Date) -> some View {
        let soon = until.timeIntervalSinceNow < 2 * 24 * 3600
        let when = until.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
        return Label {
            Text(until > Date()
                 ? "This install opens until \(when). Tether reminds you a day before. Installing again, even the same build, renews it."
                 : "This install's signing ran out on \(when). Install again to renew it.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: soon ? "exclamationmark.triangle.fill" : "calendar")
        }
        .font(.footnote)
        .foregroundStyle(soon ? Color.orange : Color.secondary)
    }

    private static func ago(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "just now" : date.formatted(.relative(presentation: .named))
    }

    // MARK: - Installing

    private var installTitle: String {
        updates.available.map { "Install build \($0)" } ?? "Install again"
    }

    private var installCard: some View {
        Card(tint: updates.available == nil ? nil : Palette.accent) {
            CardTitle(title: updates.available == nil ? "Install again" : "Install the update",
                      systemName: "arrow.down.app.fill", tint: Palette.accent)
            InstallUpdateButton(title: installTitle, prominent: updates.available != nil)
            VStack(alignment: .leading, spacing: 10) {
                step(1, "Have Wi-Fi on, and Loopback on in WireGuard.")
                step(2, "Tap \(installTitle). a-Shell mini opens and starts siboot by itself, with Tether's link already copied.")
                step(3, "Wait a few seconds for siboot's page. Then: Install › tap the app's name › Custom .ipa › paste the link into Paste a download link › Get › Install it.")
                step(4, "Tether closes while siboot installs it. Open it again afterwards: your band and health data stay.")
            }
            Text("The link goes only in siboot's box. a-Shell's text screen takes commands, and answers \"command not found\" to a link. siboot already open in a-Shell mini? Quit it first (Settings › Quit siboot), then tap \(installTitle) again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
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

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 22, height: 22)
                .background(Palette.accent.opacity(0.16), in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The button that hands the install to siboot: it copies Tether's link and opens a-Shell mini, which runs
/// siboot's install line by itself.
struct InstallUpdateButton: View {
    let title: String
    var prominent = true
    @State private var opening = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if prominent {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
            if failed {
                Text("a-Shell mini didn't open. Install it from the App Store, or open siboot yourself and paste the link, which is copied.")
                    .font(.footnote)
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    private var button: some View {
        Button {
            Task { await start() }
        } label: {
            Label(title, systemImage: "arrow.down.circle")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .disabled(opening)
    }

    private func start() async {
        opening = true
        Haptics.tap()
        let opened = await UpdateInstaller.start()
        if !opened { Haptics.warning() }
        withMotion(Motion.snappy) { failed = !opened }
        opening = false
    }
}
