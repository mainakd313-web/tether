// The button that has siboot install Tether again (UpdateInstaller), and the steps that go with it: in the Version
// pop-up, on Today's card and on the Apple Health page. An update, 7 more days and Apple Health's permission are all
// the same install, so they share one button and one set of words.
import SwiftUI

struct InstallButton: View {
    let title: String
    var systemImage = "arrow.down.circle"
    var prominent = true
    /// What a tap does: the plain install, or the one that also waits for Apple Health (AppleHealth.setUp).
    var start: () async -> Bool = { await UpdateInstaller.shared.start() }

    @ObservedObject private var installer = UpdateInstaller.shared
    @State private var opening = false
    @State private var notOpened = false

    var body: some View {
        // Looked at again now and then, so "at work" goes away by itself while the page is open.
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let waiting = installer.isWaiting(at: context.date)
            VStack(alignment: .leading, spacing: 12) {
                if waiting { underWay }
                if prominent || waiting {
                    button(waiting: waiting).buttonStyle(.glassProminent)
                } else {
                    button(waiting: waiting).buttonStyle(.glass)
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

    private func button(waiting: Bool) -> some View {
        Button {
            Task { await tapped() }
        } label: {
            Label(waiting ? "Start again" : title, systemImage: waiting ? "arrow.clockwise" : systemImage)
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

/// What to do around the tap, the same everywhere the button is.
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
