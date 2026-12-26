// Your usual, on the screens of steps, heart rate and sleep: the middle of your last 4 weeks, the range 8 in
// 10 days fell in, and where the day or night on screen sits in it. Tether's rules (HealthAdvisor in Fit3Kit)
// work it out on the iPhone. Before a week of days or nights, the card says what it will show.
import Fit3Kit
import SwiftUI

/// One number on a usual card.
struct UsualRow: Identifiable {
    /// "Time asleep", "Deep sleep", "Resting heart rate", "Steps".
    let name: String
    let normal: HealthNormal
    /// The day or night on screen; nil leaves the dot out.
    let value: Double?
    /// What the value is: "Last night", "Today", "This day".
    let valueName: String
    /// Today's steps, which compare with what you usually have by this time of day, not with whole days.
    var byNow = false

    var id: String { name }
}

struct UsualRangeCard: View {
    let rows: [UsualRow]
    let tint: Color
    /// What the card says before there's a usual.
    let waiting: String
    /// Past days or nights with the number so far; a usual needs `HealthAdvisor.minNormalDays` of them.
    let daysOfData: Int
    /// "nights" where the number comes from the night.
    var unit = "days"

    var body: some View {
        Card(tint: tint) {
            CardTitle(title: "Your usual", systemName: "calendar", tint: tint)
            if rows.isEmpty {
                Text(waiting)
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                let needed = HealthAdvisor.minNormalDays
                if daysOfData < needed {
                    ScoreBar(fraction: Double(daysOfData) / Double(needed), tint: tint)
                    Text("\(daysOfData) of \(needed) \(unit) so far")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.quiet)
                        .monospacedDigit()
                }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(rows) { row in
                        UsualRowView(row: row, tint: tint)
                    }
                }
                Text("The middle of your last 4 weeks, and the range 8 in 10 of those days fell in.")
                    .font(.footnote)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// A number's name with where the shown value stands, the range as a bar with the value as a dot, and the
/// words: "Usually 7 h 30 min a night, most nights 6 h 50 min to 8 h 5 min. Last night: 6 h 10 min."
private struct UsualRowView: View {
    let row: UsualRow
    let tint: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let head = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        VStack(alignment: .leading, spacing: 8) {
            head {
                Text(row.name)
                    .font(.subheadline.weight(.semibold))
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }
                if let chip {
                    Chip(text: chip.text, tint: chip.tint)
                }
            }
            RangeBar(value: row.byNow ? nil : row.value, scale: scale, normal: row.normal.low...row.normal.high,
                     tint: tint)
                .accessibilityHidden(true)
            Text(words.unbroken)
                .font(.footnote)
                .foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var normal: HealthNormal { row.normal }
    private var isSleep: Bool { normal.metric == .sleep || normal.metric == .deepSleep }

    private var words: String {
        let each: String
        switch normal.metric {
        case .steps: each = " steps a day"
        case .sleep, .deepSleep: each = " a night"
        case .restingHeart: each = ""
        }
        let range = normal.metric == .steps ? normal.rangeText + " steps" : normal.rangeText
        var text = "Usually \(normal.text(normal.typical))\(each), most \(isSleep ? "nights" : "days") \(range)."
        if let value = row.value {
            if row.byNow, let usual = HealthRules.usualByNow(normal) {
                text += " By this time of day you usually have \(normal.text(usual)); today so far \(normal.text(value))."
            } else {
                text += " \(row.valueName): \(normal.text(value))."
            }
        }
        return text
    }

    /// Where the shown value stands: today's steps against what's usual by now, once that's enough to compare with;
    /// anything else against the range.
    private var status: HealthNormal.Status? {
        guard let value = row.value else { return nil }
        if row.byNow { return HealthRules.usualByNow(normal) == nil ? nil : normal.status }
        return normal.standing(value)
    }

    /// Amber only in the direction that matters: short sleep, few steps or a resting heart rate above usual.
    private var chip: (text: String, tint: Color)? {
        guard let status else { return nil }
        let text: String
        switch status {
        case .below: text = row.byNow ? "Behind usual" : "Below usual"
        case .within: text = row.byNow ? "On pace" : "Usual"
        case .above: text = row.byNow ? "Ahead of usual" : "Above usual"
        }
        let concern = normal.metric == .restingHeart ? status == .above : status == .below
        return (text, concern ? Palette.statusFair : Palette.quiet)
    }

    /// The range in the middle with room either side, wide enough for the dot.
    private var scale: ClosedRange<Double> {
        let pad = Swift.max((normal.high - normal.low) * 0.6, 1)
        var lower = normal.low - pad
        var upper = normal.high + pad
        if let value = row.value, !row.byNow {
            lower = Swift.min(lower, value - pad / 4)
            upper = Swift.max(upper, value + pad / 4)
        }
        return Swift.max(0, lower)...upper
    }
}
