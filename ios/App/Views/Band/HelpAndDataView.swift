// Help and data, opened from the Band tab: what to try when the band won't connect, the log of what Tether
// and the band said, the permissions once all of them are allowed (while one isn't, the Band tab shows them
// itself), backups, copying to Apple Health, deleting the health data kept on this iPhone, and forgetting the band.
import Fit3Kit
import SwiftUI

struct HelpAndDataView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var backups = BackupManager.shared
    @ObservedObject private var appleHealth = AppleHealth.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The Band tab's namespace: the screens these rows open grow out of them.
    let namespace: Namespace.ID
    @State private var confirmDelete = false
    @State private var confirmForget = false

    var body: some View {
        let summary = PermissionsSummary(permissions)
        ScrollView {
            VStack(spacing: Spacing.cards) {
                BandRouteRow(route: .connectHelp, title: "If it won't connect", systemName: "questionmark.circle",
                             tint: Color.gray, namespace: namespace)
                    .appearReveal(0)
                BandRouteRow(route: .log, title: "Log", systemName: "doc.text", tint: Color.gray,
                             subtitle: "What Tether and your band said to each other.", namespace: namespace)
                    .appearReveal(1)
                if !summary.needsAttention {
                    BandRouteRow(route: .permissions, title: "Permissions", systemName: "hand.raised",
                                 tint: summary.tint, subtitle: summary.subtitle, namespace: namespace)
                        .appearReveal(2)
                }
                BandRouteRow(route: .backup, title: "Backup", systemName: "externaldrive",
                             tint: backups.problem == nil ? Palette.accent : Palette.statusFair,
                             subtitle: backups.summary, namespace: namespace)
                    .appearReveal(3)
                if appleHealth.status != .unavailable {
                    BandRouteRow(route: .appleHealth, title: "Apple Health", systemName: "heart.text.square",
                                 tint: appleHealth.problem == nil && !appleHealth.stopped
                                     ? Palette.accent : Palette.statusFair,
                                 subtitle: appleHealthSubtitle, namespace: namespace)
                        .appearReveal(4)
                }
                deleteButton
                    .appearReveal(5)
                if band.hasBand {
                    forgetButton
                        .appearReveal(6)
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("Help and data")
        // Too long for a large title at the accessibility text sizes: it would be cut off.
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
        .task {
            await permissions.refresh()
        }
    }

    private var appleHealthSubtitle: String {
        switch appleHealth.status {
        case .needsSiboot:
            return appleHealth.stopped ? "Stopped: this install can't use Apple Health. Open this to fix it."
                : "Copy your band's data into Apple Health. One tap sets it up."
        case .on:
            return appleHealth.problem == nil ? "Copies your band's data after each sync."
                : "The last copy didn't work. Open this to see why."
        case .off, .unavailable: return "Copy your band's data into Apple Health."
        }
    }

    private var deleteButton: some View {
        Button {
            confirmDelete = true
        } label: {
            BandRowLabel(title: "Delete health data", systemName: "trash", tint: Color.red,
                         subtitle: "Steps, heart rate, sleep, blood oxygen, stress and workouts stay on this iPhone, except in the backups you turn on. Nothing is uploaded.",
                         destructive: true)
        }
        .buttonStyle(.pressable)
        .confirmationDialog("Delete health data?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete health data", role: .destructive) {
                band.deleteData()
                band.notice = band.store.lastError == nil ? "Health data deleted."
                    : "Tether couldn't save the deletion. Check that your iPhone has free storage, then try again."
            }
        } message: {
            Text("This removes the steps, heart rate, sleep, blood oxygen, stress, workouts and daily totals kept on this iPhone. What your band recorded before now stays out too. It can't be undone. Backups and copies in Apple Health stay.")
        }
    }

    /// Forgetting the band goes back to the Band tab, where the search for a band now waits.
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
                dismiss()
            }
        } message: {
            Text("Tether disconnects from the band and stops syncing it. Your health data stays on this iPhone.")
        }
    }
}
