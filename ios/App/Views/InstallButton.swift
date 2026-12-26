// The buttons that have siboot install Tether again (UpdateInstaller). ShellButton opens siboot with Tether's link copied:
// in the Version pop-up and on Today's card. InstallButton, on the Apple Health page, has Tether's helper do all of it.
import SwiftUI

/// A button that opens a-Shell mini, and says so when that didn't work.
struct ShellButton: View {
    let title: String
    var systemImage = "arrow.down.circle"
    var prominent = true
    var start: () async -> Bool = { await UpdateInstaller.shared.openSiboot() }

    @State private var opening = false
    @State private var notOpened = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if prominent {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
            if notOpened {
                Text("a-Shell mini didn't open. Get it from the App Store, then tap the button again.")
                    .font(.footnote)
                    .foregroundStyle(Palette.statusFair.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    private var button: some View {
        Button {
            Task { await tapped() }
        } label: {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .disabled(opening)
    }

    private func tapped() async {
        opening = true
        Haptics.tap()
        let opened = await start()
        if !opened { Haptics.warning() }
        withMotion(Motion.snappy) { notOpened = !opened }
        opening = false
    }
}

/// The button that has Tether's helper do the whole install, and what to do while it's at work.
struct InstallButton: View {
    let title: String
    let systemImage: String
    let start: () async -> Bool

    @ObservedObject private var installer = UpdateInstaller.shared

    var body: some View {
        // Looked at again now and then, so "at work" goes away by itself while the page is open.
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let waiting = installer.isWaiting(at: context.date)
            VStack(alignment: .leading, spacing: 12) {
                if waiting { underWay }
                ShellButton(title: waiting ? "Start again" : title,
                            systemImage: waiting ? "arrow.clockwise" : systemImage, start: start)
            }
        }
    }

    /// Back in Tether before the install ended. a-Shell stops while another app is in front.
    private var underWay: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("siboot is at work in a-Shell mini", systemImage: "hourglass")
                .font(.subheadline.weight(.semibold))
            Text("Go back to a-Shell mini and stay there until Tether opens by itself. If nothing moves there, swipe a-Shell mini away in the app switcher, then tap Start again.")
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What to do around the tap on InstallButton.
struct InstallSteps: View {
    let button: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NumberedStep(1, "If a-Shell mini is open, close it: swipe it away in the app switcher.")
            NumberedStep(2, "Turn on Wi-Fi, then Loopback in WireGuard.")
            NumberedStep(3, "Tap \(button). a-Shell mini opens, and siboot does the rest.")
            NumberedStep(4, "Stay in a-Shell mini. Tether closes while it's installed and opens by itself, usually in 1 to 3 minutes. Your data stays.")
        }
    }
}

/// A numbered line of a short guide.
struct NumberedStep: View {
    private let number: Int
    private let text: String
    @ScaledMetric(relativeTo: .footnote) private var circle: CGFloat = 22
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ number: Int, _ text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            Text("\(number)")
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(Palette.accent.ink)
                .frame(width: circle, height: circle)
                .background(Palette.accent.opacity(0.16), in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
