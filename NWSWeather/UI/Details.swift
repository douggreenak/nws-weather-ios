import SwiftUI
import Charts

// MARK: - Building blocks

struct SPt: Identifiable { let id = UUID(); let t: Date; let v: Double }
struct Series: Identifiable { let id = UUID(); let name: String; let color: Color; let pts: [SPt] }

struct Block<C: View>: View {
    var title: String?
    var footnote: String?
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.5).foregroundStyle(.white.opacity(0.65)) }
            content
            if let footnote { Text(footnote).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
    }
}

struct StatRow: View {
    let label: String, value: String
    var body: some View {
        HStack { Text(label).foregroundStyle(.white.opacity(0.75)); Spacer(); Text(value).fontWeight(.semibold).monospacedDigit().multilineTextAlignment(.trailing) }
            .font(.system(size: 15)).padding(.vertical, 3)
    }
}

struct SeriesChart: View {
    enum Style { case line, area, bar }
    let series: [Series]
    var style: Style = .line
    let tz: TimeZone
    var yDomain: ClosedRange<Double>? = nil
    var height: CGFloat = 160
    var nowRule = true
    var yFormat: ((Double) -> String)? = nil
    @State private var touchX: CGFloat?
    private var domain: ClosedRange<Double> {
        let all = series.flatMap(\.pts), lo = all.map(\.v).min() ?? 0, hi = all.map(\.v).max() ?? 1
        let pad = max(1, (hi - lo) * 0.12)
        return yDomain ?? (style == .bar ? 0...max(hi, 1) * 1.15 : (lo - pad)...(hi + pad))
    }
    private var xDomain: ClosedRange<Date> {
        let ts = series.flatMap(\.pts).map(\.t)
        guard let lo = ts.min(), let hi = ts.max(), lo < hi else { return Date()...Date().addingTimeInterval(3600) }
        return style == .bar ? lo.addingTimeInterval(-1800)...hi.addingTimeInterval(1800) : lo...hi
    }
    private var rule: Color { .white.opacity(nowRule ? 0.5 : 0) }
    @ViewBuilder private var chart: some View {
        switch style {
        case .bar:
            Chart {
                ForEach(series) { s in ForEach(s.pts) { p in BarMark(x: .value("Time", p.t, unit: .hour), y: .value(s.name, p.v)).foregroundStyle(s.color.gradient) } }
                RuleMark(x: .value("Now", Date())).foregroundStyle(rule).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        case .area:
            Chart {
                ForEach(series) { s in ForEach(s.pts) { p in
                    AreaMark(x: .value("Time", p.t), yStart: .value("Base", domain.lowerBound), yEnd: .value(s.name, p.v), series: .value("S", s.name)).interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [s.color.opacity(0.4), s.color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                } }
                ForEach(series) { s in ForEach(s.pts) { p in
                    LineMark(x: .value("Time", p.t), y: .value(s.name, p.v), series: .value("S", s.name)).interpolationMethod(.catmullRom).foregroundStyle(s.color).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                } }
                RuleMark(x: .value("Now", Date())).foregroundStyle(rule).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        case .line:
            Chart {
                ForEach(series) { s in ForEach(s.pts) { p in
                    LineMark(x: .value("Time", p.t), y: .value(s.name, p.v), series: .value("S", s.name)).interpolationMethod(.catmullRom).foregroundStyle(s.color).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                } }
                RuleMark(x: .value("Now", Date())).foregroundStyle(rule).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }
    var body: some View {
        chart
        .chartYScale(domain: domain)
        .chartXScale(domain: xDomain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { v in
                AxisGridLine().foregroundStyle(.white.opacity(0.1))
                AxisValueLabel { if let d = v.as(Date.self) { Text(Fmt.hour(d, tz)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.65)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { v in
                AxisGridLine().foregroundStyle(.white.opacity(0.1))
                AxisValueLabel { if let d = v.as(Double.self) { Text(yFormat?(d) ?? String(Int(d.rounded()))).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.65)) } }
            }
        }
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
        .chartOverlay { proxy in inspector(proxy) }
        .frame(height: height)
    }

    /// Nearest sample of every series to a time.
    private func nearest(_ t: Date) -> [(Series, SPt)] {
        series.compactMap { s in s.pts.min(by: { abs($0.t.timeIntervalSince(t)) < abs($1.t.timeIntervalSince(t)) }).map { (s, $0) } }
    }
    private func inspector(_ proxy: ChartProxy) -> some View {
        GeometryReader { g in
            let plot = proxy.plotFrame.map { g[$0] } ?? g.frame(in: .local)
            ZStack(alignment: .topLeading) {
                HoldToInspect(onChange: { x in touchX = min(max(x, plot.minX), plot.maxX) },
                              onEnd: { withAnimation(.easeOut(duration: 0.25)) { touchX = nil } })
                if let x = touchX, let t = proxy.value(atX: x - plot.minX, as: Date.self) {
                    let hits = nearest(t)
                    let snapX = hits.first.flatMap { proxy.position(forX: $0.1.t) }.map { $0 + plot.minX } ?? x
                    Rectangle().fill(.white.opacity(0.75)).frame(width: 1.5, height: plot.height).position(x: snapX, y: plot.midY).allowsHitTesting(false)
                    ForEach(Array(hits.enumerated()), id: \.offset) { _, h in
                        if let py = proxy.position(forY: h.1.v) {
                            Circle().fill(h.0.color).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: 11, height: 11)
                                .position(x: snapX, y: py + plot.minY).allowsHitTesting(false)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hits.first.map { Fmt.stamp($0.1.t, tz) } ?? "").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, h in
                            HStack(spacing: 5) {
                                Circle().fill(h.0.color).frame(width: 7, height: 7)
                                Text((series.count > 1 ? h.0.name + " " : "") + (yFormat?(h.1.v) ?? String(format: "%.1f", h.1.v))).font(.system(size: 14, weight: .bold)).monospacedDigit()
                            }
                        }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .glassEffect(.regular, in: .rect(cornerRadius: 12))
                    .fixedSize()
                    .position(x: min(max(snapX, plot.minX + 52), plot.maxX - 52), y: plot.minY + 22)
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

// MARK: - Data helpers

extension WeatherSnapshot {
    /// Hourly samples of a gridpoint series starting at the current hour.
    func gridSeries(_ key: String, hours: Int = 48, map: (Double) -> Double) -> [SPt] {
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        return (0..<hours).compactMap { i in
            let t = start.addingTimeInterval(Double(i) * 3600)
            return grid.value(key, at: t).map { SPt(t: t, v: map($0)) }
        }
    }
    func hourSlice(_ start: Date, _ f: (ForecastPeriod) -> Double, hours: Int = 48) -> [SPt] { hourly.prefix(hours).map { SPt(t: $0.start, v: f($0)) } }
}

enum Beaufort {
    static func describe(_ mph: Double) -> String {
        switch mph {
        case ..<1: "Calm"; case ..<4: "Light air"; case ..<8: "Light breeze"; case ..<13: "Gentle breeze"; case ..<19: "Moderate breeze"
        case ..<25: "Fresh breeze"; case ..<32: "Strong breeze"; case ..<39: "Near gale"; case ..<47: "Gale"; case ..<55: "Strong gale"
        case ..<64: "Storm"; case ..<73: "Violent storm"; default: "Hurricane force"
        }
    }
}

// MARK: - Detail sheet

struct DetailSheet: View {
    let kind: DetailKind
    let snap: WeatherSnapshot
    let place: Place
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var history: [ObsPoint] = []
    @State private var aviation: AviationBundle?
    private var u: Units { model.units }
    private var tz: TimeZone { snap.timeZone }
    private var c: CurrentConditions { snap.current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) { content }.padding(.horizontal, 16).padding(.bottom, 24)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("btn.done") } }
            .task(id: "av") { if case .station = kind { aviation = await model.loadAviation(for: place) } }
            .task { if case .hour = kind {} else { history = model.history[place.id] ?? [] ; if history.isEmpty { history = await model.loadHistory(for: place) } } }
        }
        .accessibilityIdentifier("sheet.detail.\(kind.id.prefix(8))")
    }

    private var title: String {
        switch kind {
        case .feels: "Feels Like"; case .wind: "Wind"; case .humidity: "Humidity"; case .pressure: "Pressure"; case .visibility: "Visibility"
        case .precip: "Precipitation"; case .clouds: "Cloud Cover"; case .sun: "Sunrise & Sunset"; case .moon: "Moon"; case .station: "Observation"
        case .radar: "Radar"; case .temperature: "Temperature"; case .hour(let p): Fmt.stamp(p.start, tz)
        case .day(let d): d.isToday ? "Today" : Fmt.dow(d.start, tz)
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .feels: feels
        case .wind: wind
        case .humidity: humidity
        case .pressure: pressure
        case .visibility: visibility
        case .precip: precip
        case .clouds: clouds
        case .sun: sun
        case .moon: moon
        case .station: station
        case .radar: RadarSheetBody(snap: snap)
        case .hour(let p): hour(p)
        case .temperature: temperature
        case .day(let d): day(d)
        }
    }

    private func hero(_ big: String, _ sub: String) -> some View {
        VStack(spacing: 2) {
            Text(big).font(.system(size: 64, weight: .light)).tracking(-1)
            Text(sub).font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityIdentifier("detail.hero")
    }

    // Feels like
    private var feels: some View {
        let d = c.feelsF - c.tempF
        return Group {
            hero(u.tStr(c.feelsF), d < -2 ? "Colder than the actual temperature" : d > 2 ? "Warmer than the actual temperature" : "Close to the actual temperature")
            Block(title: "Right now") {
                StatRow(label: "Actual temperature", value: u.tStr(c.tempF))
                StatRow(label: "Feels like", value: u.tStr(c.feelsF))
                StatRow(label: "Difference", value: "\(u.tDelta(d) > 0 ? "+" : "")\(u.tDelta(d))°")
                if let h = c.humidity { StatRow(label: "Humidity", value: "\(Int(h.rounded()))%") }
                StatRow(label: "Wind", value: u.speedStr(c.windMph))
            }
            Block(title: "Next 48 hours", footnote: "Apparent temperature combines air temperature with wind chill or heat index, as calculated by the NWS forecast grid.") {
                SeriesChart(series: [Series(name: "Feels like", color: .orange, pts: snap.gridSeries("apparentTemperature") { Double(u.t($0 * 9 / 5 + 32)) }),
                                     Series(name: "Actual", color: .white.opacity(0.8), pts: snap.hourSlice(Date()) { Double(u.t($0.tempF)) })], tz: tz)
            }
            if !history.isEmpty { Block(title: "Past 24 hours (observed)") { SeriesChart(series: [Series(name: "Temperature", color: .cyan, pts: history.compactMap { p in p.tempF.map { SPt(t: p.time, v: Double(u.t($0))) } })], style: .area, tz: tz, nowRule: false) } }
        }
    }

    // Wind
    private var wind: some View {
        Group {
            hero("\(u.speed(c.windMph))", "\(u.speedUnit) · \(Beaufort.describe(c.windMph))")
            Block(title: "Right now") {
                HStack(spacing: 16) {
                    Compass(deg: c.windDeg, speed: "\(u.speed(c.windMph))", unit: u.speedUnit).frame(width: 120, height: 120)
                    VStack(alignment: .leading, spacing: 4) {
                        StatRow(label: "Direction", value: c.windDeg.map { "\(cardinal($0)) (\(Int($0))°)" } ?? "—")
                        StatRow(label: "Gusts", value: c.gustMph.map { u.speedStr($0) } ?? "None reported")
                        StatRow(label: "Scale", value: Beaufort.describe(c.windMph))
                    }
                }
            }
            Block(title: "Forecast wind (next 48 hours)") {
                SeriesChart(series: [Series(name: "Sustained", color: .cyan, pts: snap.gridSeries("windSpeed") { Double(u.speed($0 * 0.621371)) }),
                                     Series(name: "Gusts", color: .orange, pts: snap.gridSeries("windGust") { Double(u.speed($0 * 0.621371)) })], tz: tz)
            }
            Block(title: "Next hours") {
                ForEach(Array(snap.hourly.prefix(8))) { h in StatRow(label: Fmt.hour(h.start, tz), value: h.windText.isEmpty ? "—" : h.windText) }
            }
            if !history.isEmpty { Block(title: "Past 24 hours (observed)") { SeriesChart(series: [Series(name: "Wind", color: .cyan, pts: history.compactMap { p in p.windMph.map { SPt(t: p.time, v: Double(u.speed($0))) } })], style: .area, tz: tz, nowRule: false) } }
        }
    }

    // Humidity
    private var humidity: some View {
        Group {
            hero(c.humidity.map { "\(Int($0.rounded()))%" } ?? "--", c.dewF.map { "Dew point \(u.tStr($0))" } ?? "Dew point unavailable")
            Block(title: "Forecast (next 48 hours)", footnote: "Dew point is the temperature at which air becomes saturated. The closer it is to the air temperature, the more humid it feels.") {
                SeriesChart(series: [Series(name: "Humidity %", color: .cyan, pts: snap.gridSeries("relativeHumidity") { $0 })], style: .area, tz: tz, yDomain: 0...100)
                SeriesChart(series: [Series(name: "Dew point", color: .mint, pts: snap.gridSeries("dewpoint") { Double(u.t($0 * 9 / 5 + 32)) }),
                                     Series(name: "Temperature", color: .white.opacity(0.8), pts: snap.hourSlice(Date()) { Double(u.t($0.tempF)) })], tz: tz, height: 140)
            }
            Block(title: "Comfort") {
                let dew = c.dewF ?? 0
                StatRow(label: "Comfort level", value: dew < 50 ? "Dry / comfortable" : dew < 60 ? "Comfortable" : dew < 65 ? "Slightly humid" : dew < 70 ? "Humid" : "Oppressive")
            }
            if !history.isEmpty { Block(title: "Past 24 hours (observed)") { SeriesChart(series: [Series(name: "Humidity", color: .cyan, pts: history.compactMap { p in p.humidity.map { SPt(t: p.time, v: $0) } })], style: .area, tz: tz, yDomain: 0...100, nowRule: false) } }
        }
    }

    // Pressure
    private var pressure: some View {
        let pa = c.pressurePa
        let withP = history.compactMap { p in p.pressurePa.map { (p.time, $0) } }
        var trend = "Steady"
        if let first = withP.first(where: { $0.0 >= Date().addingTimeInterval(-3 * 3600) }), let last = withP.last {
            let d = (last.1 - first.1) / 100
            trend = d > 1 ? "Rising" : d < -1 ? "Falling" : "Steady"
        }
        return Group {
            hero(pa.map { u.pressure($0) } ?? "--", "\(u.pressureUnit) · \(trend)")
            Block(title: "Right now") {
                StatRow(label: "Sea-level pressure", value: pa.map { "\(u.pressure($0)) \(u.pressureUnit)" } ?? "—")
                StatRow(label: "3-hour trend", value: trend)
                StatRow(label: "Level", value: pa.map { $0 < 99000 ? "Low" : $0 > 102000 ? "High" : "Normal" } ?? "—")
            }
            if !withP.isEmpty {
                Block(title: "Past 24 hours (observed)", footnote: "Falling pressure often signals approaching storms; rising pressure usually means improving weather.") {
                    SeriesChart(series: [Series(name: "Pressure", color: .cyan, pts: withP.map { SPt(t: $0.0, v: u.system == .imperial ? $0.1 * 0.0002953 : $0.1 / 100) })], style: .area, tz: tz, nowRule: false, yFormat: { u.system == .imperial ? String(format: "%.2f", $0) : String(Int($0)) })
                }
            } else { Block(title: "History") { Text("Loading observation history…").foregroundStyle(.white.opacity(0.7)) } }
        }
    }

    // Visibility
    private var visibility: some View {
        let m = c.visibilityM
        return Group {
            hero(m.map { u.visibility($0) } ?? "--", "\(u.distUnit) · " + (m.map { $0 >= 16000 ? "Perfectly clear" : $0 >= 8000 ? "Good" : $0 >= 3000 ? "Reduced" : "Poor" } ?? "unavailable"))
            Block(title: "Forecast visibility (next 48 hours)") {
                SeriesChart(series: [Series(name: "Visibility", color: .cyan, pts: snap.gridSeries("visibility") { u.system == .imperial ? $0 / 1609.344 : $0 / 1000 })], style: .area, tz: tz, yFormat: { String(format: "%.0f", $0) })
            }
            Block(title: "What it means") {
                StatRow(label: "10+ mi / 16+ km", value: "Clear")
                StatRow(label: "5–10 mi", value: "Good")
                StatRow(label: "1–5 mi", value: "Haze, mist or light precipitation")
                StatRow(label: "Under 1 mi", value: "Fog or heavy precipitation")
            }
            if !history.isEmpty { Block(title: "Past 24 hours (observed)") { SeriesChart(series: [Series(name: "Visibility", color: .cyan, pts: history.compactMap { p in p.visibilityM.map { SPt(t: p.time, v: u.system == .imperial ? $0 / 1609.344 : $0 / 1000) } })], style: .line, tz: tz, nowRule: false) } }
        }
    }

    // Precipitation
    private var precip: some View {
        let now = Date()
        func tot(_ h: Double, _ key: String) -> Double { snap.grid.sum(key, from: now, to: now.addingTimeInterval(h * 3600)) }
        let qpf24 = tot(24, "quantitativePrecipitation")
        return Group {
            hero("\(u.precip(qpf24)) \(u.precipUnit)", "expected in the next 24 hours")
            Block(title: "Totals") {
                ForEach([6.0, 12, 24, 48, 120], id: \.self) { h in
                    StatRow(label: "Next \(h >= 48 ? "\(Int(h / 24)) days" : "\(Int(h)) hours")", value: "\(u.precip(tot(h, "quantitativePrecipitation"))) \(u.precipUnit) liquid" + (tot(h, "snowfallAmount") >= 0.5 ? " · \(u.snow(tot(h, "snowfallAmount"))) \(u.snowUnit) snow" : ""))
                }
                if tot(120, "iceAccumulation") > 0.1 { StatRow(label: "Ice accumulation (5 days)", value: "\(u.precip(tot(120, "iceAccumulation"))) \(u.precipUnit)") }
            }
            Block(title: "Chance of precipitation (48 hours)") {
                SeriesChart(series: [Series(name: "Chance %", color: .cyan, pts: snap.hourSlice(now) { $0.pop })], style: .bar, tz: tz, yDomain: 0...100)
            }
            Block(title: "Hourly amount (48 hours)") {
                SeriesChart(series: [Series(name: "Liquid", color: .blue, pts: snap.gridSeries("quantitativePrecipitation") { u.system == .imperial ? $0 / 25.4 : $0 })], style: .bar, tz: tz, yFormat: { String(format: "%.2f", $0) })
            }
            Block(title: "Peak chance") {
                if let top = snap.hourly.prefix(48).max(by: { $0.pop < $1.pop }) { StatRow(label: "Highest chance", value: "\(Int(top.pop))% around \(Fmt.stamp(top.start, tz))"); StatRow(label: "Conditions", value: top.short) }
            }
        }
    }

    // Clouds
    private var clouds: some View {
        let pct = snap.grid.value("skyCover", at: Date()) ?? c.wx.sky * 100
        return Group {
            hero("\(Int(pct.rounded()))%", pct < 15 ? "Clear skies" : pct < 40 ? "Mostly clear" : pct < 70 ? "Partly cloudy" : pct < 90 ? "Mostly cloudy" : "Overcast")
            Block(title: "Sky cover (next 48 hours)", footnote: "Percentage of the sky expected to be covered by cloud, from the NWS forecast grid.") {
                SeriesChart(series: [Series(name: "Cloud cover", color: .white.opacity(0.9), pts: snap.gridSeries("skyCover") { $0 })], style: .area, tz: tz, yDomain: 0...100)
            }
            Block(title: "Next hours") { ForEach(Array(snap.hourly.prefix(6))) { h in StatRow(label: Fmt.hour(h.start, tz), value: h.short) } }
        }
    }

    // Sun
    private var sun: some View {
        let now = Date(), s = Astro.sunTimes(now, lat: snap.lat, lon: snap.lon), y = Astro.sunTimes(now.addingTimeInterval(-86400), lat: snap.lat, lon: snap.lon)
        var cal = snap.calendar; cal.timeZone = tz
        let dayStart = cal.startOfDay(for: now)
        let alts = stride(from: 0, to: 96, by: 1).map { i -> SPt in let t = dayStart.addingTimeInterval(Double(i) * 900); return SPt(t: t, v: Astro.sunAltitude(t, lat: snap.lat, lon: snap.lon)) }
        func crossing(_ target: Double, rising: Bool) -> Date? {
            var prev = Astro.sunAltitude(dayStart, lat: snap.lat, lon: snap.lon)
            for m in stride(from: 1, to: 1440, by: 1) {
                let t = dayStart.addingTimeInterval(Double(m) * 60), a = Astro.sunAltitude(t, lat: snap.lat, lon: snap.lon)
                if rising ? (prev < target && a >= target) : (prev > target && a <= target) { return t }
                prev = a
            }
            return nil
        }
        func dur(_ i: TimeInterval) -> String { "\(Int(i) / 3600) hr \(Int(i) % 3600 / 60) min" }
        return Group {
            if let rise = s.sunrise, let set = s.sunset {
                hero(Fmt.time(now < rise ? rise : now < set ? set : (Astro.sunTimes(now.addingTimeInterval(86400), lat: snap.lat, lon: snap.lon).sunrise ?? rise), tz), now < rise ? "Sunrise" : now < set ? "Sunset" : "Next sunrise")
                Block(title: "Today") {
                    StatRow(label: "First light (civil dawn)", value: crossing(-6, rising: true).map { Fmt.time($0, tz) } ?? "—")
                    StatRow(label: "Sunrise", value: Fmt.time(rise, tz))
                    StatRow(label: "Solar noon", value: Fmt.time(s.noon, tz))
                    StatRow(label: "Sunset", value: Fmt.time(set, tz))
                    StatRow(label: "Last light (civil dusk)", value: crossing(-6, rising: false).map { Fmt.time($0, tz) } ?? "—")
                    StatRow(label: "Daylight", value: dur(set.timeIntervalSince(rise)))
                    if let yr = y.sunrise, let ys = y.sunset { let d = set.timeIntervalSince(rise) - ys.timeIntervalSince(yr); StatRow(label: "Change from yesterday", value: "\(d >= 0 ? "+" : "−")\(Int(abs(d)) / 60) min \(Int(abs(d)) % 60) s") }
                }
            } else { hero(s.polar == .day ? "24 hr" : "0 hr", s.polar == .day ? "Midnight sun: the sun does not set today" : "Polar night: the sun does not rise today") }
            Block(title: "Sun height today") {
                SeriesChart(series: [Series(name: "Altitude °", color: .yellow, pts: alts)], style: .area, tz: tz, yDomain: (alts.map(\.v).min() ?? -30)...(max(10, alts.map(\.v).max() ?? 10)), yFormat: { "\(Int($0))°" })
            }
            Block(title: "Current") { StatRow(label: "Sun altitude", value: String(format: "%.1f°", Astro.sunAltitude(now, lat: snap.lat, lon: snap.lon))) }
        }
    }

    // Moon
    private var moon: some View {
        let now = Date(), m = Astro.moon(now)
        return Group {
            VStack(spacing: 8) { MoonDisc(phase: m.phase).frame(width: 130, height: 130); Text(m.name).font(.system(size: 26, weight: .semibold)); Text("\(Int((m.illumination * 100).rounded()))% illuminated").foregroundStyle(.white.opacity(0.8)) }.frame(maxWidth: .infinity).padding(.vertical, 8)
            Block(title: "Details") {
                StatRow(label: "Moon age", value: String(format: "%.1f days", m.phase * 29.530588853))
                StatRow(label: "Next full moon", value: Fmt.stamp(m.nextFull, tz))
                StatRow(label: "Next new moon", value: Fmt.stamp(m.nextNew, tz))
            }
            Block(title: "Next 8 nights") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<8, id: \.self) { i in
                            let d = now.addingTimeInterval(Double(i) * 86400), mm = Astro.moon(d)
                            VStack(spacing: 6) { MoonDisc(phase: mm.phase).frame(width: 44, height: 44); Text(i == 0 ? "Today" : Fmt.dow(d, tz)).font(.system(size: 12, weight: .semibold)); Text("\(Int((mm.illumination * 100).rounded()))%").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)) }
                        }
                    }
                }
            }
        }
    }

    // Station
    private var station: some View {
        Group {
            hero(c.stationId ?? "—", c.stationName ?? "No nearby station report")
            Block(title: "Latest observation") {
                if let t = c.observedAt { StatRow(label: "Observed", value: "\(Fmt.stamp(t, tz)) (\(Fmt.rel(t)))") }
                StatRow(label: "Conditions", value: c.text.isEmpty ? "—" : c.text)
                StatRow(label: "Temperature", value: u.tStr(c.tempF))
                StatRow(label: "Dew point", value: c.dewF.map { u.tStr($0) } ?? "—")
                StatRow(label: "Humidity", value: c.humidity.map { "\(Int($0.rounded()))%" } ?? "—")
                StatRow(label: "Wind", value: "\(c.windDeg.map { cardinal($0) + " " } ?? "")\(u.speedStr(c.windMph))")
                StatRow(label: "Pressure", value: c.pressurePa.map { "\(u.pressure($0)) \(u.pressureUnit)" } ?? "—")
                StatRow(label: "Visibility", value: c.visibilityM.map { "\(u.visibility($0)) \(u.distUnit)" } ?? "—")
            }
            if let av = aviation {
                if let m = av.metar {
                    AviationTextBlock(title: "METAR · latest report", subtitle: av.metarTime.map { "Observed \(Fmt.stamp($0, tz)) · \(Fmt.rel($0))" }, raw: m, plain: Aviation.decodeMETAR(m, tz: tz))
                }
                if let t = av.taf {
                    AviationTextBlock(title: "TAF · terminal forecast", subtitle: "Forecast for the airport and its surroundings (about 5 statute miles).", raw: t, plain: Aviation.decodeTAF(t, tz: tz))
                }
                ForEach(av.advisories) { a in
                    AviationTextBlock(title: a.title, subtitle: a.issued.map { "Issued \(Fmt.stamp($0, tz)) · NWS Aviation Weather" }, raw: a.text, plain: Aviation.decodeAdvisory(a.text, tz: tz))
                }
            } else if c.stationId != nil, snap.usesNWS {
                Block(title: "Aviation weather") { HStack(spacing: 8) { ProgressView().tint(.white); Text("Loading METAR, TAF and AIRMETs…").foregroundStyle(.white.opacity(0.75)) } }
            }
            Block(title: "Forecast source") {
                StatRow(label: "Forecast office", value: snap.office ?? "—")
                StatRow(label: "Radar", value: snap.radarStation ?? "—")
                StatRow(label: "Forecast updated", value: snap.updated.map { Fmt.stamp($0, tz) } ?? "—")
                StatRow(label: "Coordinates", value: String(format: "%.3f, %.3f", snap.lat, snap.lon))
                StatRow(label: "Time zone", value: tz.identifier)
            }
            if !history.isEmpty {
                Block(title: "Past 24 hours (observed)") { SeriesChart(series: [Series(name: "Temperature", color: .orange, pts: history.compactMap { p in p.tempF.map { SPt(t: p.time, v: Double(u.t($0))) } })], style: .area, tz: tz, nowRule: false) }
                Block(title: "Recent reports") {
                    ForEach(Array(history.suffix(10).reversed())) { p in
                        HStack { Text(Fmt.time(p.time, tz)).frame(width: 78, alignment: .leading); Text(p.tempF.map { u.tStr($0) } ?? "—").frame(width: 44, alignment: .leading); Text(p.text.isEmpty ? "—" : p.text).lineLimit(1).foregroundStyle(.white.opacity(0.75)); Spacer() }.font(.system(size: 13)).monospacedDigit()
                    }
                }
            }
        }
    }

    // Temperature
    private var temperature: some View {
        let today = snap.days.first
        let hours = snap.hourly.prefix(48)
        let hi = hours.max { $0.tempF < $1.tempF }, lo = hours.min { $0.tempF < $1.tempF }
        return Group {
            VStack(spacing: 4) {
                WXIcon(wx: c.wx, isDay: Astro.sunAltitude(Date(), lat: snap.lat, lon: snap.lon) > -0.8, size: 44)
                Text(u.tStr(c.tempF)).font(.system(size: 76, weight: .thin))
                Text(c.text.isEmpty ? (snap.hourly.first?.short ?? "") : c.text).font(.system(size: 20, weight: .medium))
                if let t = today { Text("H:\(u.tStr(t.hi))  L:\(u.tStr(t.lo))").font(.system(size: 18)).foregroundStyle(.white.opacity(0.85)) }
            }.frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityIdentifier("detail.hero")
            Block(title: "Next 48 hours") {
                SeriesChart(series: [Series(name: "Temperature", color: .orange, pts: snap.hourSlice(Date()) { Double(u.t($0.tempF)) }),
                                     Series(name: "Feels like", color: .cyan, pts: snap.gridSeries("apparentTemperature") { Double(u.t($0 * 9 / 5 + 32)) })], tz: tz, height: 180)
            }
            Block(title: "Right now") {
                StatRow(label: "Temperature", value: u.tStr(c.tempF))
                StatRow(label: "Feels like", value: u.tStr(c.feelsF))
                if let d = c.dewF { StatRow(label: "Dew point", value: u.tStr(d)) }
                if let h = c.humidity { StatRow(label: "Humidity", value: "\(Int(h.rounded()))%") }
            }
            Block(title: "Next 48 hours range") {
                if let h = hi { StatRow(label: "Warmest", value: "\(u.tStr(h.tempF)) · \(Fmt.stamp(h.start, tz))") }
                if let l = lo { StatRow(label: "Coldest", value: "\(u.tStr(l.tempF)) · \(Fmt.stamp(l.start, tz))") }
            }
            if !history.isEmpty { Block(title: "Past 24 hours (observed)") { SeriesChart(series: [Series(name: "Temperature", color: .cyan, pts: history.compactMap { p in p.tempF.map { SPt(t: p.time, v: Double(u.t($0))) } })], style: .area, tz: tz, nowRule: false) } }
        }
    }

    // A whole forecast day
    private func day(_ d: DayForecast) -> some View {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let start = cal.startOfDay(for: d.start), end = start.addingTimeInterval(86400)
        let hrs = snap.hourly.filter { $0.start >= start && $0.start < end }
        let sun = Astro.sunTimes(d.start, lat: snap.lat, lon: snap.lon), moon = Astro.moon(d.start)
        func tot(_ key: String) -> Double { snap.grid.sum(key, from: max(start, Date()), to: end) }
        let liquid = tot("quantitativePrecipitation"), snow = tot("snowfallAmount")
        return Group {
            VStack(spacing: 4) {
                WXIcon(wx: d.wx, isDay: true, size: 48)
                Text("H:\(u.tStr(d.hi))  L:\(u.tStr(d.lo))").font(.system(size: 42, weight: .light))
                Text(d.day?.short ?? d.night?.short ?? "").font(.system(size: 18, weight: .medium)).foregroundStyle(.white.opacity(0.85))
            }.frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityIdentifier("detail.hero")
            if let p = d.day { periodBlock(p) }
            if let p = d.night { periodBlock(p) }
            if hrs.count > 2 {
                Block(title: "Temperature through the day") { SeriesChart(series: [Series(name: "Temperature", color: .orange, pts: hrs.map { SPt(t: $0.start, v: Double(u.t($0.tempF))) })], style: .area, tz: tz, nowRule: start <= Date() && Date() < end) }
                Block(title: "Chance of precipitation") { SeriesChart(series: [Series(name: "Chance %", color: .cyan, pts: hrs.map { SPt(t: $0.start, v: $0.pop) })], style: .bar, tz: tz, yDomain: 0...100, nowRule: false) }
                Block(title: "Wind") { SeriesChart(series: [Series(name: "Wind", color: .mint, pts: hrs.map { SPt(t: $0.start, v: Double(u.speed($0.windMaxMph))) })], tz: tz, nowRule: false) }
            }
            Block(title: "Details") {
                StatRow(label: "Chance of precipitation", value: "\(Int(d.pop))%")
                if liquid > 0.01 { StatRow(label: "Expected liquid", value: "\(u.precip(liquid)) \(u.precipUnit)") }
                if snow > 0.1 { StatRow(label: "Expected snow", value: "\(u.snow(snow)) \(u.snowUnit)") }
                if let r = sun.sunrise { StatRow(label: "Sunrise", value: Fmt.time(r, tz)) }
                if let s = sun.sunset { StatRow(label: "Sunset", value: Fmt.time(s, tz)) }
                StatRow(label: "Moon", value: "\(moon.name), \(Int((moon.illumination * 100).rounded()))%")
            }
        }
    }

    private func periodBlock(_ p: ForecastPeriod) -> some View {
        Block(title: p.name.isEmpty ? (p.isDay ? "Day" : "Night") : p.name) {
            HStack { WXIcon(wx: p.wx, isDay: p.isDay, size: 26); Text(u.tStr(p.tempF)).font(.system(size: 28, weight: .light)); Spacer(); Label("\(Int(p.pop))%", systemImage: "drop.fill").foregroundStyle(.cyan).font(.system(size: 14, weight: .semibold)) }
            Text(p.detailed).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
            if !p.windText.isEmpty { Label(p.windText, systemImage: "wind").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.75)) }
        }
    }

    // Single hour
    private func hour(_ p: ForecastPeriod) -> some View {
        let g = snap.grid, t = p.start.addingTimeInterval(60)
        return Group {
            VStack(spacing: 4) { WXIcon(wx: p.wx, isDay: p.isDay, size: 54); Text(u.tStr(p.tempF)).font(.system(size: 64, weight: .light)); Text(p.short).font(.system(size: 20, weight: .medium)) }.frame(maxWidth: .infinity).padding(.vertical, 8)
            Block(title: "Conditions") {
                if let a = g.value("apparentTemperature", at: t) { StatRow(label: "Feels like", value: u.tStr(a * 9 / 5 + 32)) }
                StatRow(label: "Chance of precipitation", value: "\(Int(p.pop))%")
                StatRow(label: "Wind", value: p.windText.isEmpty ? "—" : p.windText + (u.system == .metric ? " (\(u.speedStr(p.windMaxMph)))" : ""))
                if let gust = g.value("windGust", at: t) { StatRow(label: "Gusts", value: u.speedStr(gust * 0.621371)) }
                if let h = g.value("relativeHumidity", at: t) { StatRow(label: "Humidity", value: "\(Int(h.rounded()))%") }
                if let d = g.value("dewpoint", at: t) { StatRow(label: "Dew point", value: u.tStr(d * 9 / 5 + 32)) }
                if let s = g.value("skyCover", at: t) { StatRow(label: "Cloud cover", value: "\(Int(s.rounded()))%") }
                if let v = g.value("visibility", at: t) { StatRow(label: "Visibility", value: "\(u.visibility(v)) \(u.distUnit)") }
                let q = g.sum("quantitativePrecipitation", from: p.start, to: p.end); if q > 0.01 { StatRow(label: "Liquid precipitation", value: "\(u.precip(q)) \(u.precipUnit)") }
                let s = g.sum("snowfallAmount", from: p.start, to: p.end); if s > 0.1 { StatRow(label: "Snowfall", value: "\(u.snow(s)) \(u.snowUnit)") }
            }
            Block(title: "Around this time") {
                SeriesChart(series: [Series(name: "Temperature", color: .orange, pts: snap.hourly.filter { abs($0.start.timeIntervalSince(p.start)) <= 12 * 3600 }.map { SPt(t: $0.start, v: Double(u.t($0.tempF))) })], style: .area, tz: tz, nowRule: false)
            }
        }
    }
}

// MARK: - Large radar

struct RadarSheetBody: View {
    let snap: WeatherSnapshot
    @State private var player = RadarPlayer()
    @State private var product: RadarProduct = UserDefaults.standard.string(forKey: "radarProduct").flatMap(RadarProduct.init) ?? .baseReflectivity   // -radarProduct / -radarBase: demo hooks
    @State private var base: RadarBase = UserDefaults.standard.string(forKey: "radarBase").flatMap(RadarBase.init) ?? .apple
    private var region: RadarRegion? { RadarRegion.of(lat: snap.lat, lon: snap.lon) }
    private var products: [RadarProduct] { RadarProduct.available(region: region, station: snap.radarStation, daylight: Astro.sunAltitude(Date(), lat: snap.lat, lon: snap.lon) > 2) }
    private var current: RadarProduct { products.contains(product) ? product : (products.first ?? .infrared) }
    private var source: RadarSource? { current.source(region: region, station: snap.radarStation) }

    private func menu(_ icon: String, _ title: String, _ value: String, @ViewBuilder content: () -> some View) -> some View {
        Menu { content() } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.5).foregroundStyle(.white.opacity(0.6))
                    Text(value).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            }.padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.glass)
    }
    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                menu("chart.xyaxis.line", "Layer", current.title) {
                    ForEach(RadarProduct.Group.allCases) { g in
                        let items = products.filter { $0.group == g }
                        if !items.isEmpty {
                            Section(g.rawValue) {
                                ForEach(items) { p in Button { product = p } label: { if p == current { Label(p.title, systemImage: "checkmark") } else { Text(p.title) } } }
                            }
                        }
                    }
                }.accessibilityIdentifier("radar.product")
                menu(base.icon, "Map", base.title) {
                    ForEach(RadarBase.allCases) { b in Button { base = b } label: { if b == base { Label(b.title, systemImage: "checkmark") } else { Text(b.title) } } }
                }.accessibilityIdentifier("radar.base")
            }
            if let source {
                RadarPanel(snap: snap, player: player, region: region ?? .conus, source: source, base: base, interactive: true)
                    .frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.15), lineWidth: 1))
                    .accessibilityIdentifier("radar.map")
                HStack(spacing: 12) {
                    Button { player.playing.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 36, height: 36) }
                        .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityIdentifier("radar.playpause")
                    Slider(value: Binding(get: { player.position }, set: { player.playing = false; player.position = $0 }), in: 0...Double(max(1, player.frames.count - 1)))
                        .tint(.white).disabled(player.frames.count < 2)
                }
                Block(title: "Legend", footnote: current.detail) { RadarLegend(product: current) }
            }
            Block(title: "About this layer") {
                StatRow(label: "Product", value: current.title)
                StatRow(label: "Source", value: current.isSatellite ? "NOAA nowCOAST · global satellite mosaic (hourly)" : current.group == .site ? "NWS radar \(snap.radarStation ?? "—")" : "NWS radar mosaic · \(region?.title ?? "—")")
                StatRow(label: "Frames", value: player.frames.isEmpty ? "—" : "\(player.frames.count) loop frames")
                StatRow(label: "Nearest radar site", value: snap.radarStation ?? "—")
                if let s = snap.radarStation, let url = URL(string: "https://radar.weather.gov/station/\(s)/standard") { Link("Open on radar.weather.gov", destination: url).font(.system(size: 15, weight: .semibold)) }
            }
        }
        .task(id: "\(snap.lat),\(current.rawValue)") { if let source { await player.load(source) } }
        .task { await player.run() }
    }
}
