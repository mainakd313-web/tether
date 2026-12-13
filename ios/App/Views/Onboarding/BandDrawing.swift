// The Galaxy Fit3, drawn in SwiftUI rather than from a picture: a tall black screen in a thin metal case,
// the time in rounded numerals inside a glowing steps ring, on a strap that fades away at both ends, with
// a soft light behind it. The welcome page and the Band tab show it. It fades and floats in once.
import SwiftUI

struct BandDrawing: View {
    /// The drawing's full height, strap included. It is about as wide as it is tall.
    var size: CGFloat = 240
    /// How full the steps ring is, 0 to 1.
    var progress: Double = 0.72
    /// Today's steps, shown under the ring; nil shows none.
    var steps: Int? = nil
    /// The colour of the light behind the band.
    var halo: Color = Palette.accent

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let caseHeight = size * 0.52
        let caseWidth = caseHeight * 0.67
        let glow = caseHeight * 1.9
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [halo.opacity(0.34), halo.opacity(0)], center: .center,
                                     startRadius: 0, endRadius: glow / 2))
                .frame(width: glow, height: glow)
            BandDrawingStrap(width: caseWidth * 0.66, length: size)
            BandDrawingCase(width: caseWidth, height: caseHeight, progress: progress, steps: steps)
        }
        .frame(width: glow, height: size)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 22)
        .onAppear {
            guard !shown else { return }
            withAnimation(reduceMotion ? Motion.reduced : Motion.smooth.delay(0.1)) { shown = true }
        }
        .accessibilityHidden(true)
    }
}

/// The silicone strap, fading out above and below the case.
private struct BandDrawingStrap: View {
    let width: CGFloat
    let length: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: width * 0.4, style: .continuous)
        shape
            .fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.12), Color(white: 0.2)],
                                 startPoint: .leading, endPoint: .trailing))
            .overlay { shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1) }
            .frame(width: width, height: length)
            .mask {
                LinearGradient(stops: [
                    Gradient.Stop(color: .clear, location: 0),
                    Gradient.Stop(color: .black, location: 0.3),
                    Gradient.Stop(color: .black, location: 0.7),
                    Gradient.Stop(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
    }
}

/// The metal case with its black screen and the side button.
private struct BandDrawingCase: View {
    let width: CGFloat
    let height: CGFloat
    let progress: Double
    let steps: Int?

    var body: some View {
        let corner = width * 0.24
        let bezel = width * 0.075
        let outline = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            outline
                .fill(LinearGradient(colors: [Color(white: 0.46), Color(white: 0.2), Color(white: 0.36)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            outline
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.5), Color.white.opacity(0.04)],
                                             startPoint: .top, endPoint: .bottom),
                              lineWidth: max(1, width * 0.012))
            RoundedRectangle(cornerRadius: max(corner - bezel * 0.7, 2), style: .continuous)
                .fill(Color.black)
                .padding(bezel)
            BandDrawingFace(width: width - bezel * 2, progress: progress, steps: steps)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .trailing) {
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.52), Color(white: 0.26)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: max(2, width * 0.045), height: height * 0.17)
                .offset(x: width * 0.03, y: -height * 0.14)
        }
    }
}

/// The watch face: the time inside a glowing steps ring, and today's steps under it. Always drawn as on
/// the band's black screen, whatever the iPhone's appearance.
private struct BandDrawingFace: View {
    let width: CGFloat
    let progress: Double
    let steps: Int?

    var body: some View {
        let ring = width * 0.8
        let line = width * 0.075
        let timeSize = width * 0.21
        let stepsSize = width * 0.1
        VStack(spacing: width * 0.06) {
            ZStack {
                ProgressRing(progress: progress, tint: Palette.steps, glow: Palette.stepsGlow, lineWidth: line)
                    .shadow(color: Palette.steps.opacity(0.65), radius: line * 0.9)
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                        .font(.system(size: timeSize, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, line * 2)
                }
            }
            .frame(width: ring, height: ring)
            if let steps {
                HStack(spacing: stepsSize * 0.3) {
                    Image(systemName: "figure.walk")
                    Text(Format.number(steps))
                        .monospacedDigit()
                }
                .font(.system(size: stepsSize, weight: .semibold, design: .rounded))
                .foregroundStyle(Palette.steps)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}
