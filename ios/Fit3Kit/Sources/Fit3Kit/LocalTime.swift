// Tether for iPhone. Which time zone the iPhone was in, and since when. A day's steps, a night's bedtime and the
// hours of a chart belong to the clock the person lived by at the time, so a flight doesn't move the days and
// nights already recorded.
import Foundation

struct LocalTime {
    /// From this moment on (Unix ms) the iPhone was in this time zone. The health file keeps a list of them.
    struct Entry: Codable, Equatable {
        var from: Int64
        /// Such as "Asia/Kolkata".
        var zone: String
    }

    /// Entries start on whole quarter hours, as `HealthStore.DayKeys` looks days up by the quarter hour.
    static let step: Int64 = 900_000
    /// The newest entries kept: far more than anyone travels in the 400 days of totals.
    static let keep = 400

    /// One time zone from `start` up to `end`. The first reaches back to the beginning and the last has no end.
    private struct Stretch {
        let start: Int64
        let end: Int64
        let calendar: Calendar
    }

    private let stretches: [Stretch]

    /// `entries` are oldest first. A moment before the first of them counts in its zone; without entries
    /// everything counts in `current`.
    init(_ entries: [Entry], current: TimeZone) {
        var known: [(from: Int64, calendar: Calendar)] = []
        for entry in entries {
            guard let zone = TimeZone(identifier: entry.zone) else { continue }
            known.append((entry.from, Self.calendar(zone)))
        }
        if known.isEmpty { known = [(Int64.min, Self.calendar(current))] }
        stretches = known.indices.map { i in
            Stretch(start: i == 0 ? Int64.min : known[i].from, end: i + 1 < known.count ? known[i + 1].from : Int64.max,
                    calendar: known[i].calendar)
        }
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// The calendar of the time zone the iPhone was in at `ms`.
    func calendar(at ms: Int64) -> Calendar {
        (stretches.last { $0.start <= ms } ?? stretches[0]).calendar
    }

    /// The local day of `ms`, "YYYY-MM-DD".
    func day(_ ms: Int64) -> String { HealthStore.dayKey(ms: ms, calendar(at: ms)) }

    /// Unix ms of the start and end of a local day. A day with a flight in it is longer or shorter than 24 hours. On a
    /// flight west midnight can pass twice, and then the days on both sides of it overlap: `day` says which of them a
    /// moment belongs to.
    func span(ofDay key: String) -> (start: Int64, end: Int64)? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let noon = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        var out: (start: Int64, end: Int64)?
        var plain: (start: Int64, end: Int64)?
        for stretch in stretches {
            guard let date = stretch.calendar.date(from: noon) else { continue }
            let first = stretch.calendar.startOfDay(for: date)
            guard let tomorrow = stretch.calendar.date(byAdding: .day, value: 1, to: date) else { continue }
            // Not a day after `first`: where the clocks go forward at midnight, that day begins at 1:00.
            let next = stretch.calendar.startOfDay(for: tomorrow)
            plain = (HealthStore.ms(first), HealthStore.ms(next))
            let start = max(HealthStore.ms(first), stretch.start), end = min(HealthStore.ms(next), stretch.end)
            guard start < end else { continue }
            out = (min(out?.start ?? start, start), max(out?.end ?? end, end))
        }
        // A day that a flight over the date line skipped has no time of its own: it gets the newest zone's.
        return out ?? plain
    }

    /// The moment at which a clock in `zone` shows what the iPhone's clock showed at `ms`: a night slept from 23:45
    /// to 07:15 reads so wherever it's looked at.
    func shown(_ ms: Int64, in zone: TimeZone) -> Date {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let then = calendar(at: ms).timeZone
        guard then.identifier != zone.identifier else { return date }
        let clock = date.addingTimeInterval(TimeInterval(then.secondsFromGMT(for: date)))
        let near = clock.addingTimeInterval(-TimeInterval(zone.secondsFromGMT(for: date)))
        return clock.addingTimeInterval(-TimeInterval(zone.secondsFromGMT(for: near)))
    }

    /// `entries` with `zone` from `start` on, or nil when that changes nothing. Entries ahead of `now` were made while
    /// the iPhone's clock was ahead, and go.
    static func adding(_ zone: TimeZone, from start: Int64, now: Int64, to entries: [Entry]) -> [Entry]? {
        let known = entries.filter { $0.from <= now }
        guard known.last?.zone != zone.identifier else { return known.count == entries.count ? nil : known }
        let start = min(start, now)
        let from = start - ((start % step) + step) % step
        var out = known.filter { $0.from < from }
        if out.last?.zone != zone.identifier { out.append(Entry(from: from, zone: zone.identifier)) }
        return Array(out.suffix(keep))
    }

    /// Two lists put together, oldest first, without entries that change nothing.
    static func joined(_ a: [Entry], _ b: [Entry]) -> [Entry] {
        var out: [Entry] = []
        for entry in (a + b).sorted(by: { $0.from < $1.from }) where out.last?.zone != entry.zone {
            if out.last?.from == entry.from { out.removeLast() }
            if out.last?.zone != entry.zone { out.append(entry) }
        }
        return Array(out.suffix(keep))
    }
}
