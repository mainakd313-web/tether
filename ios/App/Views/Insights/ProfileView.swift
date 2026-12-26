// The profile: who wears the band, kept on this iPhone and in the backups the person turns on. The picture sits
// inside today's health status ring, with the last 30 days of the status under it. Then about you (name, birthday,
// sex, height, weight and body mass index), daily goals, maximum heart rate and heart rate zones, and how the health
// status works. Every change is saved as it's made.
import Fit3Kit
import PhotosUI
import SwiftUI

struct ProfileView: View {
    @ObservedObject var model: HealthTabModel
    @ObservedObject private var profiles = ProfileStore.shared
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Spacing.cards) {
                ProfileHeader(status: model.brief.status)
                    .appearReveal(0)
                ProfileHistoryCard(history: model.history)
                    .appearReveal(1)
                ProfileAboutCard()
                    .appearReveal(2)
                ProfileGoalsCard()
                    .scrollReveal()
                ProfileHeartCard()
                    .scrollReveal()
                ProfileStatusCard()
                    .scrollReveal()
                ProfileFooter(confirmClear: $confirmClear)
            }
            .padding(.horizontal, Spacing.page)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear your profile?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear profile", role: .destructive) {
                withMotion { profiles.clear() }
            }
        } message: {
            Text("Your name, birthday, body details, picture, sleep goal and heart rate setting are removed from "
                 + "this iPhone. Your band's data stays.")
        }
    }
}

// MARK: - Header

/// The picture inside the health status ring, the name, a line about the person and the photo buttons.
private struct ProfileHeader: View {
    let status: HealthStatus
    @ObservedObject private var profiles = ProfileStore.shared
    @State private var picked: PhotosPickerItem?
    @State private var problem: String?

    var body: some View {
        let profile = profiles.profile
        let hasPhoto = profiles.photo != nil
        VStack(spacing: 14) {
            HealthRingAvatar(status: status, profile: profile, photo: profiles.photo, size: 156)
            VStack(spacing: 4) {
                Text(profile.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Your profile" : profile.name)
                    .font(.title2.weight(.bold))
                if let line = Self.summary(profile) {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(Palette.quiet)
                }
                if let score = status.score, let level = status.level {
                    Text("Health status \(score) out of 100, \(level.name.lowercased())")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .multilineTextAlignment(.center)
            // Beside each other, or one above the other when that is too wide.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { photoButtons(hasPhoto) }
                    .lineLimit(1)
                VStack(spacing: 10) { photoButtons(hasPhoto) }
            }
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await load(item) }
        }
    }

    @ViewBuilder
    private func photoButtons(_ hasPhoto: Bool) -> some View {
        PhotosPicker(selection: $picked, matching: .images) {
            Label(hasPhoto ? "Change photo" : "Add photo", systemImage: "photo")
        }
        .buttonStyle(.glass)
        if hasPhoto {
            Button("Remove photo", role: .destructive) {
                withMotion(Motion.snappy) { profiles.removePhoto() }
            }
            .buttonStyle(.glass)
        }
    }

    /// Reads the chosen picture and hands it to the store, which checks and shrinks it.
    private func load(_ item: PhotosPickerItem) async {
        let data = try? await item.loadTransferable(type: Data.self)
        var saved = false
        if let data { saved = await profiles.setPhoto(data) }
        picked = nil
        if saved {
            problem = nil
            Haptics.success()
        } else {
            problem = "That picture couldn't be used. Choose a photo saved on this iPhone."
        }
    }

    /// "36 years, 175 cm, 70 kg"; nil when none of them is set.
    static func summary(_ profile: UserProfile) -> String? {
        var parts: [String] = []
        if let age = profile.age(on: Date()) { parts.append("\(age) years") }
        if let height = profile.heightCm { parts.append("\(height) cm") }
        if let weight = profile.weightKg { parts.append("\(ProfileText.kilograms(weight)) kg") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ").unbroken
    }
}

// MARK: - About you

private struct ProfileAboutCard: View {
    @ObservedObject private var profiles = ProfileStore.shared

    var body: some View {
        let profile = profiles.profile
        Card {
            CardTitle(title: "About you", systemName: "person.fill", tint: Palette.accent)
            VStack(spacing: 0) {
                ProfileRow("Name") {
                    TextField("Add your name", text: nameBinding)
                        .textContentType(.name)
                        .submitLabel(.done)
                }
                ProfileDivider()
                ProfileRow("Birthday") {
                    if profile.birthday() != nil {
                        // On one line: measured for less room the date wraps, and the card keeps the height of the
                        // wrapped one around its content. At the largest text sizes one line is wider than the card.
                        DatePicker("Birthday", selection: birthdayBinding, in: Self.birthdays, displayedComponents: .date)
                            .labelsHidden()
                            .fixedSize()
                            .titleTextSize()
                    } else {
                        Button("Add") { profiles.profile.setBirthday(Self.firstGuess) }
                    }
                }
                ProfileDivider()
                ProfileRow("Sex") {
                    Picker("Sex", selection: $profiles.profile.sex) {
                        Text("Not set").tag(UserProfile.Sex?.none)
                        ForEach(UserProfile.Sex.allCases, id: \.self) { sex in
                            Text(sex.name).tag(UserProfile.Sex?.some(sex))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                ProfileDivider()
                if let height = profile.heightCm {
                    Stepper(value: heightBinding, in: UserProfile.heightRange) {
                        ProfileValueLabel(title: "Height", value: "\(height) cm")
                    }
                    .frame(minHeight: 44)
                } else {
                    ProfileRow("Height") {
                        Button("Add") { profiles.profile.heightCm = 170 }
                    }
                }
                ProfileDivider()
                if let weight = profile.weightKg {
                    Stepper(value: weightBinding, in: UserProfile.weightRange, step: 0.5) {
                        ProfileValueLabel(title: "Weight", value: "\(ProfileText.kilograms(weight)) kg")
                    }
                    .frame(minHeight: 44)
                } else {
                    ProfileRow("Weight") {
                        Button("Add") { profiles.profile.weightKg = 70 }
                    }
                }
            }
            if let bmi = profile.bmi {
                Text(Self.sentence(bmi: bmi))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Your birthday sets your heart rate zones, and your height and weight give your body mass index. "
                 + "Sex is only printed in a report for your doctor.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nameBinding: Binding<String> {
        Binding(get: { profiles.profile.name },
                set: { profiles.profile.name = String($0.prefix(UserProfile.nameLimit)) })
    }

    private var birthdayBinding: Binding<Date> {
        Binding(get: { profiles.profile.birthday() ?? Self.firstGuess },
                set: { profiles.profile.setBirthday($0) })
    }

    private var heightBinding: Binding<Int> {
        Binding(get: { profiles.profile.heightCm ?? 170 }, set: { profiles.profile.heightCm = $0 })
    }

    private var weightBinding: Binding<Double> {
        Binding(get: { profiles.profile.weightKg ?? 70 }, set: { profiles.profile.weightKg = ($0 * 10).rounded() / 10 })
    }

    private static func sentence(bmi: Double) -> String {
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
        return "Body mass index \(number(bmi)). For most adults, \(number(18.5)) to \(number(24.9)) is counted as a "
            + "healthy range; it doesn't tell muscle from fat."
    }

    /// Birthdays that give an age Tether accepts.
    private static var birthdays: ClosedRange<Date> {
        let calendar = Calendar.current
        let now = Date()
        let oldest = calendar.date(byAdding: .year, value: -UserProfile.ageRange.upperBound, to: now) ?? now
        let youngest = calendar.date(byAdding: .year, value: -UserProfile.ageRange.lowerBound, to: now) ?? now
        return oldest...youngest
    }

    /// Where the date picker starts when a birthday is first added.
    private static var firstGuess: Date {
        Calendar.current.date(byAdding: .year, value: -30, to: Date()) ?? Date()
    }
}

// MARK: - Goals

private struct ProfileGoalsCard: View {
    @ObservedObject private var profiles = ProfileStore.shared
    @AppStorage("goal.steps") private var steps = 6000
    @AppStorage("goal.activeMinutes") private var activeMinutes = 90
    @AppStorage("goal.calories") private var calories = 500

    var body: some View {
        Card {
            CardTitle(title: "Daily goals", systemName: "target", tint: Palette.accent)
            VStack(spacing: 0) {
                goal("Steps", value: $steps, range: GoalCodec.stepsRange, step: 500, text: Format.number(steps))
                ProfileDivider()
                goal("Active time", value: $activeMinutes, range: GoalCodec.activeMinutesRange, step: 5,
                     text: "\(activeMinutes) min")
                ProfileDivider()
                goal("Calories", value: $calories, range: GoalCodec.caloriesRange, step: 50,
                     text: "\(Format.number(calories)) kcal")
                ProfileDivider()
                goal("Sleep", value: $profiles.profile.sleepGoalMinutes, range: UserProfile.sleepGoalRange, step: 15,
                     text: Format.minutes(profiles.profile.sleepGoalMinutes))
            }
            Text("Today's rings and charts use these goals, and your health status measures your steps and sleep "
                 + "against them. Tether sends your steps, active time and calorie goals to your band too.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: steps) { GoalSync.shared.changed() }
        .onChange(of: activeMinutes) { GoalSync.shared.changed() }
        .onChange(of: calories) { GoalSync.shared.changed() }
    }

    private func goal(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int, text: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            ProfileValueLabel(title: title, value: text)
        }
        .frame(minHeight: 44)
    }
}

// MARK: - Heart rate

private struct ProfileHeartCard: View {
    @ObservedObject private var profiles = ProfileStore.shared

    var body: some View {
        let profile = profiles.profile
        let now = Date()
        let estimate = profile.estimatedMaxHeart(on: now)
        let maximum = profile.maxHeart(on: now)
        Card(tint: Palette.heart) {
            CardTitle(title: "Heart rate zones", systemName: "heart.fill", tint: Palette.heart)
            VStack(spacing: 0) {
                Toggle(isOn: ownBinding(estimate: estimate)) {
                    Text("Set my own maximum")
                }
                .tint(Palette.accent)
                .frame(minHeight: 44)
                ProfileDivider()
                if let own = profile.maxHeartRate {
                    Stepper(value: Binding(get: { profiles.profile.maxHeartRate ?? own },
                                           set: { profiles.profile.maxHeartRate = $0 }),
                            in: UserProfile.maxHeartRange) {
                        ProfileValueLabel(title: "Maximum heart rate", value: "\(own) bpm")
                    }
                    .frame(minHeight: 44)
                } else {
                    ProfileRow("Maximum heart rate") {
                        Text(estimate.map { "\($0) bpm" } ?? "Add your birthday")
                            .monospacedDigit()
                            .foregroundStyle(Palette.quiet)
                    }
                }
            }
            if let maximum {
                VStack(spacing: 10) {
                    ForEach(HeartZone.zones(maxHeart: maximum)) { zone in
                        ProfileZoneRow(zone: zone)
                    }
                }
                .padding(.top, 4)
            }
            Text(note(estimate: estimate))
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ownBinding(estimate: Int?) -> Binding<Bool> {
        Binding(get: { profiles.profile.maxHeartRate != nil },
                set: { on in profiles.profile.maxHeartRate = on ? (estimate ?? 190) : nil })
    }

    private func note(estimate: Int?) -> String {
        if profiles.profile.maxHeartRate != nil {
            return "Your zones use the maximum you set. Each workout shows the time you spent in each zone."
        }
        if estimate != nil {
            return "Your maximum is 220 minus your age, a common estimate. If a fitness test gave you yours, set your own. "
                + "Each workout shows the time you spent in each zone."
        }
        return "Add your birthday, or set your own maximum, to see your heart rate zones."
    }
}

/// One zone: a mark that deepens with the zone, its number and name, and its heart rates.
private struct ProfileZoneRow: View {
    let zone: HeartZone

    var body: some View {
        HStack(spacing: 12) {
            Capsule()
                .fill(zone.tint)
                .frame(width: 6, height: 30)
            NameAndValue(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Zone \(zone.number)")
                        .font(.subheadline.weight(.semibold))
                    Text(zone.name)
                        .font(.caption)
                        .foregroundStyle(Palette.quiet)
                }
            } value: {
                Text("\(zone.low)-\(zone.high) bpm")
                    .font(.subheadline)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - How the health status works

private struct ProfileStatusCard: View {
    var body: some View {
        Card {
            CardTitle(title: "How health status works", systemName: "gauge.with.needle", tint: Palette.accent)
            VStack(spacing: 12) {
                ForEach(HealthStatus.Part.allCases, id: \.self) { part in
                    HStack(alignment: .top, spacing: 12) {
                        GlowIcon(systemName: part.systemName, tint: part.tint, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            ProfileValueLabel(title: part.name, value: "\(Int((part.weight * 100).rounded()))%")
                                .font(.subheadline.weight(.semibold))
                            Text(Self.explanation(part))
                                .font(.footnote)
                                .foregroundStyle(Palette.quiet)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text("80 and up is great, 60 to 79 good, 40 to 59 fair and under 40 low. A part without data leaves its "
                 + "share to the others. It's a rough guide from your band's numbers, not a medical score.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func explanation(_ part: HealthStatus.Part) -> String {
        switch part {
        case .sleep: return "Last night's sleep against your sleep goal."
        case .activity: return "Yesterday's steps against your step goal."
        case .heart:
            return "Today's resting heart rate against your usual one. One beat a minute above it is fine, and each more "
                + "takes 10 points off."
        }
    }
}

// MARK: - Footer

private struct ProfileFooter: View {
    @Binding var confirmClear: Bool
    @ObservedObject private var profiles = ProfileStore.shared

    var body: some View {
        VStack(spacing: 12) {
            Text("Your profile stays on this iPhone, except in backups you turn on and reports you share. Only your "
                 + "step, active time and calorie goals go to your band.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !profiles.profile.isEmpty || profiles.photo != nil {
                Button("Clear profile", role: .destructive) { confirmClear = true }
                    .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

// MARK: - Rows

/// A row inside a profile card: a name, then its control at the trailing edge, or below the name at the large
/// accessibility text sizes.
private struct ProfileRow<Control: View>: View {
    let title: String
    private let control: Control
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(title)
            if !large {
                Spacer(minLength: 12)
            }
            control
                .multilineTextAlignment(large ? .leading : .trailing)
        }
        .padding(.vertical, large ? 8 : 0)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

/// A name with its value at the trailing edge, as a stepper's label.
private struct ProfileValueLabel: View {
    let title: String
    let value: String

    var body: some View {
        NameAndValue {
            Text(title)
        } value: {
            Text(value)
                .monospacedDigit()
                .foregroundStyle(Palette.quiet)
        }
    }
}

/// The line between rows.
private struct ProfileDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
    }
}

private enum ProfileText {
    /// "70", "70.5".
    static func kilograms(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}
