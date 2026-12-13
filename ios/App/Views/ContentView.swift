// Tether's main screen: the band and its link, today's activity, the week, the latest readings and
// the messages set-up.
import Charts
import Fit3Kit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    UpdateCard()
                    BandCard()
                    if band.hasBand {
                        TodayCard()
                        WeekCard()
                        VitalsGrid()
                        MessagesCard()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .screenBackground()
            .navigationTitle("Tether")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { MoreView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .refreshable {
                if band.hasBand { _ = await band.syncAndWait(timeout: 40) }
            }
            .overlay(alignment: .bottom) { NoticeBanner() }
        }
    }
}

// MARK: - The band and its link

struct BandCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(band.link == .ready ? Palette.steps : .secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(band.hasBand ? band.displayName : "Connect your Galaxy Fit3")
                        .font(.headline)
                    Text(band.statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let battery = band.battery, band.link == .ready {
                    Label("\(battery.percent)%", systemImage: battery.charging ? "battery.100.bolt" : batteryIcon(battery.percent))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Battery \(battery.percent) percent\(battery.charging ? ", charging" : "")")
                }
            }
            switch band.link {
            case .noBand, .searching:
                ChooseBand()
            case .ready:
                ReadyActions()
            case .failed:
                Button("Try again") { band.retry() }
                    .buttonStyle(.borderedProminent)
            case .connecting, .settingUp, .waiting:
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            case .bluetoothOff:
                EmptyView()
            }
        }
        .padding(.top, 4)
    }

    private var icon: String {
        switch band.link {
        case .ready: return "checkmark.circle.fill"
        case .failed, .bluetoothOff: return "exclamationmark.triangle"
        case .waiting: return "antenna.radiowaves.left.and.right.slash"
        default: return "antenna.radiowaves.left.and.right"
        }
    }

    private func batteryIcon(_ percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

struct ChooseBand: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !band.hasBand && band.found.isEmpty {
                Text("Tether keeps your band connected in the background, syncs your health data and shows your messages on the band. Wake the band's screen, keep it next to the iPhone, then search.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(band.found) { found in
                Button { band.choose(found) } label: {
                    HStack {
                        Text(found.name).foregroundStyle(.primary)
                        Spacer()
                        Text("Connect")
                    }
                    .padding(.vertical, 6)
                }
            }
            Button {
                if band.link == .searching { band.stopSearch() } else { band.startSearch() }
            } label: {
                if band.link == .searching {
                    HStack(spacing: 8) { ProgressView(); Text("Searching… Tap to stop") }
                } else {
                    Label("Search for my band", systemImage: "magnifyingglass")
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

struct ReadyActions: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(syncLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { band.syncNow() } label: {
                    if band.syncing {
                        HStack(spacing: 6) { ProgressView(); Text("Syncing") }
                    } else {
                        Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(band.syncing)
                Button {
                    if band.findingBand { band.stopFinding() } else { Task { _ = await band.findBand() } }
                } label: {
                    Label(band.findingBand ? "Stop ringing" : "Find my band", systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var syncLine: String {
        if band.syncing { return band.syncText ?? "Syncing…" }
        if let text = band.syncText, text.hasPrefix("Some data") || text.hasPrefix("The band didn't") { return text }
        guard let last = band.store.lastSync else { return "Not synced yet." }
        return "Synced \(last.formatted(.relative(presentation: .named)))."
    }
}

// MARK: - Activity

struct TodayCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let today = band.store.daySummary(band.store.dayKey(Date()))
        Card {
            Text("Today").font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(today.steps.formatted())
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Palette.steps)
                Text("steps").font(.title3).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 24) {
                Metric(value: Format.distance(today.distance), label: "Distance")
                Metric(value: "\(Int(today.calories.rounded())) kcal", label: "Calories")
                Metric(value: "\(today.activeMinutes) min", label: "Active")
            }
            if !today.hasData {
                Text("Today's steps show here after the band syncs.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct WeekCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let days = band.store.recentDays(now: Date(), count: 7)
        Card {
            Text("Last 7 days").font(.headline)
            Chart(days) { day in
                BarMark(x: .value("Day", band.store.date(ofDay: day.day) ?? Date(), unit: .day),
                        y: .value("Steps", day.steps))
                    .foregroundStyle(Palette.steps)
                    .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: 150)
            .accessibilityLabel("Steps for the last 7 days")
        }
    }
}

// MARK: - Readings

struct VitalsGrid: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let store = band.store
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            if let hr = store.heartRate {
                Tile(title: "Heart rate", icon: "heart.fill", tint: Palette.heart, value: "\(hr.value)", unit: "bpm",
                     detail: "Measured \(Format.when(hr.at)).")
            } else {
                Tile(title: "Heart rate", icon: "heart.fill", tint: Palette.heart, value: "--", unit: nil,
                     detail: "Shows here after the band syncs.")
            }
            if let night = store.latestSleep() {
                Tile(title: "Sleep", icon: "moon.zzz.fill", tint: Palette.sleep, value: Format.minutes(night.minutes), unit: nil,
                     detail: "\(Format.time(night.start)) to \(Format.time(night.end)).")
            } else {
                Tile(title: "Sleep", icon: "moon.zzz.fill", tint: Palette.sleep, value: "--", unit: nil,
                     detail: "Wear the band to bed. Last night shows here after a sync.")
            }
            if let spo2 = store.spo2 {
                Tile(title: "Blood oxygen", icon: "drop.fill", tint: Palette.oxygen, value: "\(spo2.value)", unit: "%",
                     detail: "Measured \(Format.when(spo2.at)).\(stale(spo2.at))")
            } else {
                Tile(title: "Blood oxygen", icon: "drop.fill", tint: Palette.oxygen, value: "--", unit: nil,
                     detail: "Measure it on the band. It shows here after the next sync.")
            }
            if let stress = store.stress {
                Tile(title: "Stress", icon: "waveform.path.ecg", tint: Palette.stress, value: "\(stress.value)", unit: nil,
                     detail: "\(level(stress.value)), measured \(Format.when(stress.at)).\(stale(stress.at))")
            } else {
                Tile(title: "Stress", icon: "waveform.path.ecg", tint: Palette.stress, value: "--", unit: nil,
                     detail: "Measure it on the band. It shows here after the next sync.")
            }
        }
    }

    private func level(_ value: Int) -> String { value < 30 ? "Low" : value < 60 ? "Medium" : "High" }

    private func stale(_ at: Int64) -> String {
        Date().timeIntervalSince(Format.date(at)) > 2 * 86_400 ? " Measure on the band for a new one." : ""
    }
}

struct Tile: View {
    let title: String
    let icon: String
    let tint: Color
    let value: String
    let unit: String?
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.title2.weight(.bold)).monospacedDigit()
                if let unit { Text(unit).font(.subheadline).foregroundStyle(.secondary) }
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Messages

struct MessagesCard: View {
    @EnvironmentObject private var band: BandManager
    @State private var sending = false

    var body: some View {
        Card {
            Label("Messages on your band", systemImage: "message.fill").font(.headline)
            Text("Texts and iMessages reach the band through a Shortcuts automation that you set up once. The band also rings for calls while Tether is running.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let last = band.lastDelivery {
                Label("Last message \(last.at.formatted(.relative(presentation: .named))): \(last.detail)",
                      systemImage: last.shown ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(last.shown ? Color.secondary : Palette.heart)
            }
            HStack(spacing: 10) {
                NavigationLink { MessagesSetupView() } label: {
                    Label("Set up", systemImage: "list.bullet")
                }
                .buttonStyle(.borderedProminent)
                Button {
                    sending = true
                    Task {
                        await band.sendTestMessage()
                        sending = false
                    }
                } label: {
                    Label(sending ? "Sending…" : "Send a test", systemImage: "paperplane")
                }
                .buttonStyle(.bordered)
                .disabled(!band.isReady || sending)
            }
        }
    }
}

/// A short note at the bottom of the screen that goes away by itself.
struct NoticeBanner: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        if let notice = band.notice {
            Text(notice)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: notice) {
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    withAnimation { band.notice = nil }
                }
        }
    }
}
