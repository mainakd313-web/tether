// The pages of the first-launch guide. The notifications page is NotificationsSetupView itself.
import Fit3Kit
import SwiftUI

/// Page 1: what Tether is, under a drawing of the band.
struct OnboardingWelcomePage: View {
    let onNext: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                BandDrawing(size: 250)
                    .padding(.top, 8)
                VStack(spacing: 12) {
                    Text("Your Galaxy Fit3, on your iPhone")
                        .font(.largeTitle.weight(.bold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("Tether keeps your band connected, syncs your health data and sends your notifications to it. It's free.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .fixedSize(horizontal: false, vertical: true)
                .appearReveal(2)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .background(alignment: .top) {
            AmbientBackground(tint: Palette.steps, glow: Palette.stepsGlow)
                .frame(height: 460)
                .ignoresSafeArea(edges: .top)
        }
        .safeAreaInset(edge: .bottom) {
            OnboardingFooter {
                Button {
                    onNext()
                } label: {
                    Text("Get started")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
    }
}

/// Page 2: Bluetooth, notifications and location. iOS's own pop-ups come up one after another as soon as
/// the page appears, as the owner asked, and each row shows the answer as it comes in.
struct OnboardingPermissionsPage: View {
    let onNext: () -> Void
    @ObservedObject private var permissions = Permissions.shared
    @Environment(\.scenePhase) private var scenePhase
    /// Continue also unlocks after a while, in case iOS never answers one of the requests.
    @State private var waitedLong = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                OnboardingHeader(title: "Allow access",
                                 line: "iOS asks you about each of these now. You can change them later in Settings.")
                PermissionRow(kind: .bluetooth, state: permissions.bluetooth, onboarding: true)
                    .appearReveal(1)
                PermissionRow(kind: .notifications, state: permissions.notifications, onboarding: true)
                    .appearReveal(2)
                PermissionRow(kind: .location, state: permissions.location, onboarding: true)
                    .appearReveal(3)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            OnboardingFooter {
                Button {
                    onNext()
                } label: {
                    Text("Continue")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(!allAnswered && !waitedLong)
            }
        }
        .task {
            await askInTurn()
        }
        .task {
            try? await Task.sleep(for: .seconds(15))
            waitedLong = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await permissions.refresh() }
            }
        }
    }

    private var allAnswered: Bool {
        permissions.bluetooth != .notAsked && permissions.notifications != .notAsked
            && permissions.location != .notAsked
    }

    /// One pop-up at a time; a request already answered returns at once. Stops if the page goes away
    /// (Back), and picks up where it was when the page comes back.
    private func askInTurn() async {
        await permissions.refresh()
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        _ = await permissions.requestBluetooth()
        guard !Task.isCancelled else { return }
        _ = await permissions.requestNotifications()
        guard !Task.isCancelled else { return }
        _ = await permissions.requestLocation()
    }
}

/// Page 3: the band. A band that's already set up shows its live status; otherwise search and choose.
struct OnboardingBandPage: View {
    let onNext: () -> Void
    @EnvironmentObject private var band: BandManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                OnboardingHeader(title: headerTitle, line: headerLine)
                OnboardingBandCard()
                    .appearReveal(1)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            OnboardingFooter {
                if band.hasBand {
                    Button {
                        onNext()
                    } label: {
                        Text("Continue")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                } else {
                    Button {
                        onNext()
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

    private var headerTitle: String {
        band.hasBand ? "Your band" : "Connect your band"
    }

    private var headerLine: String {
        if band.hasBand {
            return "Tether keeps it connected in the background, even when the app is closed."
        }
        return "Wake the band's screen and keep it next to your iPhone."
    }
}

/// The band on the guide's band page: its drawing, name and live status, then what the link needs next.
struct OnboardingBandCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let link = band.link
        Card(spacing: 16, tint: link.tint) {
            if band.hasBand {
                HStack(spacing: 16) {
                    BandDrawing(size: 130, halo: link.tint)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(band.bandName ?? "Your band")
                            .font(.title3.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        StatusCapsule(link: link, text: BandStatusWords.short(link, hasBand: true))
                    }
                    Spacer(minLength: 0)
                }
            }
            if link != .ready {
                Text(band.statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            BandConnectionState()
        }
    }
}

/// Page 5: what's set up, and the way into the app.
struct OnboardingDonePage: View {
    let onFinish: () -> Void
    @EnvironmentObject private var band: BandManager
    @State private var shown = false
    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 64

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: markSize, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .symbolEffect(.bounce, value: shown)
                    .accessibilityHidden(true)
                    .padding(.top, 32)
                Text("You're set.")
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Card(spacing: 16) {
                    OnboardingSummaryRow(systemName: "applewatch.side.right", text: bandLine,
                                         done: band.link == .ready)
                    OnboardingSummaryRow(systemName: "bell.badge", text: notificationsLine,
                                         done: notificationsTested)
                }
                .appearReveal(1)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            OnboardingFooter {
                Button {
                    onFinish()
                } label: {
                    Text("Open Tether")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
        }
        .onAppear { shown = true }
        .sensoryFeedback(.success, trigger: shown)
    }

    private var notificationsTested: Bool {
        if case .passed = band.relayTest { return true }
        return band.relay.verifiedAt != nil
    }

    private var bandLine: String {
        if band.link == .ready { return "Your band is connected." }
        if band.hasBand { return "Your band isn't connected yet. Tether keeps trying." }
        return "No band yet. Connect it any time in Band."
    }

    private var notificationsLine: String {
        if notificationsTested { return "Notifications reach your band." }
        return "Notifications aren't tested yet. Set them up any time in Band."
    }
}

/// One line of the summary, with a check when it's done.
struct OnboardingSummaryRow: View {
    let systemName: String
    let text: String
    let done: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GlowIcon(systemName: done ? "checkmark" : systemName, tint: done ? Palette.accent : Color.orange)
            Text(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
