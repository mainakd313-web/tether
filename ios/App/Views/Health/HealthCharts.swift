// Axes for the health screens' charts: .caption labels over hairline grid lines (ios/DESIGN.md, "Charts").
import Charts
import SwiftUI

extension View {
    /// A chart's labels grow with the text size only as far as they still fit beside each other. The numbers stand in
    /// words next to every chart, at any size, and VoiceOver reads them.
    func chartTextSize() -> some View { dynamicTypeSize(...DynamicTypeSize.xxLarge) }

    /// Labels for the time every `count` hours, "6 AM", or minutes, "2:15 PM", over hairline grid lines. `span` is what
    /// the chart shows.
    func healthHourAxis(every count: Int, _ unit: Calendar.Component = .hour, in span: ClosedRange<Date>) -> some View {
        modifier(TimeAxis(every: count, unit: unit, format: unit == .hour ? .dateTime.hour() : .dateTime.hour().minute(),
                          isCentered: false, span: span, width: unit == .hour ? 0.14 : 0.2))
    }

    /// Day labels every `days` days in `format`, over hairline grid lines. A label for every day stands in the middle
    /// of its day; further apart, that would be halfway to the next label, so each starts where its day does.
    func healthDayAxis(every days: Int, format: Date.FormatStyle, in span: ClosedRange<Date>?) -> some View {
        modifier(TimeAxis(every: days, unit: .day, format: format, isCentered: days == 1, span: span, width: 0.15))
    }

    /// Values along the leading edge, over hairline grid lines.
    func healthValueAxis() -> some View {
        chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel().font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .chartTextSize()
    }
}

/// Times or days under a chart. A label starts at its grid line and would end in "…" too close to the chart's edge, so
/// the last line goes without one there.
private struct TimeAxis: ViewModifier {
    let every: Int
    let unit: Calendar.Component
    let format: Date.FormatStyle
    let isCentered: Bool
    /// What the chart shows; nil when every label has room.
    let span: ClosedRange<Date>?
    /// How much of the chart a label takes at the standard text size, from 0 to 1.
    let width: Double
    @ScaledMetric(relativeTo: .caption) private var scale = 1.0

    func body(content: Content) -> some View {
        content
            .chartXAxis {
                AxisMarks(values: .stride(by: unit, count: every)) { value in
                    AxisGridLine().foregroundStyle(Palette.hairline)
                    if hasRoom(value) {
                        AxisValueLabel(format: format, centered: isCentered).font(.caption).foregroundStyle(Palette.quiet)
                    }
                }
            }
            .chartTextSize()
    }

    private func hasRoom(_ value: AxisValue) -> Bool {
        guard !isCentered, let span, let date = value.as(Date.self) else { return true }
        let length = span.upperBound.timeIntervalSince(span.lowerBound)
        // `chartTextSize` stops a chart's labels at a third more than their standard size.
        return span.upperBound.timeIntervalSince(date) >= length * width * Swift.min(scale, 4.0 / 3)
    }
}
