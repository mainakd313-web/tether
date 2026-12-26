// Tether for iPhone. The forecast for the band from Open-Meteo (https://open-meteo.com): free, with no
// account and no key, so nothing secret ships in the app. Weather data by Open-Meteo.com (CC BY 4.0).
// The request matches the one yuriyurin/Fit3-App (GPL-3.0-only) sends for its band, in Unix times, and asks for each
// hour's feels-like temperature, humidity and wind besides.
import Foundation

/// Where the forecast is for: rounded coordinates and the place's names, as the band shows them.
public struct WeatherPlace: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var city: String
    public var region: String
    public var country: String

    public init(latitude: Double, longitude: Double, city: String, region: String, country: String) {
        self.latitude = latitude
        self.longitude = longitude
        self.city = city
        self.region = region
        self.country = country
    }
}

public enum OpenMeteo {
    public enum Failure: Error, Equatable {
        /// The answer had no day that contains the given time.
        case noToday
        /// It had no temperature for now, or an impossible one.
        case noTemperature
    }

    /// The conditions measured at the time of the answer count as the ones now for this long, in seconds.
    public static let measuredFor: TimeInterval = 3600

    /// Whether a forecast fetched at `fetchedAt` is younger than `maxAge`. One dated ahead of now was fetched while the
    /// iPhone's clock was wrong: its age isn't known, so it isn't fresh.
    public static func isFresh(_ fetchedAt: Date?, maxAge: TimeInterval, now: Date) -> Bool {
        guard let fetchedAt else { return false }
        let age = now.timeIntervalSince(fetchedAt)
        return age > -60 && max(age, 0) < maxAge
    }

    /// Coordinates go out rounded to two decimals, about a kilometre: plenty for the weather, and no more
    /// of where the wearer is than that leaves the phone.
    public static func rounded(_ degrees: Double) -> Double {
        (degrees * 100).rounded() / 100
    }

    /// The forecast request: now, 24 hours, yesterday (for the band's "yesterday" values) and 6 days ahead.
    public static func forecastURL(latitude: Double, longitude: Double) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.open-meteo.com"
        parts.path = "/v1/forecast"
        parts.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", rounded(latitude))),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", rounded(longitude))),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,wind_speed_10m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,is_day,"
                + "apparent_temperature,relative_humidity_2m,wind_speed_10m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,uv_index_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "wind_speed_unit", value: "kmh"),
            URLQueryItem(name: "past_days", value: "1"),
            URLQueryItem(name: "forecast_days", value: "7"),
        ]
        return parts.url
    }

    // Keys spelled out: converting "temperature_2m" from snake case gives "temperature2M" on some systems.
    struct Response: Decodable {
        struct Current: Decodable {
            /// When these values were measured, in Unix seconds.
            let time: Int?
            let temperature: Double
            let humidity: Double?
            let feelsLike: Double?
            let isDay: Int?
            let weatherCode: Int
            let windSpeed: Double?

            enum CodingKeys: String, CodingKey {
                case time, temperature = "temperature_2m", humidity = "relative_humidity_2m"
                case feelsLike = "apparent_temperature", isDay = "is_day", weatherCode = "weather_code"
                case windSpeed = "wind_speed_10m"
            }
        }

        struct Hourly: Decodable {
            let time: [Int]
            let temperature: [Double?]
            let rainChance: [Double?]?
            let weatherCode: [Int?]
            let isDay: [Int?]?
            // Missing in answers kept from before Tether asked for them.
            let feelsLike: [Double?]?
            let humidity: [Double?]?
            let windSpeed: [Double?]?

            enum CodingKeys: String, CodingKey {
                case time, temperature = "temperature_2m", rainChance = "precipitation_probability"
                case weatherCode = "weather_code", isDay = "is_day", feelsLike = "apparent_temperature"
                case humidity = "relative_humidity_2m", windSpeed = "wind_speed_10m"
            }
        }

        struct Daily: Decodable {
            let time: [Int]
            let weatherCode: [Int?]
            let high: [Double?]
            let low: [Double?]
            let sunrise: [Int?]?
            let sunset: [Int?]?
            let uvIndex: [Double?]?

            enum CodingKeys: String, CodingKey {
                case time, weatherCode = "weather_code", high = "temperature_2m_max", low = "temperature_2m_min"
                case sunrise, sunset, uvIndex = "uv_index_max"
            }
        }

        let timezone: String?
        let current: Current
        let hourly: Hourly
        let daily: Daily
    }

    /// The band's forecast from an Open-Meteo answer, as it stands at `now`: the current hour first. The conditions now
    /// are the measured ones for an hour, then the forecast's own for the current hour. `updated` stays the time of the
    /// measurement, so an old forecast doesn't pass for a new one.
    public static func report(from data: Data, place: WeatherPlace, now: Date) throws -> WeatherReport {
        let r = try JSONDecoder().decode(Response.self, from: data)
        let nowSeconds = Int(now.timeIntervalSince1970)

        // Days start at the place's midnight; with past_days=1 the first one is yesterday.
        guard let today = r.daily.time.lastIndex(where: { $0 <= nowSeconds }),
              let high = degrees(r.daily.high, today), let low = degrees(r.daily.low, today)
        else { throw Failure.noToday }
        let yesterday = today - 1
        let date: (Int?) -> Date? = { seconds in seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

        var hours: [WeatherReport.Hour] = []
        let first = r.hourly.time.firstIndex { $0 > nowSeconds - 3600 } ?? r.hourly.time.count
        for i in first..<r.hourly.time.count where hours.count < WeatherCodec.maxHours {
            guard let temperature = degrees(r.hourly.temperature, i),
                  let code = value(r.hourly.weatherCode, i) else { continue }
            hours.append(WeatherReport.Hour(
                time: Date(timeIntervalSince1970: TimeInterval(r.hourly.time[i])),
                temperature: temperature,
                wmoCode: code,
                isDay: (r.hourly.isDay.flatMap { value($0, i) } ?? 1) == 1,
                rainChance: r.hourly.rainChance.flatMap { value($0, i) }.map(percent)))
        }

        var days: [WeatherReport.Day] = []
        for i in today..<r.daily.time.count where days.count < WeatherCodec.maxDays {
            guard let code = value(r.daily.weatherCode, i), let dayHigh = degrees(r.daily.high, i),
                  let dayLow = degrees(r.daily.low, i) else { continue }
            days.append(WeatherReport.Day(date: Date(timeIntervalSince1970: TimeInterval(r.daily.time[i])),
                                          wmoCode: code, high: dayHigh, low: dayLow))
        }

        let hasThisHour = first < r.hourly.time.count && r.hourly.time[first] <= nowSeconds
        /// What the forecast says for the current hour.
        func thisHour<T>(_ list: [T?]?) -> T? { hasThisHour ? list.flatMap { value($0, first) } : nil }
        let measured = min(date(r.current.time) ?? now, now)
        var temperature = degrees(r.current.temperature), feelsLike = degrees(r.current.feelsLike)
        var code = r.current.weatherCode, isDay = r.current.isDay ?? 1
        var wind = r.current.windSpeed ?? thisHour(r.hourly.windSpeed)
        var humidity = r.current.humidity ?? thisHour(r.hourly.humidity)
        if temperature == nil || now.timeIntervalSince(measured) >= measuredFor,
           let forecast = degrees(thisHour(r.hourly.temperature)), let forecastCode = thisHour(r.hourly.weatherCode) {
            temperature = forecast
            feelsLike = degrees(thisHour(r.hourly.feelsLike))
            code = forecastCode
            isDay = thisHour(r.hourly.isDay) ?? 1
            // The band shows a missing wind or humidity as 0: the measured ones, though old, are nearer.
            wind = thisHour(r.hourly.windSpeed) ?? wind
            humidity = thisHour(r.hourly.humidity) ?? humidity
        }
        guard let temperature else { throw Failure.noTemperature }

        return WeatherReport(
            city: place.city,
            region: place.region,
            country: place.country,
            timeZoneId: r.timezone ?? TimeZone.current.identifier,
            updated: measured,
            wmoCode: code,
            isDay: isDay == 1,
            temperature: temperature,
            feelsLike: feelsLike ?? temperature,
            high: high,
            low: low,
            yesterdayHigh: yesterday >= 0 ? degrees(r.daily.high, yesterday) : nil,
            yesterdayLow: yesterday >= 0 ? degrees(r.daily.low, yesterday) : nil,
            sunrise: date(r.daily.sunrise.flatMap { value($0, today) }),
            sunset: date(r.daily.sunset.flatMap { value($0, today) }),
            hours: hours,
            fahrenheit: false,
            days: days,
            uvIndex: r.daily.uvIndex.flatMap { value($0, today) },
            windKph: wind,
            humidity: humidity.map(percent))
    }

    private static func percent(_ value: Double) -> Int {
        Int(min(max(value, 0), 100).rounded())
    }

    /// A temperature that can be on Earth. A slip in the service's answer must not reach the band or the screen, where a
    /// number too large to be written as a whole one would close Tether.
    private static func degrees(_ value: Double?) -> Double? {
        value.flatMap { (-100...100).contains($0) ? $0 : nil }
    }

    private static func degrees(_ list: [Double?], _ index: Int) -> Double? { degrees(value(list, index)) }

    /// The value at `index`, or nil when it is missing or null.
    private static func value<T>(_ list: [T?], _ index: Int) -> T? {
        list.indices.contains(index) ? list[index] : nil
    }
}
