import XCTest
import SwiftUI

// MARK: - Fixture helpers (real api.weather.gov responses captured for Anchorage, AK)

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let b = Bundle(for: NWSWeatherTests.self)
        let url = b.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") ?? b.url(forResource: name, withExtension: "json")
        return try Data(contentsOf: XCTUnwrap(url, "missing fixture \(name)"))
    }
    static func decode<T: Decodable>(_ t: T.Type, _ name: String) throws -> T { try JSONDecoder().decode(t, from: data(name)) }
}

/// Serves fixtures for every NWS URL so the full client pipeline runs offline.
final class FixtureProtocol: URLProtocol {
    static var requested: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, path = url.path
        Self.requested.append(url.absoluteString)
        let name: String?
        if path.hasPrefix("/points/") { name = "points" }
        else if path.hasSuffix("/forecast/hourly") { name = "hourly" }
        else if path.hasSuffix("/forecast") { name = "forecast" }
        else if path.hasSuffix("/stations") { name = "stations" }
        else if path.hasPrefix("/gridpoints/") { name = "grid" }
        else if path.hasPrefix("/alerts/active") { name = "alerts" }
        else if path.contains("/observations/latest") { name = "obs" }
        else if path.hasPrefix("/products/types/AFD") { name = "afdlist" }
        else if path.hasPrefix("/products/") { name = "afd" }
        else { name = nil }
        if let name, let d = try? Fixture.data(name) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: d)
        } else {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class NWSWeatherTests: XCTestCase {

    // MARK: Parsing
    func testPointsParses() throws {
        let p = try Fixture.decode(PointsResponse.self, "points").properties
        XCTAssertEqual(p.cwa, "AFC"); XCTAssertEqual(p.radarStation, "PAHG"); XCTAssertEqual(p.timeZone, "America/Anchorage")
        XCTAssertTrue(p.forecastHourly.hasSuffix("/forecast/hourly"))
    }
    func testForecastAndHourlyParse() throws {
        let f = try Fixture.decode(ForecastResponse.self, "forecast").properties.periods.compactMap(Build.period)
        XCTAssertGreaterThanOrEqual(f.count, 12)
        XCTAssertTrue(f.allSatisfy { $0.end > $0.start })
        let h = try Fixture.decode(ForecastResponse.self, "hourly").properties.periods.compactMap(Build.period)
        XCTAssertGreaterThan(h.count, 100)
        XCTAssertEqual(h.count, try Fixture.decode(ForecastResponse.self, "hourly").properties.periods.count, "no hourly period may be dropped")
    }
    func testGridSeriesAndIntervals() throws {
        let g = Build.grid(try Fixture.decode(GridResponse.self, "grid"))
        for key in ["temperature", "skyCover", "quantitativePrecipitation", "windGust", "apparentTemperature"] { XCTAssertNotNil(g.series[key], key) }
        let (a, b) = try XCTUnwrap(NWSDate.parseInterval("2026-11-27T12:00:00+00:00/PT6H"))
        XCTAssertEqual(b.timeIntervalSince(a), 6 * 3600)
        XCTAssertEqual(NWSDate.parseDuration("P1DT2H30M"), 86400 + 7200 + 1800)
        let s = try XCTUnwrap(g.series["temperature"]?.first)
        XCTAssertNotNil(g.value("temperature", at: s.start.addingTimeInterval(1)))
    }
    func testGridSumIsProrated() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let g = GridData(series: ["q": [Seg(start: t0, end: t0.addingTimeInterval(6 * 3600), value: 6)]])
        XCTAssertEqual(g.sum("q", from: t0, to: t0.addingTimeInterval(3 * 3600)), 3, accuracy: 0.001)
        XCTAssertEqual(g.sum("q", from: t0.addingTimeInterval(-3600), to: t0.addingTimeInterval(7 * 3600)), 6, accuracy: 0.001)
    }
    func testObservationConvertsUnits() throws {
        let o = try Fixture.decode(ObservationResponse.self, "obs").properties
        let c = Build.current(obs: o, stationId: "PAMR", stationName: "x", hourly: nil, grid: GridData(), now: Date())
        XCTAssertEqual(c.tempF, -1.7 * 9 / 5 + 32, accuracy: 0.01)
        XCTAssertEqual(c.windMph, 12.96 * 0.621371, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(c.pressurePa), try XCTUnwrap(o.seaLevelPressure?.value ?? o.barometricPressure?.value), accuracy: 1, "prefers sea-level pressure")
        XCTAssertTrue(c.fromObservation)
    }
    func testAlertsAndDiscussionParse() throws {
        let a = try Fixture.decode(AlertsResponse.self, "alerts").features.map { Build.alert($0.properties) }
        XCTAssertFalse(a.isEmpty); XCTAssertTrue(a.allSatisfy { !$0.event.isEmpty })
        let p = try Fixture.decode(ProductResponse.self, "afd")
        XCTAssertTrue((p.productText ?? "").contains("AREA FORECAST DISCUSSION") || (p.productText ?? "").count > 500)
    }

    // MARK: Full client pipeline against fixtures
    func testClientBuildsSnapshotOffline() async throws {
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [FixtureProtocol.self]
        let client = NWSClient(session: URLSession(configuration: cfg))
        // Fixture "now" sits inside the captured hourly window.
        let hourly = try Fixture.decode(ForecastResponse.self, "hourly").properties.periods.compactMap(Build.period)
        let now = hourly[2].start.addingTimeInterval(60)
        let snap = try await client.loadSnapshot(lat: 61.2181, lon: -149.9003, now: now)
        XCTAssertEqual(snap.city, "Anchorage"); XCTAssertEqual(snap.state, "AK")
        XCTAssertEqual(snap.timeZone.identifier, "America/Anchorage")
        XCTAssertGreaterThan(snap.hourly.count, 100); XCTAssertGreaterThanOrEqual(snap.days.count, 6)
        XCTAssertTrue(snap.days.first!.isToday || snap.days.count > 0)
        XCTAssertNotNil(snap.discussion); XCTAssertFalse(snap.alerts.isEmpty)
        XCTAssertEqual(snap.current.stationId, "PAMR")
        XCTAssertTrue(snap.days.allSatisfy { $0.hi >= $0.lo })
        XCTAssertEqual(snap.radarStation, "PAHG")
        XCTAssertTrue(FixtureProtocol.requested.allSatisfy { $0.contains("api.weather.gov") }, "all data must come from NWS hosts")
    }
    func testOutOfCoverageIs404() async {
        final class NotFound: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
            override func startLoading() { client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed); client?.urlProtocolDidFinishLoading(self) }
            override func stopLoading() {}
        }
        let cfg = URLSessionConfiguration.ephemeral; cfg.protocolClasses = [NotFound.self]
        do { _ = try await NWSClient(session: URLSession(configuration: cfg)).loadSnapshot(lat: 51.5, lon: -0.12); XCTFail("expected error") }
        catch NWSError.outOfCoverage { } catch { XCTFail("wrong error \(error)") }
    }

    // MARK: Condition classification
    func testClassify() {
        XCTAssertEqual(WX.classify("Sunny").sky, 0.05)
        XCTAssertLessThan(WX.classify("Mostly Sunny").sky, 0.3)
        XCTAssertEqual(WX.classify("Mostly Cloudy").sky, 0.8)
        XCTAssertGreaterThan(WX.classify("Heavy Rain").rain, 0.9)
        XCTAssertLessThan(WX.classify("Light Snow").snow, 0.4)
        XCTAssertTrue(WX.classify("Thunderstorms").thunder)
        let mix = WX.classify("Rain And Snow"); XCTAssertTrue(mix.rain > 0 && mix.snow > 0)
        XCTAssertEqual(WX.classify("Freezing Rain").ice, 1)
        XCTAssertGreaterThan(WX.classify("Dense Fog").fog, 0.9)
        XCTAssertEqual(WX.classify("Slight Chance Light Snow", pop: 20).snow, 0, "a slight chance is not snowing now")
        XCTAssertGreaterThan(WX.classify("Chance Rain Showers", pop: 60).rain, 0)
        XCTAssertEqual(WX.classify("Sunny").symbol(isDay: true), "sun.max.fill")
        XCTAssertEqual(WX.classify("Clear").symbol(isDay: false), "moon.stars.fill")
        for s in SimScenario.allCases { XCTAssertFalse(WX.scenario(s).symbol(isDay: true).isEmpty) }
    }

    // MARK: Astronomy
    func testSunTimesAnchorage() {
        let s = Astro.sunTimes(ISO8601DateFormatter().date(from: "2026-11-27T20:00:00Z")!, lat: 61.2181, lon: -149.9003)
        // Anchorage on Nov 27: sunrise ≈ 9:37 AKST (18:37Z), sunset ≈ 3:59 PM AKST (00:59Z)
        XCTAssertEqual(s.sunrise!.timeIntervalSince1970, ISO8601DateFormatter().date(from: "2026-11-27T18:37:00Z")!.timeIntervalSince1970, accuracy: 600)
        XCTAssertEqual(s.sunset!.timeIntervalSince1970, ISO8601DateFormatter().date(from: "2026-11-28T00:59:00Z")!.timeIntervalSince1970, accuracy: 600)
    }
    func testPolarAndAltitude() {
        XCTAssertEqual(Astro.sunTimes(ISO8601DateFormatter().date(from: "2026-06-21T20:00:00Z")!, lat: 71.29, lon: -156.79).polar, .day)
        XCTAssertEqual(Astro.sunTimes(ISO8601DateFormatter().date(from: "2026-12-21T20:00:00Z")!, lat: 71.29, lon: -156.79).polar, .night)
        XCTAssertGreaterThan(Astro.sunAltitude(ISO8601DateFormatter().date(from: "2026-06-21T20:00:00Z")!, lat: 40, lon: -105), 60)
        XCTAssertLessThan(Astro.sunAltitude(ISO8601DateFormatter().date(from: "2026-06-21T08:00:00Z")!, lat: 40, lon: -105), 0)
    }
    func testMoon() {
        let m = Astro.moon(ISO8601DateFormatter().date(from: "2026-12-24T05:00:00Z")!)   // known full moon
        XCTAssertEqual(m.name, "Full Moon"); XCTAssertGreaterThan(m.illumination, 0.98)
        XCTAssertLessThan(Astro.moon(ISO8601DateFormatter().date(from: "2026-12-09T23:00:00Z")!).illumination, 0.05)
    }

    // MARK: Units & places
    func testUnits() {
        var u = Units(); XCTAssertEqual(u.t(32), 32); XCTAssertEqual(u.tStr(212), "212°")
        u.temp = .c; XCTAssertEqual(u.t(32), 0); XCTAssertEqual(u.t(212), 100)
        u.system = .metric; XCTAssertEqual(u.speed(10), 16); XCTAssertEqual(u.pressure(101325), "1013"); XCTAssertEqual(u.visibility(16090), "16+")
        u.system = .imperial; XCTAssertEqual(u.pressure(101325), "29.92"); XCTAssertEqual(u.visibility(16090), "10+"); XCTAssertEqual(u.precip(25.4), "1.00")
        XCTAssertEqual(cardinal(0), "N"); XCTAssertEqual(cardinal(350), "N"); XCTAssertEqual(cardinal(225), "SW"); XCTAssertEqual(cardinalToDeg("ENE"), 67.5)
    }
    func testCitySearch() {
        XCTAssertGreaterThan(Cities.all.count, 150)
        XCTAssertEqual(Cities.search("anch").first?.name, "Anchorage")
        XCTAssertTrue(Cities.search("Portland").contains { $0.state == "OR" } && Cities.search("Portland").contains { $0.state == "ME" })
        XCTAssertEqual(Cities.search("61.2, -149.9").first?.lat, 61.2)
        XCTAssertTrue(Cities.search("zzzzzz").isEmpty)
        // distance sorting: from Seattle, Portland OR is nearer than Portland ME; from Boston the reverse
        let sea = (lat: 47.6, lon: -122.3), bos = (lat: 42.36, lon: -71.06)
        XCTAssertEqual(Cities.search("Portland", near: sea).first?.state, "OR")
        XCTAssertEqual(Cities.search("Portland", near: bos).first?.state, "ME")
        XCTAssertEqual(Cities.nearest(to: bos, count: 1).first?.name, "Boston")
        XCTAssertEqual(Cities.miles(47.6, -122.3, 47.6, -122.3), 0, accuracy: 0.01)
        XCTAssertTrue(Cities.all.allSatisfy { abs($0.lat) <= 90 && abs($0.lon) <= 180 })
    }
    func testDaysGroupNightsWithPrecedingDay() throws {
        let periods = try Fixture.decode(ForecastResponse.self, "forecast").properties.periods.compactMap(Build.period)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Anchorage")!
        let days = Build.days(periods: periods, hourly: [], cal: cal, now: periods[0].start)
        XCTAssertEqual(Set(days.map(\.key)).count, days.count)
        XCTAssertEqual(days.filter(\.isToday).count, 1)
    }

    // MARK: Effects simulation (headless)
    private func sim(_ engine: FXEngine, seconds: Double, from t0: Date) -> Date {
        var t = t0
        for _ in 0..<Int(seconds / 0.016) { t = t.addingTimeInterval(0.016); engine.step(t, size: CGSize(width: 390, height: 844)) }
        return t
    }
    private func makeEngine(_ s: SimScenario) -> FXEngine {
        let e = FXEngine()
        e.surfaces = ["a": FXSurface(id: "a", rect: CGRect(x: 20, y: 200, width: 350, height: 160), radius: 26),
                      "b": FXSurface(id: "b", rect: CGRect(x: 20, y: 380, width: 350, height: 160), radius: 26)]
        e.apply(SkyState(wx: WX.scenario(s), altitude: 40, windX: 0)); e.snap()
        return e
    }
    func testShakeClearsSnowButItKeepsCollecting() {
        let e = makeEngine(.snow); e.speed = 20
        var t = sim(e, seconds: 30, from: Date())
        XCTAssertGreaterThan(e.stats.maxPile, 4)
        e.shake(); t = sim(e, seconds: 0.017, from: t)
        XCTAssertLessThan(e.stats.maxPile, 2, "shaking knocks the snow off")
        _ = sim(e, seconds: 20, from: t)
        XCTAssertGreaterThan(e.stats.maxPile, 2, "snow keeps collecting after a shake")
    }
    func testSwitchingPlaceDropsPreviousWeather() {
        let e = makeEngine(.blizzard); e.speed = 5
        let t = sim(e, seconds: 5, from: Date())
        XCTAssertGreaterThan(e.stats.landers, 0)
        e.switchPlace(SkyState(wx: WX.scenario(.clear), altitude: 40, windX: 0))
        _ = sim(e, seconds: 0.017, from: t)
        XCTAssertEqual(e.stats.landers, 0, "particles from the previous place are gone")
        XCTAssertEqual(e.stats.falling, 0)
    }
    // MARK: International (Open-Meteo)
    func testOpenMeteoMapping() throws {
        let t0 = 1_800_000_000.0   // arbitrary instant
        let json = """
        {"timezone":"Europe/Paris","utc_offset_seconds":3600,
         "current":{"time":\(t0),"temperature_2m":10.0,"relative_humidity_2m":80,"apparent_temperature":8.0,"is_day":1,"weather_code":61,"pressure_msl":1012.0,"wind_speed_10m":20.0,"wind_direction_10m":270,"wind_gusts_10m":35.0},
         "hourly":{"time":[\(t0),\(t0+3600),\(t0+7200)],"temperature_2m":[10,11,12],"relative_humidity_2m":[80,78,70],"dew_point_2m":[6,6,5],"apparent_temperature":[8,9,10],
                   "precipitation_probability":[60,40,10],"precipitation":[0.5,0.2,0],"snowfall":[0,0,0],"weather_code":[61,3,0],"cloud_cover":[100,90,10],"visibility":[10000,12000,20000],
                   "is_day":[1,1,1],"wind_speed_10m":[20,18,15],"wind_direction_10m":[270,270,260],"wind_gusts_10m":[35,30,25]},
         "daily":{"time":[\(t0 - 36000)],"weather_code":[61],"temperature_2m_max":[12],"temperature_2m_min":[4],"precipitation_probability_max":[60],
                  "sunrise":[\(t0 - 20000)],"sunset":[\(t0 + 20000)],"wind_speed_10m_max":[25],"wind_direction_10m_dominant":[270]}}
        """
        let r = try JSONDecoder().decode(OpenMeteo.Response.self, from: Data(json.utf8))
        let snap = try OpenMeteo.snapshot(from: r, lat: 48.85, lon: 2.35, name: "Paris", now: Date(timeIntervalSince1970: t0 + 100))
        XCTAssertEqual(snap.current.tempF, 50, accuracy: 0.01)
        XCTAssertEqual(snap.current.text, "Light Rain"); XCTAssertGreaterThan(snap.current.wx.rain, 0)
        XCTAssertEqual(snap.current.windMph, 20 * 0.621371, accuracy: 0.01)
        XCTAssertEqual(snap.current.pressurePa ?? 0, 101200, accuracy: 1)
        XCTAssertFalse(snap.hourly.isEmpty); XCTAssertEqual(snap.hourly.first?.tempF ?? 0, 50, accuracy: 0.1)
        XCTAssertNotNil(snap.grid.value("skyCover", at: Date(timeIntervalSince1970: t0 + 3700)))
        XCTAssertFalse(snap.days.isEmpty); XCTAssertTrue(snap.alerts.isEmpty)
        XCTAssertEqual(snap.timeZone.identifier, "Europe/Paris")
        XCTAssertFalse(snap.usesNWS); XCTAssertNil(snap.radarStation)
    }
    func testWidgetAndSummary() throws {
        let t0 = 1_800_000_000.0
        let json = """
        {"timezone":"Asia/Tokyo","utc_offset_seconds":32400,
         "current":{"time":\(t0),"temperature_2m":20.0,"relative_humidity_2m":50,"apparent_temperature":19.0,"is_day":1,"weather_code":63,"pressure_msl":1010.0,"wind_speed_10m":10.0,"wind_direction_10m":90,"wind_gusts_10m":20.0},
         "hourly":{"time":[\(t0),\(t0+3600)],"temperature_2m":[20,21],"weather_code":[63,3],"precipitation_probability":[80,20],"is_day":[1,1]},
         "daily":{"time":[\(t0 - 36000)],"weather_code":[63],"temperature_2m_max":[22],"temperature_2m_min":[12],"precipitation_probability_max":[80],"sunrise":[\(t0 - 20000)],"sunset":[\(t0 + 20000)]}}
        """
        let r = try JSONDecoder().decode(OpenMeteo.Response.self, from: Data(json.utf8))
        let snap = try OpenMeteo.snapshot(from: r, lat: 35.68, lon: 139.65, name: "Tokyo", now: Date(timeIntervalSince1970: t0 + 60))
        let u = Units()
        let text = snap.summary(units: u, place: "Tokyo")
        XCTAssertTrue(text.contains("68°") && text.contains("Tokyo") && text.contains("80%"), text)
        XCTAssertEqual(snap.precipOutlook().pop, 80); XCTAssertTrue(snap.forecastText(units: u, days: 1).contains("high 72°"))
        let place = Place(name: "Tokyo", state: "Japan", lat: 35.68, lon: 139.65)
        let w = WidgetWeather(snap, place: place, units: u, at: Date(timeIntervalSince1970: t0 + 60))
        XCTAssertEqual(w.name, "Tokyo"); XCTAssertFalse(w.hourly.isEmpty); XCTAssertEqual(w.source, "Open-Meteo")
        XCTAssertEqual(PlaceEntity(place).title, "Tokyo")
    }
    func testProviderRouting() {
        var paris = Place(name: "Paris", state: "France", lat: 48.85, lon: 2.35); paris.countryCode = "FR"
        XCTAssertFalse(paris.usesNWS)
        var sanJuan = Place(name: "San Juan", state: "Puerto Rico", lat: 18.4, lon: -66.1); sanJuan.countryCode = "PR"
        XCTAssertTrue(sanJuan.usesNWS, "U.S. territories stay on the NWS")
        XCTAssertTrue(Place(name: "Chicago", state: "IL", lat: 41.9, lon: -87.6).usesNWS)
        XCTAssertTrue(Place(name: "Chicago", state: "IL", lat: 41.9, lon: -87.6).isFromUSList)
        XCTAssertEqual(OpenMeteo.text(code: 0, isDay: false), "Clear")
        XCTAssertGreaterThan(WX.classify(OpenMeteo.text(code: 75, isDay: true)).snow, 0.9)
        XCTAssertTrue(WX.classify(OpenMeteo.text(code: 95, isDay: true)).thunder)
    }
    func testHiddenSurfaceIsNotRegistered() {
        // The compact pill is only a surface while it is visible (no ghost snow pile on a view that does not exist).
        let e = FXEngine()
        e.surfaces = [:]
        e.apply(SkyState(wx: WX.scenario(.snow), altitude: 40, windX: 0)); e.snap()
        _ = sim(e, seconds: 5, from: Date())
        XCTAssertEqual(e.stats.surfaces, 0); XCTAssertEqual(e.stats.maxPile, 0)
    }
    func testSnowAccumulatesOnTiles() {
        let e = makeEngine(.snow); e.speed = 20
        _ = sim(e, seconds: 30, from: Date())
        XCTAssertGreaterThan(e.stats.maxPile, 4, "snow should visibly pile up")
        XCTAssertLessThanOrEqual(e.stats.maxPile, 8, "pile height is capped low")
        XCTAssertEqual(e.stats.surfaces, 2)
    }
    func testSnowMeltsWhenItStops() {
        let e = makeEngine(.snow); e.speed = 20
        var t = sim(e, seconds: 30, from: Date()); let peak = e.stats.maxPile
        e.apply(SkyState(wx: WX.scenario(.clear), altitude: 40, windX: 0))
        t = sim(e, seconds: 90, from: t)
        XCTAssertLessThan(e.stats.maxPile, peak * 0.6, "piles thaw once snowfall ends")
    }
    func testRainMeltsSnowFasterThanClear() {
        let a = makeEngine(.snow); a.speed = 20; let b = makeEngine(.snow); b.speed = 20
        var ta = sim(a, seconds: 30, from: Date()), tb = sim(b, seconds: 30, from: Date())
        a.apply(SkyState(wx: WX.scenario(.rain), altitude: 40, windX: 0)); b.apply(SkyState(wx: WX.scenario(.clear), altitude: 40, windX: 0))
        ta = sim(a, seconds: 2, from: ta); tb = sim(b, seconds: 2, from: tb)
        XCTAssertLessThan(a.stats.maxPile, b.stats.maxPile)
    }
    func testRainCreatesDripsAndCascade() {
        let e = makeEngine(.heavyRain)
        var t = Date(), sawHanging = 0, sawFalling = 0, sawRunner = 0
        for _ in 0..<60 { t = sim(e, seconds: 2, from: t); sawHanging = max(sawHanging, e.stats.hanging); sawFalling = max(sawFalling, e.stats.falling); sawRunner = max(sawRunner, e.stats.runners) }
        XCTAssertGreaterThan(sawHanging, 0, "water should hang from tile bottoms")
        XCTAssertGreaterThan(sawFalling, 0, "drips should detach and fall")
        XCTAssertGreaterThan(sawRunner, 0, "beads should run down the glass")
        XCTAssertEqual(e.stats.maxPile, 0, "rain never piles snow")
    }
    func testTiltSlidesSnowAndSpills() {
        let e = makeEngine(.snow); e.speed = 20
        var t = sim(e, seconds: 25, from: Date())
        XCTAssertGreaterThan(e.stats.maxPile, 4)
        let level = e.stats.maxPile
        e.tilt = 1
        t = sim(e, seconds: 1, from: t)
        XCTAssertGreaterThan(e.stats.falling, 0, "snow spills off the low side")
        t = sim(e, seconds: 8, from: t)
        e.tilt = 0; _ = sim(e, seconds: 1, from: t)
        XCTAssertLessThanOrEqual(e.stats.maxPile, level + 0.5)
    }
    func testFrostGrowsWhenFreezingAndMeltsWhenWarm() {
        let e = makeEngine(.clear); e.speed = 20
        e.apply(SkyState(wx: WX.scenario(.clear), altitude: 40, windX: 0, tempF: 10)); e.snap()
        var t = sim(e, seconds: 30, from: Date())
        XCTAssertGreaterThan(e.stats.maxFrost, 0.5, "frost spreads over the tiles in the cold")
        e.apply(SkyState(wx: WX.scenario(.clear), altitude: 40, windX: 0, tempF: 60)); e.snap()
        t = sim(e, seconds: 40, from: t)
        XCTAssertEqual(e.stats.maxFrost, 0, accuracy: 0.001, "no frost above freezing")
    }
    func testSnowBuildsGraduallyWithoutJumping() {
        let e = makeEngine(.snow)
        var t = Date(), last = 0.0, worst = 0.0
        var series: [Double] = []
        for _ in 0..<120 { t = sim(e, seconds: 1, from: t); series.append((e.stats.maxPile * 10).rounded() / 10); worst = max(worst, e.stats.maxPile - last); last = e.stats.maxPile }
        XCTAssertLessThan(worst, 0.45, "the pile grows a little every second, never in a lump")
        XCTAssertLessThan(series[29], 7, "still building after 30 s, not already full")
        XCTAssertGreaterThan(series[119], series[29] + 1.5, "and keeps rising")
    }
    func testOffscreenAndLateTilesCollectAtTheSameRate() {
        func avg(_ e: FXEngine, _ id: String) -> Double { e.averagePile(id) ?? -1 }
        let e = makeEngine(.snow); e.speed = 6
        var t = sim(e, seconds: 10, from: Date())
        // scroll tile "b" far off screen and let a brand-new tile "c" appear later
        e.surfaces["b"] = FXSurface(id: "b", rect: CGRect(x: 20, y: 5000, width: 350, height: 160), radius: 26)
        t = sim(e, seconds: 40, from: t)
        e.surfaces["c"] = FXSurface(id: "c", rect: CGRect(x: 20, y: 560, width: 350, height: 160), radius: 26)
        t = sim(e, seconds: 0.1, from: t)
        let a = avg(e, "a"), b = avg(e, "b"), c = avg(e, "c")
        XCTAssertGreaterThan(a, 2)
        XCTAssertEqual(b, a, accuracy: a * 0.35, "an off-screen tile collects as much as one on screen")
        XCTAssertEqual(c, a, accuracy: a * 0.4, "a tile first seen later has the same pile")
    }
    func testOffscreenTilesGetWetLikeVisibleOnes() {
        let e = makeEngine(.heavyRain)
        var t = sim(e, seconds: 3, from: Date())
        e.surfaces["b"] = FXSurface(id: "b", rect: CGRect(x: 20, y: 5000, width: 350, height: 160), radius: 26)
        t = sim(e, seconds: 30, from: t)
        XCTAssertGreaterThan(e.stats.beads, 4)
        XCTAssertGreaterThan(e.wetness("b") ?? 0, 0.3, "water collects on a tile nobody is looking at")
    }
    func testSnowComesOffInClumpsThatCrumble() {
        let e = makeEngine(.snow); e.speed = 20
        var t = sim(e, seconds: 25, from: Date())
        e.shake(); t = sim(e, seconds: 0.05, from: t)
        let first = e.stats.falling
        XCTAssertGreaterThan(first, 1, "a slab breaks away in a few clumps")
        var most = first
        for _ in 0..<30 { t = sim(e, seconds: 0.03, from: t); most = max(most, e.stats.falling) }
        XCTAssertGreaterThan(most, first, "clumps split into smaller ones as they fall")
        t = sim(e, seconds: 4, from: t)
        XCTAssertEqual(e.stats.falling, 0, "everything lands or leaves the screen")
    }
    func testFullPileIsLowAndLumpyNotFlat() {
        let e = makeEngine(.snow); e.speed = 20
        _ = sim(e, seconds: 120, from: Date())
        let p = e.pileProfile("a") ?? []
        let mid = Array(p[(p.count / 4)..<(3 * p.count / 4)])
        XCTAssertLessThanOrEqual(mid.max() ?? 99, 8)
        XCTAssertGreaterThan((mid.max() ?? 0) - (mid.min() ?? 0), 1.5, "the top of a full pile is still uneven")
    }
    // MARK: Aviation text
    private var ak: TimeZone { TimeZone(identifier: "America/Anchorage")! }
    private var aviationNow: Date { ISO8601DateFormatter().date(from: "2026-11-28T18:10:00Z")! }
    func testMETARDecodesToPlainEnglish() {
        let raw = "METAR PANC 281753Z COR VRB06KT 10SM FEW050 00/M03 A2995 RMK AO2 SLP144 4/010 T00001033 10011 21011 53018 $"
        let t = Aviation.decodeMETAR(raw, tz: ak, now: aviationNow).map(\.text).joined(separator: "\n").lowercased()
        XCTAssertTrue(t.contains("wind variable at 6 knots"), t)
        XCTAssertTrue(t.contains("visibility 10 miles"), t)
        XCTAssertTrue(t.contains("few clouds at 5,000 ft"), t)
        XCTAssertTrue(t.contains("temperature 0 °c (32 °f), dew point -3 °c (27 °f)"), t)
        XCTAssertTrue(t.contains("29.95 inhg"), t)
        XCTAssertTrue(t.contains("vfr"), t)
        XCTAssertTrue(t.contains("sea-level pressure 1014.4 hpa"), t)
        let snow = Aviation.decodeMETAR("METAR PAFA 281753Z 02008G15KT 1 1/2SM -SN BR OVC008 M10/M12 A2990", tz: ak, now: aviationNow).map(\.text).joined(separator: "\n").lowercased()
        XCTAssertTrue(snow.contains("gusting to 15 knots"), snow); XCTAssertTrue(snow.contains("light snow"), snow)
        XCTAssertTrue(snow.contains("visibility 1 1/2 miles"), snow); XCTAssertTrue(snow.contains("ifr"), snow)
    }
    func testTAFDecodes() {
        let raw = "TAF PANC 281722Z 2818/2924 16007KT P6SM FEW020\n  FM282300 02004KT P6SM SCT250\n  FM290600 01003KT P6SM VCFG FEW004 SCT200\n  TEMPO 2900/2903 1SM -SN BKN008"
        let l = Aviation.decodeTAF(raw, tz: ak, now: aviationNow)
        let t = l.map(\.text).joined(separator: "\n")
        XCTAssertTrue(t.contains("Terminal forecast for PANC"), t)
        XCTAssertEqual(l.filter { $0.kind == .zone }.count, 4, "base + two FM groups + TEMPO")
        XCTAssertTrue(t.lowercased().contains("fog in the vicinity"), t)
        XCTAssertTrue(t.contains("Temporarily"), t)
    }
    func testAdvisoryDecodes() {
        let raw = "000\nWAAK49 PAWU 281318\nWA9O  \nFAIS WA 281315\nAIRMET SIERRA FOR IFR AND MT OBSC VALID UNTIL 282115\n.\nTANANA VLY FC\nW PABI OCNL VIS BLW 3SM -SN BR. NC.\n.\nTANANA VLY FC\nTIL 19Z SW PAMH-PAOR LN OCNL MOD TURB FL200-FL380. WKN.\n"
        let l = Aviation.decodeAdvisory(raw, tz: ak, now: aviationNow)
        let t = l.map(\.text).joined(separator: "\n")
        XCTAssertTrue(t.contains("AIRMET Sierra"), t)
        XCTAssertTrue(t.contains("Valid until"), t)
        XCTAssertTrue(t.contains("visibility below 3 miles"), t)
        XCTAssertTrue(t.contains("light snow mist"), t); XCTAssertTrue(t.contains("Tanana Valley (zone FC)"), t); XCTAssertTrue(t.contains("No change"), t)
        XCTAssertTrue(t.contains("20,000–38,000 ft"), t); XCTAssertTrue(t.contains("Until 19:00 UTC"), t)
        XCTAssertFalse(t.contains("WAAK49"))
        XCTAssertEqual(l.filter { $0.kind == .zone }.count, 2)
    }
    func testAirmetRegions() {
        XCTAssertEqual(Aviation.airmetCodes(lat: 64.8, lon: -147.7), ["WA9"])   // Fairbanks
        XCTAssertEqual(Aviation.airmetCodes(lat: 61.2, lon: -149.9), ["WA8"])   // Anchorage
        XCTAssertEqual(Aviation.airmetCodes(lat: 58.3, lon: -134.4), ["WA7"])   // Juneau
        XCTAssertEqual(Aviation.airmetCodes(lat: 41.9, lon: -87.6), ["WA3"])    // Chicago
        XCTAssertEqual(Aviation.airmetCodes(lat: 34.0, lon: -118.2), ["WA6"])   // Los Angeles
        XCTAssertEqual(Aviation.airmetCodes(lat: 42.4, lon: -71.1), ["WA1"])    // Boston
    }
    func testRadarProductsAndFrames() {
        let ak = RadarProduct.available(region: .alaska, station: "PABC")
        XCTAssertEqual(ak.count, RadarProduct.allCases.count)
        let sat = RadarProduct.available(region: nil, station: nil)
        XCTAssertEqual(Set(sat), Set(RadarProduct.allCases.filter(\.isSatellite)), "off the radar mosaics only satellite remains")
        XCTAssertFalse(RadarProduct.available(region: .conus, station: "KABR", daylight: false).contains(.visible), "no visible imagery at night")
        XCTAssertTrue(RadarProduct.available(region: .conus, station: "KABR", daylight: true).contains(.visible))
        let s = RadarProduct.siteVelocity.source(region: .conus, station: "KABR")!
        XCTAssertEqual(s.layer, "kabr_sr_bvel"); XCTAssertTrue(s.endpoint.hasSuffix("/kabr/kabr_sr_bvel/ows"))
        XCTAssertEqual(RadarProduct.baseReflectivity.source(region: .conus, station: nil)!.layer, "conus_bref_qcd")
        XCTAssertEqual(RadarProduct.infrared.source(region: nil, station: nil)!.layer, "global_longwave_imagery_mosaic")
        XCTAssertNil(RadarProduct.siteReflectivity.source(region: .conus, station: nil))
        let times = (0..<30).map { "t\($0)" }
        XCTAssertEqual(RadarFrameStore.thin(times, count: 10, stride: 3).last, "t29")
        XCTAssertEqual(RadarFrameStore.thin(times, count: 10, stride: 3).count, 10)
        XCTAssertEqual(RadarFrameStore.thin(times, count: 4, stride: 1), ["t26", "t27", "t28", "t29"])
        XCTAssertEqual(Set(RadarBase.allCases.map(\.title)).count, 3)
        let caps = "<Layer queryable=\"1\"><Name>pgua:pgua_bdhc</Name><Dimension name=\"time\">a</Dimension></Layer>"
        XCTAssertTrue(RadarFrameStore.publishes(caps, layer: "pgua_bdhc"))
        XCTAssertFalse(RadarFrameStore.publishes(caps, layer: "pgua_bdsa"), "Guam has no storm-total layer")
        XCTAssertTrue(RadarFrameStore.publishes("<Name>conus_bref_qcd</Name>", layer: "conus_bref_qcd"))
    }
    @MainActor func testRadarPlayerMovesSmoothlyBetweenFrames() async {
        let p = RadarPlayer()
        p.frames = ["2026-11-28T12:00:00Z", "2026-11-28T12:10:00Z", "2026-11-28T12:20:00Z"]
        p.position = 0.5
        XCTAssertEqual(p.currentDate, ISO8601DateFormatter().date(from: "2026-11-28T12:05:00Z"), "the time label slides between frames")
        p.position = 1.25
        XCTAssertEqual(p.currentDate, ISO8601DateFormatter().date(from: "2026-11-28T12:12:30Z"))
        p.position = 99; XCTAssertEqual(p.currentDate, ISO8601DateFormatter().date(from: "2026-11-28T12:20:00Z"), "clamped to the newest frame")
        p.index = 1; XCTAssertEqual(p.position, 1)
        // playback advances in small continuous steps, not whole frames
        p.position = 0; p.playing = true
        let task = Task { await p.run() }
        try? await Task.sleep(for: .milliseconds(300))
        task.cancel()
        XCTAssertGreaterThan(p.position, 0.2); XCTAssertLessThan(p.position, 1.0, "300 ms of playback moves less than one frame")
        XCTAssertNotEqual(p.position, p.position.rounded(), "and lands between frames")
    }
    func testThunderFlashes() {
        let e = makeEngine(.thunder); _ = sim(e, seconds: 40, from: Date())
        XCTAssertGreaterThan(e.stats.flashes, 0)
        let q = makeEngine(.thunder); q.mode = .reduced; _ = sim(q, seconds: 40, from: Date())
        XCTAssertEqual(q.stats.flashes, 0, "reduced mode suppresses lightning flashes")
    }
    func testOffModeSimulatesNothing() {
        let e = makeEngine(.snow); e.mode = .off; _ = sim(e, seconds: 10, from: Date())
        XCTAssertEqual(e.stats.maxPile, 0); XCTAssertEqual(e.stats.landers, 0)
    }
    func testOffscreenAndUnderHeaderTilesAreIgnored() {
        let e = makeEngine(.snow)
        e.surfaces = ["off": FXSurface(id: "off", rect: CGRect(x: 20, y: 2000, width: 350, height: 160), radius: 26),
                      "hdr": FXSurface(id: "hdr", rect: CGRect(x: 20, y: 10, width: 350, height: 160), radius: 26),
                      "pill": FXSurface(id: "pill", rect: CGRect(x: 100, y: 10, width: 190, height: 44), radius: 22, pinned: true)]
        _ = sim(e, seconds: 1, from: Date())
        XCTAssertEqual(e.stats.surfaces, 1, "only the pinned pill counts")
    }
    func testSkyPalette() {
        let day = SkyTheme.palette(altitude: 45, wx: WX.classify("Sunny")), night = SkyTheme.palette(altitude: -30, wx: WX.classify("Clear"))
        XCTAssertGreaterThan(day.luminance, night.luminance)
        XCTAssertGreaterThan(SkyTheme.palette(altitude: 45, wx: WX.classify("Heavy Snow")).luminance, SkyTheme.palette(altitude: 45, wx: WX.classify("Thunderstorms")).luminance)
    }

    func testFrameScheduleFollowsEngineLoad() {
        let e = FXEngine()
        e.apply(SkyState(wx: WX.scenario(.clear), altitude: 40, windX: 0)); e.snap()
        XCTAssertEqual(e.frameInterval, 1.0 / 24, accuracy: 0.001, "calm sky uses the slow frame rate")
        e.apply(SkyState(wx: WX.scenario(.heavyRain), altitude: 40, windX: 0)); e.snap()
        XCTAssertEqual(e.frameInterval, 1.0 / 60, accuracy: 0.001, "precipitation uses full rate")
        e.suspended = true
        XCTAssertEqual(e.frameInterval, 0.5, accuracy: 0.001, "covered by a sheet: near idle")
    }

    func testRadarRegions() {
        XCTAssertEqual(RadarRegion.of(lat: 61.2, lon: -149.9), .alaska)
        XCTAssertEqual(RadarRegion.of(lat: 21.3, lon: -157.9), .hawaii)
        XCTAssertEqual(RadarRegion.of(lat: 47.6, lon: -122.3), .conus)
        XCTAssertNil(RadarRegion.of(lat: 18.4, lon: -66.1), "Puerto Rico falls back to station imagery")
    }
}
