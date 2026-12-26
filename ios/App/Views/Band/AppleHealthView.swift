// Apple Health, opened from Help and data (and over the whole app when Tether was installed again after Turn on Apple
// Health): copying the band's data into Apple Health after each sync, and when this install may not, the one tap that
// has siboot allow it (UpdateInstaller), with the same steps by hand. When copying was on and this install can't go on
// with it, the page says so first.
import Fit3Kit
import SwiftUI
import UIKit

struct AppleHealthView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var health = AppleHealth.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmStop = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                mainCard
                    .appearReveal(0)
                Text("Tether writes only its own data to Apple Health. It never reads from Apple Health or changes what other apps wrote, and it sends nothing anywhere.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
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
        .task {
            health.lookUpAllowed()
            await health.askIfWanted()
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from the Health app, perhaps, where the person chooses what Tether may write.
            if phase == .active { health.lookUpAllowed() }
        }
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
                paragraph("After each sync Tether copies your \(AppleHealthPlan.list(copied)) into Apple Health.")
                if copied.count < AppleHealth.kindNames.count {
                    note("Switched off in the Health app: \(AppleHealthPlan.list(health.switchedOff)). To copy more, tap your picture there, then Apps, then Tether.")
                }
                lastLine
                if let leftOut {
                    note("Apple Health didn't take \(leftOut). It's all still in Tether. To try again, tap Stop, then Copy to Apple Health.")
                }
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

    /// This install may not use Apple Health: how to get one that does. With copying on, that brings it back by itself.
    private var needsSiboot: some View {
        let install = health.stopped ? "Renew Tether" : "Turn on Apple Health"
        return VStack(alignment: .leading, spacing: 12) {
            if health.stopped {
                Label("Copying has stopped: this install of Tether can't use Apple Health.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.statusFair.ink)
                    .fixedSize(horizontal: false, vertical: true)
                lastLine
                paragraph("Renew Tether to go on. siboot adds Apple Health's permission again, and Tether copies what was missed, up to 4 weeks back:")
            } else {
                paragraph("Tether can copy your band's data into Apple Health, but this install doesn't have Apple Health's permission yet. One tap has siboot add it and install Tether again:")
            }
            InstallSteps(button: install)
            if !health.stopped {
                NumberedStep(5, "When Tether opens again, tap Allow for Apple Health.")
            }
            if let stopped = health.setupStopped {
                Label(stopped, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Palette.statusFair.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InstallButton(title: health.setupStopped == nil ? install : "Try again",
                          systemImage: "heart.text.square", start: { await AppleHealth.shared.setUp() })
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 10) {
                    NumberedStep(1, "Turn on Loopback in WireGuard. In a-Shell mini, type siboot and press Return.")
                    NumberedStep(2, "In siboot, tap Tools, then Entitlements, then Load App IDs. Tap Tether, tick HealthKit and tap Enable 1.")
                    NumberedStep(3, "Install Tether again: tap Install, choose Custom .ipa, paste the link, tap Get, then Install. Refresh isn't enough. Your data stays.")
                    NumberedStep(4, health.stopped ? "Open Tether again. Copying goes on by itself."
                                 : "Open this page again and tap Copy to Apple Health.")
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
            } label: {
                Text("Do it by hand")
                    .multilineTextAlignment(.leading)
            }
            .font(.subheadline.weight(.semibold))
            .tint(Palette.accent)
            if health.stopped {
                Button(role: .destructive) {
                    confirmStop = true
                } label: {
                    Label("Stop copying", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
        }
    }

    /// What goes into Apple Health. With everything switched off there, the problem line says what to do.
    private var copied: [String] {
        let on = AppleHealth.kindNames.filter { !health.switchedOff.contains($0) }
        return on.isEmpty ? AppleHealth.kindNames : on
    }

    /// The workouts Apple Health didn't take, such as "Running on Sat 19 Dec", or how many when it's more than three.
    private var leftOut: String? {
        let workouts = band.store.workouts.filter { health.leftOut.contains($0.id) }
        guard !workouts.isEmpty else { return nil }
        guard workouts.count <= 3 else { return "\(workouts.count) workouts" }
        return AppleHealthPlan.list(workouts.map { workout -> String in
            let day = Format.dayTitle(band.store.clockDate(ms: workout.start))
            let when = day == "Today" || day == "Yesterday" ? day.lowercased() : "on \(day)"
            return "\(workout.kindName) \(when)"
        })
    }

    private var lastLine: some View {
        Label(lastText, systemImage: health.working ? "arrow.triangle.2.circlepath" : "checkmark.circle")
            .font(.subheadline)
            .foregroundStyle(Palette.quiet)
    }

    @ViewBuilder
    private var problemLine: some View {
        if let problem = health.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(Palette.statusFair.ink)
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

    private func note(_ text: String) -> some View {
        paragraph(text)
            .foregroundStyle(Palette.quiet)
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
