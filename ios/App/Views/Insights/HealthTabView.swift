// The Health tab: today in brief, numbers outside your normal, questions about your health answered from the
// band's numbers, and your normal over the last 4 weeks. Tether's rules write every line (HealthAdvisor in
// Fit3Kit), on the iPhone: nothing is sent anywhere. The screen says so, and says that an AI that writes the
// answers comes later.
import Combine
import Fit3Kit
import SwiftUI

/// Keeps the Health tab's brief. It reads the store when the data changes (BandManager bumps `revision`),
/// once things settle, and when the app comes back, on the main thread like every other reader.
@MainActor
final class HealthTabModel: ObservableObject {
    @Published private(set) var brief = HealthBrief()

    private var store: HealthStore?
    private var revision: Int?
    private var pending: Task<Void, Never>?

    func attach(_ store: HealthStore, revision: Int) {
        guard self.store !== store || self.revision != revision else { return }
        self.store = store
        self.revision = revision
        rebuild()
    }

    /// A sync changes the data batch after batch, so this reads once things settle.
    func dataChanged(revision: Int) {
        self.revision = revision
        guard pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    func rebuild(now: Date = Date()) {
        pending?.cancel()
        pending = nil
        guard let store else { return }
        let fresh = HealthAdvisor.brief(store, now: now)
        if fresh != brief { brief = fresh }
    }

    /// An answer from the band's numbers.
    func answer(_ question: String) -> String {
        guard let store else { return "Tether hasn't read your band's data yet. Try again in a moment." }
        return HealthAdvisor.answer(String(question.prefix(300)), store: store, now: Date())
    }
}

struct HealthTabView: View {
    @EnvironmentObject private var band: BandManager
    @StateObject private var model = HealthTabModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            HealthTabScreen(model: model)
        }
        .onAppear { model.attach(band.store, revision: band.revision) }
        .onChange(of: band.revision) { _, revision in model.dataChanged(revision: revision) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.rebuild() }
        }
    }
}

private struct HealthTabScreen: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject var model: HealthTabModel

    var body: some View {
        let brief = model.brief
        ScrollView {
            LazyVStack(spacing: Spacing.cards) {
                HealthLinesCard(title: "Today in brief", lines: brief.summary, tint: Palette.accent)
                    .appearReveal(0)
                if !brief.alerts.isEmpty {
                    HealthLinesCard(title: "Worth a look", lines: brief.alerts, tint: Palette.stress)
                        .appearReveal(1)
                }
                HealthAskCard(model: model)
                    .appearReveal(2)
                HealthNormalCard(normals: brief.normals)
                    .scrollReveal()
                Text("Tether isn't a medical device. These notes come from your band's numbers and simple rules; "
                     + "talk to a doctor about anything that worries you.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .navigationTitle("Health")
        .navigationBarTitleDisplayMode(.large)
        .refreshable {
            if band.hasBand { _ = await band.syncAndWait(timeout: 40) }
            model.rebuild()
        }
    }
}

/// A titled card of short lines, each after a dot in the card's colour.
private struct HealthLinesCard: View {
    let title: String
    let lines: [String]
    let tint: Color

    var body: some View {
        Card(tint: tint) {
            Text(title).font(.cardTitle)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(tint)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(line)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A question box, suggested questions, and the answer to the last one.
private struct HealthAskCard: View {
    @ObservedObject var model: HealthTabModel
    @State private var question = ""
    @State private var asked: String?
    @State private var answer: String?
    @FocusState private var focused: Bool

    var body: some View {
        Card(tint: Palette.oxygen) {
            Text("Ask about your health").font(.cardTitle)
            HStack(spacing: 10) {
                TextField("How did I sleep last night?", text: $question)
                    .textFieldStyle(.plain)
                    .submitLabel(.send)
                    .focused($focused)
                    .onSubmit { ask(question) }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Palette.surfaceRaised, in: Capsule())
                Button {
                    ask(question)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(Palette.oxygen)
                }
                .buttonStyle(.plain)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HealthAdvisor.suggestions, id: \.self) { suggestion in
                        Button(suggestion) {
                            question = suggestion
                            ask(suggestion)
                        }
                        .font(.subheadline)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Palette.oxygen)
                    }
                }
            }
            if let asked, let answer {
                VStack(alignment: .leading, spacing: 6) {
                    Text(asked)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(answer)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
            Text("Answered on this iPhone by Tether's rules, from your band's numbers. An AI that writes the answers "
                 + "comes in a later update.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ask(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        focused = false
        let reply = model.answer(trimmed)
        withMotion(Motion.snappy) {
            asked = trimmed
            answer = reply
        }
    }
}

/// Your normal for each number with a week of days behind it, and where the latest one stands.
private struct HealthNormalCard: View {
    let normals: [HealthNormal]

    var body: some View {
        Card {
            Text("Your normal").font(.cardTitle)
            if normals.isEmpty {
                Text("After a week of wearing your band, Tether shows what's normal for you here: your sleep, "
                     + "steps and resting heart rate, and where today stands.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(normals) { normal in
                    HealthNormalRow(normal: normal)
                }
                Text("From the last 4 weeks: the middle of your days, and the range 8 in 10 of them fell in.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct HealthNormalRow: View {
    let normal: HealthNormal

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(normal.metric.name)
                    .font(.body.weight(.semibold))
                Spacer(minLength: 8)
                if let latest = normal.latest {
                    Text(normal.text(latest))
                        .font(.rowNumber)
                        .foregroundStyle(tint)
                        .monospacedDigit()
                }
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HealthRangeBar(normal: normal, tint: tint)
        }
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch normal.metric {
        case .sleep, .deepSleep: return Palette.sleep
        case .steps: return Palette.steps
        case .restingHeart: return Palette.heart
        }
    }

    private var detail: String {
        var text = "Usually \(normal.text(normal.typical)), most days \(normal.rangeText)."
        if normal.metric == .steps, let byNow = normal.typicalByNow {
            text += " By this time of day you usually have \(normal.text(byNow))."
        }
        if let status = normal.status {
            let label = normal.latestLabel.prefix(1).uppercased() + normal.latestLabel.dropFirst()
            switch status {
            case .below: text += " \(label): lower than usual."
            case .within: text += " \(label): within your normal."
            case .above: text += " \(label): higher than usual."
            }
        }
        return text
    }
}

/// Your normal range as a band on a track, with a dot for the latest value (not for today's steps, which
/// aren't a whole day yet).
private struct HealthRangeBar: View {
    let normal: HealthNormal
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let latest = normal.metric == .steps ? nil : normal.latest
            let lowest = Swift.min(normal.low, latest ?? normal.low)
            let highest = Swift.max(normal.high, latest ?? normal.high)
            let pad = Swift.max((highest - lowest) * 0.15, 1)
            let start = lowest - pad
            let span = Swift.max(highest + pad - start, 1)
            let width = proxy.size.width
            let low = CGFloat((normal.low - start) / span) * width
            let high = CGFloat((normal.high - start) / span) * width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.hairline)
                    .frame(height: 6)
                Capsule()
                    .fill(tint.opacity(0.4))
                    .frame(width: Swift.max(high - low, 6), height: 6)
                    .offset(x: low)
                if let latest {
                    Circle()
                        .fill(tint)
                        .frame(width: 12, height: 12)
                        .offset(x: CGFloat((latest - start) / span) * width - 6)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}
