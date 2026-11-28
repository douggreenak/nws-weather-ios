import Foundation

/// International forecasts. Anywhere the National Weather Service does not cover, the app uses Open-Meteo
/// (open-meteo.com): a free, key-less global service that blends the national weather models (ECMWF, DWD ICON, GFS,
/// Météo-France, JMA, …) and also provides the city search used for places outside the U.S.
/// Only a place's coordinates are sent. U.S. places never use this file — they stay on api.weather.gov.
enum OpenMeteo {
    static let source = "Open-Meteo (national weather models)"
    /// Countries/territories the NWS covers; these always use api.weather.gov.
    static let nwsCountryCodes: Set<String> = ["US", "PR", "GU", "VI", "AS", "MP", "UM"]

    // MARK: Response
    struct Response: Decodable {
        let timezone: String?
        let utc_offset_seconds: Int?
        let current: Current?
        let hourly: Hourly?
        let daily: Daily?
    }
    struct Current: Decodable {
        let time: Double?
        let temperature_2m: Double?, relative_humidity_2m: Double?, apparent_temperature: Double?
        let is_day: Double?, weather_code: Double?
        let pressure_msl: Double?, wind_speed_10m: Double?, wind_direction_10m: Double?, wind_gusts_10m: Double?
    }
    struct Hourly: Decodable {
        let time: [Double]
        let temperature_2m: [Double?]?, relative_humidity_2m: [Double?]?, dew_point_2m: [Double?]?, apparent_temperature: [Double?]?
        let precipitation_probability: [Double?]?, precipitation: [Double?]?, snowfall: [Double?]?
        let weather_code: [Double?]?, cloud_cover: [Double?]?, visibility: [Double?]?, is_day: [Double?]?
        let wind_speed_10m: [Double?]?, wind_direction_10m: [Double?]?, wind_gusts_10m: [Double?]?
    }
    struct Daily: Decodable {
        let time: [Double]
        let weather_code: [Double?]?, temperature_2m_max: [Double?]?, temperature_2m_min: [Double?]?
        let precipitation_probability_max: [Double?]?, sunrise: [Double?]?, sunset: [Double?]?
        let wind_speed_10m_max: [Double?]?, wind_direction_10m_dominant: [Double?]?
    }

    static func url(lat: Double, lon: Double) -> URL? {
        let h = "temperature_2m,relative_humidity_2m,dew_point_2m,apparent_temperature,precipitation_probability,precipitation,snowfall,weather_code,cloud_cover,visibility,is_day,wind_speed_10m,wind_direction_10m,wind_gusts_10m"
        let c = "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,weather_code,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m"
        let d = "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,wind_speed_10m_max,wind_direction_10m_dominant"
        return URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=\(c)&hourly=\(h)&daily=\(d)&forecast_days=8&timezone=auto&timeformat=unixtime")
    }

    static func loadSnapshot(lat: Double, lon: Double, name: String, now: Date = Date(), cacheOnly: Bool = false) async throws -> WeatherSnapshot {
        let lat = (lat * 100).rounded() / 100, lon = (lon * 100).rounded() / 100      // ~1 km; also keeps requests cache-friendly
        guard let u = url(lat: lat, lon: lon) else { throw NWSError.network("Bad coordinates") }
        let r = try await NWSClient.shared.decode(Response.self, u, ttl: 600, cacheOnly: cacheOnly)
        return try snapshot(from: r, lat: lat, lon: lon, name: name, now: now)
    }

    /// Light-weight look used by the locations list.
    static func quickLook(lat: Double, lon: Double) async -> (tempF: Double, wx: WX, isDay: Bool)? {
        guard let u = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\((lat * 100).rounded() / 100)&longitude=\((lon * 100).rounded() / 100)&current=temperature_2m,weather_code,is_day&timeformat=unixtime"),
              let r = try? await NWSClient.shared.decode(Response.self, u, ttl: 600, retries: 1), let c = r.current, let t = c.temperature_2m else { return nil }
        let day = (c.is_day ?? 1) > 0
        let text = text(code: Int(c.weather_code ?? 0), isDay: day)
        return (t * 9 / 5 + 32, WX.classify(text), day)
    }

    // MARK: Mapping to the app's model
    static func text(code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "Sunny" : "Clear"
        case 1: return "Mostly " + (isDay ? "Sunny" : "Clear")
        case 2: return "Partly Cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51: return "Light Drizzle"
        case 53: return "Drizzle"
        case 55: return "Heavy Drizzle"
        case 56, 57: return "Freezing Drizzle"
        case 61: return "Light Rain"
        case 63: return "Rain"
        case 65: return "Heavy Rain"
        case 66: return "Light Freezing Rain"
        case 67: return "Freezing Rain"
        case 71: return "Light Snow"
        case 73: return "Snow"
        case 75: return "Heavy Snow"
        case 77: return "Light Snow"
        case 80: return "Light Rain Showers"
        case 81: return "Rain Showers"
        case 82: return "Heavy Rain Showers"
        case 85: return "Light Snow Showers"
        case 86: return "Heavy Snow Showers"
        case 95: return "Thunderstorms"
        case 96, 99: return "Thunderstorms and Hail"
        default: return "Cloudy"
        }
    }

    static func compass(_ deg: Double?) -> String {
        guard let d = deg else { return "" }
        let c = ["N","NNE","NE","ENE","E","ESE","SE","SSE","S","SSW","SW","WSW","W","WNW","NW","NNW"]
        return c[Int((d / 22.5).rounded()) % 16]
    }

    static func snapshot(from r: Response, lat: Double, lon: Double, name: String, now: Date) throws -> WeatherSnapshot {
        guard let h = r.hourly, !h.time.isEmpty else { throw NWSError.decoding("No hourly data") }
        let tz = r.timezone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(secondsFromGMT: r.utc_offset_seconds ?? 0) ?? .current
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        func at<T>(_ a: [T?]?, _ i: Int) -> T? { guard let a, a.indices.contains(i) else { return nil }; return a[i] }
        func f(_ c: Double) -> Double { c * 9 / 5 + 32 }
        let mph = 0.621371

        // Hourly
        var hourly: [ForecastPeriod] = []
        var grid = GridData()
        func add(_ key: String, _ start: Date, _ v: Double?) { if let v { grid.series[key, default: []].append(Seg(start: start, end: start.addingTimeInterval(3600), value: v)) } }
        for (i, ts) in h.time.enumerated() {
            let start = Date(timeIntervalSince1970: ts), end = start.addingTimeInterval(3600)
            let day = (at(h.is_day, i) ?? 1) > 0
            let code = Int(at(h.weather_code, i) ?? 0), pop = at(h.precipitation_probability, i) ?? 0
            let txt = text(code: code, isDay: day)
            let wind = at(h.wind_speed_10m, i).map { $0 * mph } ?? 0, deg = at(h.wind_direction_10m, i)
            let tc = at(h.temperature_2m, i) ?? 0
            add("apparentTemperature", start, at(h.apparent_temperature, i)); add("dewpoint", start, at(h.dew_point_2m, i))
            add("relativeHumidity", start, at(h.relative_humidity_2m, i)); add("skyCover", start, at(h.cloud_cover, i))
            add("windSpeed", start, at(h.wind_speed_10m, i)); add("windGust", start, at(h.wind_gusts_10m, i))
            add("visibility", start, at(h.visibility, i)); add("quantitativePrecipitation", start, at(h.precipitation, i))
            add("snowfallAmount", start, at(h.snowfall, i).map { $0 * 10 })            // cm → mm, like the NWS grid
            add("probabilityOfPrecipitation", start, pop)
            guard end > now else { continue }
            hourly.append(ForecastPeriod(name: "", start: start, end: end, isDay: day, tempF: f(tc), pop: pop, short: txt, detailed: "",
                                         windMinMph: wind, windMaxMph: wind, windDeg: deg, windText: wind > 0 ? "\(compass(deg)) \(Int(wind.rounded())) mph" : "Calm",
                                         wx: WX.classify(txt, pop: pop)))
        }
        func hourIndex(near t: Date) -> Int? { h.time.indices.min(by: { abs(h.time[$0] - t.timeIntervalSince1970) < abs(h.time[$1] - t.timeIntervalSince1970) }) }

        // Day / night periods from the daily block
        var periods: [ForecastPeriod] = []
        if let d = r.daily {
            let nameF = DateFormatter(); nameF.dateFormat = "EEEE"; nameF.timeZone = tz
            for (i, ts) in d.time.enumerated() {
                let dayStart = Date(timeIntervalSince1970: ts)
                let sunrise = at(d.sunrise, i).map { Date(timeIntervalSince1970: $0) } ?? dayStart.addingTimeInterval(7 * 3600)
                let sunset = at(d.sunset, i).map { Date(timeIntervalSince1970: $0) } ?? dayStart.addingTimeInterval(19 * 3600)
                let nextRise = at(d.sunrise, i + 1).map { Date(timeIntervalSince1970: $0) } ?? sunset.addingTimeInterval(11 * 3600)
                let code = Int(at(d.weather_code, i) ?? 0), pop = at(d.precipitation_probability_max, i) ?? 0
                let hi = f(at(d.temperature_2m_max, i) ?? 0), lo = f(at(d.temperature_2m_min, i) ?? 0)
                let wind = at(d.wind_speed_10m_max, i).map { $0 * mph } ?? 0, deg = at(d.wind_direction_10m_dominant, i)
                let nm = cal.isDate(dayStart, inSameDayAs: now) ? "Today" : nameF.string(from: dayStart)
                func detail(_ t: String) -> String { pop >= 20 ? "\(t). Chance of precipitation \(Int(pop.rounded()))%." : "\(t)." }
                let dayTxt = text(code: code, isDay: true)
                let windText = wind > 0 ? "\(compass(deg)) \(Int(wind.rounded())) mph" : "Calm"
                if sunset > now {
                    periods.append(ForecastPeriod(name: nm, start: sunrise, end: sunset, isDay: true, tempF: hi, pop: pop, short: dayTxt, detailed: detail(dayTxt),
                                                  windMinMph: wind * 0.5, windMaxMph: wind, windDeg: deg, windText: windText, wx: WX.classify(dayTxt, pop: pop)))
                }
                let ni = hourIndex(near: sunset.addingTimeInterval(4 * 3600))
                let nCode = Int(ni.flatMap { at(h.weather_code, $0) } ?? Double(code))
                let nightTxt = text(code: nCode, isDay: false)
                periods.append(ForecastPeriod(name: nm == "Today" ? "Tonight" : nm + " Night", start: sunset, end: nextRise, isDay: false, tempF: lo, pop: pop, short: nightTxt, detailed: detail(nightTxt),
                                              windMinMph: wind * 0.4, windMaxMph: wind * 0.8, windDeg: deg, windText: windText, wx: WX.classify(nightTxt, pop: pop)))
            }
        }

        // Current conditions
        var cc = CurrentConditions(tempF: hourly.first?.tempF ?? 0, text: hourly.first?.short ?? "", wx: hourly.first?.wx ?? WX(), feelsF: hourly.first?.tempF ?? 0,
                                   humidity: nil, dewF: nil, windMph: hourly.first?.windMaxMph ?? 0, gustMph: nil, windDeg: hourly.first?.windDeg,
                                   pressurePa: nil, visibilityM: nil, observedAt: nil, stationId: nil, stationName: "Forecast model analysis", fromObservation: false)
        if let c = r.current, let t = c.temperature_2m {
            let day = (c.is_day ?? 1) > 0
            cc.tempF = f(t); cc.feelsF = f(c.apparent_temperature ?? t)
            cc.humidity = c.relative_humidity_2m
            cc.windMph = (c.wind_speed_10m ?? 0) * mph; cc.gustMph = c.wind_gusts_10m.map { $0 * mph }; cc.windDeg = c.wind_direction_10m
            cc.pressurePa = c.pressure_msl.map { $0 * 100 }
            cc.observedAt = c.time.map { Date(timeIntervalSince1970: $0) }
            let txt = text(code: Int(c.weather_code ?? 0), isDay: day)
            cc.text = txt; cc.wx = WX.classify(txt, pop: hourly.first?.pop)
        }
        if let i = hourIndex(near: now) {
            cc.dewF = at(h.dew_point_2m, i).map(f); cc.visibilityM = at(h.visibility, i)
            if cc.humidity == nil { cc.humidity = at(h.relative_humidity_2m, i) }
        }

        let updated = r.current?.time.map { Date(timeIntervalSince1970: $0) } ?? now
        var snap = WeatherSnapshot(lat: lat, lon: lon, city: name, state: "", timeZone: tz, radarStation: nil, office: nil, periods: periods, hourly: hourly,
                                   days: Build.days(periods: periods, hourly: hourly, cal: cal, now: now), grid: grid, current: cc,
                                   alerts: [], discussion: nil, updated: updated, fetchedAt: now)
        snap.source = source
        return snap
    }

    // MARK: City search (worldwide)
    struct GeoResponse: Decodable { let results: [GeoResult]? }
    struct GeoResult: Decodable {
        let name: String, latitude: Double, longitude: Double
        let country_code: String?, country: String?, admin1: String?
    }

    /// Cities outside the NWS's coverage matching a name, most relevant first.
    static func searchCities(_ query: String) async -> [Place] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let u = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(enc)&count=12&language=en&format=json"),
              let r = try? await NWSClient.shared.decode(GeoResponse.self, u, ttl: 86400, retries: 1) else { return [] }
        return (r.results ?? []).compactMap { g in
            guard let cc = g.country_code?.uppercased(), !nwsCountryCodes.contains(cc) else { return nil }
            let region = [g.admin1, g.country].compactMap { $0 }.filter { !$0.isEmpty }
            var p = Place(name: g.name, state: region.joined(separator: ", "), lat: g.latitude, lon: g.longitude)
            p.countryCode = cc
            return p
        }
    }
}
