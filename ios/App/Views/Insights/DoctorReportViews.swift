// The report for a doctor: a card on the Health tab, a screen that shows the PDF before it's shared, and the
// PDF's two pages. Tether works out the numbers (DoctorReport in Fit3Kit) and draws the pages on the iPhone;
// the file stays on the iPhone until the person shares it.
import Charts
import Fit3Kit
import PDFKit
import SwiftUI

// MARK: - The card

/// The Health tab's card: what the report holds, and the way into it.
struct DoctorReportCard: View {
    var body: some View {
        NavigationLink(value: HealthRoute.doctorReport) {
            Card(tint: Palette.heart) {
                CardTitle(title: "Report for your doctor", systemName: "doc.text.fill", tint: Palette.heart, opens: true)
                Text("A PDF of your last two or four weeks: resting heart rate, sleep, blood oxygen, stress, steps "
                     + "and workouts. You see it first, then choose who gets it.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.primary)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - The screen

/// The report as it will be shared, over the last two or four weeks, with the button that shares it.
struct DoctorReportView: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var profiles = ProfileStore.shared
    @AppStorage("doctorReport.days") private var days = 28
    @Environment(\.scenePhase) private var scenePhase
    /// The numbers on screen; nil when there was no making a PDF of them.
    @State private var shown: DoctorReport?
    @State private var file: DoctorReportFile?
    @State private var empty = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 12) {
            Picker("Days in the report", selection: $days) {
                Text("Last 2 weeks").tag(14)
                Text("Last 4 weeks").tag(28)
            }
            .pickerStyle(.segmented)
            preview
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("The PDF stays on this iPhone until you share it. Tether isn't a medical device: readings come from "
                 + "your band and can be off.")
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.page)
        .padding(.bottom, 12)
        .screenBackground()
        .navigationTitle("Report for your doctor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let file {
                    ShareLink(item: file.url) {
                        Label("Share the report", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task(id: days) { make() }
        .onChange(of: band.syncing) { _, syncing in
            if !syncing { refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let file {
            DoctorReportPreview(url: file.url)
                .id(file.id)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .accessibilityLabel("The report, \(file.pages) pages")
        } else if empty {
            ContentUnavailableView("Nothing to report yet", systemImage: "doc.text",
                                   description: Text("Wear your band and let Tether sync it, then come back here."))
        } else if let problem {
            ContentUnavailableView("Couldn't make the report", systemImage: "exclamationmark.triangle",
                                   description: Text(problem))
        } else {
            ProgressView()
        }
    }

    private func make() { show(DoctorReport.make(band.store, now: Date(), days: days)) }

    /// After a sync, and when Tether comes back: last night may be in, or a new day begun. While the numbers are the
    /// same, the PDF stays as it is, so it doesn't jump back to its first page.
    private func refresh() {
        let report = DoctorReport.make(band.store, now: Date(), days: days)
        if report != shown { show(report) }
    }

    private func show(_ report: DoctorReport) {
        shown = report
        guard report.hasData else {
            file = nil
            empty = true
            return
        }
        empty = false
        do {
            file = try DoctorReportPDF.write(report, profile: profiles.profile)
            problem = nil
        } catch {
            shown = nil
            file = nil
            problem = "\(error.localizedDescription) Try again in a moment."
            Logbook.shared.add("doctor report: couldn't make the PDF (\(error.localizedDescription))")
        }
    }
}

/// A report written to a file.
struct DoctorReportFile: Identifiable {
    let id = UUID()
    let url: URL
    let pages: Int
}

/// The PDF, scrolled page by page.
private struct DoctorReportPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        view.backgroundColor = .clear
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

// MARK: - The PDF

enum DoctorReportPDF {
    /// US Letter where that's the usual paper, A4 elsewhere, in points.
    static var paper: CGSize {
        let region = Locale.current.region?.identifier ?? ""
        return ["US", "CA", "MX", "PH"].contains(region) ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// Draws the report into a PDF in a folder of its own among the iPhone's temporary files, replacing the
    /// one made before: today's in one go, as it may be on its way to somebody while a sync brings new numbers.
    @MainActor
    static func write(_ report: DoctorReport, profile: UserProfile, now: Date = Date()) throws -> DoctorReportFile {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("Doctor report", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "Health summary \(report.lastDay).pdf"
        let url = folder.appendingPathComponent(name)
        let size = paper
        var box = CGRect(origin: .zero, size: size)
        let info = [kCGPDFContextTitle as String: "Health summary", kCGPDFContextCreator as String: "Tether"]
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let pages: [AnyView] = [
            AnyView(DoctorReportPageOne(report: report, profile: profile, now: now)),
            AnyView(DoctorReportPageTwo(report: report)),
        ]
        for (index, page) in pages.enumerated() {
            let renderer = ImageRenderer(content: DoctorReportPage(size: size, number: index + 1, count: pages.count,
                                                                   made: now) { page })
            renderer.proposedSize = ProposedViewSize(size)
            context.beginPDFPage(nil)
            renderer.render { _, draw in draw(context) }
            context.endPDFPage()
        }
        context.closePDF()
        try (data as Data).write(to: url, options: .atomic)
        for old in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where old != name {
            try? manager.removeItem(at: folder.appendingPathComponent(old))
        }
        return DoctorReportFile(url: url, pages: pages.count)
    }
}

/// The report's colours: black on white, whatever the iPhone's appearance, with each number's own colour for
/// its chart.
private enum DoctorReportInk {
    static let text = Color.black
    static let soft = Color(white: 0.36)
    static let rule = Color(white: 0.82)
    static let panel = Color(white: 0.955)
}

private extension Font {
    static let reportTitle = Font.system(size: 22, weight: .bold)
    static let reportHeading = Font.system(size: 11.5, weight: .semibold)
    static let reportBody = Font.system(size: 9.5)
    static let reportSmall = Font.system(size: 8)
    static let reportFigure = Font.system(size: 16, weight: .semibold)
}

/// One page: its content from the top, and the footer at the bottom.
private struct DoctorReportPage<Content: View>: View {
    let size: CGSize
    let number: Int
    let count: Int
    let made: Date
    let content: Content

    init(size: CGSize, number: Int, count: Int, made: Date, @ViewBuilder content: () -> Content) {
        self.size = size
        self.number = number
        self.count = count
        self.made = made
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            Rectangle()
                .fill(DoctorReportInk.rule)
                .frame(height: 0.5)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Made by Tether on \(made.formatted(date: .long, time: .shortened)), from a consumer wrist band. "
                     + "Tether isn't a medical device; readings can be off.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("Page \(number) of \(count)")
            }
            .font(.reportSmall)
            .foregroundStyle(DoctorReportInk.soft)
        }
        .padding(.horizontal, 40)
        .padding(.top, 38)
        .padding(.bottom, 26)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }
}

// MARK: Page one

/// Who and when, the numbers in brief, and the resting heart rate and sleep charts.
private struct DoctorReportPageOne: View {
    let report: DoctorReport
    let profile: UserProfile
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Health summary")
                    .font(.reportTitle)
                Text("\(DoctorReportWords.day(report.firstDate)) to \(DoctorReportWords.day(report.lastDate)), "
                     + "\(report.days) days, recorded by a Samsung Galaxy Fit3 band.")
                    .font(.reportBody)
                    .foregroundStyle(DoctorReportInk.soft)
            }
            if !person.isEmpty {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(person.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person[i].label)
                                .font(.reportSmall)
                                .foregroundStyle(DoctorReportInk.soft)
                            Text(person[i].value)
                                .font(.reportBody.weight(.semibold))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(DoctorReportInk.panel, in: RoundedRectangle(cornerRadius: 6))
            }
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    DoctorReportFactCell(fact: restingFact)
                    DoctorReportFactCell(fact: sleepFact)
                }
                GridRow {
                    DoctorReportFactCell(fact: oxygenFact)
                    DoctorReportFactCell(fact: stressFact)
                }
                GridRow {
                    DoctorReportFactCell(fact: stepsFact)
                    DoctorReportFactCell(fact: workoutsFact)
                }
            }
            // As tall as their words: with no charts below them, the boxes would stretch over the empty page.
            .fixedSize(horizontal: false, vertical: true)
            DoctorReportChartSection(title: "Resting heart rate",
                                     note: "The lowest 10-minute average while asleep"
                                         + (report.restingBeforeNights ? ", or early in the morning" : "")
                                         + ", in beats a minute",
                                     empty: report.resting.isEmpty ? noResting : nil) {
                DoctorReportRestingChart(report: report)
            }
            DoctorReportChartSection(title: "Sleep", note: "Hours asleep each night, by the day it ended; lighter under 6 hours",
                                     empty: report.sleep.isEmpty ? "No nights in these days." : nil) {
                DoctorReportSleepChart(report: report)
            }
        }
        .foregroundStyle(DoctorReportInk.text)
    }

    /// What the profile says about the person, where it's filled in.
    private var person: [(label: String, value: String)] {
        var items: [(label: String, value: String)] = []
        let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { items.append(("Name", name)) }
        if let age = profile.age(on: now) { items.append(("Age", "\(age)")) }
        if let sex = profile.sex { items.append(("Sex", sex.name)) }
        if let height = profile.heightCm { items.append(("Height", "\(height) cm")) }
        if let weight = profile.weightKg {
            items.append(("Weight", weight.formatted(.number.precision(.fractionLength(0...1))) + " kg"))
        }
        if let bmi = profile.bmi { items.append(("BMI", bmi.formatted(.number.precision(.fractionLength(1))))) }
        return items
    }

    /// Why there is no resting heart rate: it takes nights, and the band may have measured by day only.
    private var noResting: String {
        report.heartLowest == nil ? "No heart rate in these days."
            : "No nights of 3 hours or more with a heart rate in these days."
    }

    private var restingFact: DoctorReportFact {
        var range = ""
        if let lowest = report.heartLowest, let highest = report.heartHighest {
            range = " Heart rate ranged from \(lowest) to \(highest) bpm."
        }
        guard let average = report.restingAverage, let low = report.restingLowest, let high = report.restingHighest else {
            return DoctorReportFact(title: "Resting heart rate", figure: "None", detail: noResting + range,
                                    tint: Palette.heart)
        }
        // Before the first night there are only days, their resting heart rate from the early morning.
        let count = report.resting.count
        let over = report.restingBeforeNights ? DoctorReportWords.count(count, "day", "days")
            : DoctorReportWords.count(count, "night", "nights")
        return DoctorReportFact(title: "Resting heart rate", figure: "\(average) bpm",
                                detail: "Average of \(over), from \(low) to \(high) bpm." + range,
                                tint: Palette.heart)
    }

    private var sleepFact: DoctorReportFact {
        let naps = DoctorReportWords.count(report.naps, "nap", "naps")
        guard let average = report.sleepAverage else {
            return DoctorReportFact(title: "Sleep", figure: "None",
                                    detail: "No nights in these days" + (report.naps > 0 ? ", only \(naps)." : "."),
                                    tint: Palette.sleep)
        }
        var detail = "Average of \(DoctorReportWords.count(report.sleep.count, "night", "nights"))"
        detail += report.shortNights > 0 ? ", \(report.shortNights) under 6 hours." : "."
        detail += times
        if report.naps > 0 { detail += " \(naps) besides." }
        if let stages = report.stages {
            detail += stages.estimated ? " Stages, estimated by Tether: " : " Stages: "
            detail += "deep \(stages.deep)%, light \(stages.light)%, REM \(stages.rem)%, awake \(stages.awake)%."
        }
        return DoctorReportFact(title: "Sleep", figure: DoctorReportWords.minutes(average), detail: detail, tint: Palette.sleep)
    }

    /// When the person usually falls asleep and wakes up, with the range of irregular times.
    private var times: String {
        let clock: (Int) -> String = DoctorReportWords.clock
        if report.irregularTimes, let asleep = report.bedtimes, let awake = report.wakeTimes {
            return " Irregular times: on most nights fell asleep \(asleep.words(clock)) "
                + "and woke up \(awake.words(clock))."
        }
        guard let bedtime = report.bedtime, let wake = report.wake else { return "" }
        return " Usually asleep around \(clock(bedtime)), awake around \(clock(wake))."
    }

    private var oxygenFact: DoctorReportFact {
        guard let average = report.spo2Average, let lowest = report.spo2Lowest else {
            return DoctorReportFact(title: "Blood oxygen", figure: "None", detail: "No readings in these days.",
                                    tint: Palette.oxygen)
        }
        let detail = "Average of \(DoctorReportWords.count(report.spo2.count, "reading", "readings")), lowest \(lowest)%. "
            + "\(report.spo2Under95) under 95%, \(report.spo2Under90) under 90%."
        return DoctorReportFact(title: "Blood oxygen", figure: "\(average)%", detail: detail, tint: Palette.oxygen)
    }

    private var stressFact: DoctorReportFact {
        guard let average = report.stressAverage else {
            return DoctorReportFact(title: "Stress", figure: "None", detail: "No readings in these days.", tint: Palette.stress)
        }
        let detail = "Average of \(DoctorReportWords.count(report.stress.count, "reading", "readings")) on the band's "
            + "0 to 100 scale; \(report.stressHigh) high, at 67 or more."
        return DoctorReportFact(title: "Stress", figure: "\(average) of 100", detail: detail, tint: Palette.stress)
    }

    private var stepsFact: DoctorReportFact {
        if let average = report.stepsAverage {
            var detail = "Average of \(DoctorReportWords.count(report.stepsDays, "day", "days")), not counting today"
            if let open = report.openDate { detail += " or \(DoctorReportWords.day(open)), which isn't all in" }
            if let active = report.activeAverage {
                detail += ", with \(DoctorReportWords.count(active, "active minute", "active minutes")) a day"
            }
            return DoctorReportFact(title: "Steps", figure: "\(average.formatted()) a day", detail: detail + ".",
                                    tint: Palette.steps)
        }
        if let last = report.steps.last {
            let when = last.day == report.lastDay ? "Today so far" : "On \(DoctorReportWords.day(last.date)), until the last sync"
            return DoctorReportFact(title: "Steps", figure: last.value.formatted(), detail: when + "; no whole days yet.",
                                    tint: Palette.steps)
        }
        return DoctorReportFact(title: "Steps", figure: "None", detail: "No steps in these days.", tint: Palette.steps)
    }

    private var workoutsFact: DoctorReportFact {
        guard !report.workouts.isEmpty else {
            return DoctorReportFact(title: "Workouts", figure: "None",
                                    detail: "No workouts recorded on the band in these days.",
                                    tint: Palette.active)
        }
        let seconds = report.workouts.reduce(0) { $0 + $1.seconds }
        let kinds = Array(Set(report.workouts.map(\.name))).sorted().joined(separator: ", ")
        return DoctorReportFact(title: "Workouts", figure: "\(report.workouts.count)",
                                detail: "\(DoctorReportWords.minutes(Workout.minutes(seconds))) moving in all: \(kinds).",
                                tint: Palette.active)
    }
}

/// One number in brief.
private struct DoctorReportFact {
    let title: String
    let figure: String
    let detail: String
    let tint: Color
}

private struct DoctorReportFactCell: View {
    let fact: DoctorReportFact

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(fact.tint)
                    .frame(width: 6, height: 6)
                Text(fact.title)
                    .font(.reportSmall.weight(.semibold))
                    .foregroundStyle(DoctorReportInk.soft)
            }
            Text(fact.figure)
                .font(.reportFigure)
            Text(fact.detail)
                .font(.reportSmall)
                .foregroundStyle(DoctorReportInk.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DoctorReportInk.panel, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// A chart under its title, or a line saying there's nothing to draw.
private struct DoctorReportChartSection<Content: View>: View {
    let title: String
    let note: String
    let empty: String?
    let content: Content

    init(title: String, note: String, empty: String?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.empty = empty
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.reportHeading)
                Spacer(minLength: 8)
                Text(note)
                    .font(.reportSmall)
                    .foregroundStyle(DoctorReportInk.soft)
                    .multilineTextAlignment(.trailing)
            }
            if let empty {
                Text(empty)
                    .font(.reportBody)
                    .foregroundStyle(DoctorReportInk.soft)
            } else {
                content
                    .frame(height: 112)
            }
        }
    }
}

private struct DoctorReportRestingChart: View {
    let report: DoctorReport

    var body: some View {
        let values = report.resting.map(\.value)
        let low = (values.min() ?? 50) - 4
        let high = (values.max() ?? 80) + 4
        Chart(report.resting) { day in
            LineMark(x: .value("Day", day.date, unit: .day), y: .value("Resting heart rate", day.value))
                .foregroundStyle(Palette.heart)
                .interpolationMethod(.monotone)
            PointMark(x: .value("Day", day.date, unit: .day), y: .value("Resting heart rate", day.value))
                .foregroundStyle(Palette.heart)
                .symbolSize(14)
        }
        .chartYScale(domain: low...high)
        .chartXScale(domain: report.dayDomain)
        .doctorReportAxes(days: report.days)
    }
}

private struct DoctorReportSleepChart: View {
    let report: DoctorReport

    var body: some View {
        let most = max(10, Double(report.sleep.map(\.value).max() ?? 0) / 60 + 1)
        Chart(report.sleep) { night in
            BarMark(x: .value("Night", night.date, unit: .day), y: .value("Hours asleep", Double(night.value) / 60))
                .foregroundStyle(night.value < DoctorReport.shortNight ? Palette.sleep.opacity(0.45) : Palette.sleep)
                .cornerRadius(2)
        }
        .chartYScale(domain: 0...most)
        .chartXScale(domain: report.dayDomain)
        .doctorReportAxes(days: report.days)
    }
}

// MARK: Page two

/// Steps, blood oxygen, the workouts and what the numbers are.
private struct DoctorReportPageTwo: View {
    let report: DoctorReport

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DoctorReportChartSection(title: "Steps", note: "Steps each day, today's so far",
                                     empty: report.steps.isEmpty ? "No steps in these days." : nil) {
                DoctorReportStepsChart(report: report)
            }
            DoctorReportChartSection(title: "Blood oxygen", note: "Each reading the band took; 95 to 100% is typical",
                                     empty: report.spo2.isEmpty ? "No blood oxygen readings in these days." : nil) {
                DoctorReportOxygenChart(report: report)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Workouts")
                    .font(.reportHeading)
                if report.workouts.isEmpty {
                    Text("No workouts recorded on the band in these days.")
                        .font(.reportBody)
                        .foregroundStyle(DoctorReportInk.soft)
                } else {
                    DoctorReportWorkoutTable(workouts: report.workouts)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("About these numbers")
                    .font(.reportHeading)
                ForEach(notes, id: \.self) { note in
                    Text(note)
                        .font(.reportSmall)
                        .foregroundStyle(DoctorReportInk.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .foregroundStyle(DoctorReportInk.text)
    }

    private var notes: [String] {
        var heart = "Heart rate is kept as 10-minute averages. Resting heart rate is the lowest one while asleep"
        if report.restingBeforeNights {
            heart += ", or between 1 and 6 in the morning on days before the first night recorded"
        }
        heart += "; the range is the lowest and highest heart rate the band measured."
        var sleep = "Sleep is each day's longest night's sleep, by the day it ended; other sleeps count as naps. "
            + "A sleep of 4 hours or more counts as a night at any time of day."
        if report.stages?.estimated == true {
            sleep += " Sleep stages are Tether's estimate from the band's minute-by-minute record, not a measurement."
        }
        return [
            "Recorded by a Samsung Galaxy Fit3, a consumer wrist band, and summarized on the iPhone by Tether, an "
                + "open-source app. Neither is a medical device, and readings can differ from clinical measurements.",
            heart,
            "Blood oxygen and stress are spot readings, taken when the band measured them. Stress is the band's own "
                + "0 to 100 scale.",
            sleep,
            "Step averages leave out today, which isn't over"
                + (report.openDate == nil ? "" : ", and the day of the last sync, whose rest the band hasn't sent yet")
                + ". Workout times count the time moving, not pauses.",
        ]
    }
}

private struct DoctorReportStepsChart: View {
    let report: DoctorReport

    var body: some View {
        Chart(report.steps) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Steps", day.value))
                .foregroundStyle(day.day == report.lastDay ? Palette.steps.opacity(0.45) : Palette.steps)
                .cornerRadius(2)
        }
        .chartXScale(domain: report.dayDomain)
        .doctorReportAxes(days: report.days)
    }
}

private struct DoctorReportOxygenChart: View {
    let report: DoctorReport

    var body: some View {
        let low = min(88, (report.spo2Lowest ?? 90) - 2)
        Chart {
            RuleMark(y: .value("Typical", 95))
                .foregroundStyle(DoctorReportInk.rule)
                .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            ForEach(report.spo2) { reading in
                PointMark(x: .value("Time", reading.date), y: .value("Blood oxygen", reading.value))
                    .foregroundStyle(Palette.oxygen)
                    .symbolSize(16)
            }
        }
        .chartYScale(domain: low...100)
        .chartXScale(domain: report.dayDomain)
        .doctorReportAxes(days: report.days)
    }
}

/// The workouts, newest first: the first ten, then how many more.
private struct DoctorReportWorkoutTable: View {
    let workouts: [DoctorReport.WorkoutLine]
    private static let shown = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("Date")
                    Text("Workout")
                    Text("Time moving")
                    Text("Distance")
                    Text("Average heart rate")
                }
                .font(.reportSmall.weight(.semibold))
                .foregroundStyle(DoctorReportInk.soft)
                Rectangle()
                    .fill(DoctorReportInk.rule)
                    .frame(height: 0.5)
                    .gridCellUnsizedAxes(.horizontal)
                ForEach(workouts.prefix(Self.shown)) { workout in
                    GridRow {
                        Text(workout.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                        Text(workout.name)
                        Text(DoctorReportWords.minutes(Workout.minutes(workout.seconds)))
                        Text(workout.distance.map(DoctorReportWords.distance) ?? "None")
                        Text(workout.heart.map { "\($0) bpm" } ?? "None")
                    }
                    .font(.reportBody)
                }
            }
            if workouts.count > Self.shown {
                Text("And \(workouts.count - Self.shown) more.")
                    .font(.reportSmall)
                    .foregroundStyle(DoctorReportInk.soft)
            }
        }
    }
}

// MARK: Words and axes

private enum DoctorReportWords {
    /// "7 December 2026", in the iPhone's own order.
    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide).year()) }

    /// "7 h 40 min", "8 h" or "45 min".
    static func minutes(_ total: Int) -> String { SleepInsights.minutes(total) }

    /// "1 night", "14 nights".
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// A time given in minutes after noon the day before, as the iPhone shows times: "23:10" or "11:10 PM".
    static func clock(_ offset: Int) -> String { HabitWords.clock(offset) }

    /// Kilometres, or miles where the iPhone's region uses them, to one decimal place.
    static func distance(_ metres: Double) -> String {
        let miles = WorkoutUnits.miles
        let value = miles ? metres / 1609.344 : metres / 1000
        return value.formatted(.number.precision(.fractionLength(1))) + (miles ? " mi" : " km")
    }
}

private extension DoctorReport {
    /// From the start of the first day to the end of the last, so each day's mark sits in its own day.
    var dayDomain: ClosedRange<Date> {
        let cal = Calendar.current
        let start = cal.startOfDay(for: firstDate)
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: lastDate)) ?? lastDate
        return start...end
    }
}

private extension View {
    /// Small day labels along the bottom and values along the leading edge, over light grid lines.
    func doctorReportAxes(days: Int) -> some View {
        chartXAxis {
            AxisMarks(values: .stride(by: .day, count: days > 14 ? 7 : 2)) { _ in
                AxisGridLine().foregroundStyle(DoctorReportInk.rule)
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.system(size: 7)).foregroundStyle(Palette.quiet)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(DoctorReportInk.rule)
                AxisValueLabel().font(.system(size: 7)).foregroundStyle(Palette.quiet)
            }
        }
    }
}
