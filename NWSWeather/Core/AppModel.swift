import SwiftUI
import Observation
import WidgetKit

enum EffectsMode: String, CaseIterable, Identifiable { case full = "Full", reduced = "Reduced", off = "Off"; var id: String { rawValue } }
enum SimTime: String, CaseIterable, Identifiable {
    case auto = "Live", day = "Day", dusk = "Dusk", night = "Night"; var id: String { rawValue }
    var altitude: Double? { switch self { case .auto: nil; case .day: 45; case .dusk: 1; case .night: -30 } }
}

/// What the sky/effects layer needs to know right now.
struct SkyState: Equatable {
    var wx: WX
    var altitude: Double
    var windX: Double      // -1...1 horizontal lean of precipitation
    var tempF: Double = 50 // drives frost
    var isDay: Bool { altitude > -1 }
}

@MainActor @Observable
final class AppModel {
    // Persistent
    var places: [Place] { didSet { savePlaces() } }
    var selectedID: UUID { didSet { SharedStore.saveSelected(selectedID) } }
    var units = Units() { didSet { SharedStore.saveUnits(units) } }
    var effects: EffectsMode { didSet { UserDefaults.standard.set(effects.rawValue, forKey: "effects") } }

    // Runtime
    var snapshots: [UUID: WeatherSnapshot] = [:]
    var loading: Set<UUID> = []
    var errors: [UUID: String] = [:]
    var quick: [UUID: (tempF: Double, wx: WX, isDay: Bool)] = [:]
    var history: [UUID: [ObsPoint]] = [:]
    var toastText: String?
    var now = Date()

    // Simulator
    // Simulator choices belong to one place each, so previewing a blizzard in one location never leaks into another.
    var simByPlace: [UUID: SimScenario] = [:]
    var simTimeByPlace: [UUID: SimTime] = [:]
    var sim: SimScenario? { get { simByPlace[selectedID] } set { simByPlace[selectedID] = newValue } }
    var simTime: SimTime { get { simTimeByPlace[selectedID] ?? .auto } set { simTimeByPlace[selectedID] = newValue } }
    var timelapse: Double = 1

    let fx = FXEngine()
    private let location = LocationService()
    private let client = NWSClient.shared

    init() {
        let d = UserDefaults.standard
        var list: [Place] = []
        if let data = d.data(forKey: "places"), let p = try? JSONDecoder().decode([Place].self, from: data) { list = p }
        // Test/demo hook: -demoPlace "Anchorage"
        if let demo = d.string(forKey: "demoPlace"), let c = Cities.all.first(where: { $0.name == demo }) { list = [c] }
        // Demo hook: -demoPlaceIntl "Tokyo|JP|35.6762|139.6503|Japan"
        if let spec = d.string(forKey: "demoPlaceIntl")?.split(separator: "|").map(String.init), spec.count >= 4, let la = Double(spec[2]), let lo = Double(spec[3]) {
            var p = Place(name: spec[0], state: spec.count > 4 ? spec[4] : "", lat: la, lon: lo); p.countryCode = spec[1]; list = [p]
        }
        if list.isEmpty { list = [Cities.all.first(where: { $0.name == "Chicago" })!] }
        // Demo hook: -demoPlaces "Anchorage,Seattle,Miami" -demoSelect Seattle
        if let names = d.string(forKey: "demoPlaces") {
            let l = names.split(separator: ",").compactMap { n in Cities.all.first { $0.name == n.trimmingCharacters(in: .whitespaces) } }
            if !l.isEmpty { list = l }
        }
        places = list
        SharedStore.savePlaces(list); SharedStore.saveSelected(list.first(where: { $0.name == d.string(forKey: "demoSelect") })?.id ?? list[0].id)
        selectedID = list.first(where: { $0.name == d.string(forKey: "demoSelect") })?.id ?? list[0].id
        effects = EffectsMode(rawValue: d.string(forKey: "effectsMode") ?? d.string(forKey: "effects") ?? "") ?? (UIAccessibility.isReduceMotionEnabled ? .reduced : .full)

        var u = Units()
        if let raw = d.string(forKey: "unit.temp"), let t = TempUnit(rawValue: raw) { u.temp = t }
        if let raw = d.string(forKey: "unit.system"), let s = UnitSystem(rawValue: raw) { u.system = s }
        units = u
        if let s = d.string(forKey: "sim"), let sc = SimScenario(rawValue: s) { sim = sc }
        if let t = d.string(forKey: "simTime"), let st = SimTime(rawValue: t) { simTime = st }
        let tl = d.double(forKey: "timelapse"); if tl > 0 { timelapse = tl }
    }

    var selectedIndex: Int { places.firstIndex { $0.id == selectedID } ?? 0 }
    var selectedPlace: Place { places[selectedIndex] }
    var selectedSnapshot: WeatherSnapshot? { snapshots[selectedID] }

    private func savePlaces() {
        if let d = try? JSONEncoder().encode(places) { UserDefaults.standard.set(d, forKey: "places") }
        SharedStore.savePlaces(places)
    }

    // MARK: Loading

    func load(_ place: Place, force: Bool = false) async {
        if loading.contains(place.id) { return }
        if !force, let s = snapshots[place.id], Date().timeIntervalSince(s.fetchedAt) < 300 { return }
        loading.insert(place.id); errors[place.id] = nil
        defer { loading.remove(place.id) }
        // Show the last forecast from disk straight away; the fresh one replaces it when it arrives.
        if snapshots[place.id] == nil, var cached = try? await fetchSnapshot(place, cacheOnly: true) {
            cached.fetchedAt = .distantPast      // shown immediately, but still due a refresh
            if snapshots[place.id] == nil { snapshots[place.id] = cached; now = Date() }
        }
        do {
            if force { await client.clearCache() }
            let snap = try await fetchSnapshot(place)
            snapshots[place.id] = snap
            now = Date()
            // A GPS place takes the NWS-reported nearest city as its name.
            if place.isCurrentLocation, let i = places.firstIndex(where: { $0.id == place.id }), !snap.city.isEmpty {
                places[i].name = snap.city; places[i].state = snap.state
            }
        } catch is CancellationError {
        } catch {
            errors[place.id] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func fetchSnapshot(_ place: Place, cacheOnly: Bool = false) async throws -> WeatherSnapshot { try await WeatherLoader.snapshot(for: place, cacheOnly: cacheOnly) }

    /// A Shortcut asked the app to open a particular location.
    func applyPendingSelection() {
        guard let id = SharedStore.pendingSelect else { return }
        SharedStore.pendingSelect = nil
        if places.contains(where: { $0.id == id }) { selectedID = id }
    }

    func refreshSelected(force: Bool = true) { let p = selectedPlace; Task { await load(p, force: force) } }
    func loadAllStale() { for p in places { Task { await load(p) } } }

    func loadHistory(for place: Place) async -> [ObsPoint] {
        guard let id = snapshots[place.id]?.current.stationId else { return [] }
        let h = await client.loadHistory(stationId: id)
        history[place.id] = h
        return h
    }

    func loadAviation(for place: Place) async -> AviationBundle? {
        guard let snap = snapshots[place.id], snap.usesNWS, let id = snap.current.stationId else { return nil }
        return await client.loadAviation(stationId: id, lat: snap.lat, lon: snap.lon)
    }

    func loadQuick(_ place: Place) async {
        if let s = snapshots[place.id] { quick[place.id] = (s.current.tempF, s.current.wx, Astro.sunAltitude(Date(), lat: place.lat, lon: place.lon) > -1); return }
        if place.usesNWS, let q = await client.quickLook(lat: place.lat, lon: place.lon) { quick[place.id] = q }
        else if let q = await OpenMeteo.quickLook(lat: place.lat, lon: place.lon) { quick[place.id] = q }
    }

    // MARK: Places

    func select(_ p: Place) { selectedID = p.id }

    func add(_ p: Place) {
        if let existing = places.first(where: { abs($0.lat - p.lat) < 0.02 && abs($0.lon - p.lon) < 0.02 }) { selectedID = existing.id; return }
        places.append(p); selectedID = p.id
    }

    func remove(_ p: Place) {
        guard places.count > 1, let i = places.firstIndex(of: p) else { toast("Keep at least one location"); return }
        places.remove(at: i)
        snapshots[p.id] = nil
        if selectedID == p.id { selectedID = places[min(i, places.count - 1)].id }
    }

    /// Where the user is (last GPS fix), used to sort search results by distance. Falls back to the selected place.
    var userCoord: (lat: Double, lon: Double)? {
        get { let d = UserDefaults.standard; return d.object(forKey: "userLat") == nil ? nil : (d.double(forKey: "userLat"), d.double(forKey: "userLon")) }
        set { if let v = newValue { UserDefaults.standard.set(v.lat, forKey: "userLat"); UserDefaults.standard.set(v.lon, forKey: "userLon") } }
    }
    var referencePoint: (lat: Double, lon: Double)? {
        if let u = userCoord { return u }
        return places.first(where: { $0.id == selectedID }).map { ($0.lat, $0.lon) }
    }
    /// Refresh the reference point quietly (never triggers a permission prompt).
    func refreshUserCoord() async {
        guard location.isAuthorized, let loc = try? await location.requestOnce() else { return }
        userCoord = (loc.coordinate.latitude, loc.coordinate.longitude)
    }

    func useMyLocation() async {
        do {
            let loc = try await location.requestOnce()
            userCoord = (loc.coordinate.latitude, loc.coordinate.longitude)
            var p = Place(name: "My Location", state: "", lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, isCurrentLocation: true)
            if let i = places.firstIndex(where: { $0.isCurrentLocation }) { p.id = places[i].id; places[i] = p } else { places.insert(p, at: 0) }
            selectedID = p.id
            await load(p, force: true)
        } catch { toast((error as? LocalizedError)?.errorDescription ?? "Couldn't get your location.") }
    }

    func toast(_ s: String) {
        toastText = s
        Task { try? await Task.sleep(for: .seconds(3)); if toastText == s { toastText = nil } }
    }

    // MARK: Sky state

    func sky(for place: Place) -> SkyState {
        let snap = snapshots[place.id]
        let date = now
        let alt = (simTimeByPlace[place.id] ?? .auto).altitude ?? Astro.sunAltitude(date, lat: place.lat, lon: place.lon)
        var wx = snap?.current.wx ?? WX(sky: 0.5)
        var windX = 0.0
        if let deg = snap?.current.windDeg, let mph = snap?.current.windMph { windX = -sin(deg * .pi / 180) * min(1, mph / 25) }
        if let sim = simByPlace[place.id] { wx = WX.scenario(sim); if windX == 0 { windX = 0.35 } }
        let temp = snap?.current.tempF ?? 50     // the temperature shown on screen, so frost only appears when it is actually freezing
        return SkyState(wx: wx, altitude: alt, windX: windX, tempF: temp)
    }
}
