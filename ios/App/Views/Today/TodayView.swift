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

/// The Today screen inside its navigation stack.
private struct TodayScreen: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject var model: TodayModel
    let zoom: Namespace.ID
    let onOpenBand: () -> Void

    var body: some View {
        let snapshot = model.snapshot
        ScrollView {
            // Not a lazy stack: at the largest text size iOS 26 never finishes laying one out with these cards.
            VStack(spacing: Spacing.cards) {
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
            TodaySyncCard(onOpenBand: onOpenBand)
        } else {
            HealthCardLink(.steps, zoom: zoom) {
                ActivityCard(activity: snapshot.activity, hours: snapshot.hours, currentHour: snapshot.currentHour,
                             known: snapshot.knowsToday)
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

/// The band's state in the toolbar. Tapping it, or just above or below it, opens the Band tab.
private struct TodayStatusButton: View {
    @EnvironmentObject private var band: BandManager
    let onOpenBand: () -> Void

    var body: some View {
        Button(action: onOpenBand) {
            StatusCapsule(link: band.link, text: Self.shortStatus(band.link, syncing: band.syncing))
                .frame(minHeight: 44)
                .contentShape(.rect)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        Card(tint: Palette.steps) {
            CardTitle(title: "Activity", systemName: "figure.walk", tint: Palette.steps)
            layout {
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

/// A band, but no data yet: how the connection or the sync is going, how the last sync ended, and the button that
/// goes on from there.
private struct TodaySyncCard: View {
    @EnvironmentObject private var band: BandManager
    let onOpenBand: () -> Void

    var body: some View {
        Card(tint: Palette.steps) {
            CardTitle(title: "Activity", systemName: "figure.walk", tint: Palette.steps)
            Text("Sync your band to see today's activity.")
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if band.syncing || band.link.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                    state
                }
            } else {
                state
                if band.link == .noBand {
                    Button("Connect band", action: onOpenBand)
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                } else {
                    Button(band.isReady ? "Sync now" : "Try again") {
                        if band.isReady { band.syncNow() } else { band.tryAgain() }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
            }
        }
    }

    @ViewBuilder
    private var state: some View {
        if let words {
            Text(words)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What the sync is doing, or while the band isn't connected what the connection needs; otherwise how the last
    /// sync ended. "Up to date" stays away until a sync has ended since the data here was deleted.
    private var words: String? {
        if band.syncing { return band.syncText ?? "Syncing…" }
        guard band.isReady else { return band.statusText }
        guard let text = band.syncText, band.store.lastSync != nil || !text.hasPrefix("Up to date") else { return nil }
        return text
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

    /// The last sync's message when it didn't simply finish, in words that fit a screen synced by pulling it down.
    private var problem: String? {
        guard let text = band.syncText, !text.hasPrefix("Up to date") else { return nil }
        return HealthRules.pullDown(text)
    }
}
