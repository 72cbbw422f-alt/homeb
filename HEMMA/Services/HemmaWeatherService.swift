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
        let time: Date
        let data: [String: FlexibleNumber]
    }

    private struct FlexibleNumber: Decodable {
        let value: Double
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Double.self) { value = number; return }
            if let string = try? container.decode(String.self), let number = Double(string) { value = number; return }
            throw DecodingError.typeMismatch(Double.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected numeric weather value"))
        }
    }

    private let latitude = 61.728
    private let longitude = 17.105

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let urlString = "https://opendata-download-metfcst.smhi.se/api/category/snow1g/version/1/geotype/point/lon/17.105/lat/61.728/data.json"
        guard let url = URL(string: urlString) else {
            errorMessage = "Väderprognosen är inte tillgänglig."
            return
        }

        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("HomeBoard iOS app", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { decoder in
                let container = try decoder.singleValueContainer()
                let raw = try container.decode(String.self)
                let fractional = ISO8601DateFormatter()
                fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = fractional.date(from: raw) { return date }
                let standard = ISO8601DateFormatter()
                standard.formatOptions = [.withInternetDateTime]
                if let date = standard.date(from: raw) { return date }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid SMHI timestamp")
            }
            let forecast = try decoder.decode(ForecastResponse.self, from: data)
            let now = Date()
            guard let entry = forecast.timeSeries.first(where: { $0.time >= now.addingTimeInterval(-3600) }) ?? forecast.timeSeries.first else {
                throw URLError(.cannotParseResponse)
            }
            guard let temperature = entry.data["air_temperature"]?.value,
                  let wind = entry.data["wind_speed"]?.value,
                  let code = entry.data["symbol_code"]?.value else {
                throw URLError(.cannotParseResponse)
            }
            let condition = Self.condition(for: Int(code))
            let solar = Self.solarEvents(for: Date(), latitude: latitude, longitude: longitude)
            snapshot = HemmaWeatherSnapshot(
                temperature: temperature,
                windSpeed: wind,
                symbol: condition.symbol,
                description: condition.description,
                updatedAt: entry.time,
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

    /// Map SNOW1g symbol codes (1–27) to their documented weather conditions.
    /// Keep shower symbols separate from continuous precipitation; the codes are
    /// not grouped by broad precipitation type.
    private static func condition(for code: Int) -> (symbol: String, description: String) {
        switch code {
        case 1: return ("sun.max.fill", "Klart")
        case 2: return ("sun.max", "Nästan klart")
        case 3: return ("cloud.sun.fill", "Växlande molnighet")
        case 4: return ("cloud.sun", "Molnigt")
        case 5: return ("cloud.fill", "Mycket molnigt")
        case 6: return ("smoke.fill", "Mulet")
        case 7: return ("cloud.fog.fill", "Dimma")
        case 8: return ("cloud.drizzle.fill", "Lätta regnskurar")
        case 9: return ("cloud.rain.fill", "Regnskurar")
        case 10: return ("cloud.heavyrain.fill", "Kraftiga regnskurar")
        case 11: return ("cloud.bolt.rain.fill", "Åskskurar")
        case 12: return ("cloud.sleet.fill", "Lätta snöblandade skurar")
        case 13: return ("cloud.sleet.fill", "Snöblandade skurar")
        case 14: return ("cloud.sleet.fill", "Kraftiga snöblandade skurar")
        case 15: return ("cloud.snow.fill", "Lätta snöbyar")
        case 16: return ("cloud.snow.fill", "Snöbyar")
        case 17: return ("cloud.snow.fill", "Kraftiga snöbyar")
        case 18: return ("cloud.drizzle.fill", "Lätt regn")
        case 19: return ("cloud.rain.fill", "Regn")
        case 20: return ("cloud.heavyrain.fill", "Kraftigt regn")
        case 21: return ("cloud.bolt.rain.fill", "Åska")
        case 22: return ("cloud.sleet.fill", "Lätt snöblandat regn")
        case 23: return ("cloud.sleet.fill", "Snöblandat regn")
        case 24: return ("cloud.sleet.fill", "Kraftigt snöblandat regn")
        case 25: return ("cloud.snow.fill", "Lätt snöfall")
        case 26: return ("cloud.snow.fill", "Snöfall")
        case 27: return ("cloud.snow.fill", "Kraftigt snöfall")
        default: return ("cloud.fill", "Väderprognos")
        }
    }
}
