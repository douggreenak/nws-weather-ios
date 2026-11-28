import WidgetKit
import SwiftUI
import AppIntents

// MARK: Configuration
struct SelectPlaceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Location"
    static let description = IntentDescription("Choose which saved location the widget shows.")
    @Parameter(title: "Location") var place: PlaceEntity?
}

// MARK: Timeline
struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry { WeatherEntry(date: .now, weather: Self.sample, placeID: nil) }

    func snapshot(for configuration: SelectPlaceIntent, in context: Context) async -> WeatherEntry {
        if context.isPreview { return WeatherEntry(date: .now, weather: Self.sample, placeID: nil) }
        return await entries(for: configuration).first ?? WeatherEntry(date: .now, weather: nil, placeID: nil)
    }

    func timeline(for configuration: SelectPlaceIntent, in context: Context) async -> Timeline<WeatherEntry> {
        let e = await entries(for: configuration)
        return Timeline(entries: e, policy: .after(Date().addingTimeInterval(30 * 60)))
    }

    /// One entry now, then one per upcoming hour built from the same forecast, so the widget keeps moving between network refreshes.
    private func entries(for c: SelectPlaceIntent) async -> [WeatherEntry] {
        let places = SharedStore.places
        guard let place = places.first(where: { $0.id.uuidString == c.place?.id }) ?? SharedStore.selectedPlace else { return [WeatherEntry(date: .now, weather: nil, placeID: nil)] }
        let units = SharedStore.units
        guard let snap = try? await WeatherLoader.snapshot(for: place) else {
            if let cached = try? await WeatherLoader.snapshot(for: place, cacheOnly: true) { return [WeatherEntry(date: .now, weather: WidgetWeather(cached, place: place, units: units), placeID: place.id.uuidString)] }
            return [WeatherEntry(date: .now, weather: nil, placeID: place.id.uuidString)]
        }
        var out = [WeatherEntry(date: .now, weather: WidgetWeather(snap, place: place, units: units), placeID: place.id.uuidString)]
        let cal = Calendar.current
        for h in 1...5 {
            guard let d = cal.date(byAdding: .hour, value: h, to: cal.dateInterval(of: .hour, for: .now)?.start ?? .now),
                  let p = snap.hourly.first(where: { $0.start <= d && d < $0.end }) else { continue }
            var w = WidgetWeather(snap, place: place, units: units, at: d)
            w.tempF = p.tempF; w.text = p.short; w.wx = p.wx; w.symbol = p.wx.symbol(isDay: p.isDay)
            w.hourly = w.hourly.filter { $0.id >= p.start }
            out.append(WeatherEntry(date: d, weather: w, placeID: place.id.uuidString))
        }
        return out
    }

    static var sample: WidgetWeather {
        WidgetWeather(sampleOf: Date())
    }
}

// MARK: Widget
struct WeatherWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WeatherWidget", intent: SelectPlaceIntent.self, provider: Provider()) { WeatherWidgetView(entry: $0) }
            .configurationDisplayName("Snowflake")
            .description("Current conditions and forecast for a saved location. U.S. places use only the National Weather Service.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct NWSWeatherWidgets: WidgetBundle {
    var body: some Widget { WeatherWidget() }
}
