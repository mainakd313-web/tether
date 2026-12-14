// Apple Health, opened from Help and data (and over the whole app when the siboot helper opens Tether): copying
// the band's data into Apple Health after each sync, and when this install may not, the one tap that has siboot
// allow it (AppleHealthSetup), with the same steps by hand.
import SwiftUI
import UIKit

struct AppleHealthView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var health = AppleHealth.shared
    @State private var confirmStop = false
    @State private var opening = false
    @State private var notOpened = false

    private static let installLink = "https://github.com/mainakd313-web/tether/releases/latest/download/Tether.ipa"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                mainCard
                    .appearReveal(0)
                Text("Tether writes only its own data to Apple Health. It never reads from Apple Health or changes what other apps wrote, and it sends nothing anywhere.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .appearReveal(1)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Stop copying to Apple Health?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop copying", role: .destructive) {
                health.turnOff()
            }
        } message: {
            Text("What Tether already wrote stays in Apple Health. To remove it, open the Health app, tap your picture, then Apps, then Tether.")
        }
        .task { await health.askIfWanted() }
    }

    private var mainCard: some View {
        Card(tint: Palette.accent) {
            CardTitle(title: "Apple Health", systemName: "heart.text.square.fill", tint: Palette.accent)
            switch health.status {
            case .unavailable:
                paragraph("Apple Health isn't available on this iPhone.")
            case .needsSiboot:
                needsSiboot
            case .off:
                paragraph("Tether can copy your steps, distance, active calories, heart rate, blood oxygen, sleep and workouts into Apple Health after each sync.")
                problemLine
                Button {
                    Task { await health.turnOn() }
                } label: {
                    Label("Copy to Apple Health", systemImage: "heart.text.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(health.working)
            case .on:
                paragraph("After each sync Tether copies your steps, distance, active calories, heart rate, blood oxygen, sleep and workouts into Apple Health.")
                Label(lastText, systemImage: health.working ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                problemLine
                HStack(spacing: 10) {
                    Button {
                        Task { await health.export() }
                    } label: {
                        Label("Copy now", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    Button(role: .destructive) {
                        confirmStop = true
                    } label: {
                        Label("Stop", systemImage: "stop.circle")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.glass)
                .disabled(health.working)
            }
        }
    }

    private var needsSiboot: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph("Tether can copy your band's data into Apple Health, but this install doesn't have Apple Health's permission yet. One tap asks siboot to give it:")
            VStack(alignment: .leading, spacing: 8) {
                step(1, "If siboot is open in a-Shell mini, quit it first: Settings › Quit siboot. The setup can't start while it's open.")
                step(2, "Turn on Loopback in WireGuard.")
                step(3, "Tap Turn on Apple Health. a-Shell mini opens and starts siboot, which turns on HealthKit for Tether and installs Tether again by itself. Leave it alone until it's done. Your data stays.")
                step(4, "Tether opens again when it's done. Tap Allow when Apple Health asks.")
            }
            if let stopped = health.setupStopped {
                Label("The last try stopped: \(stopped)", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Palette.statusFair)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Refreshed every few seconds, so Start again comes back by itself while the page is open.
            TimelineView(.periodic(from: .now, by: 5)) { context in
                setupButton(now: context.date)
            }
            if notOpened {
                Text("a-Shell mini didn't open. Install it from the App Store, or do it by hand below.")
                    .font(.footnote)
                    .foregroundStyle(Palette.statusFair)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            Text("Nothing happening in a-Shell mini? siboot was probably still open: quit it, then tap the button again. If siboot makes a new app ID for Tether later, this page asks again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Do it by hand") {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "Turn on Loopback in WireGuard and start siboot in a-Shell mini.")
                    step(2, "In siboot, tap Tools, then Entitlements, then Load App IDs. Tap Tether, tick HealthKit and tap Enable 1.")
                    step(3, "Install Tether again: tap Install, choose Custom .ipa, paste the link, tap Get, then Install. Refresh isn't enough. Your data is kept.")
                    step(4, "Open this page again and tap Copy to Apple Health.")
                    Button {
                        UIPasteboard.general.string = Self.installLink
                        band.notice = "Copied Tether's install link."
                    } label: {
                        Label("Copy the install link", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .padding(.top, 4)
                }
                .padding(.top, 8)
            }
            .font(.subheadline.weight(.semibold))
            .tint(Palette.accent)
        }
    }

    /// Turn on Apple Health, or, while siboot is still at the last one, what's happening and when it may be
    /// started again: a second tap only queues another run behind the first in a-Shell.
    @ViewBuilder
    private func setupButton(now: Date) -> some View {
        let waiting = health.handoff.map { now.timeIntervalSince($0) < AppleHealth.handoffWait } ?? false
        let againAt = health.handoff.map { $0.addingTimeInterval(AppleHealth.startAgainAfter) }
        let held = waiting && (againAt.map { now < $0 } ?? false)
        VStack(alignment: .leading, spacing: 10) {
            if waiting {
                VStack(alignment: .leading, spacing: 6) {
                    Label("siboot is setting it up in a-Shell mini", systemImage: "hourglass")
                        .font(.subheadline.weight(.semibold))
                    Text("Go back to a-Shell mini and leave it on screen until Tether opens by itself. It takes about a minute. If siboot's page is open there and nothing moves, quit siboot (Settings › Quit siboot): the setup starts right after.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Button {
                Task { await startSetup() }
            } label: {
                Label(waiting ? "Start again" : (health.setupStopped == nil ? "Turn on Apple Health" : "Try again"),
                      systemImage: waiting ? "arrow.clockwise" : "heart.text.square")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(opening || held)
            if held, let againAt {
                Text("You can start again at \(againAt.formatted(date: .omitted, time: .shortened)) if nothing happens.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Turn on Apple Health: a-Shell mini opens with the siboot helper's line (AppleHealthSetup).
    private func startSetup() async {
        opening = true
        Haptics.tap()
        let opened = await AppleHealthSetup.start()
        if !opened { Haptics.warning() }
        withMotion(Motion.snappy) { notOpened = !opened }
        opening = false
    }

    @ViewBuilder
    private var problemLine: some View {
        if let problem = health.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(Palette.statusFair)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lastText: String {
        if health.working { return "Copying…" }
        guard let last = health.lastExport else { return "Nothing copied yet." }
        return "Last copied " + BackupManager.when(last) + "."
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.accent)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The Apple Health page over the whole app (ContentView, AppleHealth.showSheet): where the siboot helper opens
/// Tether, and where an install that may use Apple Health asks while Turn on Apple Health is waiting.
struct AppleHealthSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AppleHealthView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .environmentObject(BandManager.shared)
    }
}
