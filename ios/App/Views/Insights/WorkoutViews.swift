// Workouts on the Health tab: the latest three on a card, every one in a list by month, and each on its own
// screen: the time moving, a summary, the heart rate through it, the time in each heart rate zone (from the
// maximum in your profile) and the time each kilometre took. All of it comes from the band's record of the
// workout (Workout in Fit3Kit) and is worked out on the iPhone.
import Charts
import Fit3Kit
import SwiftUI

// MARK: - Words and units

/// Kilometres or miles, as the iPhone's region has it.
enum WorkoutUnits {
    static var miles: Bool { Locale.current.measurementSystem != .metric }
    /// Metres in a split: a kilometre or a mile.
    static var splitLength: Double { miles ? 1609.344 : 1000 }
    static var paceUnit: String { miles ? "/mi" : "/km" }
    static var splitWord: String { miles ? "mile" : "kilometre" }
}

enum WorkoutFormat {
    /// "16:41", "1:05:12".
    static func duration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return hours > 0 ? "\(hours):\(two(minutes)):\(two(rest))" : "\(minutes):\(two(rest))"
    }

    /// "16 minutes, 41 seconds", for VoiceOver.
    static func spoken(_ seconds: Int) -> String {
        Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// "16:24 /km".
    static func pace(_ seconds: Int) -> String { duration(seconds) + " " + WorkoutUnits.paceUnit }

    /// "1.02 km", "12.4 km", or in miles.
    static func distance(_ metres: Double) -> String {
        let value = WorkoutUnits.miles ? metres / 1609.344 : metres / 1000
        let digits = value < 10 ? 2 : 1
        return value.formatted(.number.precision(.fractionLength(digits))) + (WorkoutUnits.miles ? " mi" : " km")
    }

    /// "18.2 km/h", or miles an hour.
    static func speed(_ kmh: Double) -> String {
        let value = WorkoutUnits.miles ? kmh / 1.609344 : kmh
        return value.formatted(.number.precision(.fractionLength(1))) + (WorkoutUnits.miles ? " mph" : " km/h")
    }

    /// A moment of a workout as the iPhone's clock showed it then: a flight since doesn't move it.
    @MainActor
    static func date(_ ms: Int64) -> Date { BandManager.shared.store.clockDate(ms: ms) }

    /// "Today, 7:05 AM", "Sat 12 Dec, 7:05 AM".
    @MainActor
    static func when(_ workout: Workout) -> String {
        let start = Self.date(workout.start)
        return Format.dayTitle(start) + ", " + Format.clock(start)
    }
}

extension Workout {
    /// A symbol for the kind of workout.
    var systemName: String {
        switch kind {
        case 1001: return "figure.walk"
        case 1002, 15005: return "figure.run"
        case 11007, 13004: return "figure.outdoor.cycle"
        case 13001: return "figure.hiking"
        case 14001: return "figure.pool.swim"
        case 15001: return "figure.stair.stepper"
        case 15002: return "dumbbell.fill"
        case 15003: return "figure.indoor.cycle"
        case 15004, 14010: return "figure.rower"
        case 15006: return "figure.elliptical"
        case 9001: return "figure.pilates"
        case 9002: return "figure.yoga"
        case 10001: return "figure.flexibility"
        case 10002: return "figure.jumprope"
        case 10007: return "figure.cross.training"
        case 8002: return "figure.dance"
        case 6002: return "figure.tennis"
        case 6003: return "figure.badminton"
        case 6004: return "figure.table.tennis"
        case 4003: return "figure.basketball"
        case 4004: return "figure.soccer"
        case 2003: return "figure.cricket"
        default: return "figure.mixed.cardio"
        }
    }
}

// MARK: - The Health tab's card and the list

/// The Health tab's workouts card: the latest three, each opening its own screen, and the way to the rest.
struct WorkoutsCard: View {
    let workouts: [Workout]

    var body: some View {
        Card(tint: Palette.active) {
            CardTitle(title: "Workouts", systemName: "figure.run", tint: Palette.active)
            if workouts.isEmpty {
                Text("Start a workout on your band. After the next sync it shows here, with your heart rate zones, "
                     + "pace and splits.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                WorkoutRows(workouts: Array(workouts.prefix(3)))
                if workouts.count > 3 {
                    NavigationLink(value: HealthRoute.workouts) {
                        HStack {
                            Text("See all \(workouts.count) workouts")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.active.ink)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Workouts one under another, each opening its own screen.
private struct WorkoutRows: View {
    let workouts: [Workout]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(workouts.enumerated()), id: \.element.id) { index, workout in
                if index > 0 {
                    Rectangle()
                        .fill(Palette.hairline)
                        .frame(height: 1)
                }
                NavigationLink(value: HealthRoute.workout(workout.id)) {
                    WorkoutRow(workout: workout)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// One workout: its kind and when it was, its time moving, and its distance or average heart rate.
private struct WorkoutRow: View {
    let workout: Workout
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            GlowIcon(systemName: workout.systemName, tint: Palette.active, size: 36)
            NameAndValue(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.kindName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(WorkoutFormat.when(workout))
                        .font(.caption)
                        .foregroundStyle(Palette.quiet)
                }
            } value: {
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(WorkoutFormat.duration(workout.seconds))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Palette.quiet)
                    }
                }
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var detail: String? {
        if let distance = workout.distance { return WorkoutFormat.distance(distance) }
        return workout.meanHeart.map { "\($0) bpm" }
    }

    private var label: String {
        var parts = [workout.kindName, WorkoutFormat.when(workout), WorkoutFormat.spoken(workout.seconds) + " moving"]
        if let distance = workout.distance { parts.append(WorkoutFormat.distance(distance)) }
        return parts.joined(separator: ", ")
    }
}

/// Every workout Tether keeps, newest first, in a card for each month.
struct WorkoutListView: View {
    @ObservedObject var model: HealthTabModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.cards) {
                if model.workouts.isEmpty {
                    HealthEmptyState(systemName: "figure.run", title: "No workouts yet",
                                     message: "Start a workout on your band. After the next sync it shows here.",
                                     tint: Palette.active)
                }
                ForEach(months) { month in
                    HealthSectionHeader(title: month.title, detail: month.detail)
                        .padding(.top, 6)
                    Card {
                        WorkoutRows(workouts: month.workouts)
                    }
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .screenBackground(strength: 0.6)
        .navigationTitle("Workouts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private struct Month: Identifiable {
        let id: String
        let title: String
        let detail: String
        let workouts: [Workout]
    }

    /// The workouts by month, newest first. A flight west on a month's first day can put its later workouts in the
    /// month before, so a month's workouts aren't always together in the list.
    private var months: [Month] {
        let calendar = Calendar.current
        var groups: [(id: String, date: Date, workouts: [Workout])] = []
        for workout in model.workouts {
            let date = WorkoutFormat.date(workout.start)
            let parts = calendar.dateComponents([.year, .month], from: date)
            let id = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            if let known = groups.firstIndex(where: { $0.id == id }) {
                groups[known].workouts.append(workout)
            } else {
                groups.append((id: id, date: date, workouts: [workout]))
            }
        }
        return groups.map { group -> Month in
            let count = group.workouts.count
            let minutes = Workout.minutes(group.workouts.reduce(0) { $0 + $1.seconds })
            return Month(id: group.id, title: group.date.formatted(.dateTime.month(.wide).year()),
                         detail: (count == 1 ? "1 workout" : "\(count) workouts") + ", \(Format.minutes(minutes)) moving",
                         workouts: group.workouts)
        }
    }
}

// MARK: - A workout's screen

/// One workout's screen, found by its id among the kept workouts.
struct WorkoutDetailView: View {
    @ObservedObject var model: HealthTabModel
    @ObservedObject private var profiles = ProfileStore.shared
    let id: String

    var body: some View {
        if let workout = model.workouts.first(where: { $0.id == id }) {
            let profile = profiles.profile
            WorkoutScreen(workout: workout, maxHeart: profile.maxHeart(on: Date()), ownMax: profile.maxHeartRate != nil)
        } else {
            ContentUnavailableView("Workout not found", systemImage: "figure.run",
                                   description: Text("Tether no longer keeps this workout."))
                .screenBackground(strength: 0.6)
                .navigationTitle("Workout")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct WorkoutScreen: View {
    let workout: Workout
    let maxHeart: Int?
    let ownMax: Bool

    var body: some View {
        let splits = workout.paceStyle == .neither ? [] : workout.splits(every: WorkoutUnits.splitLength)
        let stats = self.stats
        HealthScreen(title: workout.kindName, tint: Palette.active, glow: Palette.activeGlow) {
            WorkoutHeader(workout: workout)
        } content: {
            if !stats.isEmpty {
                HealthStatsCard(title: "Summary", items: stats)
                    .scrollReveal()
            }
            if workout.hasHeartSamples {
                WorkoutHeartCard(workout: workout)
                    .scrollReveal()
                WorkoutZonesCard(workout: workout, maxHeart: maxHeart, ownMax: ownMax)
                    .scrollReveal()
            }
            if !splits.isEmpty {
                WorkoutSplitsCard(splits: splits)
                    .scrollReveal()
            }
            if !workout.complete {
                Text("Part of this workout's record is in a form Tether can't read yet. Tether kept a copy, so a later "
                     + "version can show the rest.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Distance, pace or speed, heart rate, steps and cadence, as far as the workout has them.
    private var stats: [HealthStat] {
        var items: [HealthStat] = []
        if let distance = workout.distance {
            items.append(HealthStat(label: "Distance", value: WorkoutFormat.distance(distance), tint: Palette.active))
        }
        switch workout.paceStyle {
        case .pace:
            if let pace = workout.pace(per: WorkoutUnits.splitLength) {
                items.append(HealthStat(label: "Average pace", value: WorkoutFormat.pace(pace)))
            }
            if let best = workout.bestPace(per: WorkoutUnits.splitLength) {
                items.append(HealthStat(label: "Best pace", value: WorkoutFormat.pace(best)))
            }
        case .speed:
            if let speed = workout.speedKmh {
                items.append(HealthStat(label: "Average speed", value: WorkoutFormat.speed(speed)))
            }
            if let top = workout.maxSpeed {
                items.append(HealthStat(label: "Top speed", value: WorkoutFormat.speed(top * 3.6)))
            }
        case .neither:
            break
        }
        if let mean = workout.meanHeart {
            items.append(HealthStat(label: "Average heart rate", value: "\(mean) bpm", tint: Palette.heart))
        }
        if let peak = workout.peakHeart {
            items.append(HealthStat(label: "Highest heart rate", value: "\(peak) bpm"))
        }
        if let steps = workout.steps {
            items.append(HealthStat(label: "Steps", value: Format.number(steps)))
        }
        if let cadence = workout.meanCadence {
            items.append(HealthStat(label: "Average cadence", value: "\(cadence) a minute"))
        }
        return items
    }
}

/// The time moving, big, with when the workout was and how long it was paused.
private struct WorkoutHeader: View {
    let workout: Workout

    var body: some View {
        HealthHero(caption: WorkoutFormat.when(workout), detail: detail) {
            HealthFigure(unit: "moving") {
                Text(WorkoutFormat.duration(workout.seconds))
                    .numberFont(size: 56)
                    .monospacedDigit()
                    .foregroundStyle(Palette.active)
                    .accessibilityLabel(WorkoutFormat.spoken(workout.seconds))
            }
        }
    }

    /// "7:05 AM – 11:01 AM, paused for 3 h 39 min in all".
    private var detail: String {
        let span = HealthWords.span(WorkoutFormat.date(workout.start), WorkoutFormat.date(workout.end))
        let paused = workout.pausedSeconds
        return paused >= 60 ? "\(span), paused for \(Format.minutes(paused / 60)) in all" : span
    }
}

/// One heart rate sample: the minutes moved by then and the heart rate.
private struct WorkoutHeartPoint: Identifiable {
    let id: Int
    let minutes: Double
    let bpm: Int
}

/// The heart rate through the workout, against the time moving. Pressing and dragging picks a moment.
private struct WorkoutHeartCard: View {
    let workout: Workout
    @State private var selected: Double?

    var body: some View {
        let points = workout.heart.indices.compactMap { k in
            workout.heart[k] > 0 ? WorkoutHeartPoint(id: k, minutes: Double(workout.at[k]) / 60, bpm: workout.heart[k]) : nil
        }
        let picked = pick(points)
        Card(tint: Palette.heart) {
            HealthChartCallout(title: picked.map { "\(WorkoutFormat.duration(Int(($0.minutes * 60).rounded()))) into the workout" }
                                   ?? "Lowest to highest",
                               value: picked.map { "\($0.bpm) bpm" } ?? spread(points))
            WorkoutHeartChart(points: points, mean: workout.meanHeart, picked: picked, selected: $selected)
                .accessibilityLabel("Heart rate through the workout, \(spread(points))"
                                    + (workout.meanHeart.map { ", \($0) on average" } ?? ""))
        }
        .sensoryFeedback(.selection, trigger: picked?.id)
    }

    /// The sample nearest the finger.
    private func pick(_ points: [WorkoutHeartPoint]) -> WorkoutHeartPoint? {
        guard let selected else { return nil }
        return points.min { abs($0.minutes - selected) < abs($1.minutes - selected) }
    }

    private func spread(_ points: [WorkoutHeartPoint]) -> String {
        guard let low = points.map(\.bpm).min(), let high = points.map(\.bpm).max() else { return "No heart rate" }
        return HealthWords.spread(low, high, unit: " bpm")
    }
}

private struct WorkoutHeartChart: View {
    let points: [WorkoutHeartPoint]
    let mean: Int?
    let picked: WorkoutHeartPoint?
    @Binding var selected: Double?

    var body: some View {
        let low = max(0, (points.map(\.bpm).min() ?? 60) - 10)
        let high = (points.map(\.bpm).max() ?? 160) + 10
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Time moving", point.minutes),
                         yStart: .value("Lowest", low),
                         yEnd: .value("Heart rate", point.bpm))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Palette.heart.opacity(0.3), Palette.heart.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time moving", point.minutes), y: .value("Heart rate", point.bpm))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Palette.heart)
            }
            if let mean {
                RuleMark(y: .value("Average", mean))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.7))
            }
            if let picked {
                RuleMark(x: .value("Chosen", picked.minutes))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                PointMark(x: .value("Chosen", picked.minutes), y: .value("Heart rate", picked.bpm))
                    .symbolSize(40)
                    .foregroundStyle(Palette.heart)
            }
        }
        .chartXSelection(value: $selected)
        .chartXScale(domain: 0...max(1, points.last?.minutes ?? 1))
        .chartYScale(domain: low...high)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel {
                    if let minutes = value.as(Double.self) {
                        Text(label(minutes))
                            .font(.caption)
                            .foregroundStyle(Palette.quiet)
                    }
                }
            }
        }
        .healthValueAxis()
        .frame(height: 200)
    }

    /// "5 min", or "2:30" where a short workout's chart draws a line between two minutes.
    private func label(_ minutes: Double) -> String {
        let seconds = Int((minutes * 60).rounded())
        return seconds % 60 == 0 ? "\(seconds / 60) min" : WorkoutFormat.duration(seconds)
    }
}

/// The time spent in each heart rate zone, from the highest zone down, with the maximum the zones come from.
private struct WorkoutZonesCard: View {
    let workout: Workout
    let maxHeart: Int?
    let ownMax: Bool

    var body: some View {
        Card(tint: Palette.heart) {
            CardTitle(title: "Heart rate zones", systemName: "heart.fill", tint: Palette.heart)
            if let maxHeart, maxHeart > 0 {
                let zones = HeartZone.zones(maxHeart: maxHeart)
                let times = workout.zoneTimes(zones)
                let percents = SleepInsights.percents(times.seconds + [times.below])
                VStack(spacing: 14) {
                    ForEach(Array(zones.reversed())) { zone in
                        let known = zone.number <= times.seconds.count
                        WorkoutZoneRow(title: "Zone \(zone.number)", name: zone.name,
                                       range: "\(zone.low)-\(zone.high) bpm",
                                       seconds: known ? times.seconds[zone.number - 1] : 0,
                                       percent: known ? percents[zone.number - 1] : 0,
                                       total: times.total, tint: zone.tint)
                    }
                    if times.below > 0 {
                        WorkoutZoneRow(title: "Below zone 1", name: nil, range: "Under \(zones.first?.low ?? 0) bpm",
                                       seconds: times.below, percent: percents.last ?? 0, total: times.total,
                                       tint: Palette.quiet)
                    }
                }
                Text((ownMax ? "Zones are shares of the maximum heart rate you set, \(maxHeart) bpm."
                             : "Zones are shares of your maximum heart rate, \(maxHeart) bpm, estimated from your age. "
                                 + "You can set your own in your profile.").unbroken)
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Add your birthday to your profile, or set your own maximum heart rate there, to see the time you "
                     + "spent in each zone.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                NavigationLink(value: HealthRoute.profile) {
                    Text("Open your profile")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glass)
            }
        }
    }
}

/// One zone: its name, the time in it, a bar for its share of the workout and its heart rates.
private struct WorkoutZoneRow: View {
    let title: String
    let name: String?
    let range: String
    let seconds: Int
    /// The zone's share of the workout: with the other rows' it adds up to 100.
    let percent: Int
    let total: Int
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NameAndValue {
                heading
            } value: {
                Text(WorkoutFormat.duration(seconds))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            ScoreBar(fraction: total > 0 ? Double(seconds) / Double(total) : 0, tint: tint)
            Text("\(range), \(percent)% of the time")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Palette.quiet)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    /// "Zone 4 Threshold", as one text so that it breaks between the words.
    private var heading: Text {
        let number = Text(title).font(.subheadline.weight(.semibold))
        guard let name else { return number }
        return Text("\(number) \(Text(name).font(.subheadline).foregroundStyle(Palette.quiet))")
    }

    private var spokenLabel: String {
        let named: String = name.map { "\(title), \($0)" } ?? title
        return "\(named), \(range): \(WorkoutFormat.spoken(seconds)), \(percent) percent of the time"
    }
}

/// One split: its name, its bar and its time, with the bar under the other two at the largest text sizes.
private struct WorkoutSplitRow: View {
    let name: String
    let time: String
    let fraction: Double
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                NameAndValue {
                    figure(name)
                } value: {
                    figure(time)
                }
                bar
            }
        } else {
            HStack(spacing: 12) {
                figure(name)
                    .frame(minWidth: 64, alignment: .leading)
                bar
                figure(time)
                    .frame(minWidth: 52, alignment: .trailing)
            }
        }
    }

    private var bar: some View { ScoreBar(fraction: fraction, tint: Palette.active) }

    private func figure(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
    }
}

/// The time each kilometre (or mile) took, with a bar that is longest for the fastest.
private struct WorkoutSplitsCard: View {
    let splits: [Workout.Split]

    var body: some View {
        let fastest = splits.map { pace($0) }.filter { $0 > 0 }.min() ?? 0
        Card(tint: Palette.active) {
            CardTitle(title: "Splits", systemName: "flag.checkered", tint: Palette.active)
            VStack(spacing: 12) {
                ForEach(splits) { split in
                    let seconds = pace(split)
                    WorkoutSplitRow(name: label(split), time: WorkoutFormat.duration(seconds),
                                    fraction: seconds > 0 ? Double(fastest) / Double(seconds) : 0)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label(split)), \(WorkoutFormat.spoken(seconds)) a \(WorkoutUnits.splitWord)")
                }
            }
            Text(note)
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What the splits are, and what the last line is when it's shorter than the rest.
    private var note: String {
        let word = WorkoutUnits.splitWord
        let shorter = splits.last.map { abs($0.metres - WorkoutUnits.splitLength) >= 0.5 } ?? false
        let first = "The time moving each \(word) took, from your band's distance."
        return shorter ? first + " The last line is the pace over the rest of the way." : first
    }

    /// Seconds a kilometre (or mile) over the split.
    private func pace(_ split: Workout.Split) -> Int {
        guard split.metres > 0 else { return 0 }
        return Int((split.seconds * WorkoutUnits.splitLength / split.metres).rounded())
    }

    /// "Km 3", or the distance of a last, shorter split.
    private func label(_ split: Workout.Split) -> String {
        if abs(split.metres - WorkoutUnits.splitLength) < 0.5 {
            return (WorkoutUnits.miles ? "Mile " : "Km ") + "\(split.number)"
        }
        return WorkoutFormat.distance(split.metres)
    }
}
