// The Health tab: your profile picture inside today's health status ring, with the three parts behind the score; then
// anything worth a look, this week against the last, your sleep habits, your latest workouts, a report for your
// doctor, and questions about your health answered from the band's numbers. Your usual for each number is on its own
// screen, opened from Today. Tether's rules write every line (HealthAdvisor, WeekReport and SleepHabits in Fit3Kit),
// on the iPhone: nothing is sent anywhere. The screen says so. The first card opens the profile, with the last 30
// days of the health status.
import Combine
import Fit3Kit
import SwiftUI

/// Keeps the Health tab's brief. It reads the store when the data changes (BandManager bumps `revision`),
/// once things settle, when the goals or the profile change, at midnight and when the app comes back, on the main
/// thread like every other reader.
@MainActor
final class HealthTabModel: ObservableObject {
    @Published private(set) var brief = HealthBrief()
    /// The workouts the band recorded, newest first.
    @Published private(set) var workouts: [Workout] = []
    /// The weekly card's week (`WeekReport.cardWeek`); nil without data.
    @Published private(set) var week: WeekReport?
    /// How many weeks back the card's week is.
    @Published private(set) var weekBack = 0
    /// How many weeks back the weekly report goes.
    @Published private(set) var oldestWeek = 0
    /// Sleep habits over the last two weeks; nil before the first night.
    @Published private(set) var habits: SleepHabits?
    /// The health status of each of the last 30 days, for the profile.
    @Published private(set) var history = HealthStatusHistory(days: [])
    /// The last question asked, answered again each time the data is read, so "last night" never means the night
    /// before.
    @Published private(set) var reply: HealthReply?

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
        let past = HealthAdvisor.statusHistory(store, now: now, goals: goals)
        if past != history { history = past }
        let sleep = SleepHabits.make(store, now: now, goal: goals.sleepMinutes)
        let shownHabits = sleep.nights.isEmpty ? nil : sleep
        if shownHabits != habits { habits = shownHabits }
        let list = store.workouts
        if list != workouts { workouts = list }
        let back = WeekReport.cardWeek(store, now: now)
        let card = back.flatMap { weekReport(weeksBack: $0) }
        if card != week { week = card }
        if let back, back != weekBack { weekBack = back }
        let oldest = WeekReport.oldestWeek(store, now: now)
        if oldest != oldestWeek { oldestWeek = oldest }
        if let asked = reply?.question {
            let again = HealthReply(question: asked, answer: answer(asked))
            if again != reply { reply = again }
        }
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

    /// Answers a question on the Health tab, and keeps the answer up to date.
    func ask(_ question: String) { reply = HealthReply(question: question, answer: answer(question)) }

    /// An answer from the band's numbers.
    private func answer(_ question: String) -> String {
        guard let store else { return "Tether hasn't read your band's data yet. Try again in a moment." }
        return HealthAdvisor.answer(String(question.prefix(300)), store: store, now: Date())
    }
}

/// A question about your health and its answer.
struct HealthReply: Equatable {
    let question: String
    let answer: String
}

/// Where the Health tab's cards lead.
enum HealthRoute: Hashable {
    case profile
    case workouts
    case workout(String)
    /// The weekly report, this many weeks back.
    case week(Int)
    case sleepHabits
    case doctorReport
}

struct HealthTabView: View {
    @EnvironmentObject private var band: BandManager
    @StateObject private var model = HealthTabModel()
    @ObservedObject private var profiles = ProfileStore.shared
    @AppStorage("goal.steps") private var stepGoal = 6000
    @Namespace private var zoom
    @Environment(\.scenePhase) private var scenePhase

    /// Midnight passed. The system may post it on any thread, so it is delivered on the main one.
    private static let dayChanged = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
        .receive(on: DispatchQueue.main)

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
                    case .doctorReport:
                        DoctorReportView()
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
        .onReceive(Self.dayChanged) { _ in model.rebuild() }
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
                DoctorReportCard()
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let level = status.level
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        Card(tint: level?.tint ?? Palette.accent) {
            layout {
                HealthRingAvatar(status: status, profile: profile, photo: photo, size: 104)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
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
                            .foregroundStyle(Palette.quiet)
                    }
                    Text(status.headline.unbroken)
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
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
                .foregroundStyle(Palette.quiet)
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
                NameAndValue {
                    Text(item.part.name)
                        .font(.subheadline.weight(.semibold))
                } value: {
                    Text(item.value?.unbroken ?? "No data")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(item.value == nil ? Palette.quiet : Color.primary)
                }
                ScoreBar(fraction: item.score.map { Double($0) / 100 }, tint: item.part.tint)
                Text(item.detail.unbroken)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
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
                Text(alert.unbroken)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Questions

/// A question box, the answer to the last question straight under it, and suggested questions. The answer names its
/// question, so the box is empty again for the next one.
private struct HealthAskCard: View {
    @ObservedObject var model: HealthTabModel
    @State private var question = ""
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
            if let reply = model.reply {
                VStack(alignment: .leading, spacing: 6) {
                    Text(reply.question)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(reply.answer.unbroken)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
            FlowLayout(spacing: 8) {
                ForEach(HealthAdvisor.suggestions.prefix(4), id: \.self) { suggestion in
                    Button {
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
            Text("Answered on this iPhone by Tether's rules, from your band's numbers.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ask(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        question = ""
        focused = false
        withMotion(Motion.snappy) { model.ask(trimmed) }
    }
}
