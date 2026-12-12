import Foundation
import Combine

struct HemmaWeatherSnapshot {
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

    private struct ForecastResponse: Decodable {
        let timeSeries: [TimeEntry]
    }

    private struct TimeEntry: Decodable {
        let validTime: Date
        let parameters: [Parameter]
    }

    private struct Parameter: Decodable {
        let name: String
        let values: [Double]
    }

    // Hudiksvall forecast point, matching the existing SMHI forecast source.
    private let latitude = 61.728
    private let longitude = 17.105

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let urlString = "https://opendata-download-metfcst.smhi.se/api/category/pmp3g/version/2/geotype/point/lon/17.105/lat/61.728/data.json"
        guard let url = URL(string: urlString) else {
            errorMessage = "Väderprognosen är inte tillgänglig."
            return
        }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("HomeBoard iOS app", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { decoder in
                let container = try decoder.singleValueContainer()
                let rawValue = try container.decode(String.self)
                let fractional = ISO8601DateFormatter()
                fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = fractional.date(from: rawValue) { return date }
                let standard = ISO8601DateFormatter()
                standard.formatOptions = [.withInternetDateTime]
                if let date = standard.date(from: rawValue) { return date }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Ogiltigt datumformat från SMHI.")
            }
            let forecast = try decoder.decode(ForecastResponse.self, from: data)
            guard let entry = forecast.timeSeries.first else { throw URLError(.cannotParseResponse) }
            func value(_ name: String) -> Double? {
                entry.parameters.first(where: { $0.name == name })?.values.first
            }
            guard let temperature = value("t"), let wind = value("ws"), let code = value("Wsymb2") else {
                throw URLError(.cannotParseResponse)
            }
            let condition = Self.condition(for: Int(code))
            let solar = Self.solarEvents(for: Date(), latitude: latitude, longitude: longitude)
            snapshot = HemmaWeatherSnapshot(
                temperature: temperature,
                windSpeed: wind,
                symbol: condition.symbol,
                description: condition.description,
                updatedAt: entry.validTime,
                sunrise: solar.sunrise,
                sunset: solar.sunset
            )
            errorMessage = nil
        } catch {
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

    enum DayPhase {
        case morning, day, evening, night
    }

    private static func solarEvents(for date: Date, latitude: Double, longitude: Double) -> (sunrise: Date, sunset: Date) {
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
            let hourAngle = (isSunrise ? 360 - acos(cosHourAngle) * 180 / .pi : acos(cosHourAngle) * 180 / .pi) / 15
            let localMeanTime = hourAngle + rightAscension - 0.06571 * approximate - 6.622
            let utcHour = (localMeanTime - longitudeHour).truncatingRemainder(dividingBy: 24)
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.timeZone = TimeZone(secondsFromGMT: 0)
            components.hour = Int((utcHour + 24).truncatingRemainder(dividingBy: 24))
            components.minute = Int((((utcHour + 24).truncatingRemainder(dividingBy: 24)) * 60).truncatingRemainder(dividingBy: 60))
            components.second = 0
            return calendar.date(from: components) ?? date
        }
        return (event(isSunrise: true), event(isSunrise: false))
    }

    private static func condition(for code: Int) -> (symbol: String, description: String) {
        switch code {
        case 1: return ("sun.max.fill", "Klart")
        case 2: return ("sun.max", "Nästan klart")
        case 3: return ("cloud.sun.fill", "Växlande molnighet")
        case 4: return ("cloud.sun", "Halvklart")
        case 5: return ("cloud.fill", "Molnigt")
        case 6: return ("smoke.fill", "Mulet")
        case 7: return ("cloud.fog.fill", "Dimma")
        case 8: return ("cloud.drizzle.fill", "Lätta regnskurar")
        case 9: return ("cloud.rain.fill", "Regnskurar")
        case 10: return ("cloud.heavyrain.fill", "Kraftiga regnskurar")
        case 11, 18: return ("cloud.bolt.rain.fill", "Åska")
        case 12: return ("cloud.sleet.fill", "Lätta snöblandade skurar")
        case 13: return ("cloud.sleet.fill", "Snöblandade skurar")
        case 14: return ("cloud.sleet.fill", "Kraftiga snöblandade skurar")
        case 15: return ("cloud.snow.fill", "Lätta snöbyar")
        case 16: return ("cloud.snow.fill", "Snöbyar")
        case 17: return ("cloud.snow.fill", "Kraftiga snöbyar")
        default: return ("cloud.fill", "Väderprognos")
        }
    }
}
