// The three permissions Tether uses, what iOS answered for each, and the way to change them in Settings.
import SwiftUI

struct PermissionsView: View {
    @ObservedObject private var permissions = Permissions.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                Text("Tether asks only for what it needs. You can change these any time in Settings.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .appearReveal(0)
                PermissionRow(kind: .bluetooth, state: permissions.bluetooth)
                    .appearReveal(1)
                PermissionRow(kind: .notifications, state: permissions.notifications)
                    .appearReveal(2)
                PermissionRow(kind: .location, state: permissions.location)
                    .appearReveal(3)
                Button {
                    permissions.openSettings()
                } label: {
                    Label("Open Settings", systemImage: "gear")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .appearReveal(4)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("Permissions")
        .task {
            await permissions.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await permissions.refresh() }
            }
        }
    }
}
