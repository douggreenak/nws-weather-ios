import AppIntents

private func resolve(_ e: PlaceEntity?) throws -> Place {
    if let p = e?.place ?? SharedStore.selectedPlace { return p }
    throw IntentError.noPlace
}
enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case noPlace, unavailable
    var localizedStringResource: LocalizedStringResource {
        switch self { case .noPlace: "Add a location in the Weather app first."; case .unavailable: "Weather isn't available right now. Check your connection and try again." }
    }
}
private func load(_ p: Place) async throws -> WeatherSnapshot {
    do { return try await WeatherLoader.snapshot(for: p) } catch { throw IntentError.unavailable }
}

struct CurrentWeatherIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Current Weather"
    static let description = IntentDescription("Reads the current conditions and today's outlook for a saved location. U.S. places use only the National Weather Service.")
    @Parameter(title: "Location") var place: PlaceEntity?
    static var parameterSummary: some ParameterSummary { Summary("Get weather for \(\.$place)") }
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let p = try resolve(place), s = try await load(p), text = s.summary(units: SharedStore.units, place: p.name)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct TemperatureIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Temperature"
    static let description = IntentDescription("Returns the current temperature as a number, in your chosen unit, for use in other shortcuts.")
    @Parameter(title: "Location") var place: PlaceEntity?
    static var parameterSummary: some ParameterSummary { Summary("Get temperature in \(\.$place)") }
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let p = try resolve(place), s = try await load(p), u = SharedStore.units, t = u.t(s.current.tempF)
        return .result(value: t, dialog: "It's \(t)\(u.temp.rawValue) in \(p.name).")
    }
}

struct ForecastIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Forecast"
    static let description = IntentDescription("Returns the daily forecast for the next few days.")
    @Parameter(title: "Location") var place: PlaceEntity?
    @Parameter(title: "Days", default: 3, inclusiveRange: (1, 7)) var days: Int
    static var parameterSummary: some ParameterSummary { Summary("Get \(\.$days)-day forecast for \(\.$place)") }
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let p = try resolve(place), s = try await load(p), text = s.forecastText(units: SharedStore.units, days: days)
        return .result(value: text, dialog: IntentDialog(stringLiteral: "Forecast for \(p.name):\n\(text)"))
    }
}

struct RainCheckIntent: AppIntent {
    static let title: LocalizedStringResource = "Will It Rain or Snow?"
    static let description = IntentDescription("Checks the chance of precipitation over the next 24 hours. Returns true if it's 40% or higher.")
    @Parameter(title: "Location") var place: PlaceEntity?
    static var parameterSummary: some ParameterSummary { Summary("Will it rain or snow in \(\.$place)") }
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let p = try resolve(place), s = try await load(p), o = s.precipOutlook()
        let likely = o.pop >= 40
        let d: String = likely ? "Yes — up to \(Int(o.pop.rounded()))% chance of \(o.kind) in \(p.name) in the next 24 hours." : "Unlikely in \(p.name). The chance of precipitation stays under \(max(Int(o.pop.rounded()), 1) + 1)% for the next 24 hours."
        return .result(value: likely, dialog: IntentDialog(stringLiteral: d))
    }
}

struct OpenLocationIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Location"
    static let description = IntentDescription("Opens the Weather app on a saved location.")
    static let openAppWhenRun = true
    @Parameter(title: "Location") var place: PlaceEntity
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$place) in Weather") }
    func perform() async throws -> some IntentResult {
        SharedStore.pendingSelect = UUID(uuidString: place.id)
        return .result()
    }
}

struct WeatherShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CurrentWeatherIntent(), phrases: ["What's the weather in \(.applicationName)", "Get the weather with \(.applicationName)", "\(.applicationName) weather"], shortTitle: "Current Weather", systemImageName: "cloud.sun.fill")
        AppShortcut(intent: ForecastIntent(), phrases: ["Get the forecast in \(.applicationName)", "\(.applicationName) forecast"], shortTitle: "Forecast", systemImageName: "calendar")
        AppShortcut(intent: RainCheckIntent(), phrases: ["Will it rain in \(.applicationName)", "Is it going to rain with \(.applicationName)"], shortTitle: "Rain or Snow?", systemImageName: "cloud.rain.fill")
        AppShortcut(intent: TemperatureIntent(), phrases: ["What's the temperature in \(.applicationName)"], shortTitle: "Temperature", systemImageName: "thermometer.medium")
        AppShortcut(intent: OpenLocationIntent(), phrases: ["Open a location in \(.applicationName)"], shortTitle: "Open Location", systemImageName: "location.fill")
    }
}
