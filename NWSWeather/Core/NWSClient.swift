import Foundation

enum NWSError: LocalizedError {
    case outOfCoverage, http(Int), network(String), decoding(String)
    var errorDescription: String? {
        switch self {
        case .outOfCoverage: "The National Weather Service only covers the United States and its territories."
        case .http(let c): "The National Weather Service returned an error (\(c)). Try again shortly."
        case .network(let m): m
        case .decoding(let m): "Unexpected data from the National Weather Service: \(m)"
        }
    }
}

/// All weather data in the app comes through this client, from api.weather.gov and radar.weather.gov.
actor NWSClient {
    static let shared = NWSClient()
    static let base = "https://api.weather.gov"
    private let session: URLSession
    private var cache: [URL: (Date, Data)] = [:]

    init(session: URLSession? = nil) {
        if let session { self.session = session } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 20
            cfg.httpAdditionalHeaders = ["User-Agent": "NWSWeatherApp/1.0 (iOS)", "Accept": "application/geo+json"]
            self.session = URLSession(configuration: cfg)
        }
    }

    func data(_ url: URL, ttl: TimeInterval = 300, retries: Int = 3) async throws -> Data {
        if let (t, d) = cache[url], Date().timeIntervalSince(t) < ttl { return d }
        var last: Error = NWSError.network("Unknown error")
        for attempt in 0...retries {
            do {
                var req = URLRequest(url: url); req.setValue("application/geo+json", forHTTPHeaderField: "Accept")
                let (d, r) = try await session.data(for: req)
                let code = (r as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) { cache[url] = (Date(), d); return d }
                if code == 404 || code == 400 { throw code == 404 ? NWSError.outOfCoverage : NWSError.http(code) }
                last = NWSError.http(code)
            } catch let e as NWSError { throw e }
            catch is CancellationError { throw CancellationError() }
            catch { last = NWSError.network((error as NSError).localizedDescription) }
            if attempt < retries { try await Task.sleep(for: .milliseconds(500 * Int(pow(2.0, Double(attempt))))) }
        }
        throw last
    }

    func decode<T: Decodable>(_ type: T.Type, _ url: URL, ttl: TimeInterval = 300, retries: Int = 3) async throws -> T {
        let d = try await data(url, ttl: ttl, retries: retries)
        do { return try JSONDecoder().decode(T.self, from: d) } catch { throw NWSError.decoding("\(error)") }
    }

    func clearCache() { cache.removeAll() }

    // MARK: Snapshot loading

    func loadSnapshot(lat: Double, lon: Double, now: Date = Date()) async throws -> WeatherSnapshot {
        let lat = (lat * 10_000).rounded() / 10_000, lon = (lon * 10_000).rounded() / 10_000
        guard let pointsURL = URL(string: "\(Self.base)/points/\(lat),\(lon)") else { throw NWSError.network("Bad coordinates") }
        let pt = try await decode(PointsResponse.self, pointsURL, ttl: 3600).properties
        func url(_ s: String) throws -> URL { guard let u = URL(string: s) else { throw NWSError.network("Bad URL") }; return u }

        async let fc = decode(ForecastResponse.self, try url(pt.forecast))
        async let hr = decode(ForecastResponse.self, try url(pt.forecastHourly))
        async let gridTask: GridResponse? = try? await decode(GridResponse.self, try url(pt.forecastGridData))
        async let alertsTask: AlertsResponse? = try? await decode(AlertsResponse.self, try url("\(Self.base)/alerts/active?point=\(lat),\(lon)"), ttl: 60)
        async let stationsTask: StationsResponse? = try? await decode(StationsResponse.self, try url(pt.observationStations), ttl: 3600)
        async let afdTask: DiscussionProduct? = loadDiscussion(office: pt.cwa)

        let forecast = try await fc, hourlyRaw = try await hr
        let periods = forecast.properties.periods.compactMap(Build.period)
        let hourly = hourlyRaw.properties.periods.compactMap(Build.period).filter { $0.end > now }
        let grid = Build.grid(await gridTask)

        var obs: ObservationResponse.Props?; var sid: String?; var sname: String?
        if let st = await stationsTask {
            for f in st.features.prefix(5) {
                let id = f.properties.stationIdentifier
                if let u = URL(string: "\(Self.base)/stations/\(id)/observations/latest?require_qc=false"),
                   let o = try? await decode(ObservationResponse.self, u, ttl: 120, retries: 1),
                   o.properties.temperature?.value != nil {
                    obs = o.properties; sid = id; sname = f.properties.name; break
                }
            }
        }
        let tz = TimeZone(identifier: pt.timeZone) ?? .current
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let current = Build.current(obs: obs, stationId: sid, stationName: sname, hourly: hourly.first, grid: grid, now: now)
        let alerts = ((await alertsTask)?.features.map { Build.alert($0.properties) } ?? []).sorted { $0.rank < $1.rank }
        return WeatherSnapshot(
            lat: lat, lon: lon, city: pt.relativeLocation?.properties.city ?? "", state: pt.relativeLocation?.properties.state ?? "",
            timeZone: tz, radarStation: pt.radarStation, office: pt.cwa, periods: periods, hourly: hourly,
            days: Build.days(periods: periods, hourly: hourly, cal: cal, now: now), grid: grid, current: current,
            alerts: alerts, discussion: await afdTask, updated: NWSDate.parse(forecast.properties.updateTime ?? forecast.properties.generatedAt), fetchedAt: now)
    }

    func loadDiscussion(office: String?) async -> DiscussionProduct? {
        guard let office, let lu = URL(string: "\(Self.base)/products/types/AFD/locations/\(office)"),
              let list = try? await decode(ProductListResponse.self, lu, ttl: 600),
              let first = list.graph.first, let pu = URL(string: "\(Self.base)/products/\(first.id)"),
              let p = try? await decode(ProductResponse.self, pu, ttl: 600), let text = p.productText else { return nil }
        return DiscussionProduct(text: text, issued: NWSDate.parse(p.issuanceTime), office: p.issuingOffice ?? office)
    }

    /// Recent observations (newest first from NWS; returned oldest first) for the detail sheets.
    func loadHistory(stationId: String) async -> [ObsPoint] {
        guard let u = URL(string: "\(Self.base)/stations/\(stationId)/observations?limit=40"),
              let r = try? await decode(ObservationListResponse.self, u, ttl: 300, retries: 1) else { return [] }
        let c2f: (Double) -> Double = { $0 * 9 / 5 + 32 }
        return r.features.compactMap { f -> ObsPoint? in
            let o = f.properties
            guard let t = NWSDate.parse(o.timestamp) else { return nil }
            return ObsPoint(time: t, tempF: o.temperature?.value.map(c2f), dewF: o.dewpoint?.value.map(c2f), humidity: o.relativeHumidity?.value,
                            windMph: o.windSpeed?.value.map { $0 * 0.621371 }, gustMph: o.windGust?.value.map { $0 * 0.621371 }, windDeg: o.windDirection?.value,
                            pressurePa: o.seaLevelPressure?.value ?? o.barometricPressure?.value, visibilityM: o.visibility?.value, text: o.textDescription ?? "")
        }.sorted { $0.time < $1.time }
    }

    /// Light-weight look used by the locations list.
    func quickLook(lat: Double, lon: Double) async -> (tempF: Double, wx: WX, isDay: Bool)? {
        guard let pu = URL(string: "\(Self.base)/points/\((lat * 10_000).rounded() / 10_000),\((lon * 10_000).rounded() / 10_000)"),
              let pt = try? await decode(PointsResponse.self, pu, ttl: 3600).properties,
              let hu = URL(string: pt.forecastHourly),
              let h = try? await decode(ForecastResponse.self, hu),
              let p = h.properties.periods.first.flatMap(Build.period) else { return nil }
        return (p.tempF, p.wx, p.isDay)
    }

    static func radarURL(station: String, loop: Bool) -> URL? {
        URL(string: "https://radar.weather.gov/ridge/standard/\(station)_\(loop ? "loop" : "0").gif")
    }
}
