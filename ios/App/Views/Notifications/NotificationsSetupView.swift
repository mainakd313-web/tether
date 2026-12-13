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
        let summary = NotificationSetupSummary(test: band.relayTest, relay: band.relay)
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

/// What Tether can say about notifications reaching the band, from the test and from what the shortcuts
/// last delivered. The set-up screen and the Band tab both use it.
struct NotificationSetupSummary {
    /// Notifications are known to reach the band right now.
    let isWorking: Bool
    /// They have reached the band at least once: the test passed, or Band notifications delivered something.
    let isSetUp: Bool
    /// "Working" or "Not working", when there's a clear answer.
    let chip: String?
    /// The status card's sentence.
    let line: String
    /// The short version, under Notifications in the Band tab.
    let short: String

    init(test: RelayTest, relay: RelayStatus) {
        let fromShortcut = Self.cameFromNotificationsShortcut(relay)
        let setUp = relay.verifiedAt != nil || fromShortcut
        isSetUp = setUp
        switch test {
        case .waiting:
            isWorking = setUp
            chip = nil
            line = "Waiting for the test…"
            short = "Waiting for the test…"
        case .passed(let date):
            isWorking = true
            chip = "Working"
            line = "The test reached your band \(BandFormat.ago(date))."
            short = "Working"
        case .failed(let reason):
            isWorking = false
            chip = "Not working"
            line = reason
            short = "Not working"
        case .idle:
            if let verified = relay.verifiedAt {
                isWorking = true
                chip = "Working"
                line = "Last tested \(BandFormat.ago(verified))."
                short = "Working. Last tested \(BandFormat.ago(verified))."
            } else if let last = relay.lastAt {
                isWorking = fromShortcut
                chip = nil
                line = Self.lastSent(last, app: relay.lastApp, today: relay.today)
                short = "Last sent to your band \(BandFormat.ago(last))."
            } else {
                isWorking = false
                chip = nil
                line = "Not set up yet."
                short = "Not set up yet."
            }
        }
    }

    /// Texts come from Band texts as Messages; anything else came through Band notifications.
    private static func cameFromNotificationsShortcut(_ relay: RelayStatus) -> Bool {
        guard relay.lastAt != nil, let app = relay.lastApp else { return false }
        return app != .messages
    }

    /// "Last sent to your band 5 minutes ago, from WhatsApp. 12 today."
    private static func lastSent(_ at: Date, app: ForwardedApp?, today: Int) -> String {
        var text = "Last sent to your band \(BandFormat.ago(at))"
        if let app, app != .other {
            text += ", from \(app.displayName)"
        }
        text += "."
        if today > 0 && Calendar.current.isDateInToday(at) {
            text += " \(today) today."
        }
        return text
    }
}

/// Whether notifications reach the band, and the button that sends the test.
struct NotificationSetupStatusCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let test = band.relayTest
        let relay = band.relay
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            NotificationSetupStatusContent(summary: NotificationSetupSummary(test: test, relay: relay), test: test)
        }
        .sensoryFeedback(.success, trigger: test) { _, new in
            if case .passed = new { return true }
            return false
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
            if let last = band.lastDelivery, !last.shown {
                Label {
                    Text("Last message \(BandFormat.ago(last.at)): \(last.detail)")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Color.orange)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Keep Tether running: an opt-in that keeps Tether awake in the background.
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
            Text("Keeps Tether awake in the background so notifications and calls reach your band faster, and new sleep and steps come in every 20 minutes. Uses a little more battery.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if keepAlive.pausedForLowPower {
                Label {
                    Text("Paused while Low Power Mode is on.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "battery.25")
                        .foregroundStyle(Color.orange)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            }
        }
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
        if count == 1 { return "1 waiting for your band. It shows when the band is back in reach." }
        return "\(count) waiting for your band. They show when it's back in reach."
    }
}

/// Clears every notification showing on the band.
struct NotificationClearButton: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        Button {
            band.clearBandNotifications()
            band.notice = "Notifications cleared on your band."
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
