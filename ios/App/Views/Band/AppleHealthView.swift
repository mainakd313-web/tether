// Apple Health, opened from Help and data (and over the whole app when Tether was installed again after Turn on Apple
// Health): copying the band's data into Apple Health after each sync, and when this install may not, the one tap that
// has siboot allow it (UpdateInstaller), with the same steps by hand.
import SwiftUI
import UIKit

struct AppleHealthView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var health = AppleHealth.shared
    @State private var confirmStop = false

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
            paragraph("Tether can copy your band's data into Apple Health, but this install doesn't have Apple Health's permission yet. One tap has siboot add it and install Tether again:")
            InstallSteps(button: "Turn on Apple Health")
            NumberedStep(5, "When Tether opens again, tap Allow for Apple Health.")
            if let stopped = health.setupStopped {
                Label(stopped, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Palette.statusFair)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InstallButton(title: health.setupStopped == nil ? "Turn on Apple Health" : "Try again",
                          systemImage: "heart.text.square", start: { await AppleHealth.shared.setUp() })
            DisclosureGroup("Do it by hand") {
                VStack(alignment: .leading, spacing: 10) {
                    NumberedStep(1, "Turn on Loopback in WireGuard. In a-Shell mini, type siboot and press Return.")
                    NumberedStep(2, "In siboot, tap Tools, then Entitlements, then Load App IDs. Tap Tether, tick HealthKit and tap Enable 1.")
                    NumberedStep(3, "Install Tether again: tap Install, choose Custom .ipa, paste the link, tap Get, then Install. Refresh isn't enough. Your data stays.")
                    NumberedStep(4, "Open this page again and tap Copy to Apple Health.")
                    Button {
                        UIPasteboard.general.string = UpdateCheck.installLink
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
}

/// The Apple Health page over the whole app (ContentView, AppleHealth.showSheet): where Tether asks for the permission
/// once an install may, after Turn on Apple Health, and says so when that install still may not.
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
