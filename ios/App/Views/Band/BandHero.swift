// The top of the Band tab: the band as it looks, its name and status, its battery and software, and what the
// link needs while it isn't connected (search and choose, try again, Bluetooth). Also the row of actions.
import Fit3Kit
import SwiftUI

/// The band at a glance.
struct BandHeroCard: View {
    @EnvironmentObject private var band: BandManager
    @AppStorage("goal.steps") private var stepGoal = 6000

    var body: some View {
        let link = band.link
        Card(spacing: 16, tint: link.tint) {
            VStack(spacing: 14) {
                drawing(link: link)
                Text(band.bandName ?? "Connect your Galaxy Fit3")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                StatusCapsule(link: link, text: BandStatusWords.short(link, hasBand: band.hasBand))
            }
            .frame(maxWidth: .infinity)
            if link != .ready {
                Text(band.statusText)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if link == .noBand && band.found.isEmpty && band.statusText != BandManager.noneFound {
                Text("Wake the band's screen and keep it next to your iPhone, then search.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if band.hasBand, let battery = band.battery {
                BandBatteryRow(reading: battery, updated: band.batteryAt)
            }
            if band.hasBand, let firmware = band.firmware {
                // Smaller rather than broken between two letters at the largest text sizes.
                Text("Software \(firmware)")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            BandConnectionState()
        }
    }

    /// The drawn band. With a band set up, its ring and number show today's steps.
    @ViewBuilder
    private func drawing(link: BandManager.Link) -> some View {
        if band.hasBand {
            let today = band.store.daySummary(band.store.dayKey(Date()))
            BandDrawing(size: 210, progress: progress(today.steps), steps: today.hasData ? today.steps : nil,
                        halo: link.tint)
        } else {
            BandDrawing(size: 210, halo: link.tint)
        }
    }

    private func progress(_ steps: Int) -> Double {
        guard stepGoal > 0 else { return 0 }
        return Double(steps) / Double(stepGoal)
    }
}

/// The band's battery: a ring that turns orange at 20% and red at 10%, with a bolt while it charges.
struct BandBatteryRow: View {
    let reading: BatteryCodec.Reading
    let updated: Date?
    @ScaledMetric(relativeTo: .body) private var ring: CGFloat = 50

    var body: some View {
        let percent = min(max(reading.percent, 0), 100)
        let colors = Self.colors(percent)
        let side = min(ring, 84)   // it grows with the text, but leaves the words their room
        HStack(spacing: 14) {
            ProgressRing(progress: Double(percent) / 100, tint: colors.tint, glow: colors.glow, lineWidth: 6) {
                if reading.charging {
                    Image(systemName: "bolt.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(colors.tint)
                }
            }
            .frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 2) {
                ValueText(value: "\(percent)", unit: "%", font: .rowNumber, tint: percent <= 20 ? colors.tint : nil)
                Text(reading.charging ? "Battery, charging" : "Battery")
                    .font(.caption)
                    .foregroundStyle(Palette.quiet)
                if let updated {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text("Updated \(BandFormat.ago(updated))")
                            .font(.caption)
                            .foregroundStyle(Palette.quiet)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(percent))
    }

    private func spoken(_ percent: Int) -> String {
        var text = "Battery \(percent) percent"
        if reading.charging { text += ", charging" }
        if let updated { text += ". Updated \(BandFormat.ago(updated))" }
        return text + "."
    }

    private static func colors(_ percent: Int) -> (tint: Color, glow: Color) {
        if percent <= 10 { return (Color.red, Color.red.opacity(0.55)) }
        if percent <= 20 { return (Color.orange, Color.orange.opacity(0.55)) }
        return (Palette.steps, Palette.stepsGlow)
    }
}

/// What the link needs next: the chooser while there's no band or Tether is searching, Try again after a
/// failure, Settings when Bluetooth isn't allowed, a spinner while connecting.
struct BandConnectionState: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        switch band.link {
        case .noBand, .searching:
            BandChooser()
        case .failed:
            Button {
                band.tryAgain()
            } label: {
                Label("Try again", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        case .bluetoothOff:
            if permissions.bluetooth == .denied {
                Button {
                    permissions.openSettings()
                } label: {
                    Label("Open Settings", systemImage: "gear")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        case .connecting, .settingUp:
            ProgressView()
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            EmptyView()
        }
    }
}

/// Search for the band, then choose it from what's found nearby.
struct BandChooser: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let searching = band.link == .searching
        VStack(alignment: .leading, spacing: 10) {
            ForEach(band.found) { found in
                BandFoundRow(name: found.name) {
                    band.choose(found)
                }
                .transition(.opacity)
            }
            Button {
                if searching { band.stopSearch() } else { band.startSearch() }
            } label: {
                if searching {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(.white)
                        Text("Stop searching")
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Label("Search for my band", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .animation(reduceMotion ? Motion.reduced : Motion.smooth, value: band.found)
    }
}

/// A band found nearby, and the way to connect it.
struct BandFoundRow: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GlowIcon(systemName: "applewatch.side.right", tint: Palette.accent)
                NameAndValue {
                    Text(name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } value: {
                    Text("Connect")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Connect \(name)")
    }
}

/// What the band can do right now: sync and ring. Shown while it's connected. There's no clock button:
/// Tether sets the band's clock on every connection and whenever the iPhone's time or time zone changes.
struct BandActionsRow: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        VStack(alignment: .leading, spacing: 10) {
            layout {
                BandActionTile(title: band.syncing ? "Syncing" : "Sync now",
                               systemName: "arrow.triangle.2.circlepath", busy: band.syncing) {
                    band.syncNow()
                }
                .disabled(band.syncing)
                BandActionTile(title: band.findingBand ? "Stop ringing" : "Find band",
                               systemName: "dot.radiowaves.left.and.right", active: band.findingBand) {
                    find()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text(syncLine)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
        }
    }

    /// While syncing, what the sync is doing; after one that didn't end well, what it said; otherwise when it last
    /// synced.
    private var syncLine: String {
        if band.syncing { return band.syncText ?? "Syncing…" }
        if let text = band.syncText, !text.hasPrefix("Up to date") { return text }
        guard let last = band.store.lastSync else { return "Not synced yet." }
        return "Synced \(BandFormat.ago(last))."
    }

    private func find() {
        let manager = band
        if manager.findingBand {
            manager.stopFinding()
            return
        }
        Task {
            let ringing = await manager.findBand()
            if !ringing {
                manager.notice = "The band didn't answer. Keep it close and try again."
            }
        }
    }
}

/// A square action button on the Band tab.
struct BandActionTile: View {
    let title: String
    let systemName: String
    var busy = false
    var active = false
    let action: () -> Void
    @ScaledMetric(relativeTo: .title3) private var iconHeight: CGFloat = 28

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    if busy {
                        ProgressView()
                    } else {
                        Image(systemName: systemName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                    }
                }
                .frame(height: iconHeight)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 8)
            .background { CardBackground(tint: active ? Palette.accent : nil, cornerRadius: Radius.inner) }
            .contentShape(RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
}

/// A few words for the status capsule.
enum BandStatusWords {
    static func short(_ link: BandManager.Link, hasBand: Bool) -> String {
        switch link {
        case .ready: return "Connected"
        case .searching: return "Searching"
        case .connecting: return "Connecting"
        case .settingUp: return "Setting up"
        case .failed: return "Not connected"
        case .bluetoothOff: return "Bluetooth off"
        case .noBand: return hasBand ? "Not connected" : "No band yet"
        default: return "Out of reach"
        }
    }
}

enum BandFormat {
    /// "just now" in the first minute, then "5 minutes ago", "yesterday" and so on.
    static func ago(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        return date.formatted(.relative(presentation: .named))
    }
}
