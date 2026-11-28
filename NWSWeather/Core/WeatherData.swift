import Foundation

// MARK: - Processed model used by the UI

struct ForecastPeriod: Identifiable, Hashable, Sendable {
    var id: Date { start }
    let name: String
    let start: Date, end: Date
    let isDay: Bool
    let tempF: Double
    let pop: Double
    let short: String
    let detailed: String
    let windMinMph: Double, windMaxMph: Double
    let windDeg: Double?
    let windText: String
    let wx: WX
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}
extension WX: Hashable { func hash(into h: inout Hasher) { h.combine(label) } }

struct DayForecast: Identifiable, Sendable {
    var id: String { key }
    let key: String
    let start: Date
    let isToday: Bool
    let hi: Double, lo: Double
    let pop: Double
    let wx: WX
    let day: ForecastPeriod?
    let night: ForecastPeriod?
}

struct CurrentConditions: Sendable {
    var tempF: Double
    var text: String
    var wx: WX
    var feelsF: Double
    var humidity: Double?
    var dewF: Double?
    var windMph: Double
    var gustMph: Double?
    var windDeg: Double?
    var pressurePa: Double?
    var visibilityM: Double?
    var observedAt: Date?
    var stationId: String?
    var stationName: String?
    var fromObservation: Bool
}

struct WeatherAlert: Identifiable, Hashable, Sendable {
    let id: String
    let event: String
    let headline: String
    let description: String
    let instruction: String
    let severity: String
    let urgency: String
    let area: String
    let sender: String
    let sent: Date?
    let expires: Date?
    let ends: Date?
    var rank: Int { ["Extreme": 0, "Severe": 1, "Moderate": 2, "Minor": 3][severity] ?? 4 }
}

struct DiscussionProduct: Sendable { let text: String; let issued: Date?; let office: String }

struct Seg: Sendable { let start: Date; let end: Date; let value: Double }

struct GridData: Sendable {
    var series: [String: [Seg]] = [:]
    func value(_ key: String, at t: Date) -> Double? {
        series[key]?.first(where: { t >= $0.start && t < $0.end })?.value
    }
    /// Prorated total over [t0, t1) for accumulation series (e.g. QPF in mm).
    func sum(_ key: String, from t0: Date, to t1: Date) -> Double {
        guard let s = series[key] else { return 0 }
        var tot = 0.0
        for g in s {
            let a = max(g.start, t0), b = min(g.end, t1)
            if b > a { tot += g.value * b.timeIntervalSince(a) / g.end.timeIntervalSince(g.start) }
        }
        return tot
    }
}

struct WeatherSnapshot: Sendable {
    let lat: Double, lon: Double
    let city: String, state: String
    let timeZone: TimeZone
    let radarStation: String?
    let office: String?
    let periods: [ForecastPeriod]
    let hourly: [ForecastPeriod]
    let days: [DayForecast]
    let grid: GridData
    var current: CurrentConditions
    let alerts: [WeatherAlert]
    let discussion: DiscussionProduct?
    let updated: Date?
    var fetchedAt: Date
    /// Where the data came from: the NWS for U.S. places, Open-Meteo elsewhere.
    var source = "National Weather Service"
    var usesNWS: Bool { source == "National Weather Service" }

    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; return c }
}

// MARK: - Builders

enum Build {
    static func period(_ p: RawPeriod) -> ForecastPeriod? {
        guard let s = NWSDate.parse(p.startTime), let e = NWSDate.parse(p.endTime), let t = p.temperature.value else { return nil }
        let f = p.temperatureUnit == "C" ? t * 9 / 5 + 32 : t
        let nums = (p.windSpeed ?? "").split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
        let pop = p.probabilityOfPrecipitation?.value ?? 0
        return ForecastPeriod(
            name: p.name ?? "", start: s, end: e, isDay: p.isDaytime, tempF: f, pop: pop,
            short: p.shortForecast ?? "", detailed: p.detailedForecast ?? "",
            windMinMph: nums.first ?? 0, windMaxMph: nums.last ?? 0,
            windDeg: cardinalToDeg(p.windDirection), windText: [p.windDirection, p.windSpeed].compactMap { $0 }.joined(separator: " "),
            wx: WX.classify(p.shortForecast ?? "", pop: pop))
    }

    static func grid(_ r: GridResponse?) -> GridData {
        var g = GridData()
        guard let r else { return g }
        for (k, s) in r.properties.series {
            g.series[k] = s.values.compactMap { v in
                guard let val = v.value, let (a, b) = NWSDate.parseInterval(v.validTime) else { return nil }
                return Seg(start: a, end: b, value: val)
            }.sorted { $0.start < $1.start }
        }
        return g
    }

    static func days(periods: [ForecastPeriod], hourly: [ForecastPeriod], cal: Calendar, now: Date) -> [DayForecast] {
        func key(_ d: Date) -> String { let c = cal.dateComponents([.year, .month, .day], from: d); return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!) }
        var map: [String: (start: Date, day: ForecastPeriod?, night: ForecastPeriod?)] = [:]
        for p in periods {
            // A night that begins after midnight belongs to the previous calendar day.
            let k = p.isDay ? key(p.start) : key(cal.component(.hour, from: p.start) < 12 ? p.start.addingTimeInterval(-43200) : p.start)
            var e = map[k] ?? (p.start, nil, nil)
            if p.isDay { e.day = p } else { e.night = p }
            map[k] = e
        }
        let today = key(now)
        return map.keys.sorted().map { k in
            let e = map[k]!
            var hi = e.day?.tempF ?? e.night?.tempF ?? 0, lo = e.night?.tempF ?? e.day?.tempF ?? 0
            if k == today {
                let hs = hourly.filter { key($0.start) == today }.map(\.tempF)
                if let mx = hs.max(), let mn = hs.min() { hi = max(hi, mx); lo = min(lo, mn) }
            }
            let main = e.day ?? e.night!
            return DayForecast(key: k, start: e.start, isToday: k == today, hi: hi, lo: lo,
                               pop: max(e.day?.pop ?? 0, e.night?.pop ?? 0), wx: main.wx, day: e.day, night: e.night)
        }
    }

    static func alert(_ a: RawAlert) -> WeatherAlert {
        WeatherAlert(id: a.id, event: a.event ?? "Alert", headline: a.headline ?? a.event ?? "", description: a.description ?? "",
                     instruction: a.instruction ?? "", severity: a.severity ?? "Unknown", urgency: a.urgency ?? "",
                     area: a.areaDesc ?? "", sender: a.senderName ?? "National Weather Service",
                     sent: NWSDate.parse(a.sent), expires: NWSDate.parse(a.expires), ends: NWSDate.parse(a.ends))
    }

    static func current(obs: ObservationResponse.Props?, stationId: String?, stationName: String?, hourly: ForecastPeriod?, grid: GridData, now: Date) -> CurrentConditions {
        let c2f: (Double) -> Double = { $0 * 9 / 5 + 32 }
        let h = hourly
        var cc = CurrentConditions(
            tempF: h?.tempF ?? 0, text: h?.short ?? "", wx: h?.wx ?? WX(), feelsF: h?.tempF ?? 0,
            humidity: nil, dewF: nil, windMph: h?.windMaxMph ?? 0, gustMph: nil, windDeg: h?.windDeg,
            pressurePa: nil, visibilityM: nil, observedAt: nil, stationId: nil, stationName: nil, fromObservation: false)
        if let o = obs, let tc = o.temperature?.value {
            cc.tempF = c2f(tc); cc.feelsF = cc.tempF
            cc.humidity = o.relativeHumidity?.value
            cc.dewF = o.dewpoint?.value.map(c2f)
            if let kmh = o.windSpeed?.value { cc.windMph = kmh * 0.621371 }
            cc.gustMph = o.windGust?.value.map { $0 * 0.621371 }
            if let d = o.windDirection?.value { cc.windDeg = d }
            cc.pressurePa = o.seaLevelPressure?.value ?? o.barometricPressure?.value
            cc.visibilityM = o.visibility?.value
            cc.observedAt = NWSDate.parse(o.timestamp)
            cc.stationId = stationId; cc.stationName = stationName; cc.fromObservation = true
            if let hi = o.heatIndex?.value { cc.feelsF = c2f(hi) } else if let wc = o.windChill?.value { cc.feelsF = c2f(wc) }
            let text = o.textDescription ?? ""
            if !text.isEmpty { cc.text = text; cc.wx = WX.classify(text) }
            // Observation can be hours stale; if so, the forecast hour is the better description of "now".
            if let t = cc.observedAt, now.timeIntervalSince(t) > 3 * 3600, let h { cc.text = h.short; cc.wx = h.wx }
        }
        if let a = grid.value("apparentTemperature", at: now) { cc.feelsF = c2f(a) }
        if cc.humidity == nil { cc.humidity = h.flatMap { _ in grid.value("relativeHumidity", at: now) } }
        if cc.gustMph == nil, let g = grid.value("windGust", at: now) { cc.gustMph = g * 0.621371 }
        return cc
    }
}


/// One historical station observation (used by the detail sheets).
struct ObsPoint: Identifiable, Sendable {
    var id: Date { time }
    let time: Date
    let tempF: Double?, dewF: Double?, humidity: Double?
    let windMph: Double?, gustMph: Double?, windDeg: Double?
    let pressurePa: Double?, visibilityM: Double?
    let text: String
}

enum DetailKind: Identifiable {
    case feels, wind, humidity, pressure, visibility, precip, clouds, sun, moon, station, radar, temperature
    case hour(ForecastPeriod)
    case day(DayForecast)
    var id: String {
        switch self {
        case .feels: "feels"; case .wind: "wind"; case .humidity: "humidity"; case .pressure: "pressure"; case .visibility: "visibility"
        case .precip: "precip"; case .clouds: "clouds"; case .sun: "sun"; case .moon: "moon"; case .station: "station"; case .radar: "radar"; case .temperature: "temperature"
        case .day(let d): "day\(d.key)"
        case .hour(let p): "hour\(p.start.timeIntervalSince1970)"
        }
    }
}
