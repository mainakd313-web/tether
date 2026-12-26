// The four reading cards on Today, two by two: heart rate and sleep, then blood oxygen and stress. Each opens
// its own screen.
import Charts
import SwiftUI

/// The reading cards in two rows. Both cards in a row take the taller one's height; at the largest text
/// sizes they stack one above the other. Blood oxygen and stress are always there: without a reading they
/// say how to take one, and an old reading shows in grey, its level too, with its date and a nudge to measure
/// again.
struct TodayVitalsGrid: View {
    let snapshot: TodaySnapshot
    let zoom: Namespace.ID
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Spacing.cards))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.cards))
        VStack(spacing: Spacing.cards) {
            row {
                HealthCardLink(.heart, zoom: zoom) {
                    HeartVitalCard(latest: snapshot.heart, today: snapshot.heartToday)
                }
                .appearReveal(1)
                HealthCardLink(.sleep, zoom: zoom) {
                    SleepVitalCard(night: snapshot.lastNight, today: snapshot.today)
                }
                .appearReveal(2)
            }
            .fixedSize(horizontal: false, vertical: true)
            row {
                HealthCardLink(.oxygen, zoom: zoom) {
                    OxygenVitalCard(latest: snapshot.oxygen)
                }
                .appearReveal(3)
                HealthCardLink(.stress, zoom: zoom) {
                    StressVitalCard(latest: snapshot.stress)
                }
                .appearReveal(4)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A small reading card: its title, the reading, then a line about it at the bottom. The space between
/// grows, so cards side by side end level.
struct VitalCardFrame<Content: View, Note: View>: View {
    let title: String
    let systemName: String
    let tint: Color
    private let content: Content
    private let note: Note

    init(title: String, systemName: String, tint: Color, @ViewBuilder content: () -> Content,
         @ViewBuilder note: () -> Note) {
        self.title = title
        self.systemName = systemName
        self.tint = tint
        self.content = content()
        self.note = note()
    }

    var body: some View {
        Card(spacing: 10, padding: 16, tint: tint) {
            CardTitle(title: title, systemName: systemName, tint: tint, opens: true)
            content
            Spacer(minLength: 0)
            note
        }
    }
}

/// The line at the bottom of a reading card: when it was measured, kept up to date as time passes, with what
/// to do once that's long ago; or how to take a reading.
struct VitalNote: View {
    let latest: VitalLatest?
    /// What to say when there is no reading at all.
    let missing: String

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(text(now: context.date))
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func text(now: Date) -> String {
        latest.map { HealthWords.measured($0, now: now) } ?? missing
    }
}

/// Where the reading goes when there isn't one yet.
struct VitalNoValue: View {
    var text = "No reading yet"

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Palette.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct HeartVitalCard: View {
    let latest: VitalLatest?
    let today: HeartDayDetail?

    var body: some View {
        VitalCardFrame(title: "Heart rate", systemName: "waveform.path.ecg", tint: Palette.heart) {
            if let latest {
                let stale = HealthWords.isStale(latest.at)
                HStack(alignment: .center, spacing: 8) {
                    LiveHeart(bpm: stale ? nil : latest.value, size: 22, tint: stale ? Palette.quiet : Palette.heart)
                    ValueText(value: "\(latest.value)", unit: "bpm", tint: stale ? Palette.quiet : Palette.heart)
                }
                if let today, today.points.count > 1 {
                    HeartSparkline(day: today)
                }
            } else {
                VitalNoValue()
            }
        } note: {
            VitalNote(latest: latest, missing: "Wear your band to see your heart rate here.")
        }
    }
}

/// Today's heart rate as a thin line, without axes. It follows the time that passed and not the clock, which a flight
/// west sets back: the line would run over itself then.
struct HeartSparkline: View {
    let day: HeartDayDetail

    var body: some View {
        let points = day.points.sorted { $0.id < $1.id }
        Chart(points) { point in
            LineMark(x: .value("Time", Format.date(point.id)), y: .value("Heart rate", point.average))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Palette.heart)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartLegend(.hidden)
        .frame(height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        guard let low = day.lowest, let high = day.highest else { return "Heart rate today." }
        return "Heart rate today, from \(low) to \(high) bpm."
    }
}

struct SleepVitalCard: View {
    let night: SleepNightDetail?
    /// Today, "YYYY-MM-DD".
    let today: String

    var body: some View {
        VitalCardFrame(title: "Sleep", systemName: "bed.double.fill", tint: Palette.sleep) {
            if let night {
                let stale = HealthWords.isStale(night.ended)
                SleepDurationText(minutes: night.asleepMinutes, tint: stale ? Palette.quiet : Palette.sleep)
                if !night.stages.isEmpty {
                    SleepStageBar(stages: night.stages, estimated: night.estimated)
                        .grayscale(stale ? 1 : 0)
                }
                Text(HealthWords.span(night.start, night.end))
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                ForEach(night.naps) { nap in
                    Text(HealthWords.nap(nap))
                        .font(.footnote)
                        .foregroundStyle(Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VitalNoValue(text: "No sleep yet")
            }
        } note: {
            Text(note)
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var note: String {
        guard let night else { return "Wear your band tonight to see your sleep here." }
        let title = HealthWords.nightTitle(night, today: today)
        if HealthWords.isStale(night.ended) { return "\(title). Wear your band tonight for a new night." }
        var text = night.naps.isEmpty ? title : "\(title). \(HealthWords.allDay(night, today: today))"
        if night.estimated && !night.stages.isEmpty {
            text += text.hasSuffix(".") ? " Stages estimated by Tether." : ". Stages estimated by Tether."
        }
        return text
    }
}

/// A time asleep, "7 h 20 min", with big numbers and small units. `hero` makes it the size of a health
/// screen's main number.
struct SleepDurationText: View {
    let minutes: Int
    var hero = false
    var tint: Color = Palette.sleep

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: hero ? 6 : 3) {
            if minutes >= 60 {
                number("\(minutes / 60)")
                unit("h")
            }
            if minutes < 60 || minutes % 60 > 0 {
                number("\(minutes % 60)")
                unit("min")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HealthWords.spokenMinutes(minutes))
    }

    @ViewBuilder
    private func number(_ text: String) -> some View {
        let digits = Text(text)
            .monospacedDigit()
            .foregroundStyle(tint)
        if hero {
            digits
                .contentTransition(.numericText())
                .numberFont(size: 56)
        } else {
            digits
                .contentTransition(.numericText())
                .font(.cardNumber)
        }
    }

    @ViewBuilder
    private func unit(_ text: String) -> some View {
        if hero {
            Text(text)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .foregroundStyle(Palette.quiet)
        } else {
            Text(text)
                .font(.unit)
                .foregroundStyle(Palette.quiet)
        }
    }
}

/// A thin bar split into a night's stages: deep, light, REM and awake, each as long as its share.
struct SleepStageBar: View {
    let stages: [SleepStageShare]
    /// The stages are Tether's estimate, not the band's own.
    var estimated = false

    var body: some View {
        GeometryReader { proxy in
            let parts = stages.filter { $0.minutes > 0 }
            let total = CGFloat(Swift.max(parts.reduce(0) { $0 + $1.minutes }, 1))
            let room = Swift.max(proxy.size.width - CGFloat(Swift.max(parts.count - 1, 0)) * 2, 0)
            HStack(spacing: 2) {
                ForEach(parts) { share in
                    Capsule()
                        .fill(share.stage.color)
                        .frame(width: room * CGFloat(share.minutes) / total)
                }
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel(label)
    }

    private var label: String {
        let parts = stages.filter { $0.minutes > 0 }.map { "\($0.stage.name) \(Format.minutes($0.minutes))" }
        return (estimated ? "Sleep stages, estimated by Tether: " : "Sleep stages: ") + parts.joined(separator: ", ") + "."
    }
}

struct OxygenVitalCard: View {
    let latest: VitalLatest?

    var body: some View {
        VitalCardFrame(title: "Blood oxygen", systemName: "drop.fill", tint: Palette.oxygen) {
            if let latest {
                let level = OxygenLevel(percent: latest.value)
                let stale = HealthWords.isStale(latest.at)
                ValueText(value: "\(latest.value)", unit: "%", tint: stale ? Palette.quiet : Palette.oxygen)
                Chip(text: level.word, tint: stale ? Palette.quiet : level.tint)
            } else {
                VitalNoValue()
            }
        } note: {
            VitalNote(latest: latest, missing: "Measure it on your band to see it here.")
        }
    }
}

struct StressVitalCard: View {
    let latest: VitalLatest?

    var body: some View {
        VitalCardFrame(title: "Stress", systemName: "brain.head.profile", tint: Palette.stress) {
            if let latest {
                let level = StressLevel(value: latest.value)
                let stale = HealthWords.isStale(latest.at)
                ValueText(value: "\(latest.value)", unit: nil, tint: stale ? Palette.quiet : Palette.stress)
                Chip(text: level.word, tint: stale ? Palette.quiet : level.tint)
            } else {
                VitalNoValue()
            }
        } note: {
            VitalNote(latest: latest, missing: "Measure it on your band to see it here.")
        }
    }
}
