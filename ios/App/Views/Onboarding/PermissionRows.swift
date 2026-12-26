// One permission Tether needs: what it is, why Tether needs it, and what iOS answered. The guide and the
// Permissions screen in the Band tab both use it.
import SwiftUI

struct PermissionRow: View {
    enum Kind {
        case bluetooth, notifications, location

        var name: String {
            switch self {
            case .bluetooth: return "Bluetooth"
            case .notifications: return "Notifications"
            case .location: return "Location"
            }
        }

        var why: String {
            switch self {
            case .bluetooth: return "To connect to your band and keep it in sync."
            case .notifications: return "To check that notifications reach your band, and to tell you when it needs you."
            case .location: return "To show your local weather on the band."
            }
        }

        var systemName: String {
            switch self {
            case .bluetooth: return "antenna.radiowaves.left.and.right"
            case .notifications: return "bell.badge"
            case .location: return "location"
            }
        }
    }

    let kind: Kind
    let state: Permissions.State
    /// In the guide the pop-ups are already on their way: an unanswered row says Waiting, and a refused one
    /// gets its own Open Settings button. Elsewhere an unanswered row offers Allow.
    var onboarding = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Card(spacing: 14, padding: 16) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout {
                GlowIcon(systemName: kind.systemName, tint: Palette.accent, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.name)
                        .font(.headline)
                    Text(kind.why)
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Chip(text: stateText, systemName: stateSymbol, tint: stateTint)
            }
            .accessibilityElement(children: .combine)
            if state == .denied && onboarding {
                Button {
                    Permissions.shared.openSettings()
                } label: {
                    Label("Open Settings", systemImage: "gear")
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            if state == .notAsked && !onboarding {
                Button {
                    allow()
                } label: {
                    Label("Allow", systemImage: "checkmark")
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
    }

    private var stateText: String {
        switch state {
        case .allowed: return "Allowed"
        case .denied: return "Not allowed"
        case .notAsked: return onboarding ? "Waiting" : "Not asked yet"
        }
    }

    private var stateSymbol: String {
        switch state {
        case .allowed: return "checkmark"
        case .denied: return "xmark"
        case .notAsked: return "hourglass"
        }
    }

    private var stateTint: Color {
        switch state {
        case .allowed: return Palette.accent
        case .denied: return Color.orange
        case .notAsked: return Palette.quiet
        }
    }

    /// Brings up iOS's pop-up for this permission; the row updates when it's answered.
    private func allow() {
        let kind = self.kind
        Task {
            let permissions = Permissions.shared
            switch kind {
            case .bluetooth: _ = await permissions.requestBluetooth()
            case .notifications: _ = await permissions.requestNotifications()
            case .location: _ = await permissions.requestLocation()
            }
        }
    }
}
