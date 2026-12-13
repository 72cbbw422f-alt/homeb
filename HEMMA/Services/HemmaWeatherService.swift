import Combine
import CoreLocation
import Foundation
import WeatherKit

struct HemmaWeatherSnapshot: Codable {
    let temperature: Double
    let windSpeed: Double
    let symbol: String
    let description: String
    let updatedAt: Date
    let sunrise: Date
    let sunset: Date
}

@MainActor
final class HemmaWeatherService: ObservableObject {
    @Published private(set) var snapshot: HemmaWeatherSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var attribution: WeatherAttribution?

    /// Cached conditions older than 30 minutes remain visible, but are marked as stale.
    var isSnapshotStale: Bool {
        guard let updatedAt = snapshot?.updatedAt else { return false }
        return Date().timeIntervalSince(updatedAt) > 30 * 60
    }

    // HomeBoard currently uses Hudiksvall as its fixed home location.
    // This does not request or track the user's device location.
    private let homeLocation = CLLocation(latitude: 61.728, longitude: 17.105)
    private let service = WeatherService.shared
    private let snapshotCacheKey = "homeboard.weather.snapshot.weatherkit.v2"

    init() {
        if let cached = UserDefaults.standard.data(forKey: snapshotCacheKey),
           let savedSnapshot = try? JSONDecoder().decode(HemmaWeatherSnapshot.self, from: cached) {
            snapshot = savedSnapshot
        }
    }

    /// Refresh automatically when the app returns to the foreground,
    /// but avoid unnecessary WeatherKit requests during short app switches.
    func refreshIfNeeded(maxAge: TimeInterval = 15 * 60) async {
        // A recent cached snapshot can skip the weather request, but the
        // mandatory WeatherKit attribution must still be loaded independently.
        if attribution == nil {
            attribution = try? await service.attribution
        }

        if let updatedAt = snapshot?.updatedAt,
           Date().timeIntervalSince(updatedAt) < maxAge {
            return
        }
        await refresh()
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        // Fetch attribution alongside the weather request so the legal
        // metadata never delays the visible conditions on first launch.
        async let attributionRequest: WeatherAttribution? = try? await service.attribution

        do {
            // Request only the datasets used by the dashboard. Avoid fetching
            // hourly, minute-by-minute, and alert data until the UI needs them.
            let (current, dailyForecast) = try await service.weather(
                for: homeLocation,
                including: .current,
                .daily
            )
            if attribution == nil {
                attribution = await attributionRequest
            }
            let today = dailyForecast.forecast.first
            let solar = Self.solarEvents(
                for: Date(),
                latitude: homeLocation.coordinate.latitude,
                longitude: homeLocation.coordinate.longitude
            )

            snapshot = HemmaWeatherSnapshot(
                temperature: current.temperature.value,
                windSpeed: current.wind.speed.value,
                symbol: current.symbolName,
                description: current.condition.description,
                updatedAt: current.metadata.date,
                sunrise: today?.sun.sunrise ?? solar.sunrise,
                sunset: today?.sun.sunset ?? solar.sunset
            )
            if let encoded = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(encoded, forKey: snapshotCacheKey)
            }
            errorMessage = nil
        } catch {
            // Attribution is still required when cached WeatherKit conditions
            // remain visible during an outage.
            if attribution == nil {
                attribution = await attributionRequest
            }
            // Keep the last successful snapshot visible during temporary outages.
            errorMessage = "Väderprognosen kunde inte hämtas just nu."
        }
    }

    static func dayPhase(at date: Date, sunrise: Date, sunset: Date) -> DayPhase {
        let calendar = Calendar.current
        let morningStart = calendar.date(byAdding: .minute, value: -75, to: sunrise) ?? sunrise
        let morningEnd = calendar.date(byAdding: .minute, value: 100, to: sunrise) ?? sunrise
        let eveningStart = calendar.date(byAdding: .minute, value: -100, to: sunset) ?? sunset
        let eveningEnd = calendar.date(byAdding: .minute, value: 75, to: sunset) ?? sunset
        if date >= morningStart && date < morningEnd { return .morning }
        if date >= eveningStart && date < eveningEnd { return .evening }
        if date >= morningEnd && date < eveningStart { return .day }
        return .night
    }

    enum DayPhase { case morning, day, evening, night }

    static func solarEvents(for date: Date, latitude: Double, longitude: Double) -> (sunrise: Date, sunset: Date) {
        func event(isSunrise: Bool) -> Date {
            let calendar = Calendar(identifier: .gregorian)
            let day = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
            let longitudeHour = longitude / 15
            let approximate = day + ((isSunrise ? 6 : 18) - longitudeHour) / 24
            let meanAnomaly = 0.9856 * approximate - 3.289
            var trueLongitude = meanAnomaly + 1.916 * sin(meanAnomaly * .pi / 180) + 0.020 * sin(2 * meanAnomaly * .pi / 180) + 282.634
            trueLongitude = trueLongitude.truncatingRemainder(dividingBy: 360)
            if trueLongitude < 0 { trueLongitude += 360 }
            var rightAscension = atan(0.91764 * tan(trueLongitude * .pi / 180)) * 180 / .pi
            rightAscension = rightAscension.truncatingRemainder(dividingBy: 360)
            if rightAscension < 0 { rightAscension += 360 }
            rightAscension += floor(trueLongitude / 90) * 90 - floor(rightAscension / 90) * 90
            rightAscension /= 15
            let sinDeclination = 0.39782 * sin(trueLongitude * .pi / 180)
            let cosDeclination = cos(asin(sinDeclination))
            let cosHourAngle = (cos(90.833 * .pi / 180) - sinDeclination * sin(latitude * .pi / 180)) / (cosDeclination * cos(latitude * .pi / 180))
            let bounded = min(1, max(-1, cosHourAngle))
            let hourAngle = (isSunrise ? 360 - acos(bounded) * 180 / .pi : acos(bounded) * 180 / .pi) / 15
            let localMeanTime = hourAngle + rightAscension - 0.06571 * approximate - 6.622
            let utcHour = (localMeanTime - longitudeHour).truncatingRemainder(dividingBy: 24)
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.timeZone = TimeZone(secondsFromGMT: 0)
            let normalized = (utcHour + 24).truncatingRemainder(dividingBy: 24)
            components.hour = Int(normalized)
            components.minute = Int((normalized * 60).truncatingRemainder(dividingBy: 60))
            components.second = 0
            return calendar.date(from: components) ?? date
        }
        return (event(isSunrise: true), event(isSunrise: false))
    }
}
