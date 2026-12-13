// What to try when the band won't connect, the likeliest fix first.
import SwiftUI

struct ConnectHelpView: View {
    @EnvironmentObject private var band: BandManager

    private static let tips = [
        "Wake the band's screen and keep it next to your iPhone, then tap Try again.",
        "If that doesn't help, open Settings on your iPhone, then Bluetooth. If Galaxy Fit3 is listed, tap the info button next to it and choose Forget This Device. Then search for the band again in Tether. An old pairing saved on the iPhone is the usual cause.",
        "The band talks to one app at a time. If another app or a web page is connected to it, close that first.",
        "Resetting the band (on the band: Settings, then Reset) is the last resort, because it erases data the band hasn't synced yet.",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                ForEach(Array(Self.tips.enumerated()), id: \.offset) { item in
                    ShortcutStepCard(number: item.offset + 1, text: item.element)
                        .appearReveal(item.offset)
                }
                if band.hasBand && band.link != .ready {
                    Button {
                        band.retry()
                    } label: {
                        Label("Try again", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .appearReveal(Self.tips.count)
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("If it won't connect")
        .navigationBarTitleDisplayMode(.inline)
    }
}
