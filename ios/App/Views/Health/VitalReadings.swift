// What the blood oxygen and stress screens share: a choice of the last 7 or 30 days, and the readings of
// those days as dots over faint bands, with the reading under the finger shown above the chart.
import Charts
import SwiftUI

enum VitalRange: String, CaseIterable, Identifiable {
    case week = "7 days"
    case month = "30 days"

    var id: String { rawValue }

    var title: String { self == .week ? "Last 7 days" : "Last 30 days" }

    /// A label every day for a week, every week for a month.
    var labelEvery: Int { self == .week ? 1 : 7 }

    var labelFormat: Date.FormatStyle {
        self == .week ? Date.FormatStyle.dateTime.weekday(.narrow) : Date.FormatStyle.dateTime.day().month(.abbreviated)
    }
}

/// 7 days or 30 days.
struct VitalRangePicker: View {
    @Binding var range: VitalRange

    var body: some View {
        Picker("Period", selection: $range.animation(Motion.resolve(Motion.snappy))) {
            ForEach(VitalRange.allCases) { option in
                Text(option.rawValue).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }
}

/// A faint horizontal band behind the readings, such as the typical range.
struct VitalBand: Identifiable {
    let low: Int
    let high: Int
    let opacity: Double
    var id: Int { low }
}

/// The readings of the chosen days in a card, with the one under the finger, or the spread, above them.
struct VitalReadingsCard: View {
    let series: VitalSeries
    let range: VitalRange
    /// "Blood oxygen" or "Stress", for VoiceOver.
    let name: String
    let tint: Color
    /// "%", or "" for none.
    let unit: String
    let bands: [VitalBand]
    let scale: ClosedRange<Int>
    @State private var selected: Date?

    var body: some View {
        let picked = pickedPoint
        Card(tint: tint) {
            HealthChartCallout(title: callTitle(picked), value: callValue(picked))
            VitalReadingsChart(series: series, range: range, tint: tint, bands: bands, scale: scale,
                               picked: picked, selected: $selected)
                .accessibilityLabel(label)
        }
        .sensoryFeedback(.selection, trigger: picked?.at)
    }

    /// The reading nearest the finger, if one is close.
    private var pickedPoint: VitalPoint? {
        guard let selected,
              let nearest = series.points.min(by: {
                  abs($0.at.timeIntervalSince(selected)) < abs($1.at.timeIntervalSince(selected))
              }) else { return nil }
        let reach = series.end.timeIntervalSince(series.start) * 0.06
        return abs(nearest.at.timeIntervalSince(selected)) <= reach ? nearest : nil
    }

    private func callTitle(_ picked: VitalPoint?) -> String {
        guard let picked else { return range.title }
        return picked.at.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    private func callValue(_ picked: VitalPoint?) -> String {
        if let picked { return "\(picked.value)\(unit)" }
        guard let low = series.lowest, let high = series.highest else { return "No readings" }
        return HealthWords.spread(low, high, unit: unit)
    }

    private var label: String {
        guard let low = series.lowest, let high = series.highest else {
            return "\(name), \(range.title.lowercased()), no readings."
        }
        let count = series.points.count
        return "\(name), \(range.title.lowercased()), \(count) \(count == 1 ? "reading" : "readings") from \(low)\(unit) to \(high)\(unit)."
    }
}

private struct VitalReadingsChart: View {
    let series: VitalSeries
    let range: VitalRange
    let tint: Color
    let bands: [VitalBand]
    let scale: ClosedRange<Int>
    let picked: VitalPoint?
    @Binding var selected: Date?

    var body: some View {
        Chart {
            ForEach(bands) { band in
                RectangleMark(xStart: .value("Start", series.start), xEnd: .value("End", series.end),
                              yStart: .value("Low", band.low), yEnd: .value("High", band.high))
                    .foregroundStyle(tint.opacity(band.opacity))
            }
            ForEach(series.points) { point in
                PointMark(x: .value("Time", point.at), y: .value("Reading", point.value))
                    .symbolSize(range == .week ? 36 : 22)
                    .foregroundStyle(tint)
            }
            if let picked {
                RuleMark(x: .value("Chosen", picked.at))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
        }
        .chartXSelection(value: $selected)
        .chartXScale(domain: series.start...series.end)
        .chartYScale(domain: scale)
        .healthDayAxis(every: range.labelEvery, format: range.labelFormat, in: series.start...series.end)
        .healthValueAxis()
        .frame(height: 220)
    }
}
