import Foundation

/// The person wearing the band, as they describe themselves in Tether's profile. It stays on the iPhone, apart from
/// the backups they turn on and a doctor's report they share, and never goes to the band. Tether uses it for the
/// health status (the sleep goal), heart rate zones (from age, or a maximum the person sets) and body mass index.
/// Everything is optional except the sleep goal, which has a default.
public struct UserProfile: Codable, Equatable, Sendable {
    public enum Sex: String, Codable, CaseIterable, Sendable {
        case female, male, other

        public var name: String {
            switch self {
            case .female: return "Female"
            case .male: return "Male"
            case .other: return "Other"
            }
        }
    }

    public var name = ""
    /// The birthday as a calendar day, so it never moves with the time zone. Always a day of the Gregorian calendar,
    /// whichever one the iPhone shows its dates in.
    public var birthYear: Int?
    public var birthMonth: Int?
    public var birthDay: Int?
    public var sex: Sex?
    public var heightCm: Int?
    public var weightKg: Double?
    /// Minutes of sleep a night the person aims for.
    public var sleepGoalMinutes = UserProfile.defaultSleepGoal
    /// A maximum heart rate the person set themselves; nil means 220 minus their age.
    public var maxHeartRate: Int?

    public static let defaultSleepGoal = 480
    public static let nameLimit = 40
    public static let heightRange = 100...230
    public static let weightRange = 30.0...250.0
    public static let sleepGoalRange = 240...720
    public static let maxHeartRange = 120...220
    /// The ages a birthday may give.
    public static let ageRange = 5...120

    public init() {}

    enum CodingKeys: String, CodingKey {
        case name, birthYear, birthMonth, birthDay, sex, heightCm, weightKg, sleepGoalMinutes, maxHeartRate
    }

    /// Anything missing or unreadable takes its default, so a profile saved by another version of Tether
    /// still opens. A backup is read strictly (`HealthStore.Snapshot.strict`): what can't be read there, or a missing
    /// name or sleep goal, which every Tether writes, refuses it, as a damaged profile mustn't replace the one here.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let strict = HealthStore.Snapshot.strict.flatMap { decoder.userInfo[$0] as? Bool } ?? false
        func value<T: Decodable>(_ key: CodingKeys) throws -> T? {
            guard strict else { return try? c.decodeIfPresent(T.self, forKey: key) }
            return try c.decodeIfPresent(T.self, forKey: key)
        }
        name = strict ? try c.decode(String.self, forKey: .name) : try value(.name) ?? ""
        birthYear = try value(.birthYear)
        birthMonth = try value(.birthMonth)
        birthDay = try value(.birthDay)
        sex = try value(.sex)
        heightCm = try value(.heightCm)
        weightKg = try value(.weightKg)
        sleepGoalMinutes = strict ? try c.decode(Int.self, forKey: .sleepGoalMinutes)
            : try value(.sleepGoalMinutes) ?? Self.defaultSleepGoal
        maxHeartRate = try value(.maxHeartRate)
    }

    // MARK: Birthday and age

    /// The birthday at noon in `calendar`'s time zone, or nil when it isn't set or isn't a real day (30 February).
    public func birthday(calendar: Calendar = .current) -> Date? {
        guard let year = birthYear, let month = birthMonth, let day = birthDay else { return nil }
        let calendar = LocalTime.calendar(calendar.timeZone)
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = 12
        guard let date = calendar.date(from: parts) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return date
    }

    public mutating func setBirthday(_ date: Date?, calendar: Calendar = .current) {
        guard let date else {
            birthYear = nil
            birthMonth = nil
            birthDay = nil
            return
        }
        let parts = LocalTime.calendar(calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        birthYear = parts.year
        birthMonth = parts.month
        birthDay = parts.day
    }

    /// Whole years old on `date`, or nil without a birthday that gives an age in `ageRange`.
    public func age(on date: Date, calendar: Calendar = .current) -> Int? {
        guard birthday(calendar: calendar) != nil, let year = birthYear, let month = birthMonth,
              let day = birthDay else { return nil }
        let today = LocalTime.calendar(calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        guard let thisYear = today.year, let thisMonth = today.month, let thisDay = today.day else { return nil }
        var years = thisYear - year
        if (thisMonth, thisDay) < (month, day) { years -= 1 }
        return Self.ageRange.contains(years) ? years : nil
    }

    /// The maximum heart rate the person set, or else 220 minus their age; nil with neither.
    public func maxHeart(on date: Date, calendar: Calendar = .current) -> Int? {
        if let own = maxHeartRate, Self.maxHeartRange.contains(own) { return own }
        return estimatedMaxHeart(on: date, calendar: calendar)
    }

    /// 220 minus age, kept within `maxHeartRange`.
    public func estimatedMaxHeart(on date: Date, calendar: Calendar = .current) -> Int? {
        guard let age = age(on: date, calendar: calendar) else { return nil }
        return min(max(220 - age, Self.maxHeartRange.lowerBound), Self.maxHeartRange.upperBound)
    }

    // MARK: Body

    /// Body mass index, weight over height squared, to one decimal place.
    public var bmi: Double? {
        guard let height = heightCm, let weight = weightKg, Self.heightRange.contains(height),
              Self.weightRange.contains(weight) else { return nil }
        let metres = Double(height) / 100
        return (weight / (metres * metres) * 10).rounded() / 10
    }

    /// Up to two letters for the profile picture: "AL" for Ada King Lovelace.
    public var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
        guard let first = words.first?.first else { return "" }
        guard words.count > 1, let last = words.last?.first else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }

    /// The first word of the name, for a greeting; nil without a name.
    public var firstName: String? {
        name.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
    }

    /// True while nothing about the person is filled in.
    public var isEmpty: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && birthYear == nil && sex == nil
            && heightCm == nil && weightKg == nil
    }

    /// Within the limits above: the name cut to its length, a birthday that gives a real age, numbers
    /// clamped to their ranges and a maximum heart rate outside its range dropped.
    public func cleaned(now: Date, calendar: Calendar = .current) -> UserProfile {
        var out = self
        if out.name.count > Self.nameLimit { out.name = String(out.name.prefix(Self.nameLimit)) }
        if out.birthYear != nil || out.birthMonth != nil || out.birthDay != nil,
           out.age(on: now, calendar: calendar) == nil {
            out.setBirthday(nil)
        }
        out.heightCm = out.heightCm.map { min(max($0, Self.heightRange.lowerBound), Self.heightRange.upperBound) }
        out.weightKg = out.weightKg.flatMap { $0.isFinite ? $0 : nil }
            .map { (min(max($0, Self.weightRange.lowerBound), Self.weightRange.upperBound) * 10).rounded() / 10 }
        out.sleepGoalMinutes = min(max(out.sleepGoalMinutes, Self.sleepGoalRange.lowerBound),
                                   Self.sleepGoalRange.upperBound)
        if let own = out.maxHeartRate, !Self.maxHeartRange.contains(own) { out.maxHeartRate = nil }
        return out
    }
}

/// A heart rate zone: a band of heart rates as a share of your maximum.
public struct HeartZone: Equatable, Sendable, Identifiable {
    /// 1 to 5.
    public let number: Int
    public let name: String
    /// The lowest and highest bpm in the zone.
    public let low: Int
    public let high: Int

    public var id: Int { number }

    public static let names = ["Very light", "Light", "Moderate", "Hard", "Maximum"]

    /// Five zones from half your maximum heart rate up to it, a tenth of it each: 50-59%, 60-69%, 70-79%,
    /// 80-89% and 90-100%.
    public static func zones(maxHeart: Int) -> [HeartZone] {
        guard maxHeart > 0 else { return [] }
        // The lowest whole bpm at or above each tenth, in whole numbers so no rounding creeps in.
        let edges = (5...9).map { (maxHeart * $0 + 9) / 10 }
        return (0..<5).map { i in
            HeartZone(number: i + 1, name: names[i], low: edges[i], high: i < 4 ? edges[i + 1] - 1 : maxHeart)
        }
    }

    /// The zone a heart rate falls in: nil below the first, the last one above your maximum.
    public static func zone(of bpm: Int, in zones: [HeartZone]) -> HeartZone? {
        zones.last { bpm >= $0.low }
    }
}
