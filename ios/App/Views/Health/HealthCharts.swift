// Axes for the health screens' charts: .caption labels over hairline grid lines (ios/DESIGN.md, "Charts").
import Charts
import SwiftUI

extension View {
    /// Hour labels, "6 AM", every `hours` hours, over hairline grid lines.
    func healthHourAxis(every hours: Int) -> some View {
        chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: hours)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: .dateTime.hour()).font(.caption)
            }
        }
    }

    /// Day labels every `days` days in `format`, over hairline grid lines. A label for every day stands in the middle
    /// of its day; further apart, that would be halfway to the next label, so each starts where its day does.
    func healthDayAxis(every days: Int, format: Date.FormatStyle) -> some View {
        chartXAxis {
            AxisMarks(values: .stride(by: .day, count: days)) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel(format: format, centered: days == 1).font(.caption)
            }
        }
    }

    /// Values along the leading edge, over hairline grid lines.
    func healthValueAxis() -> some View {
        chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(Palette.hairline)
                AxisValueLabel().font(.caption)
            }
        }
    }
}
