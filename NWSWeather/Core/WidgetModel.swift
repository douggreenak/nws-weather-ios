import Foundation

/// A compact copy of a forecast for widgets.
struct WidgetWeather: Sendable {
    struct Hour: Identifiable, Sendable { let id: Date; let tempF: Double; let symbol: String; let pop: Double }
    struct Day: Identifiable, Sendable { let id: Date; let name: String; let symbol: String; let hi: Double, lo: Double; let pop: Double }
    var name: String
    var tempF: Double
    var text: String
    var symbol: String
    var hi: Double?, lo: Double?
    var wx: WX
    var lat: Double, lon: Double
    var hourly: [Hour]
    var daily: [Day]
    var alert: String?
    var source: String
    var units: Units

    init(_ s: WeatherSnapshot, place: Place, units: Units, at date: Date = Date()) {
        name = place.name
        tempF = s.current.tempF
        text = s.current.text.isEmpty ? (s.hourly.first?.short ?? "") : s.current.text
        lat = place.lat; lon = place.lon
        wx = s.current.wx
        let day = Astro.sunAltitude(date, lat: place.lat, lon: place.lon) > -1
        symbol = wx.symbol(isDay: day)
        hi = s.days.first?.hi; lo = s.days.first?.lo
        hourly = s.hourly.filter { $0.end > date }.prefix(12).map { Hour(id: $0.start, tempF: $0.tempF, symbol: $0.wx.symbol(isDay: $0.isDay), pop: $0.pop) }
        daily = s.days.prefix(7).map { d in
            Day(id: d.start, name: d.isToday ? "Today" : d.start.formatted(.dateTime.weekday(.abbreviated)), symbol: d.wx.symbol(isDay: true), hi: d.hi, lo: d.lo, pop: d.pop)
        }
        alert = s.alerts.first?.event
        source = s.usesNWS ? "NWS" : "Open-Meteo"
        self.units = units
    }
    var altitude: Double { Astro.sunAltitude(Date(), lat: lat, lon: lon) }
}
