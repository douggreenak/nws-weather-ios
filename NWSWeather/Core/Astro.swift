import Foundation

/// Local astronomy math (no data source involved): solar position, sunrise/sunset, moon phase.
enum Astro {
    private static let rad = Double.pi / 180
    private static let dayMs = 86_400_000.0
    private static let j1970 = 2440588.0, j2000 = 2451545.0, j0 = 0.0009
    private static let obliq = rad * 23.4397

    private static func toJ(_ d: Date) -> Double { d.timeIntervalSince1970 * 1000 / dayMs - 0.5 + j1970 }
    private static func fromJ(_ j: Double) -> Date { Date(timeIntervalSince1970: (j + 0.5 - j1970) * dayMs / 1000) }
    private static func decl(_ l: Double) -> Double { asin(sin(l) * sin(obliq)) }
    private static func ra(_ l: Double) -> Double { atan2(sin(l) * cos(obliq), cos(l)) }
    private static func anomaly(_ d: Double) -> Double { rad * (357.5291 + 0.98560028 * d) }
    private static func eclLon(_ m: Double) -> Double {
        let c = rad * (1.9148 * sin(m) + 0.02 * sin(2 * m) + 0.0003 * sin(3 * m))
        return m + c + rad * 102.9372 + .pi
    }
    private static func transit(_ ds: Double, _ m: Double, _ l: Double) -> Double { j2000 + ds + 0.0053 * sin(m) - 0.0069 * sin(2 * l) }

    /// Sun altitude in degrees.
    static func sunAltitude(_ date: Date, lat: Double, lon: Double) -> Double {
        let lw = rad * -lon, phi = rad * lat, d = toJ(date) - j2000
        let m = anomaly(d), l = eclLon(m)
        let h = rad * (280.16 + 360.9856235 * d) - lw - ra(l)
        return asin(sin(phi) * sin(decl(l)) + cos(phi) * cos(decl(l)) * cos(h)) / rad
    }

    struct SunTimes { var sunrise: Date?; var sunset: Date?; var noon: Date; var polar: Polar? }
    enum Polar { case day, night }

    static func sunTimes(_ date: Date, lat: Double, lon: Double) -> SunTimes {
        let lw = rad * -lon, phi = rad * lat, d = toJ(date) - j2000
        let n = (d - j0 - lw / (2 * .pi)).rounded()
        let ds = j0 + lw / (2 * .pi) + n
        let m = anomaly(ds), l = eclLon(m), dec = decl(l), noon = transit(ds, m, l)
        let cosH = (sin(-0.833 * rad) - sin(phi) * sin(dec)) / (cos(phi) * cos(dec))
        if cosH > 1 { return SunTimes(sunrise: nil, sunset: nil, noon: fromJ(noon), polar: .night) }
        if cosH < -1 { return SunTimes(sunrise: nil, sunset: nil, noon: fromJ(noon), polar: .day) }
        let w = acos(cosH)
        let a = j0 + (w + lw) / (2 * .pi) + n
        let set = transit(a, m, l)
        return SunTimes(sunrise: fromJ(noon - (set - noon)), sunset: fromJ(set), noon: fromJ(noon), polar: nil)
    }

    struct SunEvent: Hashable { enum Kind { case sunrise, sunset }; let kind: Kind; let time: Date }
    static func sunEvents(from t0: Date, to t1: Date, lat: Double, lon: Double) -> [SunEvent] {
        var out: [SunEvent] = []
        var t = t0.addingTimeInterval(-86400)
        while t <= t1.addingTimeInterval(86400) {
            let s = sunTimes(t, lat: lat, lon: lon)
            for (k, v) in [(SunEvent.Kind.sunrise, s.sunrise), (.sunset, s.sunset)] {
                if let v, v >= t0, v < t1, !out.contains(where: { abs($0.time.timeIntervalSince(v)) < 60 }) { out.append(SunEvent(kind: k, time: v)) }
            }
            t = t.addingTimeInterval(86400)
        }
        return out.sorted { $0.time < $1.time }
    }

    struct Moon { let phase: Double; let illumination: Double; let name: String; let nextFull: Date; let nextNew: Date }
    static func moon(_ date: Date) -> Moon {
        let syn = 29.530588853, new0 = Date(timeIntervalSince1970: 947182440) // 2000-01-06 18:14 UTC
        let days = date.timeIntervalSince(new0) / 86400
        var age = days.truncatingRemainder(dividingBy: syn); if age < 0 { age += syn }
        let phase = age / syn
        let names = ["New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous", "Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent"]
        let name = names[Int((phase * 8).rounded()) % 8]
        func next(_ target: Double) -> Date { var d = target - phase; if d <= 0 { d += 1 }; return date.addingTimeInterval(d * syn * 86400) }
        return Moon(phase: phase, illumination: (1 - cos(2 * .pi * phase)) / 2, name: name, nextFull: next(0.5), nextNew: next(0))
    }
}
