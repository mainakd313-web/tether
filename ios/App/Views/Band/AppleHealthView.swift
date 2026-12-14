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
                step(1, "Turn on Loopback in WireGuard.")
                step(2, "Tap Turn on Apple Health. a-Shell mini opens siboot, which turns on HealthKit for Tether and installs Tether again by itself. Your data stays.")
                step(3, "Tether opens again when it's done. Tap Allow when Apple Health asks.")
            }
            if let stopped = health.setupStopped {
                Label("siboot stopped: \(stopped)", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Palette.statusFair)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task { await startSetup() }
            } label: {
                Label(health.setupStopped == nil ? "Turn on Apple Health" : "Try again", systemImage: "heart.text.square")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(opening)
            if notOpened {
                Text("a-Shell mini didn't open. Install it from the App Store, or do it by hand below.")
                    .font(.footnote)
                    .foregroundStyle(Palette.statusFair)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            Text("siboot already open in a-Shell mini? Quit it first (Settings › Quit siboot), then tap the button again. If siboot makes a new app ID for Tether later, this page asks again.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Do it by hand") {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "Turn on Loopback in WireGuard and start siboot in a-Shell mini.")
                    step(2, "In siboot, open Tools, then Entitlements. Choose Tether's app ID and turn on HealthKit.")
                    step(3, "Install Tether again: Install, Tether, Custom .ipa, paste the link, Get, Install. Refresh isn't enough. Your data is kept.")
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
