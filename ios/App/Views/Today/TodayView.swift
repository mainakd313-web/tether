// The Today tab: today's activity and the latest readings, nothing older; the week is the Health tab's weekly
// report. Each card presses down when touched and grows into its own screen. UI-N's root shows this in the
// Today tab; the status capsule opens the Band tab. The Watch face card opens the band's faces and screen
// settings.
import Combine
import Fit3Kit
import SwiftUI

/// The health screens the Today cards open.
enum HealthMetric: Hashable {
    case steps, heart, sleep, oxygen, stress
}

struct TodayView: View {
    @EnvironmentObject private var band: BandManager
    @StateObject private var model = TodayModel()
    @Namespace private var zoom
    @Environment(\.scenePhase) private var scenePhase
    private let onOpenBand: () -> Void

    init(onOpenBand: @escaping () -> Void) {
        self.onOpenBand = onOpenBand
    }

    var body: some View {
        NavigationStack {
            TodayScreen(model: model, zoom: zoom, onOpenBand: onOpenBand)
                .navigationDestination(for: HealthMetric.self) { metric in
                    HealthDetailScreen(metric: metric, model: model)
                        .zoomDestination(metric, in: zoom)
                }
                .navigationDestination(for: TodayRoute.self) { route in
                    WatchFaceScreen()
                        .zoomDestination(route, in: zoom)
                }
        }
        .onAppear { model.attach(band.store, revision: band.revision) }
        .onChange(of: band.revision) { _, revision in model.dataChanged(revision: revision) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.rebuildIfStale() }
        }
        .onReceive(Self.dayChanged) { _ in model.rebuild() }
        .onReceive(Self.zoneChanged) { _ in model.rebuild() }
    }

    /// Midnight passed. The system may post it on any thread, so it is delivered on the main one.
    private static let dayChanged = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
        .receive(on: DispatchQueue.main)
    /// The iPhone moved to another time zone.
    private static let zoneChanged = NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
        .receive(on: DispatchQueue.main)
}

/// Branch sim only: the ways to stack Today's cards that are tried against each other.
private struct TodayStack<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if SimStart.env["SIM_TODAY"] == "vstack" {
            VStack(spacing: Spacing.cards, content: content)
        } else {
            LazyVStack(spacing: Spacing.cards, content: content)
        }
    }
}

/// The Today screen inside its navigation stack.
private struct TodayScreen: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject var model: TodayModel
    let zoom: Namespace.ID
    let onOpenBand: () -> Void

    var body: some View {
        let snapshot = model.snapshot
        ScrollView {
            TodayStack {
                // Shows only when GitHub has a newer build than this one.
                UpdateCard()
                activity(snapshot)
                    .appearReveal(0)
                if snapshot.hasAnyData {
                    TodayVitalsGrid(snapshot: snapshot, zoom: zoom)
                }
                if band.hasBand || band.faces != nil {
                    watchFaceLink
                }
                if snapshot.hasAnyData {
                    TodayFooter(lastSync: snapshot.lastSync, onOpenBand: onOpenBand)
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .screenBackground()
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                TodayStatusButton(onOpenBand: onOpenBand)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .refreshable {
            if band.hasBand { _ = await band.syncAndWait(timeout: 40) }
        }
    }

    /// The band's face, with a peek at the others on it. Opens the Watch face screen.
    private var watchFaceLink: some View {
        NavigationLink(value: TodayRoute.watchFace) {
            WatchFaceCard()
                .foregroundStyle(.primary)
        }
        .buttonStyle(.pressable)
        .zoomSource(TodayRoute.watchFace, in: zoom)
        .scrollReveal()
    }

    /// The first card: the day's activity, or what to do before there is any. A forgotten band leaves its
    /// data on the iPhone, so the data still shows without a band.
    @ViewBuilder
    private func activity(_ snapshot: TodaySnapshot) -> some View {
        if snapshot.loaded && !snapshot.hasAnyData && !band.hasBand {
            TodayConnectCard(onOpenBand: onOpenBand)
        } else if snapshot.loaded && !snapshot.hasAnyData {
            TodaySyncCard()
        } else {
            HealthCardLink(.steps, zoom: zoom) {
                ActivityCard(activity: snapshot.activity, hours: snapshot.hours, currentHour: snapshot.currentHour)
            }
        }
    }
}

/// A card that opens a health screen: it sinks when pressed, and the screen grows out of it.
struct HealthCardLink<Label: View>: View {
    let metric: HealthMetric
    let zoom: Namespace.ID
    private let label: Label

    init(_ metric: HealthMetric, zoom: Namespace.ID, @ViewBuilder label: () -> Label) {
        self.metric = metric
        self.zoom = zoom
        self.label = label()
    }

    var body: some View {
        NavigationLink(value: metric) {
            label.foregroundStyle(.primary)
        }
        .buttonStyle(.pressable)
        .zoomSource(metric, in: zoom)
    }
}

/// The band's state in the toolbar. Tapping it opens the Band tab.
private struct TodayStatusButton: View {
    @EnvironmentObject private var band: BandManager
    let onOpenBand: () -> Void

    var body: some View {
        Button(action: onOpenBand) {
            StatusCapsule(link: band.link, text: Self.shortStatus(band.link, syncing: band.syncing))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(band.statusText)
        .accessibilityHint("Shows your band.")
    }

    /// A few words for the capsule; the full status is in the Band tab and read out by VoiceOver.
    static func shortStatus(_ link: BandManager.Link, syncing: Bool) -> String {
        if syncing && link == .ready { return "Syncing" }
        switch link {
        case .ready: return "Connected"
        case .connecting, .settingUp: return "Connecting"
        case .searching: return "Searching"
        case .waiting: return "Out of reach"
        case .bluetoothOff: return "Bluetooth off"
        case .noBand: return "Connect band"
        default: return "Not connected"
        }
    }
}

/// No band yet: the first card says how to start.
private struct TodayConnectCard: View {
    let onOpenBand: () -> Void

    var body: some View {
        Card(tint: Palette.steps) {
            CardTitle(title: "Activity", systemName: "figure.walk", tint: Palette.steps)
            HStack(alignment: .center, spacing: 16) {
                Text("Connect your band to see your day here.")
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActivityRings(steps: 0, active: 0, calories: 0, size: 84)
                    .accessibilityHidden(true)
            }
            Button("Connect band", action: onOpenBand)
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
    }
}

/// A band, but nothing synced yet.
private struct TodaySyncCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        Card(tint: Palette.steps) {
            CardTitle(title: "Activity", systemName: "figure.walk", tint: Palette.steps)
            Text("Sync your band to see today's activity.")
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if band.syncing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(band.syncText ?? "Syncing…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button("Sync now") { band.syncNow() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        }
    }
}

/// When the band last synced, or how the running sync is going.
private struct TodayFooter: View {
    @EnvironmentObject private var band: BandManager
    let lastSync: Date?
    let onOpenBand: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if band.syncing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(band.syncText ?? "Syncing…")
                }
            } else if !band.hasBand {
                Text("Connect your band to keep this up to date.")
                Button("Connect band", action: onOpenBand)
                    .buttonStyle(.glass)
            } else {
                if let lastSync {
                    TimelineView(.everyMinute) { _ in
                        Text("Synced \(lastSync.formatted(.relative(presentation: .named)))")
                    }
                } else {
                    Text("Not synced yet. Pull down to sync.")
                }
                if let note = problem {
                    Text(note)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    /// The last sync's message when it didn't simply finish.
    private var problem: String? {
        guard let text = band.syncText, !text.hasPrefix("Up to date") else { return nil }
        return text
    }
}
