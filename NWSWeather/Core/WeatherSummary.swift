import Foundation

/// Plain-language summaries for Shortcuts and Siri.
extension WeatherSnapshot {
    func summary(units u: Units, place: String) -> String {
        let t = u.tStr(current.tempF), txt = current.text.isEmpty ? (hourly.first?.short ?? "") : current.text
        var s = "It's \(t) and \(txt.lowercased()) in \(place)."
        if let d = days.first { s += " Today's high is \(u.tStr(d.hi)) and the low is \(u.tStr(d.lo))." }
        if let w = hourly.prefix(12).max(by: { $0.pop < $1.pop }), w.pop >= 30 { s += " \(Int(w.pop.rounded()))% chance of precipitation in the next 12 hours." }
        if let a = alerts.first { s += " Alert: \(a.event)." }
        return s
    }
    func forecastText(units u: Units, days n: Int) -> String {
        days.prefix(max(1, n)).map { d in
            let name = d.isToday ? "Today" : d.start.formatted(.dateTime.weekday(.wide).locale(.current))
            return "\(name): \((d.day ?? d.night)?.short ?? ""), high \(u.tStr(d.hi)), low \(u.tStr(d.lo))" + (d.pop >= 20 ? ", \(Int(d.pop.rounded()))% precipitation" : "")
        }.joined(separator: "\n")
    }
    /// Highest chance of precipitation over the next `hours` hours, and what kind.
    func precipOutlook(hours: Int = 24) -> (pop: Double, kind: String) {
        let w = hourly.prefix(hours)
        let m = w.max(by: { $0.pop < $1.pop })
        let kind = (m?.wx.snow ?? 0) > (m?.wx.rain ?? 0) ? "snow" : "rain"
        return (m?.pop ?? 0, kind)
    }
}
