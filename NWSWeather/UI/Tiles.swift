import SwiftUI

private struct OpenDetailKey: EnvironmentKey { static let defaultValue: (DetailKind) -> Void = { _ in } }
extension EnvironmentValues { var openDetail: (DetailKind) -> Void { get { self[OpenDetailKey.self] } set { self[OpenDetailKey.self] = newValue } } }

/// A glass tile; tapping it opens a detail sheet with charts and full data.
struct Tile<Content: View>: View {
    @Environment(\.openDetail) private var openDetail
    let id: String, icon: String, title: String
    let kind: DetailKind
    @ViewBuilder var content: Content
    var body: some View {
        Button { openDetail(kind) } label: {
            GlassCard(id: id) {
                VStack(alignment: .leading, spacing: 0) {
                    CardTitle(icon: icon, text: title, trailing: AnyView(Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.45))))
                    content
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 150, alignment: .topLeading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePressStyle())
        .accessibilityIdentifier("tile.\(id.split(separator: ".").last ?? "")")
        .accessibilityHint("Shows details")
    }
}

struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

private struct Big: View {
    let value: String; var unit: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: 36, weight: .medium)).tracking(-0.5)
            if !unit.isEmpty { Text(unit).font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
        }
    }
}
private struct Note: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
}

struct FeelsLikeTile: View {
    let snap: WeatherSnapshot, units: Units, pid: String
    var body: some View {
        let c = snap.current, d = c.feelsF - c.tempF
        Tile(id: "\(pid).feels", icon: "thermometer.medium", title: "Feels Like", kind: .feels) {
            Big(value: units.tStr(c.feelsF)); Spacer(minLength: 0)
            Note(text: abs(d) < 2 ? "Similar to the actual temperature." : d < 0 ? "Wind is making it feel colder." : "Humidity is making it feel warmer.")
        }
    }
}

struct WindTile: View {
    let snap: WeatherSnapshot, units: Units, pid: String
    var body: some View {
        let c = snap.current
        Tile(id: "\(pid).wind", icon: "wind", title: "Wind", kind: .wind) {
            HStack(spacing: 12) {
                Compass(deg: c.windDeg, speed: "\(units.speed(c.windMph))", unit: units.speedUnit).frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    if let d = c.windDeg { Text(cardinal(d)).font(.system(size: 17, weight: .semibold)) }
                    if let g = c.gustMph, g > c.windMph + 1 { Text("Gusts \(units.speed(g))").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7) }
                }
            }
        }
    }
}

struct Compass: View {
    let deg: Double?, speed: String, unit: String
    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2
                for i in 0..<72 {
                    let a = Double(i) * .pi / 36, major = i % 18 == 0, len: Double = major ? 0 : (i % 2 == 0 ? 5 : 3)
                    if major { continue }
                    var p = Path(); p.move(to: CGPoint(x: c.x + sin(a) * (r - 1), y: c.y - cos(a) * (r - 1))); p.addLine(to: CGPoint(x: c.x + sin(a) * (r - 1 - len), y: c.y - cos(a) * (r - 1 - len)))
                    ctx.stroke(p, with: .color(.white.opacity(0.4)), lineWidth: 1)
                }
                if let deg {
                    let a = (deg + 180) * .pi / 180
                    var p = Path(); p.move(to: CGPoint(x: c.x + sin(a) * 25, y: c.y - cos(a) * 25)); p.addLine(to: CGPoint(x: c.x + sin(a) * (r - 4), y: c.y - cos(a) * (r - 4)))
                    ctx.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    let tip = CGPoint(x: c.x + sin(a) * (r - 4), y: c.y - cos(a) * (r - 4))
                    var h = Path(); h.move(to: tip)
                    h.addLine(to: CGPoint(x: tip.x - sin(a - 0.4) * 9, y: tip.y + cos(a - 0.4) * 9)); h.addLine(to: CGPoint(x: tip.x - sin(a + 0.4) * 9, y: tip.y + cos(a + 0.4) * 9)); h.closeSubpath()
                    ctx.fill(h, with: .color(.white))
                }
            }
            ForEach(Array(["N", "E", "S", "W"].enumerated()), id: \.offset) { i, s in
                Text(s).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    .offset(x: [0, 1, 0, -1][i] * 38, y: [-1, 0, 1, 0][i] * 38)
            }
            VStack(spacing: -2) {
                Text(speed).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                Text(unit).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            }
            .frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.45)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wind \(speed) \(unit)\(deg.map { " from \(cardinal($0))" } ?? "")")
    }
}

struct HumidityTile: View {
    let snap: WeatherSnapshot, units: Units, pid: String
    var body: some View {
        let c = snap.current
        Tile(id: "\(pid).humidity", icon: "humidity.fill", title: "Humidity", kind: .humidity) {
            Big(value: c.humidity.map { "\(Int($0.rounded()))%" } ?? "--"); Spacer(minLength: 0)
            Note(text: c.dewF.map { "The dew point is \(units.tStr($0)) right now." } ?? "Dew point unavailable.")
        }
    }
}

struct PressureTile: View {
    let snap: WeatherSnapshot, units: Units, pid: String
    var body: some View {
        let c = snap.current
        Tile(id: "\(pid).pressure", icon: "gauge.medium", title: "Pressure", kind: .pressure) {
            if let pa = c.pressurePa {
                let f = clamp((pa - 96500) / (105000 - 96500))
                ZStack {
                    Circle().trim(from: 0, to: 0.75).rotation(.degrees(135)).stroke(LinearGradient(colors: [.cyan, .white.opacity(0.9)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 7, lineCap: .round)).opacity(0.5)
                    Circle().fill(.white).frame(width: 9, height: 9).offset(y: -42).rotationEffect(.degrees(-135 + 270 * f)).shadow(radius: 2)
                    VStack(spacing: -1) {
                        Text(units.pressure(pa)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                        Text(units.pressureUnit).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    }
                    Text("Low").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).offset(x: -26, y: 40)
                    Text("High").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).offset(x: 26, y: 40)
                }
                .frame(width: 96, height: 96).frame(maxWidth: .infinity)
            } else { Big(value: "--"); Note(text: "No pressure report from the nearest station.") }
        }
    }
}

struct VisibilityTile: View {
    let snap: WeatherSnapshot, units: Units, pid: String
    var body: some View {
        let m = snap.current.visibilityM
        Tile(id: "\(pid).visibility", icon: "eye.fill", title: "Visibility", kind: .visibility) {
            Big(value: m.map { units.visibility($0) } ?? "--", unit: units.distUnit); Spacer(minLength: 0)
            Note(text: m.map { $0 >= 16000 ? "It's perfectly clear right now." : $0 >= 8000 ? "Visibility is good." : $0 >= 3000 ? "Haze or precipitation is reducing visibility." : "Visibility is very low." } ?? "Visibility unavailable.")
        }
    }
}

struct PrecipTile: View {
    let snap: WeatherSnapshot, units: Units, pid: String
    var body: some View {
        let now = Date(), end = now.addingTimeInterval(86400)
        let qpf = snap.grid.sum("quantitativePrecipitation", from: now, to: end)
        let snow = snap.grid.sum("snowfallAmount", from: now, to: end)
        let maxPop = snap.hourly.prefix(24).map(\.pop).max() ?? 0
        Tile(id: "\(pid).precip", icon: "drop.fill", title: "Precipitation", kind: .precip) {
            Big(value: units.precip(qpf), unit: units.precipUnit)
            Text("expected next 24 hr").font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
            Note(text: snow >= 0.5 ? "Snowfall: \(units.snow(snow)) \(units.snowUnit). Chance up to \(Int(maxPop))%." : "Chance of precipitation up to \(Int(maxPop))%.")
        }
    }
}

struct CloudTile: View {
    let snap: WeatherSnapshot, pid: String
    var body: some View {
        let pct = snap.grid.value("skyCover", at: Date()) ?? snap.current.wx.sky * 100
        Tile(id: "\(pid).clouds", icon: "cloud.fill", title: "Cloud Cover", kind: .clouds) {
            Big(value: "\(Int(pct.rounded()))%")
            GeometryReader { g in
                Capsule().fill(.black.opacity(0.25)).overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.9)).frame(width: g.size.width * pct / 100) }
            }.frame(height: 6).padding(.top, 10)
            Spacer(minLength: 0)
            Note(text: pct < 15 ? "Clear skies." : pct < 40 ? "Mostly clear." : pct < 70 ? "Partly cloudy." : pct < 90 ? "Mostly cloudy." : "Overcast.")
        }
    }
}

struct SunTile: View {
    let snap: WeatherSnapshot, pid: String
    var body: some View {
        let now = Date(), s = Astro.sunTimes(now, lat: snap.lat, lon: snap.lon)
        let tz = snap.timeZone
        Tile(id: "\(pid).sun", icon: "sun.horizon.fill", title: "Sunrise & Sunset", kind: .sun) {
            if let rise = s.sunrise, let set = s.sunset {
                let up = now >= rise && now < set
                let tomorrow = Astro.sunTimes(now.addingTimeInterval(86400), lat: snap.lat, lon: snap.lon)
                Big(value: Fmt.time(up ? set : (now < rise ? rise : (tomorrow.sunrise ?? rise)), tz))
                Text(up ? "Sunset" : "Sunrise").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                SunArc(frac: up ? (now.timeIntervalSince(rise) / set.timeIntervalSince(rise)) : nil).frame(height: 38).padding(.top, 6)
                Spacer(minLength: 0)
                Text(up ? "Sunrise \(Fmt.time(rise, tz))" : "Sunset \(Fmt.time(set, tz))").font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
            } else {
                Big(value: s.polar == .day ? "24 hr" : "0 hr", unit: "daylight")
                Note(text: s.polar == .day ? "The sun stays above the horizon all day." : "The sun does not rise today.")
            }
        }
    }
}

struct SunArc: View {
    let frac: Double?
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, base = h - 4
            var line = Path(); line.move(to: CGPoint(x: 0, y: base)); line.addLine(to: CGPoint(x: w, y: base))
            ctx.stroke(line, with: .color(.white.opacity(0.35)), lineWidth: 1)
            var arc = Path()
            for i in 0...40 { let u = Double(i) / 40; let p = CGPoint(x: u * w, y: base - sin(u * .pi) * (h - 10)); i == 0 ? arc.move(to: p) : arc.addLine(to: p) }
            ctx.stroke(arc, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            if let f = frac {
                let u = clamp(f), p = CGPoint(x: u * w, y: base - sin(u * .pi) * (h - 10))
                ctx.drawLayer { l in l.addFilter(.shadow(color: .yellow.opacity(0.9), radius: 6)); l.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.yellow)) }
            }
        }
    }
}

struct MoonTile: View {
    let snap: WeatherSnapshot, pid: String
    var body: some View {
        let m = Astro.moon(Date())
        Tile(id: "\(pid).moon", icon: "moon.fill", title: "Moon", kind: .moon) {
            HStack(spacing: 14) {
                MoonDisc(phase: m.phase).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.name).font(.system(size: 17, weight: .semibold))
                    Text("\(Int((m.illumination * 100).rounded()))% illuminated").font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                }
            }
            Spacer(minLength: 0)
            Note(text: "Next full moon \(Fmt.monthDay(m.nextFull, snap.timeZone)). Next new moon \(Fmt.monthDay(m.nextNew, snap.timeZone)).")
        }
    }
}

struct MoonDisc: View {
    let phase: Double
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.black.opacity(0.4)))
            let waxing = phase < 0.5, illum = (1 - cos(2 * .pi * phase)) / 2
            let rx = abs(cos(2 * .pi * phase)) * r
            var lit = Path()
            lit.move(to: CGPoint(x: c.x, y: c.y - r))
            lit.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            // terminator: crescent bulges toward the lit side, gibbous away from it
            let steps = 40
            for i in 0...steps {
                let a = Double.pi / 2 - Double(i) / Double(steps) * .pi
                let sign: Double = illum < 0.5 ? 1 : -1
                lit.addLine(to: CGPoint(x: c.x + sign * cos(a) * rx, y: c.y + sin(a) * -r))
            }
            lit.closeSubpath()
            var l = ctx
            if !waxing { l.translateBy(x: c.x, y: 0); l.scaleBy(x: -1, y: 1); l.translateBy(x: -c.x, y: 0) }
            l.fill(lit, with: .linearGradient(Gradient(colors: [.white, Color(red: 0.86, green: 0.88, blue: 0.95)]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.35)), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

struct StationTile: View {
    let snap: WeatherSnapshot, pid: String
    var body: some View {
        let c = snap.current
        Tile(id: "\(pid).station", icon: "antenna.radiowaves.left.and.right", title: "Observation", kind: .station) {
            Text(c.stationId ?? "Forecast model").font(.system(size: 26, weight: .semibold))
            Text(c.stationName ?? "No nearby station report").font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
            Spacer(minLength: 0)
            Note(text: c.observedAt.map { "Observed \(Fmt.rel($0)). Forecast office \(snap.office ?? "")." } ?? "Using the NWS hourly forecast for current conditions.")
        }
    }
}
