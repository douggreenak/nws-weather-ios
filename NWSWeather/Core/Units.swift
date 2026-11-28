import Foundation
import SwiftUI

enum TempUnit: String, CaseIterable, Identifiable { case f = "°F", c = "°C"; var id: String { rawValue } }
enum UnitSystem: String, CaseIterable, Identifiable { case imperial = "Imperial", metric = "Metric"; var id: String { rawValue } }

struct Units: Equatable {
    var temp: TempUnit = .f
    var system: UnitSystem = .imperial

    func t(_ f: Double) -> Int { Int((temp == .f ? f : (f - 32) * 5 / 9).rounded()) }
    func tStr(_ f: Double?) -> String { f.map { "\(t($0))°" } ?? "--" }
    func tDelta(_ f: Double) -> Int { Int((temp == .f ? f : f * 5 / 9).rounded()) }

    func speed(_ mph: Double) -> Int { Int((system == .imperial ? mph : mph * 1.609344).rounded()) }
    var speedUnit: String { system == .imperial ? "mph" : "km/h" }
    func speedStr(_ mph: Double) -> String { "\(speed(mph)) \(speedUnit)" }

    func pressure(_ pa: Double) -> String { system == .imperial ? String(format: "%.2f", pa * 0.0002953) : String(format: "%.0f", pa / 100) }
    var pressureUnit: String { system == .imperial ? "inHg" : "hPa" }

    func visibility(_ m: Double) -> String {
        if system == .imperial { let mi = m / 1609.344; return mi >= 9.9 ? "10+" : String(format: mi < 3 ? "%.1f" : "%.0f", mi) }
        let km = m / 1000; return km >= 15.9 ? "16+" : String(format: km < 5 ? "%.1f" : "%.0f", km)
    }
    var distUnit: String { system == .imperial ? "mi" : "km" }

    func precip(_ mm: Double) -> String {
        system == .imperial ? String(format: "%.2f", mm / 25.4) : String(format: mm < 10 ? "%.1f" : "%.0f", mm)
    }
    func snow(_ mm: Double) -> String {
        system == .imperial ? String(format: "%.1f", mm / 25.4) : String(format: "%.0f", mm / 10)
    }
    var precipUnit: String { system == .imperial ? "in" : "mm" }
    var snowUnit: String { system == .imperial ? "in" : "cm" }
}

func cardinal(_ deg: Double) -> String {
    let c = ["N","NNE","NE","ENE","E","ESE","SE","SSE","S","SSW","SW","WSW","W","WNW","NW","NNW"]
    return c[Int((deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 22.5 + 0.5) % 16]
}
func cardinalToDeg(_ s: String?) -> Double? {
    let c = ["N","NNE","NE","ENE","E","ESE","SE","SSE","S","SSW","SW","WSW","W","WNW","NW","NNW"]
    guard let s, let i = c.firstIndex(of: s.uppercased()) else { return nil }
    return Double(i) * 22.5
}
