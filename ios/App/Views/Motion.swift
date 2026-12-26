// How Tether moves: springs, the press style for cards, cards that grow into their screens, parallax and
// reveals. Every effect here checks Reduce Motion and turns into a plain fade, or into nothing.
import SwiftUI
import UIKit

enum Motion {
    /// Taps, toggles and small changes.
    static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.78)
    /// Cards and panels moving into place.
    static let smooth = Animation.spring(response: 0.5, dampingFraction: 0.86)
    /// Something arriving with a little life: a ring filling, a badge popping in.
    static let bouncy = Animation.spring(response: 0.42, dampingFraction: 0.62)
    /// What every animation becomes under Reduce Motion: a short fade, no travel.
    static let reduced = Animation.easeInOut(duration: 0.2)
    /// The gap between items that appear one after another.
    static let stagger: Double = 0.06

    /// `animation`, or the short fade when Reduce Motion is on.
    @MainActor static func resolve(_ animation: Animation) -> Animation {
        UIAccessibility.isReduceMotionEnabled ? reduced : animation
    }
}

/// `withAnimation` that respects Reduce Motion.
@MainActor
func withMotion<Result>(_ animation: Animation = Motion.smooth, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.resolve(animation), body)
}

enum Haptics {
    @MainActor static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    @MainActor static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    @MainActor static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - Pressing

/// For cards and tiles that open something. On press the card sinks and its top tips away, as if pushed
/// down into the page, with a light haptic tap; it springs back on release. Under Reduce Motion it only dims.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    var tilt: Double = 4

    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, scale: scale, tilt: tilt)
    }

    private struct PressBody: View {
        let configuration: ButtonStyleConfiguration
        let scale: CGFloat
        let tilt: Double
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let pressed = configuration.isPressed
            let move = pressed && !reduceMotion
            configuration.label
                .scaleEffect(move ? scale : 1)
                .rotation3DEffect(.degrees(move ? tilt : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                .opacity(pressed && reduceMotion ? 0.7 : 1)
                .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: pressed)
                .sensoryFeedback(.impact(weight: .light), trigger: pressed) { _, isPressed in isPressed }
        }
    }
}

extension ButtonStyle where Self == PressableStyle {
    /// `.buttonStyle(.pressable)`: see `PressableStyle`.
    static var pressable: PressableStyle { PressableStyle() }
}

// MARK: - Cards that open into screens

extension View {
    /// Marks a card as the place a screen grows out of. Pair it with `zoomDestination` on that screen,
    /// using the same id and namespace.
    func zoomSource(_ id: some Hashable, in namespace: Namespace.ID) -> some View {
        matchedTransitionSource(id: id, in: namespace) { source in
            source.clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }

    /// On a pushed screen: it grows out of the card with this id, and folds back down into the card when
    /// it closes, by the back button or by swiping down.
    func zoomDestination(_ id: some Hashable, in namespace: Namespace.ID) -> some View {
        navigationTransition(.zoom(sourceID: id, in: namespace))
    }
}

// MARK: - Scrolling

extension EnvironmentValues {
    /// How far the nearest `tracksScrollOffset()` scroll view has scrolled: 0 at rest, positive once the
    /// content has moved up, negative while it is pulled down.
    @Entry var scrollOffset: CGFloat = 0
}

extension View {
    /// Put on a ScrollView so that `parallax` and `stretchy` inside it know how far it has scrolled.
    func tracksScrollOffset() -> some View { modifier(TracksScrollOffset()) }

    /// Moves at a fraction of the scroll speed (0.3 means 30% slower than the page) so it seems further
    /// away. Inside a `tracksScrollOffset()` scroll view. Off under Reduce Motion.
    func parallax(_ rate: CGFloat = 0.3) -> some View { modifier(Parallax(rate: rate)) }

    /// Grows from its bottom edge while the page is pulled down, so a header's backdrop never shows a gap.
    /// Inside a `tracksScrollOffset()` scroll view; for backdrops, not for text.
    func stretchy() -> some View { modifier(Stretchy()) }

    /// Cards settle in as they scroll onto the screen and ease back as they leave: a slight scale and
    /// fade, no blur. Off under Reduce Motion.
    func scrollReveal() -> some View { modifier(ScrollReveal()) }

    /// Fades and lifts the view into place when it first appears, `index` stagger steps after the first.
    /// For the first screenful only; use `scrollReveal()` for the rest.
    func appearReveal(_ index: Int = 0) -> some View { modifier(AppearReveal(index: index)) }
}

private struct TracksScrollOffset: ViewModifier {
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, new in
                offset = new
            }
            .environment(\.scrollOffset, offset)
    }
}

private struct Parallax: ViewModifier {
    let rate: CGFloat
    @Environment(\.scrollOffset) private var offset
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.offset(y: reduceMotion ? 0 : max(0, offset) * rate)
    }
}

private struct Stretchy: ViewModifier {
    @Environment(\.scrollOffset) private var offset
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let pull = reduceMotion ? 0 : max(0, -offset)
        content.visualEffect { effect, proxy in
            effect.scaleEffect(1 + pull / max(proxy.size.height, 1), anchor: .bottom)
        }
    }
}

private struct ScrollReveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let on = !reduceMotion
        // Branch sim only: "plain" leaves the effect out, to see whether it makes Today hang.
        if SimStart.env["SIM_TODAY"] == "plain" {
            content
        } else {
            content.scrollTransition(.interactive, axis: .vertical) { effect, phase in
                effect
                    .scaleEffect(on && !phase.isIdentity ? 0.94 : 1)
                    .opacity(on && !phase.isIdentity ? 0.55 : 1)
            }
        }
    }
}

private struct AppearReveal: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 18)
            .onAppear {
                guard !shown else { return }
                let delay = Double(min(index, 10)) * Motion.stagger
                withAnimation(reduceMotion ? Motion.reduced : Motion.smooth.delay(delay)) { shown = true }
            }
    }
}
