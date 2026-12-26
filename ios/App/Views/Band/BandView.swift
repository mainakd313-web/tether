// The Band tab: the band itself, what it can do right now, and what the link uses day to day: notifications,
// the watch face and screen, weather, music and keeping Tether running, with Permissions while one isn't
// allowed. Help and data holds what's needed rarely: connection help, the log, the permissions once all are
// allowed, deleting health data and forgetting the band. Version stays here. New sections go between the rows
// below.
import Fit3Kit
import SwiftUI

/// The screens the Band tab opens.
enum BandRoute: Hashable {
    case notifications, permissions, connectHelp, log, helpAndData, backup, appleHealth, watchFace
}

struct BandView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var updates = UpdateCheck.shared
    @Namespace private var namespace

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
                    if permissionsSummary.needsAttention {
                        permissionsLink
                            .appearReveal(3)
                    }
                    BandRouteRow(route: .watchFace, title: "Watch face", systemName: "applewatch.watchface",
                                 tint: Palette.accent, subtitle: watchFaceSubtitle, namespace: namespace)
                        .scrollReveal()
                    WeatherRow()
                        .scrollReveal()
                    MusicRow()
                        .scrollReveal()
                    NotificationKeepAliveCard()
                        .scrollReveal()
                    BandRouteRow(route: .helpAndData, title: "Help and data", systemName: "lifepreserver",
                                 tint: Color.gray, subtitle: helpSubtitle, namespace: namespace)
                        .scrollReveal()
                    versionButton
                        .scrollReveal()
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
                BandRouteScreen(route: route, namespace: namespace)
                    .zoomDestination(route, in: namespace)
            }
            .task {
                await permissions.refresh()
            }
        }
    }

    private var notificationsLink: some View {
        let summary = NotificationSetupSummary(band)
        return BandRouteRow(route: .notifications, title: "Notifications", systemName: "bell.badge",
                            tint: summary.isWorking ? Palette.accent : Color.orange, subtitle: summary.short,
                            namespace: namespace)
    }

    private var permissionsSummary: PermissionsSummary { PermissionsSummary(permissions) }

    private var permissionsLink: some View {
        let summary = permissionsSummary
        return BandRouteRow(route: .permissions, title: "Permissions", systemName: "hand.raised",
                            tint: summary.tint, subtitle: summary.subtitle, namespace: namespace)
    }

    private var watchFaceSubtitle: String {
        if let current = band.faces?.current {
            return "\(current.label) now. Switch faces and change the band's screen."
        }
        return "Switch faces and change the band's screen."
    }

    private var helpSubtitle: String {
        band.hasBand ? "Connection help, the log, backups, deleting health data and forgetting the band."
            : "Connection help, the log, backups and deleting health data."
    }

    /// Opens the Version pop-up: this build, a newer one when GitHub has it, and the button that installs it.
    private var versionButton: some View {
        Button {
            UpdateInstaller.shared.showVersion = true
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

    /// Pull to refresh: sync and wait for the band, when there is one.
    private static func refresh() async {
        let manager = BandManager.shared
        guard manager.hasBand else { return }
        _ = await manager.syncAndWait(timeout: 40)
    }
}

/// The screen for each place the Band tab opens. Help and data opens screens of its own, which grow out of
/// its rows, so it gets the tab's namespace.
struct BandRouteScreen: View {
    let route: BandRoute
    let namespace: Namespace.ID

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
        case .helpAndData:
            HelpAndDataView(namespace: namespace)
        case .backup:
            BackupView()
        case .appleHealth:
            AppleHealthView()
        case .watchFace:
            WatchFaceScreen()
        }
    }
}

/// A row that opens one of the Band tab's screens, which grows out of the row.
struct BandRouteRow: View {
    let route: BandRoute
    let title: String
    let systemName: String
    let tint: Color
    var subtitle: String? = nil
    let namespace: Namespace.ID

    var body: some View {
        NavigationLink(value: route) {
            BandRowLabel(title: title, systemName: systemName, tint: tint, subtitle: subtitle, opens: true)
        }
        .buttonStyle(.pressable)
        .zoomSource(route, in: namespace)
    }
}

/// What the Permissions row says. While one of them isn't allowed, or iOS hasn't asked yet, the row is on the
/// Band tab itself; once all are allowed, it moves into Help and data.
struct PermissionsSummary {
    /// The permissions turned down, by name.
    let refused: [String]
    /// A permission iOS hasn't asked about yet.
    let unanswered: Bool

    @MainActor
    init(_ permissions: Permissions) {
        let states: [(name: String, state: Permissions.State)] = [
            ("Bluetooth", permissions.bluetooth),
            ("Notifications", permissions.notifications),
            ("Location", permissions.location),
        ]
        refused = states.filter { $0.state == .denied }.map { $0.name }
        unanswered = states.contains { $0.state == .notAsked }
    }

    var needsAttention: Bool { !refused.isEmpty || unanswered }

    var subtitle: String {
        if !refused.isEmpty { return refused.formatted(.list(type: .and)) + " not allowed" }
        if unanswered { return "Some still need an answer" }
        return "All allowed"
    }

    var tint: Color { refused.isEmpty ? Palette.accent : Color.orange }
}

/// A row of the Band tab: an icon, a name, a line under it if there's more to say and, when it opens a
/// screen, a chevron. At the large accessibility text sizes the words go below the icon and get the whole width.
struct BandRowLabel: View {
    let title: String
    let systemName: String
    let tint: Color
    var subtitle: String? = nil
    var opens = false
    var destructive = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        icon
                        Spacer(minLength: 0)
                        chevron
                    }
                    words
                }
            } else {
                HStack(spacing: 14) {
                    icon
                    words
                    chevron
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { CardBackground(tint: nil) }
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var icon: some View { GlowIcon(systemName: systemName, tint: tint, size: 34) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.headline)
                .foregroundStyle(destructive ? Color.red : Color.primary)
                .titleTextSize()
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var chevron: some View {
        if opens {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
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
        .foregroundStyle(Palette.quiet)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }
}
