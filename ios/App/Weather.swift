// Tether for iPhone. The weather on the band. The band asks for it when its weather screen opens, and
// Tether answers with the forecast for where the iPhone is. It also sends a fresh one when the band
// connects, and every half hour while the band stays connected. The place comes from the iPhone's
// location while Tether is open (Tether only asks for "while using the app"), so in the background the
// last place is used. The forecast is Open-Meteo's: free, no account and no key. Weather data by
// Open-Meteo.com (CC BY 4.0).
import CoreLocation
import Fit3Kit
import MapKit
import UIKit

@MainActor
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    /// The forecast the band has, or gets once it connects.
    @Published private(set) var report: WeatherReport?
    /// When the band last got this forecast; nil while it doesn't have it yet.
    @Published private(set) var sentAt: Date?
    @Published private(set) var working = false
    /// What stops the weather, for the Band tab; nil when nothing does.
    @Published private(set) var problem: String?

    /// A forecast older than this is fetched again before it's sent.
    static let maxAge: TimeInterval = 30 * 60
    /// The band asked for a refresh: fetch again if the forecast is older than this.
    static let refreshAge: TimeInterval = 10 * 60
    /// Look the place up again when the iPhone has moved this far.
    static let moveDistance: CLLocationDistance = 3_000

    private let locator = Locator()
    private var place: WeatherPlace?
    private var forecast: Data?
    private var forecastPlace: WeatherPlace?
    private var fetchedAt: Date?
    /// The place has to be looked up: it can only be while Tether is in front, and the location doesn't always come.
    private var placeWanted = false
    private var running: Task<Void, Never>?
    /// A forecast was asked for while an update ran: another follows it, for the smallest age that was asked for.
    private var nextAge: TimeInterval?
    private var timer: Timer?

    private enum Key {
        static let place = "weather.place"
        static let forecast = "weather.forecast"
        static let forecastPlace = "weather.forecastPlace"
        static let fetchedAt = "weather.fetchedAt"
    }

    private init() {
        let defaults = UserDefaults.standard
        place = defaults.data(forKey: Key.place).flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
        forecast = defaults.data(forKey: Key.forecast)
        forecastPlace = defaults.data(forKey: Key.forecastPlace).flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
        fetchedAt = defaults.object(forKey: Key.fetchedAt) as? Date
        rebuild()
    }

    // MARK: When to send

    /// The band connected: send what Tether has, fetch a fresh forecast if it's old, and keep it fresh. The iPhone may
    /// have moved while the band was away, on a flight say.
    func bandConnected() {
        send()
        update(maxAge: Self.maxAge, checkPlace: true)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.maxAge, repeats: true) { _ in
            Task { @MainActor in WeatherService.shared.tick() }
        }
    }

    /// The band asked: answer at once with what Tether has, then with a fresh forecast if it's old.
    func bandAsked(_ request: WeatherCodec.Request) {
        send()
        update(maxAge: request == .refresh ? Self.refreshAge : Self.maxAge)
    }

    /// Tether came to the front: the place may have changed, and only now can the location be read. The Weather row
    /// shows this hour's forecast, also while the band is away.
    func appBecameActive() {
        rebuild()
        placeWanted = true
        guard BandManager.shared.isReady else { return }
        update(maxAge: Self.maxAge)
    }

    /// The Weather row on the Band tab: fetch now and send.
    func sendNow() {
        update(maxAge: 0, checkPlace: true)
    }

    private func tick() {
        guard BandManager.shared.isReady else {
            timer?.invalidate()
            timer = nil
            return
        }
        // The last forecast came a moment after the last tick, so it isn't quite half an hour old: without the minute
        // less, every second tick would fetch nothing.
        update(maxAge: Self.maxAge - 60)
    }

    // MARK: Fetching

    /// Finds the place when it may have changed, fetches the forecast if it's older than `maxAge`, and
    /// sends it. One at a time: what is asked for meanwhile comes after it, and is sent if it brings a new forecast.
    private func update(maxAge: TimeInterval, checkPlace: Bool = false) {
        if checkPlace { placeWanted = true }
        guard running == nil else {
            nextAge = min(nextAge ?? maxAge, maxAge)
            return
        }
        running = Task {
            working = true
            await refreshPlace()
            _ = await fetchIfNeeded(maxAge: maxAge)
            send()
            while let age = nextAge {
                nextAge = nil
                await refreshPlace()
                if await fetchIfNeeded(maxAge: age) { send() }
            }
            working = false
            running = nil
        }
    }

    /// Reads the iPhone's location when it's wanted, if allowed and Tether is in front, and looks up the place's name
    /// when the iPhone has moved.
    private func refreshPlace() async {
        guard locator.allowed else {
            if place == nil {
                problem = locator.refused
                    ? "Location is off for Tether. Turn it on in Settings to see your weather on the band."
                    : "Allow Location so Tether can show your weather on the band."
            }
            return
        }
        guard placeWanted || place == nil, UIApplication.shared.applicationState == .active else { return }
        guard let here = await locator.current(timeout: 15) else {
            if place == nil { problem = "Couldn't find where your iPhone is. Try again in a moment." }
            return
        }
        placeWanted = false
        if let place, !place.city.isEmpty,
           here.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude)) < Self.moveDistance {
            return
        }
        let near = place.map {
            here.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) < 30_000
        } ?? false
        let names = await Self.names(of: here)
        if names == nil {
            // Without internet, say: look it up again. Nearby, the last place stays until then. This one, kept under
            // the last one's name, would pass for known, and the band would go on showing the wrong town.
            placeWanted = true
            if near { return }
        }
        let found = WeatherPlace(latitude: OpenMeteo.rounded(here.coordinate.latitude),
                                 longitude: OpenMeteo.rounded(here.coordinate.longitude),
                                 city: names?.city ?? "", region: names?.region ?? "", country: names?.country ?? "")
        place = found
        if let raw = try? JSONEncoder().encode(found) { UserDefaults.standard.set(raw, forKey: Key.place) }
        log("weather: the place changed")
    }

    /// True when a new forecast came.
    private func fetchIfNeeded(maxAge: TimeInterval) async -> Bool {
        guard let place else { return false }
        // The Weather row shows a request that failed, so the next one doesn't wait until the forecast is old.
        if problem == nil, forecastPlace == place,
           OpenMeteo.isFresh(fetchedAt, maxAge: maxAge, now: Date()) { return false }
        guard let url = OpenMeteo.forecastURL(latitude: place.latitude, longitude: place.longitude) else {
            return false
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Tether (Galaxy Fit3 companion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                problem = "Couldn't get the latest forecast (the weather service answered \(status)). "
                    + "Tap to try again later."
                log("weather: the forecast request failed with HTTP \(status)")
                return false
            }
            _ = try OpenMeteo.report(from: data, place: place, now: Date())   // only keep one that reads
            forecast = data
            forecastPlace = place
            fetchedAt = Date()
            sentAt = nil
            problem = nil
            let defaults = UserDefaults.standard
            defaults.set(data, forKey: Key.forecast)
            if let raw = try? JSONEncoder().encode(place) { defaults.set(raw, forKey: Key.forecastPlace) }
            defaults.set(fetchedAt, forKey: Key.fetchedAt)
            return true
        } catch {
            problem = "Couldn't get the latest forecast. Check the internet connection, then tap to try again."
            log("weather: the forecast request failed (\(BandManager.describe(error)))")
            return false
        }
    }

    /// The forecast as it stands now: the current hour first. A forecast older than a day isn't shown.
    private func rebuild() {
        guard let forecast, let forecastPlace, let fetchedAt, Date().timeIntervalSince(fetchedAt) < 86_400 else {
            report = nil
            return
        }
        report = try? OpenMeteo.report(from: forecast, place: forecastPlace, now: Date())
    }

    private func send() {
        rebuild()
        guard let report, BandManager.shared.sendWeather(report) else { return }
        sentAt = Date()
        log("weather: sent to the band (\(report.hours.count) hours, \(report.days.count) days)")
    }

    /// The city, state and country of a place, from Apple Maps.
    private static func names(of location: CLLocation) async -> (city: String, region: String, country: String)? {
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first else { return nil }
        let names = item.addressRepresentations
        let city = names?.cityName ?? item.name ?? ""
        let country = names?.regionName ?? ""
        // "Kolkata, West Bengal": the part after the city, unless it's only the country again.
        var region = ""
        if let context = names?.cityWithContext, let comma = context.range(of: ", ") {
            let rest = String(context[comma.upperBound...])
            if rest != country { region = rest }
        }
        return (city, region, country)
    }

    private func log(_ line: String) { Logbook.shared.add(line) }
}

/// One location fix at a time, while Tether is open.
@MainActor
private final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiter: CheckedContinuation<CLLocation?, Never>?
    private var token = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var allowed: Bool {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return true
        default: return false
        }
    }

    var refused: Bool {
        let status = manager.authorizationStatus
        return status == .denied || status == .restricted
    }

    /// The iPhone's location, or nil when it isn't allowed or doesn't come within `timeout` seconds.
    func current(timeout: TimeInterval) async -> CLLocation? {
        guard allowed, waiter == nil else { return nil }
        token += 1
        let mine = token
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard let self, self.token == mine else { return }
            self.finish(nil)
        }
        return await withCheckedContinuation { continuation in
            waiter = continuation
            manager.requestLocation()
        }
    }

    private func finish(_ location: CLLocation?) {
        token += 1
        let pending = waiter
        waiter = nil
        pending?.resume(returning: location)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.finish(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
