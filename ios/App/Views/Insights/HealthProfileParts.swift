// The parts the Health tab and the profile share: the profile picture inside the health status ring, the thin
// bar a part's score fills, a section heading, a layout that wraps short buttons onto new lines, and each
// health part's icon and colour.
import Fit3Kit
import SwiftUI

extension HealthStatus.Level {
    /// Green when things look good, amber for fair, red for low (`Palette.status…`).
    var tint: Color {
        switch self {
        case .great, .good: return Palette.statusGood
        case .fair: return Palette.statusFair
        case .low: return Palette.statusLow
        }
    }

    var glow: Color {
        switch self {
        case .great, .good: return Palette.statusGoodGlow
        case .fair: return Palette.statusFairGlow
        case .low: return Palette.statusLowGlow
        }
    }
}

extension HealthStatus.Part {
    var systemName: String {
        switch self {
        case .sleep: return "bed.double.fill"
        case .activity: return "figure.walk"
        case .heart: return "heart.fill"
        }
    }

    var tint: Color {
        switch self {
        case .sleep: return Palette.sleep
        case .activity: return Palette.steps
        case .heart: return Palette.heart
        }
    }
}

extension HealthNormal.Metric {
    /// A name short enough for a half-width tile.
    var shortName: String {
        switch self {
        case .sleep: return "Sleep"
        case .deepSleep: return "Deep sleep"
        case .steps: return "Steps"
        case .restingHeart: return "Resting heart"
        }
    }

    var systemName: String {
        switch self {
        case .sleep: return "bed.double.fill"
        case .deepSleep: return "moon.zzz.fill"
        case .steps: return "figure.walk"
        case .restingHeart: return "heart.fill"
        }
    }

    var tint: Color {
        switch self {
        case .sleep, .deepSleep: return Palette.sleep
        case .steps: return Palette.steps
        case .restingHeart: return Palette.heart
        }
    }
}

extension HeartZone {
    /// The zone's colour: the heart colour, deeper with each zone.
    var tint: Color { Palette.heart.opacity(0.25 + 0.15 * Double(number)) }
}

/// The profile picture inside the health status ring. The ring fills to the score in the level's colour and
/// sweeps round when it first shows, like a health bar; without a score it's an empty track.
struct HealthRingAvatar: View {
    let status: HealthStatus
    let profile: UserProfile
    let photo: UIImage?
    var size: CGFloat = 104

    var body: some View {
        let level = status.level
        let lineWidth = max(6, (size * 0.08).rounded())
        ProgressRing(progress: Double(status.score ?? 0) / 100, tint: level?.tint ?? Color.gray,
                     glow: level?.glow ?? Color.gray, lineWidth: lineWidth) {
            ProfileAvatar(profile: profile, photo: photo)
                .padding(lineWidth / 2 + max(3, size * 0.035))
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let score = status.score, let level = status.level else { return "Profile picture. No health status yet." }
        return "Profile picture. Health status \(score) out of 100, \(level.name)."
    }
}

/// The person's picture, or else their initials, or else a person symbol, in a circle.
struct ProfileAvatar: View {
    let profile: UserProfile
    let photo: UIImage?

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if let photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                } else {
                    Circle()
                        .fill(LinearGradient(colors: [Palette.accent.opacity(0.30), Palette.accent.opacity(0.12)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    if profile.initials.isEmpty {
                        Image(systemName: "person.fill")
                            .font(.system(size: side * 0.42, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                    } else {
                        Text(profile.initials)
                            .font(.system(size: side * 0.36, weight: .bold, design: .rounded))
                            .foregroundStyle(Palette.accent.ink)
                    }
                }
            }
            .frame(width: side, height: side)
            .clipShape(Circle())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A thin bar filled to a share from 0 to 1 in a colour, on a translucent track. Just the track without one.
struct ScoreBar: View {
    let fraction: Double?
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surfaceRaised)
                if let fraction, fraction > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(height, proxy.size.width * CGFloat(min(fraction, 1))))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A heading over a group of cards that sit straight on the page.
struct HealthSectionHeader: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }
}

/// Lays its views out in rows, left to right, starting a new row when the next one doesn't fit. A view wider
/// than the row gets the row's width and wraps its own text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = Self.size(of: view, within: width)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = Self.size(of: view, within: bounds.width)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: size.width, height: size.height))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    private static func size(of view: LayoutSubview, within width: CGFloat) -> CGSize {
        let natural = view.sizeThatFits(.unspecified)
        guard natural.width > width, width.isFinite else { return natural }
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
