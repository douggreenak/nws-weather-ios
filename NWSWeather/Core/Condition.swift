import Foundation

/// A weather condition reduced to the quantities the UI and effects engine care about.
/// Built from NWS `shortForecast` / observation text so all inputs come from the National Weather Service.
struct WX: Equatable, Sendable {
    var sky = 0.5          // 0 clear ... 1 overcast
    var rain = 0.0         // 0...1 intensity
    var snow = 0.0
    var ice = 0.0          // freezing rain
    var fog = 0.0
    var haze = 0.0
    var wind = 0.0
    var thunder = false
    var hail = false
    var tornado = false
    var label = ""

    var isPrecipitating: Bool { rain > 0 || snow > 0 }

    static func classify(_ text: String, pop: Double? = nil) -> WX {
        let t = text.lowercased()
        var w = WX(); w.label = text
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }

        if has("cloudy|overcast") { w.sky = has("mostly cloudy") ? 0.8 : 1 }
        if has("partly (cloudy|sunny|clear)|scattered clouds|variable cloud") { w.sky = 0.5 }
        if has("mostly (sunny|clear)|few clouds|fair|a few clouds") { w.sky = 0.22 }
        if has("\\b(sunny|clear)\\b") && !has("mostly|partly") { w.sky = 0.05 }
        if has("rain|snow|drizzle|shower|thunder|storm|sleet|fog|freezing|overcast|wintry") { w.sky = max(w.sky, 0.9) }

        var k = 0.65
        if has("light|slight|flurr|drizzle|sprinkle") { k = 0.35 }
        if has("heavy|blizzard|downpour|torrential") { k = 1 }
        let chance = has("chance|slight|isolated|scattered")
        if chance, let p = pop, p < 35 { k = 0 }
        else if chance { k = min(k, 0.5) }
        if has("shower") { k = min(k, 0.75) }

        let rainy = has("rain|shower|drizzle|sprinkle|thunder|t-storm|downpour")
        let snowy = has("snow|flurr|blizzard")
        if rainy { w.rain = k }
        if snowy { w.snow = k }
        if has("sleet|wintry|ice pellet|rain and snow|snow and rain") { w.rain = max(w.rain, k * 0.8); w.snow = max(w.snow, k * 0.8) }
        if has("freezing rain|freezing drizzle") { w.rain = max(w.rain, k); w.ice = 1 }
        if has("thunder|t-storm") && k > 0 { w.thunder = true; w.rain = max(w.rain, 0.8) }
        if has("hail") { w.hail = true }
        if has("fog|mist") { w.fog = has("dense") ? 1 : 0.6 }
        if has("haze|smoke|dust") { w.haze = 0.6 }
        if has("windy|breezy|blustery|wind|blizzard") { w.wind = has("windy|blizzard|high wind|damaging") ? 0.9 : 0.4 }
        if has("tornado|funnel") { w.tornado = true }
        return w
    }

    /// SF Symbol name (rendered multicolor, like Apple's own Weather app).
    func symbol(isDay: Bool) -> String {
        if tornado { return "tornado" }
        if thunder { return "cloud.bolt.rain.fill" }
        if rain > 0 && snow > 0 { return "cloud.sleet.fill" }
        if ice > 0 { return "cloud.sleet.fill" }
        if hail { return "cloud.hail.fill" }
        if snow > 0 { return snow > 0.85 ? "wind.snow" : "cloud.snow.fill" }
        if rain > 0 {
            if rain > 0.85 { return "cloud.heavyrain.fill" }
            if rain < 0.45 { return sky < 0.7 ? (isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill") : "cloud.drizzle.fill" }
            return sky < 0.7 ? (isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill") : "cloud.rain.fill"
        }
        if fog > 0 { return "cloud.fog.fill" }
        if haze > 0 { return isDay ? "sun.haze.fill" : "moon.haze.fill" }
        if wind > 0.7 && sky < 0.6 { return "wind" }
        if sky <= 0.12 { return isDay ? "sun.max.fill" : "moon.stars.fill" }
        if sky < 0.9 { return isDay ? "cloud.sun.fill" : "cloud.moon.fill" }
        return "cloud.fill"
    }

    static func scenario(_ s: SimScenario) -> WX {
        var w = classify(s.forecastText)
        if s == .windy { w.wind = 0.9 }
        if s == .blizzard { w.snow = 1; w.wind = 0.9 }
        return w
    }
}

enum SimScenario: String, CaseIterable, Identifiable, Sendable {
    case clear, partly, cloudy, lightRain, rain, heavyRain, thunder, lightSnow, snow, blizzard, sleet, freezingRain, fog, haze, windy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clear: "Sunny"; case .partly: "Partly Cloudy"; case .cloudy: "Overcast"; case .lightRain: "Light Rain"
        case .rain: "Rain"; case .heavyRain: "Heavy Rain"; case .thunder: "Thunderstorm"; case .lightSnow: "Light Snow"
        case .snow: "Snow"; case .blizzard: "Blizzard"; case .sleet: "Sleet"; case .freezingRain: "Freezing Rain"
        case .fog: "Fog"; case .haze: "Haze"; case .windy: "Windy"
        }
    }
    var forecastText: String {
        switch self {
        case .clear: "Sunny"; case .partly: "Partly Cloudy"; case .cloudy: "Overcast"; case .lightRain: "Light Rain"
        case .rain: "Rain"; case .heavyRain: "Heavy Rain"; case .thunder: "Thunderstorms"; case .lightSnow: "Light Snow"
        case .snow: "Snow"; case .blizzard: "Heavy Snow and Blowing Snow"; case .sleet: "Rain And Snow"
        case .freezingRain: "Freezing Rain"; case .fog: "Dense Fog"; case .haze: "Haze"; case .windy: "Mostly Sunny and Windy"
        }
    }
}
