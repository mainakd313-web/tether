// Axes for the health screens' charts: .caption labels over hairline grid lines (ios/DESIGN.md, "Charts").
import Charts
import SwiftUI

extension View {
    /// A chart's labels grow with the text size only as far as they still fit beside each other. The numbers stand in
    /// words next to every chart, at any size, and VoiceOver reads them.
    func chartTextSize() -> some View { dynamicTypeSize(...DynamicTypeSize.xxLarge) }

    /// Labels for the time every `count` hours, "6 AM", or minutes, "2:15 PM", over hairline grid lines.
    func healthHourAxis(every count: Int, _ unit: Calendar.Component = .hour) -> some View {
        let format: Date.FormatStyle = unit == .hour ? .dateTime.hour() : .dateTime.hour().minute()
        return chartXAxis {
            AxisMarks(values: .stride(by: unit, count: count)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: format).font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .chartTextSize()
    }

    /// Day labels every `days` days in `format`, over hairline grid lines. A label for every day stands in the middle
    /// of its day; further apart, that would be halfway to the next label, so each starts where its day does.
    func healthDayAxis(every days: Int, format: Date.FormatStyle) -> some View {
        chartXAxis {
            AxisMarks(values: .stride(by: .day, count: days)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: format, centered: days == 1).font(.caption).foregroundStyle(Palette.quiet)
            }
        }
        .chartTextSize()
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
