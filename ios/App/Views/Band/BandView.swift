// The Band tab: the band itself, what it can do right now, and everything about the link: notifications,
// permissions, keeping Tether running, help, the log, deleting health data and forgetting the band.
// New sections go between the rows below.
import SwiftUI

/// The screens the Band tab opens.
enum BandRoute: Hashable {
    case notifications, permissions, connectHelp, log
}

struct BandView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var updates = UpdateCheck.shared
    @Namespace private var namespace
    @State private var confirmDelete = false
    @State private var confirmForget = false
    @State private var showVersion = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: Spacing.cards) {
                    BandHeroCard()
                        .appearReveal(0)
                    if band.link == .ready {
                        BandActionsRow()
                            .appearReveal(1)
                    }
                    notificationsLink
                        .appearReveal(2)
                    permissionsLink
                        .appearReveal(3)
                    WeatherRow()
                        .scrollReveal()
                    MusicRow()
                        .scrollReveal()
                    NotificationKeepAliveCard()
                        .scrollReveal()
                    link(to: .connectHelp, title: "If it won't connect", systemName: "questionmark.circle",
                         tint: Color.gray)
                        .scrollReveal()
                    link(to: .log, title: "Log", systemName: "doc.text", tint: Color.gray,
                         subtitle: "What Tether and your band said to each other.")
                        .scrollReveal()
                    versionButton
                        .scrollReveal()
                    deleteButton
                        .scrollReveal()
                    if band.hasBand {
                        forgetButton
                            .scrollReveal()
                    }
                    BandFooter()
                }
                .padding(.horizontal, Spacing.page)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .navigationTitle("Band")
            .refreshable {
                await BandView.refresh()
            }
            .navigationDestination(for: BandRoute.self) { route in
                BandRouteScreen(route: route)
                    .zoomDestination(route, in: namespace)
            }
            // On the stack, not the row: a row of a lazy stack can be let go while its pop-up is open.
            .sheet(isPresented: $showVersion) {
                VersionSheet()
            }
            .task {
                await permissions.refresh()
            }
        }
    }

    private var notificationsLink: some View {
        let summary = NotificationSetupSummary(test: band.relayTest, relay: band.relay)
        return link(to: .notifications, title: "Notifications", systemName: "bell.badge",
                    tint: summary.isWorking ? Palette.accent : Color.orange, subtitle: summary.short)
    }

    private var permissionsLink: some View {
        let states: [(name: String, state: Permissions.State)] = [
            ("Bluetooth", permissions.bluetooth),
            ("Notifications", permissions.notifications),
            ("Location", permissions.location),
        ]
        let refused = states.filter { $0.state == .denied }.map { $0.name }
        let subtitle: String
        if !refused.isEmpty {
            subtitle = refused.formatted(.list(type: .and)) + " not allowed"
        } else if states.contains(where: { $0.state == .notAsked }) {
            subtitle = "Some still need an answer"
        } else {
            subtitle = "All allowed"
        }
        return link(to: .permissions, title: "Permissions", systemName: "hand.raised",
                    tint: refused.isEmpty ? Palette.accent : Color.orange, subtitle: subtitle)
    }

    /// Opens the Version pop-up: this build, a newer one when GitHub has it, and the button that installs it.
    private var versionButton: some View {
        Button {
            showVersion = true
        } label: {
            BandRowLabel(title: "Version",
                         systemName: updates.available == nil ? "info.circle" : "arrow.down.circle.fill",
                         tint: updates.available == nil ? Color.gray : Palette.accent,
                         subtitle: updates.available.map { "Build \($0) is ready. Tap to install it." }
                            ?? "Tether \(BandManager.appVersion)",
                         opens: true)
        }
        .buttonStyle(.pressable)
    }

    private var deleteButton: some View {
        Button {
            confirmDelete = true
        } label: {
            BandRowLabel(title: "Delete health data", systemName: "trash", tint: Color.red,
                         subtitle: "Steps, heart rate, sleep, blood oxygen and stress stay on this iPhone. Nothing is uploaded.",
                         destructive: true)
        }
        .buttonStyle(.pressable)
        .confirmationDialog("Delete health data?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete health data", role: .destructive) {
                band.deleteData()
                band.notice = "Health data deleted."
            }
        } message: {
            Text("This removes the steps, heart rate, sleep, blood oxygen and stress kept on this iPhone. It can't be undone.")
        }
    }

    private var forgetButton: some View {
        Button {
            confirmForget = true
        } label: {
            BandRowLabel(title: "Forget band", systemName: "xmark.circle", tint: Color.red, destructive: true)
        }
        .buttonStyle(.pressable)
        .confirmationDialog("Forget this band?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget band", role: .destructive) {
                band.forgetBand()
            }
        } message: {
            Text("Tether disconnects from the band and stops syncing it. Your health data stays on this iPhone.")
        }
    }

    /// A row that opens one of the Band tab's screens, which grows out of the row.
    private func link(to route: BandRoute, title: String, systemName: String, tint: Color,
                      subtitle: String? = nil) -> some View {
        NavigationLink(value: route) {
            BandRowLabel(title: title, systemName: systemName, tint: tint, subtitle: subtitle, opens: true)
        }
        .buttonStyle(.pressable)
        .zoomSource(route, in: namespace)
    }

    /// Pull to refresh: sync and wait for the band, when there is one.
    private static func refresh() async {
        let manager = BandManager.shared
        guard manager.hasBand else { return }
        _ = await manager.syncAndWait(timeout: 40)
    }
}

/// The screen for each place the Band tab opens.
struct BandRouteScreen: View {
    let route: BandRoute

    var body: some View {
        switch route {
        case .notifications:
            NotificationsSetupView()
        case .permissions:
            PermissionsView()
        case .connectHelp:
            ConnectHelpView()
        case .log:
            LogView()
        }
    }
}

/// A row of the Band tab: an icon, a name, a line under it if there's more to say and, when it opens a
/// screen, a chevron.
struct BandRowLabel: View {
    let title: String
    let systemName: String
    let tint: Color
    var subtitle: String? = nil
    var opens = false
    var destructive = false

    var body: some View {
        HStack(spacing: 14) {
            GlowIcon(systemName: systemName, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { CardBackground(tint: nil) }
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The version and the licence, at the bottom of the Band tab.
struct BandFooter: View {
    var body: some View {
        VStack(spacing: 6) {
            Text("Tether \(BandManager.appVersion)")
                .font(.footnote.weight(.semibold))
            Text("Tether is free software under the GPL-3.0 license. It isn't made or endorsed by Samsung. Galaxy and Galaxy Fit are trademarks of Samsung Electronics.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }
}
