import WidgetKit
import SwiftUI

struct WeatherEntry: TimelineEntry {
    let date: Date
    let weather: WidgetWeather?
    let placeID: String?
}


extension WidgetWeather {
    static var placeholder: WidgetWeather {
        let now = Date()
        var w = WidgetWeather(sampleOf: now)
        w.name = "Weather"; return w
    }
    init(sampleOf now: Date) {
        name = "Anchorage"; tempF = 41; text = "Partly Cloudy"; symbol = "cloud.sun.fill"; hi = 46; lo = 33
        wx = WX(); lat = 61.2; lon = -149.9; alert = nil; source = "NWS"; units = SharedStore.units
        let syms = ["cloud.sun.fill", "cloud.fill", "cloud.rain.fill", "cloud.sun.fill", "sun.max.fill", "cloud.fill"]
        hourly = (0..<6).map { Hour(id: now.addingTimeInterval(Double($0) * 3600), tempF: 41 + Double($0), symbol: syms[$0], pop: $0 == 2 ? 40 : 10) }
        let days = ["Today", "Tue", "Wed", "Thu", "Fri"]
        daily = (0..<5).map { Day(id: now.addingTimeInterval(Double($0) * 86400), name: days[$0], symbol: syms[$0], hi: 46 - Double($0), lo: 33 + Double($0), pop: $0 == 2 ? 60 : 10) }
    }
}

// MARK: Views
struct WeatherWidgetView: View {
    @Environment(\.widgetFamily) private var envFamily
    let entry: WeatherEntry
    var familyOverride: WidgetFamily? = nil   // lets the in-app gallery draw every size
    private var family: WidgetFamily { familyOverride ?? envFamily }

    private var palette: SkyPalette {
        guard let w = entry.weather else { return SkyTheme.palette(altitude: 30, wx: WX()) }
        return SkyTheme.palette(altitude: w.altitude, wx: w.wx)
    }

    var skyBackground: some View { LinearGradient(colors: [palette.top, palette.mid, palette.bottom], startPoint: .top, endPoint: .bottom) }

    var body: some View {
        Group {
            if let w = entry.weather {
                switch family {
                case .systemSmall: Small(w: w)
                case .systemMedium: Medium(w: w)
                case .systemLarge: Large(w: w)
                case .accessoryCircular: Circular(w: w)
                case .accessoryRectangular: Rectangular(w: w)
                case .accessoryInline: Text("\(Image(systemName: w.symbol)) \(w.units.tStr(w.tempF)) \(w.text)")
                default: Small(w: w)
                }
            } else {
                VStack(spacing: 6) { Image(systemName: "cloud.sun").font(.title); Text("Open Weather to add a location").font(.footnote).multilineTextAlignment(.center) }
            }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { if !family.isAccessory { skyBackground } }
        .widgetURL(entry.placeID.flatMap { URL(string: "nwsweather://place/\($0)") })
    }
}

extension WidgetFamily { var isAccessory: Bool { self == .accessoryCircular || self == .accessoryRectangular || self == .accessoryInline } }

private struct Small: View {
    let w: WidgetWeather
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) { Text(w.name).font(.system(size: 15, weight: .semibold)).lineLimit(1); Spacer(minLength: 0); if w.alert != nil { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.yellow) } }
            Text(w.units.tStr(w.tempF)).font(.system(size: 46, weight: .light))
            Spacer(minLength: 0)
            Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 18))
            Text(w.text).font(.system(size: 13, weight: .medium)).lineLimit(1)
            if let h = w.hi, let l = w.lo { Text("H:\(w.units.tStr(h))  L:\(w.units.tStr(l))").font(.system(size: 13)).opacity(0.85) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HourColumn: View {
    let h: WidgetWeather.Hour, w: WidgetWeather
    var body: some View {
        VStack(spacing: 4) {
            Text(h.id.formatted(.dateTime.hour())).font(.system(size: 12, weight: .medium)).opacity(0.85)
            Image(systemName: h.symbol).symbolRenderingMode(.multicolor).font(.system(size: 17)).frame(height: 20)
            Text(h.pop >= 20 ? "\(Int(h.pop.rounded()))%" : " ").font(.system(size: 10, weight: .semibold)).foregroundStyle(.cyan)
            Text(w.units.tStr(h.tempF)).font(.system(size: 15, weight: .medium))
        }.frame(maxWidth: .infinity)
    }
}

private struct Medium: View {
    let w: WidgetWeather
    var body: some View {
        HStack(spacing: 14) {
            Small(w: w).frame(width: 120)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) { ForEach(w.hourly.prefix(5)) { HourColumn(h: $0, w: w) } }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct Large: View {
    let w: WidgetWeather
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(w.name).font(.system(size: 20, weight: .semibold)).lineLimit(1)
                    Text(w.units.tStr(w.tempF)).font(.system(size: 54, weight: .light))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 26))
                    Text(w.text).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    if let h = w.hi, let l = w.lo { Text("H:\(w.units.tStr(h))  L:\(w.units.tStr(l))").font(.system(size: 14)).opacity(0.85) }
                }
            }
            if let a = w.alert { Label(a, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.yellow).lineLimit(1) }
            HStack(spacing: 0) { ForEach(w.hourly.prefix(6)) { HourColumn(h: $0, w: w) } }
            Divider().overlay(.white.opacity(0.3))
            ForEach(w.daily.prefix(5)) { d in
                HStack {
                    Text(d.name).font(.system(size: 14, weight: .medium)).frame(width: 52, alignment: .leading)
                    Image(systemName: d.symbol).symbolRenderingMode(.multicolor).font(.system(size: 15)).frame(width: 26)
                    Text(d.pop >= 20 ? "\(Int(d.pop.rounded()))%" : "").font(.system(size: 11, weight: .semibold)).foregroundStyle(.cyan).frame(width: 34, alignment: .leading)
                    Spacer()
                    Text(w.units.tStr(d.lo)).opacity(0.7).font(.system(size: 14)).frame(width: 40, alignment: .trailing)
                    Text(w.units.tStr(d.hi)).font(.system(size: 14, weight: .medium)).frame(width: 40, alignment: .trailing)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct Circular: View {
    let w: WidgetWeather
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: w.symbol).font(.system(size: 14))
                Text(w.units.tStr(w.tempF)).font(.system(size: 17, weight: .medium))
            }
        }
    }
}

private struct Rectangular: View {
    let w: WidgetWeather
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(w.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            HStack(spacing: 4) { Image(systemName: w.symbol); Text(w.units.tStr(w.tempF)).font(.system(size: 17, weight: .medium)); Text(w.text).font(.system(size: 12)).lineLimit(1) }
            if let h = w.hi, let l = w.lo { Text("H:\(w.units.tStr(h))  L:\(w.units.tStr(l))").font(.system(size: 12)) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

