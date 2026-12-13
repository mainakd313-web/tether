// The Health tab: your profile picture inside today's health status ring, with the three parts behind the
// score; then anything worth a look, your normal over the last 4 weeks as tiles, this week against the last,
// your latest workouts, and questions about your health answered from the band's numbers. Tether's rules
// write every line (HealthAdvisor and WeekReport in Fit3Kit), on the iPhone: nothing is sent anywhere. The
// screen says so. The first card opens the profile.
import Combine
import Fit3Kit
import SwiftUI

/// Keeps the Health tab's brief. It reads the store when the data changes (BandManager bumps `revision`),
/// once things settle, when the goals or the profile change and when the app comes back, on the main thread
/// like every other reader.
@MainActor
final class HealthTabModel: ObservableObject {
    @Published private(set) var brief = HealthBrief()
    /// The workouts the band recorded, newest first.
    @Published private(set) var workouts: [Workout] = []
    /// The weekly card's week: this one once a day of it is over, else last week; nil without data.
    @Published private(set) var week: WeekReport?
    /// How many weeks back the card's week is: 0 or 1.
    @Published private(set) var weekBack = 0
    /// Sleep habits over the last two weeks; nil before the first night.
    @Published private(set) var habits: SleepHabits?

    private var store: HealthStore?
    private var revision: Int?
    private var pending: Task<Void, Never>?
    /// Weekly reports already worked out, until the data, the goals or the day change.
    private var weekCache: [Int: WeekReport] = [:]
    private var weekCacheKey = ""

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
        let goals = Self.goals()
        let fresh = HealthAdvisor.brief(store, now: now, goals: goals)
        if fresh != brief { brief = fresh }
        let sleep = SleepHabits.make(store, now: now, goal: goals.sleepMinutes)
        let shownHabits = sleep.nights.isEmpty ? nil : sleep
        if shownHabits != habits { habits = shownHabits }
        let list = store.workouts
        if list != workouts { workouts = list }
        var back = 0
        var card = weekReport(weeksBack: 0)
        if let current = card, current.daysSoFar < 2 {
            back = 1
            card = weekReport(weeksBack: 1)
        }
        if card?.hasData != true { card = nil }
        if card != week { week = card }
        if back != weekBack { weekBack = back }
    }

    /// The weekly report for the week `weeksBack` weeks before this one, in weeks from the region's first day.
    func weekReport(weeksBack: Int) -> WeekReport? {
        guard let store else { return nil }
        let now = Date()
        let goals = Self.goals()
        let key = "\(store.changes) \(store.dayKey(now)) \(goals.steps) \(goals.sleepMinutes) \(Calendar.current.firstWeekday)"
        if key != weekCacheKey {
            weekCache = [:]
            weekCacheKey = key
        }
        if let kept = weekCache[weeksBack] { return kept }
        let report = WeekReport.make(store, now: now, weeksBack: weeksBack, goals: goals)
        weekCache[weeksBack] = report
        return report
    }

    /// The step goal Today shows and the sleep goal in the profile.
    static func goals() -> HealthGoals {
        let steps = UserDefaults.standard.integer(forKey: "goal.steps")
        return HealthGoals(steps: steps > 0 ? steps : 6000, sleepMinutes: ProfileStore.shared.profile.sleepGoalMinutes)
    }

    /// An answer from the band's numbers.
    func answer(_ question: String) -> String {
        guard let store else { return "Tether hasn't read your band's data yet. Try again in a moment." }
        return HealthAdvisor.answer(String(question.prefix(300)), store: store, now: Date())
    }
}

/// Where the Health tab's cards lead.
enum HealthRoute: Hashable {
    case profile
    case workouts
    case workout(String)
    /// The weekly report, this many weeks back.
    case week(Int)
    case sleepHabits
}

struct HealthTabView: View {
    @EnvironmentObject private var band: BandManager
    @StateObject private var model = HealthTabModel()
    @ObservedObject private var profiles = ProfileStore.shared
    @AppStorage("goal.steps") private var stepGoal = 6000
    @Namespace private var zoom
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            HealthTabScreen(model: model, zoom: zoom)
                .navigationDestination(for: HealthRoute.self) { route in
                    switch route {
                    case .profile:
                        ProfileView(model: model)
                            .zoomDestination(route, in: zoom)
                    case .workouts:
                        WorkoutListView(model: model)
                    case .workout(let id):
                        WorkoutDetailView(model: model, id: id)
                    case .week(let back):
                        WeekReportView(model: model, weeksBack: back)
                    case .sleepHabits:
                        SleepHabitsView(model: model)
                    }
                }
        }
        .onAppear { model.attach(band.store, revision: band.revision) }
        .onChange(of: band.revision) { _, revision in model.dataChanged(revision: revision) }
        .onChange(of: profiles.profile.sleepGoalMinutes) { _, _ in model.rebuild() }
        .onChange(of: stepGoal) { _, _ in model.rebuild() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.rebuild() }
        }
    }
}

private struct HealthTabScreen: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject var model: HealthTabModel
    @ObservedObject private var profiles = ProfileStore.shared
    let zoom: Namespace.ID

    var body: some View {
        let brief = model.brief
        ScrollView {
            LazyVStack(spacing: Spacing.cards) {
                NavigationLink(value: HealthRoute.profile) {
                    HealthStatusCard(status: brief.status, profile: profiles.profile, photo: profiles.photo)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.pressable)
                .zoomSource(HealthRoute.profile, in: zoom)
                .appearReveal(0)
                if !brief.alerts.isEmpty {
                    HealthAlertsCard(alerts: brief.alerts)
                        .appearReveal(1)
                }
                HealthNormalSection(normals: brief.normals, daysOfData: brief.daysOfData)
                    .appearReveal(2)
                if let week = model.week {
                    NavigationLink(value: HealthRoute.week(model.weekBack)) {
                        WeekCard(report: week, weeksBack: model.weekBack)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.pressable)
                    .scrollReveal()
                }
                if let habits = model.habits {
                    NavigationLink(value: HealthRoute.sleepHabits) {
                        SleepHabitsCard(habits: habits)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.pressable)
                    .scrollReveal()
                }
                WorkoutsCard(workouts: model.workouts)
                    .scrollReveal()
                HealthAskCard(model: model)
                    .scrollReveal()
                HealthDisclaimer(text: "Tether isn't a medical device. Its notes come from your band's numbers and "
                                 + "simple rules; talk to a doctor about anything that worries you.")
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

// MARK: - The health status card

/// The first card: the profile picture inside today's health status ring, the score and its level, one line
/// about the day, then the three parts behind the score. It opens the profile.
private struct HealthStatusCard: View {
    let status: HealthStatus
    let profile: UserProfile
    let photo: UIImage?

    var body: some View {
        let level = status.level
        Card(tint: level?.tint ?? Palette.accent) {
            HStack(alignment: .center, spacing: 16) {
                HealthRingAvatar(status: status, profile: profile, photo: photo, size: 104)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    if let score = status.score, let level {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            RollingNumber(value: score, font: .heroNumber, tint: level.tint)
                            Text(level.name)
                                .font(.title3.weight(.semibold))
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        Text("No status yet")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(status.headline)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: 14) {
                ForEach(status.items) { item in
                    HealthStatusRow(item: item)
                }
            }
            .padding(.top, 6)
            Text("Health status scores last night's sleep, yesterday's steps and today's resting heart rate. "
                 + "Tether's rules work it out on this iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: String {
        if let first = profile.firstName { return first }
        return profile.isEmpty ? "Set up your profile" : "Your profile"
    }
}

/// One part of the health status: its icon, its number, a bar filled to its score and a line about it.
private struct HealthStatusRow: View {
    let item: HealthStatus.Item

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            GlowIcon(systemName: item.part.systemName, tint: item.part.tint, size: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.part.name)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Text(item.value ?? "No data")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(item.value == nil ? Color.secondary : Color.primary)
                }
                ScoreBar(fraction: item.score.map { Double($0) / 100 }, tint: item.part.tint)
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Numbers outside your normal that are worth a look.
private struct HealthAlertsCard: View {
    let alerts: [String]

    var body: some View {
        Card(tint: Palette.statusFair) {
            CardTitle(title: "Worth a look", systemName: "exclamationmark.circle.fill", tint: Palette.statusFair)
            ForEach(alerts, id: \.self) { alert in
                Text(alert)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Your normal

/// Your normal for each number with a week of days behind it, as tiles two by two; before that, one card
/// that says how many days are in.
private struct HealthNormalSection: View {
    let normals: [HealthNormal]
    let daysOfData: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if normals.isEmpty {
            HealthNormalWaitingCard(days: daysOfData)
        } else {
            let row = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Spacing.cards))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.cards))
            VStack(spacing: Spacing.cards) {
                HealthSectionHeader(title: "Your normal", detail: "The middle of your last 4 weeks, and where today stands.")
                ForEach(Array(stride(from: 0, to: normals.count, by: 2)), id: \.self) { start in
                    row {
                        ForEach(normals[start..<min(start + 2, normals.count)]) { normal in
                            HealthNormalTile(normal: normal)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// One number against your normal: the latest value, where it stands and what's usual.
private struct HealthNormalTile: View {
    let normal: HealthNormal

    var body: some View {
        let tint = normal.metric.tint
        Card(spacing: 10, padding: 16, tint: tint) {
            CardTitle(title: normal.metric.shortName, systemName: normal.metric.systemName, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(normal.latest.map { normal.text($0) } ?? "No reading")
                    .font(.rowNumber)
                    .monospacedDigit()
                    .foregroundStyle(normal.latest == nil ? Color.secondary : tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(normal.latestLabel.prefix(1).uppercased() + normal.latestLabel.dropFirst())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let chip {
                Chip(text: chip.text, tint: chip.tint)
            }
            Spacer(minLength: 0)
            Text(usual)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var usual: String {
        normal.metric == .steps ? "Usually \(normal.text(normal.typical)) a day" : "Usually \(normal.text(normal.typical))"
    }

    /// Where the latest value stands. Amber only in the direction that matters: short sleep, few steps or a
    /// resting heart rate above your normal.
    private var chip: (text: String, tint: Color)? {
        guard let status = normal.status else { return nil }
        let steps = normal.metric == .steps
        let text: String
        switch status {
        case .below: text = steps ? "Behind usual" : "Below usual"
        case .within: text = steps ? "On pace" : "Usual"
        case .above: text = steps ? "Ahead of usual" : "Above usual"
        }
        let concern = normal.metric == .restingHeart ? status == .above : status == .below
        return (text, concern ? Palette.statusFair : Color.secondary)
    }
}

/// Before there's a week of days: what your normal will show, and how many days are in.
private struct HealthNormalWaitingCard: View {
    let days: Int

    var body: some View {
        let needed = HealthAdvisor.minNormalDays
        let have = min(days, needed)
        Card {
            CardTitle(title: "Your normal", systemName: "calendar", tint: Palette.accent)
            Text("After a week with your band, Tether learns what's normal for you: your sleep, deep sleep, steps "
                 + "and resting heart rate. Then it shows where each day stands.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScoreBar(fraction: Double(have) / Double(needed), tint: Palette.accent)
            Text("\(have) of \(needed) days so far")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Questions

/// A question box, suggested questions, and the answer to the last one.
private struct HealthAskCard: View {
    @ObservedObject var model: HealthTabModel
    @State private var question = ""
    @State private var asked: String?
    @State private var answer: String?
    @FocusState private var focused: Bool

    var body: some View {
        Card {
            CardTitle(title: "Ask about your health", systemName: "bubble.left.and.text.bubble.right.fill",
                      tint: Palette.accent)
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
                        .foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain)
                .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask")
            }
            FlowLayout(spacing: 8) {
                ForEach(HealthAdvisor.suggestions.prefix(4), id: \.self) { suggestion in
                    Button {
                        question = suggestion
                        ask(suggestion)
                    } label: {
                        Text(suggestion)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Palette.surfaceRaised, in: Capsule())
                    }
                    .buttonStyle(.plain)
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
            Text("Answered on this iPhone by Tether's rules, from your band's numbers.")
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
