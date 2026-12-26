// Notifications on the band. iOS lets no app read other apps' notifications or make shortcuts, so the
// person makes two shortcuts once, guided step by step here, and Tether checks them end to end with a test
// notification it sends itself. Shown inside the first-launch guide and from the Band tab.
import Fit3Kit
import SwiftUI

struct NotificationsSetupView: View {
    /// Inside the guide: a page title, and Continue or Set up later at the bottom.
    var onboarding = false
    var onDone: (() -> Void)? = nil
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let summary = NotificationSetupSummary(band)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                if onboarding {
                    OnboardingHeader(title: "Notifications",
                                     line: "See your messages and notifications on your Galaxy Fit3.")
                }
                NotificationSetupStatusCard()
                    .appearReveal(0)
                NotificationSetupWhyCard()
                    .appearReveal(1)
                ShortcutGuideSection(guide: .notifications, revealIndex: 2, startsOpen: !summary.isSetUp)
                ShortcutGuideSection(guide: .texts, revealIndex: nil, startsOpen: false)
                NotificationKeepAliveCard()
                    .scrollReveal()
                if band.queuedMessages > 0 {
                    NotificationQueueCard(count: band.queuedMessages)
                        .scrollReveal()
                }
                if band.link == .ready {
                    NotificationClearButton()
                        .scrollReveal()
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle(title)
        .safeAreaInset(edge: .bottom) {
            if onboarding {
                NotificationSetupFooter(working: summary.isWorking, onDone: onDone)
            }
        }
    }

    private var title: String {
        onboarding ? "" : "Notifications"
    }
}

extension NotificationSetupSummary {
    /// How it is right now.
    init(_ band: BandManager) {
        self.init(test: band.relayTest, relay: band.relay, hasBand: band.hasBand, ago: BandFormat.ago)
    }
}

/// Whether notifications reach the band, and the button that sends the test.
struct NotificationSetupStatusCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let test = band.relayTest
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            NotificationSetupStatusContent(summary: NotificationSetupSummary(band), test: test)
        }
        .sensoryFeedback(.success, trigger: test) { old, new in
            // Once, when the test comes back. What becomes of it on the band follows a moment later.
            guard case .passed = new else { return false }
            if case .passed = old { return false }
            return true
        }
    }
}

struct NotificationSetupStatusContent: View {
    let summary: NotificationSetupSummary
    let test: RelayTest
    @EnvironmentObject private var band: BandManager
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tint = summary.isWorking ? Palette.accent : Color.orange
        Card(tint: tint) {
            header(tint: tint)
            Text(summary.line)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            switch test {
            case .waiting(until: let until):
                RelayCountdownRow(until: until)
            default:
                EmptyView()
            }
            if let last = unshownMessage {
                Label {
                    Text("Last message \(BandFormat.ago(last.at)): \(last.state.words)")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Color.orange)
                }
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
            }
            if summary.isWorking {
                sendButton
                    .buttonStyle(.glass)
            } else {
                sendButton
                    .buttonStyle(.glassProminent)
            }
            Text("Tap it, then lock your iPhone. In about 5 seconds Tether sends itself a test notification. If the shortcut works, it shows on your band.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func header(tint: Color) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        layout {
            HStack(spacing: 10) {
                GlowIcon(systemName: "bell.badge", tint: tint)
                Text("Notifications on your band")
                    .font(.cardTitle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let chip = summary.chip {
                Chip(text: chip, systemName: summary.isWorking ? "checkmark" : "exclamationmark.triangle.fill",
                     tint: tint)
            }
        }
    }

    /// The last message, when it isn't on the band. Not the test that has just passed: the sentence above says what
    /// became of that.
    private var unshownMessage: BandManager.Delivery? {
        guard let last = band.lastDelivery, !last.state.onBand else { return nil }
        if case .passed = test, last.isTest { return nil }
        return last
    }

    private var isWaiting: Bool {
        if case .waiting = test { return true }
        return false
    }

    private var sendButton: some View {
        Button {
            Task { await band.startRelayTest() }
        } label: {
            Label("Send a test", systemImage: "paperplane")
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .disabled(isWaiting)
    }
}

/// The test's countdown, with a way to stop it.
struct RelayCountdownRow: View {
    let until: Date
    @EnvironmentObject private var band: BandManager
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let end = until
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(spacing: 10) {
                ProgressView()
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(end.timeIntervalSince(context.date).rounded(.up)))
                    Text(Self.words(left))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.default, value: left)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Cancel") {
                band.cancelRelayTest()
            }
            .buttonStyle(.glass)
            .controlSize(.large)
        }
    }

    private static func words(_ left: Int) -> String {
        left == 1 ? "1 second left" : "\(left) seconds left"
    }
}

/// Why there are shortcuts at all, said once.
struct NotificationSetupWhyCard: View {
    var body: some View {
        Card {
            CardTitle(title: "Why two shortcuts", systemName: "questionmark.circle", tint: Color.gray)
            Text("iOS doesn't let any app read other apps' notifications or make shortcuts for you, so you make two shortcuts once. It takes about 5 minutes, and Tether checks that they work. Shortcuts can occasionally miss a notification, most often after your iPhone has been locked for a long time.")
                .font(.subheadline)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Keep Tether running: an opt-in that keeps Tether awake in the background. Calls need it, so the card says so. Below
/// it, whether Low Power Mode pauses it.
struct NotificationKeepAliveCard: View {
    @ObservedObject private var keepAlive = KeepAlive.shared

    var body: some View {
        Card {
            Toggle(isOn: $keepAlive.enabled) {
                HStack(spacing: 10) {
                    GlowIcon(systemName: "bolt.circle", tint: Palette.accent)
                    Text("Keep Tether running")
                        .font(.cardTitle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Palette.accent)
            if keepAlive.pausedForLowPower {
                notice("Paused now, because Low Power Mode is on.", systemName: "battery.25")
            } else if !keepAlive.enabled {
                notice("While this is off, most calls don't ring your band.", systemName: "phone")
            }
            if keepAlive.enabled {
                Divider()
                lowPowerSwitch
                Divider()
            }
            words("iOS tells Tether about a call only while Tether is awake, and puts it to sleep soon after you leave it. This keeps Tether awake: calls ring your band, notifications arrive faster, and new sleep and steps come in every 20 minutes. Uses a little more battery.")
            if keepAlive.enabled {
                words("Declining a call on the band only quiets the band; your iPhone rings on. If calls you miss don't show on the band, turn off Live Voicemail: Settings, Apps, Phone, Live Voicemail.")
            }
        }
    }

    /// Whether it pauses in Low Power Mode, with what the choice means for calls and the battery.
    private var lowPowerSwitch: some View {
        Toggle(isOn: $keepAlive.pausesInLowPower) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pause in Low Power Mode")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                words(keepAlive.pausesInLowPower
                      ? "Saves battery, but most calls don't ring your band while Low Power Mode is on."
                      : "Tether keeps running in Low Power Mode too, so calls ring your band. Uses a little more battery.")
            }
        }
        .tint(Palette.accent)
    }

    private func notice(_ text: String, systemName: String) -> some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemName)
                .foregroundStyle(Color.orange)
        }
        .font(.footnote.weight(.semibold))
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Palette.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Messages waiting for the band to come back in reach.
struct NotificationQueueCard: View {
    let count: Int

    var body: some View {
        Card(tint: Color.orange) {
            HStack(alignment: .top, spacing: 12) {
                GlowIcon(systemName: "tray.full", tint: Color.orange)
                Text(text)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var text: String {
        if count == 1 { return "1 waiting for your band. It shows if the band is back within 10 minutes." }
        if count >= Outbox.capacity {
            return "The newest \(count) are waiting for your band. Each shows if the band is back within 10 minutes."
        }
        return "\(count) waiting for your band. Each shows if the band is back within 10 minutes."
    }
}

/// Clears every notification showing on the band.
struct NotificationClearButton: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        Button {
            band.clearBandNotifications()   // says on screen whether it could
        } label: {
            Label("Clear notifications on the band", systemImage: "bell.slash")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }
}

/// The guide's button under the set-up: Continue once notifications work, Set up later until then.
struct NotificationSetupFooter: View {
    let working: Bool
    let onDone: (() -> Void)?

    var body: some View {
        OnboardingFooter {
            if working {
                Button {
                    onDone?()
                } label: {
                    Text("Continue")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            } else {
                Button {
                    onDone?()
                } label: {
                    Text("Set up later")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
    }
}
