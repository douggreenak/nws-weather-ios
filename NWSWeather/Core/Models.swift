import Foundation

// MARK: - Raw National Weather Service (api.weather.gov) payloads

/// Decodes a number that may arrive as Int, Double, or a `{ "value": n }` quantity object.
struct FlexDouble: Decodable, Equatable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let d = try? c.decode(Double.self) { value = d }
        else if let q = try? c.decode(Quantity.self) { value = q.value }
        else { value = nil }
    }
}

struct Quantity: Decodable, Equatable {
    let value: Double?
    let unitCode: String?
}

struct PointsResponse: Decodable {
    struct Props: Decodable {
        let gridId: String?
        let cwa: String?
        let forecast: String
        let forecastHourly: String
        let forecastGridData: String
        let observationStations: String
        let radarStation: String?
        let timeZone: String
        let relativeLocation: Rel?
    }
    struct Rel: Decodable { struct P: Decodable { let city: String?; let state: String? }; let properties: P }
    let properties: Props
}

struct ForecastResponse: Decodable {
    struct Props: Decodable { let updateTime: String?; let generatedAt: String?; let periods: [RawPeriod] }
    let properties: Props
}

struct RawPeriod: Decodable {
    let name: String?
    let startTime: String
    let endTime: String
    let isDaytime: Bool
    let temperature: FlexDouble
    let temperatureUnit: String?
    let probabilityOfPrecipitation: Quantity?
    let dewpoint: Quantity?
    let relativeHumidity: Quantity?
    let windSpeed: String?
    let windDirection: String?
    let icon: String?
    let shortForecast: String?
    let detailedForecast: String?
}

struct GridSeries: Decodable {
    struct V: Decodable { let validTime: String; let value: Double? }
    let uom: String?
    let values: [V]
}

struct GridResponse: Decodable {
    struct Props: Decodable {
        var series: [String: GridSeries] = [:]
        struct K: CodingKey { var stringValue: String; var intValue: Int? { nil }; init?(stringValue: String) { self.stringValue = stringValue }; init?(intValue: Int) { nil } }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            for k in c.allKeys { if let s = try? c.decode(GridSeries.self, forKey: k) { series[k.stringValue] = s } }
        }
    }
    let properties: Props
}

struct StationsResponse: Decodable {
    struct F: Decodable { struct P: Decodable { let stationIdentifier: String; let name: String? }; let properties: P }
    let features: [F]
}

struct ObservationResponse: Decodable {
    struct Props: Decodable {
        let timestamp: String?
        let textDescription: String?
        let temperature: Quantity?
        let dewpoint: Quantity?
        let windDirection: Quantity?
        let windSpeed: Quantity?
        let windGust: Quantity?
        let barometricPressure: Quantity?
        let seaLevelPressure: Quantity?
        let visibility: Quantity?
        let relativeHumidity: Quantity?
        let heatIndex: Quantity?
        let windChill: Quantity?
    }
    let properties: Props
}

struct ObservationListResponse: Decodable {
    struct F: Decodable { let properties: ObservationResponse.Props }
    let features: [F]
}

struct AlertsResponse: Decodable {
    struct F: Decodable { let properties: RawAlert }
    let features: [F]
}
struct RawAlert: Decodable {
    let id: String
    let event: String?
    let headline: String?
    let description: String?
    let instruction: String?
    let severity: String?
    let urgency: String?
    let areaDesc: String?
    let senderName: String?
    let sent: String?
    let onset: String?
    let expires: String?
    let ends: String?
}

struct ProductListResponse: Decodable {
    struct Item: Decodable { let id: String; let issuanceTime: String? }
    let graph: [Item]
    enum CodingKeys: String, CodingKey { case graph = "@graph" }
}
struct ProductResponse: Decodable {
    let productText: String?
    let issuanceTime: String?
    let issuingOffice: String?
}

// MARK: - Date helpers

enum NWSDate {
    private static let withFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return plain.date(from: s) ?? withFrac.date(from: s)
    }
    /// "2026-11-27T12:00:00+00:00/PT6H" -> (start, end)
    static func parseInterval(_ s: String) -> (Date, Date)? {
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count == 2, let start = parse(parts[0]) else { return nil }
        return (start, start.addingTimeInterval(parseDuration(parts[1])))
    }
    static func parseDuration(_ s: String) -> TimeInterval {
        var days = 0.0, h = 0.0, m = 0.0, num = "", inTime = false
        for ch in s.dropFirst() {
            if ch == "T" { inTime = true; continue }
            if ch.isNumber { num.append(ch); continue }
            let n = Double(num) ?? 0; num = ""
            switch ch { case "D": days = n; case "H": h = n; case "M": if inTime { m = n }; default: break }
        }
        return days * 86400 + h * 3600 + m * 60
    }
}
