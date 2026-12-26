// Tether for iPhone. Weather on the band (SAP service 5).
// Port of Fit3WeatherCodec.kt and its test from yuriyurin/Fit3-App (GPL-3.0-only), which follows Samsung's
// SAWeatherMessageData.buildMSGData(WEATHER_INFO). See NOTICE.md.
import Foundation

/// A forecast to show on the band. Temperatures are in °C, codes are WMO weather codes (as Open-Meteo gives).
public struct WeatherReport: Equatable, Sendable {
    public struct Hour: Equatable, Sendable {
        public var time: Date
        public var temperature: Double
        public var wmoCode: Int
        public var isDay: Bool
        /// Chance of rain, percent.
        public var rainChance: Int?

        public init(time: Date, temperature: Double, wmoCode: Int, isDay: Bool, rainChance: Int? = nil) {
            self.time = time
            self.temperature = temperature
            self.wmoCode = wmoCode
            self.isDay = isDay
            self.rainChance = rainChance
        }
    }

    public struct Day: Equatable, Sendable {
        /// The day's local midnight.
        public var date: Date
        public var wmoCode: Int
        public var high: Double
        public var low: Double

        public init(date: Date, wmoCode: Int, high: Double, low: Double) {
            self.date = date
            self.wmoCode = wmoCode
            self.high = high
            self.low = low
        }
    }

    public var city: String
    public var region: String
    public var country: String
    /// IANA time zone id of the place, e.g. "Asia/Kolkata".
    public var timeZoneId: String
    public var updated: Date
    public var wmoCode: Int
    public var isDay: Bool
    public var temperature: Double
    public var feelsLike: Double
    public var high: Double
    public var low: Double
    /// Nil sends today's high and low instead.
    public var yesterdayHigh: Double?
    public var yesterdayLow: Double?
    /// Nil sends 0.
    public var sunrise: Date?
    public var sunset: Date?
    /// The coming hours; at most 24 are sent.
    public var hours: [Hour]
    /// Today first; at most 6 are sent.
    public var days: [Day]
    public var uvIndex: Double?
    public var windKph: Double?
    /// Relative humidity, percent.
    public var humidity: Int?
    /// How the phone shows temperatures. The band always gets °C: Fit3-App always sends its unit flag
    /// (parameter 6) as 0, and whether 1 switches the band to °F is unverified.
    public var fahrenheit: Bool

    public init(city: String, region: String, country: String, timeZoneId: String, updated: Date, wmoCode: Int,
                isDay: Bool, temperature: Double, feelsLike: Double, high: Double, low: Double,
                yesterdayHigh: Double?, yesterdayLow: Double?, sunrise: Date?, sunset: Date?, hours: [Hour],
                fahrenheit: Bool, days: [Day] = [], uvIndex: Double? = nil, windKph: Double? = nil,
                humidity: Int? = nil) {
        self.city = city
        self.region = region
        self.country = country
        self.timeZoneId = timeZoneId
        self.updated = updated
        self.wmoCode = wmoCode
        self.isDay = isDay
        self.temperature = temperature
        self.feelsLike = feelsLike
        self.high = high
        self.low = low
        self.yesterdayHigh = yesterdayHigh
        self.yesterdayLow = yesterdayLow
        self.sunrise = sunrise
        self.sunset = sunset
        self.hours = hours
        self.fahrenheit = fahrenheit
        self.days = days
        self.uvIndex = uvIndex
        self.windKph = windKph
        self.humidity = humidity
    }
}

/// The band's weather requests and the one message that answers them. The band defines no ack.
public enum WeatherCodec {
    public enum Request: Equatable, Sendable {
        case current   // `00`: the band opened weather or added its current location
        case refresh   // `01 00 01`
    }

    public static let maxPacketBytes = 980
    public static let maxHours = 24
    public static let maxDays = 6
    public static let maxTextBytes = 80

    /// A weather request from the band, or nil for anything else.
    public static func parseRequest(_ message: [UInt8]) -> Request? {
        guard let h = SAMessage.parseHeader(message), h.type == SAMessage.typeRequest else { return nil }
        switch h.id {
        case 0: return .current
        case 1: return message.count >= 3 && message[2] == 1 ? .refresh : nil
        default: return nil
        }
    }

    /// The forecast message: `C1`, a big-endian 16-bit parameter count, then the parameters in Samsung's
    /// order. 16-bit values are signed little-endian (Fit3-App: 20 sent as 00 14 showed as 5120 °C), times
    /// are big-endian Unix seconds, texts at most 80 bytes of UTF-8. Never more than 980 bytes: hours, then
    /// days, are dropped from the end until it fits `maxBytes` (it always fits 980 with 24 hours and 6 days).
    public static func packet(_ report: WeatherReport, maxBytes: Int = maxPacketBytes) -> [UInt8] {
        let limit = min(maxBytes, maxPacketBytes)
        var hours = min(report.hours.count, maxHours)
        var days = min(report.days.count, maxDays)
        var out = build(report, hours: hours, days: days)
        while out.count > limit, hours + days > 0 {
            if hours > 0 { hours -= 1 } else { days -= 1 }
            out = build(report, hours: hours, days: days)
        }
        return out
    }

    /// Samsung's weather icon (WXCode) for a WMO code; day and night use the same icons on the Fit3.
    public static func bandIcon(wmoCode: Int, isDay: Bool) -> Int {
        switch wmoCode {
        case 0: return 0
        case 1, 2: return 1
        case 3: return 2
        case 45, 48: return 3
        case 51, 53, 55, 56, 57, 61, 63, 80, 81: return 5
        case 65, 82: return 21
        case 66, 67: return 16
        case 71, 73, 75, 77, 85, 86: return 13
        case 95, 96, 99: return 8
        default: return 2
        }
    }

    /// A short description for the phone's screen, e.g. "Partly cloudy".
    public static func conditionName(wmoCode: Int) -> String {
        switch wmoCode {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45: return "Fog"
        case 48: return "Freezing fog"
        case 51: return "Light drizzle"
        case 53: return "Drizzle"
        case 55: return "Heavy drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61: return "Light rain"
        case 63: return "Rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71: return "Light snow"
        case 73: return "Snow"
        case 75: return "Heavy snow"
        case 77: return "Snow grains"
        case 80: return "Light showers"
        case 81: return "Showers"
        case 82: return "Heavy showers"
        case 85: return "Snow showers"
        case 86: return "Heavy snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return "Cloudy"
        }
    }

    /// An SF Symbol for the phone's screen, e.g. "cloud.sun.fill".
    public static func symbolName(wmoCode: Int, isDay: Bool) -> String {
        switch wmoCode {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 80, 81: return isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    /// The UV label the band shows next to the index.
    public static func uvDescription(_ index: Double) -> String {
        guard !index.isNaN else { return "" }
        switch index {
        case ..<3: return "Low"
        case ..<6: return "Moderate"
        case ..<8: return "High"
        case ..<11: return "Very high"
        default: return "Extreme"
        }
    }

    private static func build(_ r: WeatherReport, hours hourCount: Int, days dayCount: Int) -> [UInt8] {
        var out: [UInt8] = [0xc1, 0, 0]   // variable, response, WEATHER_INFO (1); count filled in below
        var count = 0
        func one(_ id: UInt8, _ value: Int) {
            out += [id, UInt8(clamping: value)]
            count += 1
        }
        func word(_ id: UInt8, _ value: Double) {
            let bits = UInt16(bitPattern: Int16(clamping: rounded(value)))
            out += [id, UInt8(bits & 0xff), UInt8(bits >> 8)]
            count += 1
        }
        func dword(_ id: UInt8, _ date: Date?) {
            out += [id] + SAParams.be32(unixSeconds(date))
            count += 1
        }
        func text(_ id: UInt8, _ value: String) {
            let bytes = SAParams.utf8Prefix(value, maxBytes: maxTextBytes)
            out += [id, UInt8(bytes.count)] + bytes
            count += 1
        }
        one(8, 0)    // TWC-compatible condition indices
        one(6, 0)    // Celsius
        one(9, 0)    // no Samsung location prompt
        one(10, 1)   // location on
        one(7, 1)    // refresh duration
        one(11, 1)   // one city
        one(12, 0)   // city index
        one(18, 1)   // the selected (current) city
        text(13, r.city)
        text(14, r.region)
        text(15, r.country)
        one(16, bandIcon(wmoCode: r.wmoCode, isDay: r.isDay))
        dword(19, r.updated)
        word(20, r.temperature)
        word(21, r.high)
        word(22, r.low)
        word(23, r.feelsLike)
        word(24, r.yesterdayHigh ?? r.high)
        word(25, r.yesterdayLow ?? r.low)
        dword(26, r.sunrise)
        dword(27, r.sunset)
        text(28, r.timeZoneId)
        one(17, r.isDay ? 1 : 0)
        one(29, hourCount)
        for (index, hour) in r.hours.prefix(hourCount).enumerated() {
            one(30, index)
            one(34, hour.isDay ? 1 : 0)
            dword(31, hour.time)
            one(32, bandIcon(wmoCode: hour.wmoCode, isDay: hour.isDay))
            word(33, hour.temperature)
            one(35, min(max(hour.rainChance ?? 0, 0), 100))
        }
        one(36, dayCount)
        for (index, day) in r.days.prefix(dayCount).enumerated() {
            one(37, index)
            dword(38, day.date)
            one(39, bandIcon(wmoCode: day.wmoCode, isDay: true))
            one(40, bandIcon(wmoCode: day.wmoCode, isDay: true))
            one(41, bandIcon(wmoCode: day.wmoCode, isDay: false))
            word(42, day.high)
            word(43, day.low)
        }
        for id in UInt8(44)...49 { word(id, 0) }   // air quality: not available, left empty
        word(50, r.uvIndex ?? 0)
        text(51, r.uvIndex.map { $0.isFinite ? uvDescription(Double(rounded($0))) : "" } ?? "")  // for the number shown
        word(52, r.windKph ?? 0)
        text(53, "")                               // wind text
        word(54, Double(min(max(r.humidity ?? 0, 0), 100)))
        out[1] = UInt8(truncatingIfNeeded: count >> 8)
        out[2] = UInt8(truncatingIfNeeded: count)
        return out
    }

    /// Kotlin's roundToInt (halves round up), clamped so it can't trap; NaN gives 0.
    private static func rounded(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(max((value + 0.5).rounded(.down), -32_768), 32_767))
    }

    private static func unixSeconds(_ date: Date?) -> UInt32 {
        guard let t = date?.timeIntervalSince1970, t.isFinite, t > 0 else { return 0 }
        return t >= Double(UInt32.max) ? UInt32.max : UInt32(t.rounded(.down))
    }
}
