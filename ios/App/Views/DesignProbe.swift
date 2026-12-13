// Compile probe for the design system: exercises every token and component the screens will use.
// Lives only on the probe branch; never merged.
import SwiftUI

struct DesignProbeView: View {
    @Namespace private var zoom
    @State private var toggled = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: Spacing.cards) {
                    NavigationLink(value: 1) { heartCard }
                        .buttonStyle(.pressable)
                        .zoomSource(1, in: zoom)
                        .appearReveal(0)
                    ringCard.scrollReveal()
                    Card {
                        Text(Format.shortDuration(440)).font(.cardNumber)
                        Text(Format.dayTitle(Date())).font(.unit)
                        Text(Format.clock(Date())).font(.heroNumber)
                        Label("Linked", systemImage: BandManager.Link.ready.symbol)
                            .foregroundStyle(BandManager.Link.failed.tint)
                        Text(BandManager.Link.connecting.isBusy ? "busy" : "idle").font(.cardTitle)
                    }
                    CardBackground(tint: Palette.oxygen).frame(height: 40)
                }
                .padding(.horizontal, Spacing.page)
            }
            .tracksScrollOffset()
            .screenBackground()
            .navigationTitle("Probe")
            .navigationDestination(for: Int.self) { _ in detail }
        }
    }

    private var heartCard: some View {
        Card(tint: Palette.heart) {
            CardTitle(title: "Heart rate", systemName: "heart.fill", tint: Palette.heart, opens: true)
            HStack {
                LiveHeart(bpm: 72)
                ValueText(value: "72", unit: "bpm", tint: Palette.heart)
            }
            RangeBar(value: 72, scale: 40...160, normal: 60...100, tint: Palette.heart, unit: " bpm")
            Chip(text: "Typical", systemName: "checkmark", tint: Palette.steps)
        }
    }

    private var ringCard: some View {
        Card(spacing: 16, padding: 20) {
            ProgressRing(progress: 0.6, tint: Palette.steps, glow: Palette.stepsGlow) {
                RollingNumber(value: 3600, font: nil).numberFont(size: 40)
            }
            .frame(width: 160, height: 160)
            ProgressRing(progress: 0.3, tint: Palette.active, glow: Palette.active, lineWidth: 8)
                .frame(width: 60, height: 60)
            Metric(value: "4.2 km", label: "Distance", tint: Palette.steps)
            Metric(value: "5", label: "Floors")
            StatusCapsule(link: .ready, text: "Connected")
            StatusDot(link: .searching)
            GlowIcon(systemName: "moon.zzz.fill", tint: Palette.sleep, size: 32)
        }
    }

    private var detail: some View {
        ScrollView {
            ZStack(alignment: .bottomLeading) {
                AmbientBackground(tint: Palette.sleep, glow: Palette.sleepGlow)
                    .frame(height: 300)
                    .stretchy()
                Text("7h 20m").numberFont(size: 56).parallax(0.3)
            }
            Button("Send a test") {
                withMotion { toggled.toggle() }
                Haptics.success()
                Haptics.tap()
                Haptics.select()
                Haptics.warning()
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            Button("Later") { withMotion(Motion.bouncy) { toggled = false } }
                .buttonStyle(.glass)
                .animation(Motion.resolve(Motion.snappy), value: toggled)
        }
        .tracksScrollOffset()
        .zoomDestination(1, in: zoom)
    }
}
