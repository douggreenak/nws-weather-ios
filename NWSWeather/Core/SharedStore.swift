import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Settings shared between the app, its widgets and its Shortcuts actions through an App Group.
/// Falls back to the app's own defaults if the group is unavailable (unsigned builds, unit tests).
enum SharedStore {
    static let group = "group.app.nwsweather.NWSWeather"
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    static func savePlaces(_ places: [Place]) {
        if let d = try? JSONEncoder().encode(places) { defaults.set(d, forKey: "places") }
        reloadWidgets()
    }
    static func saveSelected(_ id: UUID) { defaults.set(id.uuidString, forKey: "selectedID") }
    static func saveUnits(_ u: Units) {
        for d in [UserDefaults.standard, defaults] { d.set(u.temp.rawValue, forKey: "unit.temp"); d.set(u.system.rawValue, forKey: "unit.system") }
        reloadWidgets()
    }
    static func reloadWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static var places: [Place] {
        for d in [defaults, UserDefaults.standard] {
            if let data = d.data(forKey: "places"), let p = try? JSONDecoder().decode([Place].self, from: data), !p.isEmpty { return p }
        }
        return []
    }
    static var selectedID: UUID? { defaults.string(forKey: "selectedID").flatMap(UUID.init) }
    static var selectedPlace: Place? { let p = places; return p.first { $0.id == selectedID } ?? p.first }
    static var units: Units {
        var u = Units()
        let d = defaults
        if let raw = d.string(forKey: "unit.temp"), let t = TempUnit(rawValue: raw) { u.temp = t }
        if let raw = d.string(forKey: "unit.system"), let s = UnitSystem(rawValue: raw) { u.system = s }
        return u
    }
    /// A location a Shortcut or widget tap asked the app to show.
    static var pendingSelect: UUID? {
        get { defaults.string(forKey: "pendingSelect").flatMap(UUID.init) }
        set { defaults.set(newValue?.uuidString, forKey: "pendingSelect") }
    }
}
