// The Weather row of the Band tab: what the band's weather screen shows and when it got it. Tapping it
// sends a fresh forecast, or first asks for Location when Tether doesn't have it.
import Fit3Kit
import SwiftUI

struct WeatherRow: View {
    @EnvironmentObject private var band: BandManager
    @ObservedObject private var weather = WeatherService.shared
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        Button {
            switch permissions.location {
            case .notAsked:
                Task {
                    _ = await permissions.requestLocation()
                    weather.sendNow()
                }
            case .denied:
                permissions.openSettings()
            case .allowed:
                weather.sendNow()
            }
        } label: {
            BandRowLabel(title: "Weather", systemName: symbol, tint: Palette.oxygen, subtitle: subtitle)
        }
        .buttonStyle(.pressable)
        .disabled(weather.working)
    }

    private var symbol: String {
        guard let report = weather.report else { return "cloud.sun" }
        return WeatherCodec.symbolName(wmoCode: report.wmoCode, isDay: report.isDay)
    }

    private var subtitle: String {
        switch permissions.location {
        case .denied:
            return "Location is off for Tether. Tap to open Settings and turn it on, so the band shows your local weather."
        case .notAsked:
            return "Tap to allow Location, so the band shows your local weather."
        case .allowed:
            break
        }
        if weather.working { return "Getting the forecast…" }
        if let problem = weather.problem, weather.report == nil { return problem }
        guard let report = weather.report else {
            return band.isReady ? "Tap to send the weather to your band." : "Your band gets the weather when it connects."
        }
        let condition = WeatherCodec.conditionName(wmoCode: report.wmoCode).lowercased()
        let place = report.city.isEmpty ? "" : " in \(report.city)"
        var text = "\(Int(report.temperature.rounded()))°C and \(condition)\(place). "
        if let sentAt = weather.sentAt {
            text += "Sent to the band \(sentAt.formatted(.relative(presentation: .named))). "
        } else {
            text += band.isReady ? "Tap to send it to your band. " : "Your band gets it when it connects. "
        }
        return text + "Weather data by Open-Meteo."
    }
}
