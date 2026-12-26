// Watch faces: the face the band shows, switching to any face already on it, and the band's screen and
// wearing settings. The Today card opens this screen, and so does the Band tab's Watch face row. New faces,
// other styles and photos reach the band only over Bluetooth Classic, which iPhone apps can't use, so only
// the faces already on the band are offered. Their pictures come from Samsung's store (FaceCatalog) and load
// only when they're shown.
import Fit3Kit
import SwiftUI

/// The screens the Today tab opens besides the health ones.
enum TodayRoute: Hashable {
    case watchFace
}

extension WatchFaceCodec.Face {
    /// Tells apart two entries of the same face in different styles, which share an id.
    var listKey: String { "\(id).\(sampler)" }

    func sameEntry(as other: WatchFaceCodec.Face?) -> Bool {
        guard let other else { return false }
        return id == other.id && sampler == other.sampler
    }
}

/// A face's picture from Samsung's store, in the band's tall shape. A plain tile while it loads, or when the
/// store has none.
struct WatchFacePicture: View {
    let face: WatchFaceCodec.Face?
    var cornerRadius: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.black
            .aspectRatio(256.0 / 402.0, contentMode: .fit)
            .overlay {
                if let url = face?.previewURL {
                    AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1) }
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: "applewatch.watchface")
            .font(.title3)
            .foregroundStyle(.white.opacity(0.3))
    }
}

/// The Today card: the face the band shows, and a peek at the others on it. Opens the Watch face screen.
struct WatchFaceCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let info = band.faces
        let current = info?.current
        let others = (info?.faces ?? []).filter { !$0.current }
        Card(tint: Palette.accent) {
            CardTitle(title: "Watch face", systemName: "applewatch.watchface", tint: Palette.accent, opens: true)
            HStack(alignment: .center, spacing: 16) {
                WatchFacePicture(face: current, cornerRadius: 12)
                    .frame(width: 66)
                VStack(alignment: .leading, spacing: 6) {
                    Text(current?.label ?? "Your band's face")
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle(info))
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    if !others.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(Array(others.prefix(5)), id: \.listKey) { face in
                                WatchFacePicture(face: face, cornerRadius: 5)
                                    .frame(width: 24)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the faces on your band and its screen settings.")
    }

    private func subtitle(_ info: WatchFaceCodec.FacesInfo?) -> String {
        if let switching = band.switchingFace { return "Switching to \(switching.label)…" }
        guard let info, !info.faces.isEmpty else {
            return band.isReady ? "Reading the faces on your band…" : "Your band's faces show here once it connects."
        }
        let count = info.faces.count
        return count == 1 ? "The only face on your band. Tap for the screen settings."
            : "\(count) faces on your band. Tap to switch."
    }
}

/// Everything about the band's face: the one it shows, the others on it to switch to, and the band's screen
/// and wearing settings.
struct WatchFaceScreen: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                WatchFaceNowCard()
                    .appearReveal(0)
                WatchFaceGridCard()
                    .appearReveal(1)
                BandScreenCard()
                    .appearReveal(2)
                BandWearCard()
                    .scrollReveal()
                Text("Only faces already on your band appear here. New faces, other styles and your own photos reach the band only over Bluetooth Classic, which iPhone apps can't use. Face pictures come from Samsung's store.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .scrollReveal()
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("Watch face")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }
        .task { await refresh() }
        .onChange(of: band.isReady) { _, ready in
            guard ready else { return }
            // The band connected while this screen is open. Its settings are one short answer, asked for after the
            // battery (0.3 s) and before the first sync (1.2 s). The long list of faces comes after that sync by
            // itself, so it never lands in the middle of the band's health data.
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                band.refreshSettings()      // does nothing when the link is gone again
            }
        }
    }

    /// Asks the band for its faces, then its settings a moment later, so the two answers don't arrive on top
    /// of each other.
    private func refresh() async {
        band.refreshFaces()
        try? await Task.sleep(for: .milliseconds(400))
        band.refreshSettings()
    }
}

/// The face the band shows now, large.
private struct WatchFaceNowCard: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let current = band.faces?.current
        let styles = current.map { FaceCatalog.styleCount(id: $0.id) } ?? 0
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        Card(tint: Palette.accent) {
            layout {
                WatchFacePicture(face: current, cornerRadius: 20)
                    .frame(width: 112)
                VStack(alignment: .leading, spacing: 8) {
                    Text("On your band now")
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
                    Text(current?.label ?? "Not read yet")
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let current, styles > 1, current.sampler < styles {
                        Text("Style \(current.sampler + 1) of \(styles)")
                            .font(.subheadline)
                            .foregroundStyle(Palette.quiet)
                    }
                    if let switching = band.switchingFace {
                        Chip(text: "Switching to \(switching.label)", systemName: "arrow.triangle.2.circlepath",
                             tint: Palette.accent)
                    } else if !band.isReady {
                        Chip(text: "Band not connected", systemName: "antenna.radiowaves.left.and.right.slash")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every face on the band. Tapping one asks the band to show it, and the band confirms.
private struct WatchFaceGridCard: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.dynamicTypeSize) private var typeSize
    private let columns = [GridItem(.adaptive(minimum: 92, maximum: 150), spacing: 14, alignment: .top)]

    var body: some View {
        Card {
            CardTitle(title: "Faces on your band", systemName: "square.grid.2x2", tint: Palette.accent)
            if let info = band.faces, !info.faces.isEmpty {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(info.faces, id: \.listKey) { face in
                            WatchFaceTile(face: face, beside: true)
                        }
                    }
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(info.faces, id: \.listKey) { face in
                            WatchFaceTile(face: face)
                        }
                    }
                }
                Text(band.isReady ? "Tap a face to show it on your band." : "Connect your band to switch faces.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(band.isReady ? "Reading the faces on your band…" : "Connect your band to see the faces on it.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = band.faceProblem {
                Label {
                    Text(problem)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.orange)
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .onChange(of: band.switchingFace) { old, new in
            guard old != nil, new == nil else { return }
            if band.faceProblem == nil { Haptics.success() } else { Haptics.warning() }
        }
    }
}

/// One face in the grid: its picture, its name, and a ring and tick when the band shows it.
private struct WatchFaceTile: View {
    @EnvironmentObject private var band: BandManager
    let face: WatchFaceCodec.Face
    /// The name beside the picture instead of under it, for the large text sizes: a name needs more width than a column
    /// of the grid has.
    var beside = false

    var body: some View {
        let switching = face.sameEntry(as: band.switchingFace)
        let layout = beside ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 8))
        Button {
            band.selectFace(face)
        } label: {
            layout {
                WatchFacePicture(face: face, cornerRadius: 14)
                    .overlay {
                        if switching {
                            ZStack {
                                Color.black.opacity(0.45)
                                ProgressView()
                                    .tint(.white)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if face.current {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.white, Palette.accent)
                                .font(.title3)
                                .padding(6)
                        }
                    }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(face.current ? Palette.accent : Color.clear, lineWidth: 2.5)
                    }
                    .frame(width: beside ? 92 : nil)
                Text(face.label)
                    .font(.footnote.weight(face.current ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(beside ? .leading : .center)
                    .lineLimit(beside ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: beside ? .infinity : nil, alignment: .leading)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility4)
            }
        }
        .buttonStyle(.pressable)
        .disabled(face.current || !face.selectable || band.switchingFace != nil)
        .opacity(face.selectable || face.current ? 1 : 0.45)
        .accessibilityLabel(face.label)
        .accessibilityValue(face.current ? "On your band" : (switching ? "Switching" : ""))
        .accessibilityHint(face.current || !face.selectable ? "" : "Shows this face on your band.")
        .accessibilityAddTraits(face.current ? .isSelected : [])
    }
}

/// A switch for one of the band's settings. Off and dimmed until the band has reported it.
private struct BandSettingSwitch: View {
    @EnvironmentObject private var band: BandManager
    let title: String
    let detail: String
    let value: Bool?
    let change: (Bool) -> BandSettingChange

    var body: some View {
        Toggle(isOn: Binding(get: { value ?? false }, set: { _ = band.changeSetting(change($0)) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Palette.accent)
        .disabled(value == nil || !band.isReady)
    }
}

/// The band's screen: always on, waking, brightness, how long it stays on, and the music controls.
private struct BandScreenCard: View {
    @EnvironmentObject private var band: BandManager
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var brightness: Double = 7
    @State private var dragging = false

    var body: some View {
        let settings = band.bandSettings
        Card {
            CardTitle(title: "Screen", systemName: "sun.max", tint: Palette.oxygen)
            if settings == nil {
                Text(band.isReady ? "Reading your band's settings…" : "Connect your band to change its screen.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            BandSettingSwitch(title: "Always On Display",
                              detail: "The face stays on, dimmed, while you're not looking. Uses more battery.",
                              value: settings?.alwaysOnDisplay) { .alwaysOnDisplay($0) }
            BandSettingSwitch(title: "Raise to wake", detail: "The screen turns on when you lift your wrist.",
                              value: settings?.raiseToWake) { .raiseToWake($0) }
            BandSettingSwitch(title: "Touch to wake", detail: "A tap on the screen turns it on.",
                              value: settings?.touchToWake) { .touchToWake($0) }
            Divider()
            brightnessRow(settings?.brightness)
            BandSettingSwitch(title: "Auto brightness", detail: "The screen follows the light around you.",
                              value: settings?.autoBrightness) { .autoBrightness($0) }
            Divider()
            timeoutRow(settings?.screenTimeout)
            Divider()
            BandSettingSwitch(title: "Music controls",
                              detail: "The band shows its music controls while music plays on your iPhone.",
                              value: settings?.autoMedia) { .autoMedia($0) }
        }
        .onAppear {
            if let level = band.bandSettings?.brightness { brightness = Double(level) }
        }
        .onChange(of: band.bandSettings?.brightness) { _, level in
            if let level, !dragging { brightness = Double(level) }
        }
    }

    @ViewBuilder
    private func brightnessRow(_ level: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Brightness")
                Spacer()
                Text(level == nil ? "Not read yet" : "\(Int(brightness.rounded())) of 10")
                    .foregroundStyle(Palette.quiet)
                    .monospacedDigit()
            }
            // A drag writes once, when it ends; VoiceOver's steps write each level.
            Slider(value: Binding(get: { brightness }, set: { value in
                brightness = value
                if !dragging { _ = band.changeSetting(.brightness(Int(value.rounded()))) }
            }), in: 1...10, step: 1) {
                Text("Brightness")
            } minimumValueLabel: {
                Image(systemName: "sun.min")
            } maximumValueLabel: {
                Image(systemName: "sun.max")
            } onEditingChanged: { editing in
                dragging = editing
                if !editing { _ = band.changeSetting(.brightness(Int(brightness.rounded()))) }
            }
            .tint(Palette.accent)
            .accessibilityValue("\(Int(brightness.rounded())) of 10")
        }
        .disabled(level == nil || !band.isReady)
    }

    /// The choice stands beside its words, and under them at the large text sizes.
    private func timeoutRow(_ seconds: Int?) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("Screen timeout")
                Text("How long the screen stays on after you look.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let seconds {
                let choices = BandSettingsCodec.screenTimeoutChoices
                let options = choices.contains(seconds) ? choices : (choices + [seconds]).sorted()
                Picker("Screen timeout", selection: Binding(get: { seconds }, set: { new in
                    _ = band.changeSetting(.screenTimeout(new))
                })) {
                    ForEach(options, id: \.self) { option in
                        Text(Self.timeoutName(option)).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .tint(Palette.accent)
                .disabled(!band.isReady)
            } else {
                Text("Not read yet")
                    .foregroundStyle(Palette.quiet)
            }
        }
    }

    static func timeoutName(_ seconds: Int) -> String {
        if seconds % 60 == 0 {
            let minutes = seconds / 60
            return minutes == 1 ? "1 minute" : "\(minutes) minutes"
        }
        return "\(seconds) seconds"
    }
}

/// How the band is worn: which wrist, and which side its button is on.
private struct BandWearCard: View {
    @EnvironmentObject private var band: BandManager

    var body: some View {
        let settings = band.bandSettings
        Card {
            CardTitle(title: "Wearing", systemName: "hand.raised", tint: Palette.sleep)
            BandSettingSwitch(title: "Right wrist", detail: "Turn on if you wear the band on your right wrist.",
                              value: settings?.wristRight) { .wristRight($0) }
            BandSettingSwitch(title: "Button on the right",
                              detail: "Turn on if the band's button is on the right. The screen turns to match.",
                              value: settings?.buttonRight) { .buttonRight($0) }
        }
    }
}
