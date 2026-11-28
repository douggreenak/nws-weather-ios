import SwiftUI
import Charts

// MARK: - Alerts

struct AlertBanner: View {
    let alert: WeatherAlert
    let tz: TimeZone
    let id: String
    var tint: Color {
        switch alert.severity { case "Extreme": .red; case "Severe": .orange; case "Moderate": .yellow; case "Minor": .cyan; default: .gray }
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.event).font(.system(size: 16, weight: .semibold))
                Text(alert.expires.map { "Until \(Fmt.stamp($0, tz))" } ?? alert.headline).font(.system(size: 13)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(tint.opacity(0.55)), in: .rect(cornerRadius: 22))
        .fxSurface(id, radius: 22)
    }
}

// MARK: - Hourly

private enum HourItem: Identifiable {
    case hour(ForecastPeriod, Bool), sun(Astro.SunEvent)
    var id: String { switch self { case .hour(let p, _): "h\(p.start.timeIntervalSince1970)"; case .sun(let e): "s\(e.time.timeIntervalSince1970)" } }
    var time: Date { switch self { case .hour(let p, _): p.start; case .sun(let e): e.time } }
}

struct HourlyCard: View {
    @Environment(\.openDetail) private var openDetail
    let snap: WeatherSnapshot, units: Units, pid: String
    private var items: [HourItem] {
        let hours = Array(snap.hourly.prefix(36))
        guard let first = hours.first, let last = hours.last else { return [] }
        var out: [HourItem] = hours.enumerated().map { .hour($0.element, $0.offset == 0) }
        out += Astro.sunEvents(from: first.start, to: last.end, lat: snap.lat, lon: snap.lon).map { .sun($0) }
        return out.sorted { $0.time < $1.time }
    }
    var body: some View {
        GlassCard(id: "\(pid).hourly") {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(icon: "clock", text: "Hourly Forecast")
                Text(HourlySummary.text(snap, units)).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12).accessibilityIdentifier("hourly.summary")
                Divider().overlay(.white.opacity(0.15)).padding(.bottom, 10)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(items) { it in
                            switch it {
                            case .hour(let p, let now):
                                Button { openDetail(.hour(p)) } label: {
                                VStack(spacing: 6) {
                                    Text(now ? "Now" : Fmt.hour(p.start, snap.timeZone)).font(.system(size: 14, weight: .medium))
                                    WXIcon(wx: p.wx, isDay: p.isDay, size: 26)
                                    Text(p.pop >= 20 ? "\(Int(p.pop))%" : " ").font(.system(size: 12, weight: .semibold)).foregroundStyle(.cyan)
                                    Text(units.tStr(p.tempF)).font(.system(size: 18, weight: .medium))
                                }.frame(width: 58).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("hour.\(now ? "now" : "x")")
                            case .sun(let e):
                                VStack(spacing: 6) {
                                    Text(Fmt.time(e.time, snap.timeZone).replacingOccurrences(of: " ", with: "")).font(.system(size: 13, weight: .medium))
                                    Image(systemName: e.kind == .sunrise ? "sunrise.fill" : "sunset.fill").symbolRenderingMode(.multicolor).font(.system(size: 26)).frame(height: 28)
                                    Text(" ").font(.system(size: 12))
                                    Text(e.kind == .sunrise ? "Sunrise" : "Sunset").font(.system(size: 13, weight: .semibold))
                                }.frame(width: 66)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("hourly.scroll")
            }
        }
    }
}

enum HourlySummary {
    static func text(_ s: WeatherSnapshot, _ u: Units) -> String {
        let hrs = Array(s.hourly.prefix(24)); guard !hrs.isEmpty else { return "" }
        func kind(_ w: WX) -> String? { w.thunder ? "Thunderstorms" : (w.rain > 0 && w.snow > 0) ? "Wintry mix" : w.snow > 0 ? "Snow" : w.rain > 0 ? "Rain" : nil }
        var out: String
        if let i = hrs.firstIndex(where: { kind($0.wx) != nil }) {
            let k = kind(hrs[i].wx)!
            var j = i; while j + 1 < hrs.count, kind(hrs[j + 1].wx) != nil { j += 1 }
            if i == 0 { out = j >= hrs.count - 1 ? "\(k) expected throughout the next 24 hours." : "\(k) expected to continue until around \(Fmt.hour(hrs[j].end, s.timeZone))." }
            else { out = "\(k) expected around \(Fmt.hour(hrs[i].start, s.timeZone))." }
        } else {
            let avg = hrs.map { $0.wx.sky }.reduce(0, +) / Double(hrs.count)
            out = avg < 0.3 ? "Mostly clear conditions expected through the next 24 hours." : avg < 0.65 ? "Partly cloudy conditions expected over the next 24 hours." : "Cloudy conditions expected over the next 24 hours."
        }
        if let g = s.grid.series["windGust"]?.filter({ $0.start < Date().addingTimeInterval(24 * 3600) && $0.end > Date() }).map(\.value).max(), g * 0.621371 >= 20 {
            out += " Wind gusts are up to \(u.speedStr(g * 0.621371))."
        }
        return out
    }
}

// MARK: - Daily

func tempColor(_ f: Double) -> Color {
    let stops: [(Double, (Double, Double, Double))] = [(-20, (0.56, 0.49, 1)), (0, (0.37, 0.63, 1)), (32, (0.42, 0.82, 1)), (50, (0.49, 0.88, 0.69)), (65, (0.79, 0.89, 0.42)), (80, (1, 0.82, 0.29)), (90, (1, 0.6, 0.24)), (100, (1, 0.35, 0.3))]
    if f <= stops[0].0 { let c = stops[0].1; return Color(red: c.0, green: c.1, blue: c.2) }
    for i in 1..<stops.count where f <= stops[i].0 {
        let a = stops[i - 1], b = stops[i], t = (f - a.0) / (b.0 - a.0)
        return Color(red: a.1.0 + (b.1.0 - a.1.0) * t, green: a.1.1 + (b.1.1 - a.1.1) * t, blue: a.1.2 + (b.1.2 - a.1.2) * t)
    }
    let c = stops.last!.1; return Color(red: c.0, green: c.1, blue: c.2)
}

struct RangeBar: View {
    let lo: Double, hi: Double, min: Double, max: Double, now: Double?
    var body: some View {
        GeometryReader { g in
            let span = Swift.max(1, max - min), w = g.size.width
            let x0 = (lo - min) / span * w, x1 = Swift.max(x0 + 6, (hi - min) / span * w)
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.25))
                Capsule().fill(LinearGradient(colors: [tempColor(lo), tempColor(hi)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: x1 - x0).offset(x: x0)
                if let now { Circle().fill(.white).frame(width: 7, height: 7).overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1.5)).offset(x: Swift.min(Swift.max(0, (now - min) / span * w - 3.5), w - 7)) }
            }
        }.frame(height: 5)
    }
}

struct DailyCard: View {
    @Environment(\.openDetail) private var openDetail
    let snap: WeatherSnapshot, units: Units, pid: String
    @State private var open: Set<String> = []
    var body: some View {
        let days = Array(snap.days.prefix(14))
        let mn = days.map(\.lo).min() ?? 0, mx = days.map(\.hi).max() ?? 100
        GlassCard(id: "\(pid).daily") {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(icon: "calendar", text: "\(days.count)-Day Forecast")
                ForEach(Array(days.enumerated()), id: \.element.id) { i, d in
                    if i > 0 { Divider().overlay(.white.opacity(0.12)) }
                    Button {
                        withAnimation(.snappy(duration: 0.35)) { if open.contains(d.id) { open.remove(d.id) } else { open.insert(d.id) } }
                    } label: {
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Text(d.isToday ? "Today" : Fmt.dow(d.start, snap.timeZone)).font(.system(size: 17, weight: .medium)).frame(width: 52, alignment: .leading)
                                VStack(spacing: 0) {
                                    WXIcon(wx: d.wx, isDay: true, size: 22)
                                    Text(d.pop >= 20 ? "\(Int(d.pop))%" : " ").font(.system(size: 11, weight: .semibold)).foregroundStyle(.cyan)
                                }.frame(width: 40)
                                Text(units.tStr(d.lo)).foregroundStyle(.white.opacity(0.65)).frame(width: 40, alignment: .trailing)
                                RangeBar(lo: d.lo, hi: d.hi, min: mn, max: mx, now: d.isToday ? snap.current.tempF : nil)
                                Text(units.tStr(d.hi)).frame(width: 40, alignment: .trailing)
                            }
                            .font(.system(size: 17, weight: .medium)).monospacedDigit()
                            .padding(.vertical, 8).frame(minHeight: 50)
                            if open.contains(d.id) {
                                VStack(alignment: .leading, spacing: 10) {
                                    if let p = d.day { detail(p) }
                                    if let p = d.night { detail(p) }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10).transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("day.\(i)")
                    .accessibilityHint(open.contains(d.id) ? "Collapse details" : "Show day and night details")
                    if open.contains(d.id) {
                        Button { openDetail(.day(d)) } label: {
                            HStack { Text("Full day details"); Spacer(); Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)) }
                                .font(.system(size: 14, weight: .semibold)).padding(.vertical, 10).padding(.horizontal, 12)
                                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(.plain).padding(.bottom, 8).accessibilityIdentifier("day.more.\(i)")
                    }
                }
            }
        }
    }
    private func detail(_ p: ForecastPeriod) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(p.name.isEmpty ? (p.isDay ? "Day" : "Night") : p.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.65)).textCase(.uppercase)
            Text(p.detailed).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Label(p.windText.isEmpty ? "Calm" : p.windText.replacingOccurrences(of: "mph", with: units.system == .imperial ? "mph" : "mph"), systemImage: "wind")
                Label("\(Int(p.pop))%", systemImage: "drop.fill")
            }.font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).padding(.top, 3)
        }
    }
}

// MARK: - Radar (NWS RIDGE imagery)

struct AnimatedGIF: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> UIImageView { let v = UIImageView(); v.contentMode = .scaleAspectFill; v.clipsToBounds = true; v.setContentHuggingPriority(.defaultLow, for: .horizontal); v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); return v }
    func updateUIView(_ v: UIImageView, context: Context) { v.image = image }
}

enum GIFDecoder {
    static func decode(_ data: Data) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        if n <= 1 { return UIImage(data: data) }
        var frames: [UIImage] = [], total = 0.0
        for i in 0..<n {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let d = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            total += max(d, 0.05); frames.append(UIImage(cgImage: cg))
        }
        return UIImage.animatedImage(with: frames, duration: total)
    }
}

struct RadarCard: View {
    @Environment(\.openDetail) private var openDetail
    let snap: WeatherSnapshot, pid: String
    @State private var player = RadarPlayer()
    @State private var loop = true
    private var region: RadarRegion? { RadarRegion.of(lat: snap.lat, lon: snap.lon) }
    var body: some View {
        GlassCard(id: "\(pid).radar") {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(icon: "dot.radiowaves.left.and.right", text: "Radar", trailing: AnyView(
                    Picker("Radar mode", selection: $loop) { Text("Loop").tag(true); Text("Latest").tag(false) }
                        .pickerStyle(.segmented).frame(width: 130).accessibilityIdentifier("radar.mode")))
                Group {
                    if let region { RadarPanel(snap: snap, player: player, region: region) }
                    else { RadarGIFView(station: snap.radarStation, loop: loop) }
                }
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.2), lineWidth: 1))
                .overlay(alignment: .bottomTrailing) { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .bold)).padding(8).background(.black.opacity(0.4), in: Circle()).padding(8) }
                .contentShape(Rectangle()).onTapGesture { openDetail(.radar) }
                .accessibilityAddTraits(.isButton).accessibilityIdentifier("radar.image")
                HStack {
                    Text("NWS radar · \(region?.title ?? snap.radarStation ?? "n/a")").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    if region != nil { RadarLegend(compact: true).frame(width: 130) }
                }.padding(.top, 8)
            }
        }
        .task(id: "\(snap.lat),\(snap.lon)") { if let region { await player.load(region) } }
        .task(id: snap.lat) { await player.run() }
        .onChange(of: loop) { _, v in player.playing = v; if !v { player.index = max(0, player.frames.count - 1) } }
    }
}

// MARK: - Detailed forecast text

struct ForecastTextCard: View {
    let snap: WeatherSnapshot, pid: String
    var onDiscussion: () -> Void
    var body: some View {
        GlassCard(id: "\(pid).text") {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(icon: "text.alignleft", text: snap.usesNWS ? "NWS Forecast" : "Forecast")
                ForEach(Array(snap.periods.prefix(4))) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.65)).textCase(.uppercase)
                        Text(p.detailed).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                    }.padding(.bottom, 12)
                }
                if snap.discussion != nil {
                    Divider().overlay(.white.opacity(0.15))
                    Button(action: onDiscussion) {
                        HStack { Label("Forecast Discussion", systemImage: "doc.text").font(.system(size: 16, weight: .semibold)); Spacer(); Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).opacity(0.6) }
                            .padding(.top, 12).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("btn.discussion")
                }
            }
        }
    }
}

// MARK: - Trend chart

struct ChartCard: View {
    @Environment(\.openDetail) private var openDetail
    let snap: WeatherSnapshot, units: Units, pid: String
    enum Mode: String, CaseIterable { case temp = "Temp", precip = "Precip", wind = "Wind" }
    @State private var mode: Mode = .temp
    @State private var touchX: CGFloat?
    private struct Pt: Identifiable { let id = UUID(); let t: Date; let v: Double }
    private var pts: [Pt] {
        let h = Array(snap.hourly.prefix(48))
        switch mode {
        case .temp: return h.map { Pt(t: $0.start, v: Double(units.t($0.tempF))) }
        case .precip: return h.map { Pt(t: $0.start, v: $0.pop) }
        case .wind: return h.map { Pt(t: $0.start, v: Double(units.speed($0.windMaxMph))) }
        }
    }
    @ViewBuilder private func chart(_ data: [Pt]) -> some View {
        if mode == .precip {
            Chart(data) { p in BarMark(x: .value("Time", p.t, unit: .hour), y: .value("Chance", p.v)).foregroundStyle(.cyan.gradient) }
        } else {
            Chart(data) { p in
                LineMark(x: .value("Time", p.t), y: .value("Value", p.v)).interpolationMethod(.catmullRom).foregroundStyle(.white).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
    }
    private func valueText(_ v: Double) -> String {
        mode == .temp ? "\(Int(v.rounded()))\(units.temp.rawValue)" : mode == .precip ? "\(Int(v.rounded()))%" : "\(Int(v.rounded())) \(units.speedUnit)"
    }
    /// Press and hold, then drag, to read the exact value at any hour (a plain swipe still scrolls the page).
    private func inspector(_ proxy: ChartProxy, _ data: [Pt]) -> some View {
        GeometryReader { g in
            let plot = proxy.plotFrame.map { g[$0] } ?? g.frame(in: .local)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(LongPressGesture(minimumDuration: 0.2, maximumDistance: 8).sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { v in if case .second(true, let d?) = v { touchX = min(max(d.location.x, plot.minX), plot.maxX) } }
                        .onEnded { _ in withAnimation(.easeOut(duration: 0.25)) { touchX = nil } })
                if let x = touchX, let t = proxy.value(atX: x - plot.minX, as: Date.self),
                   let p = data.min(by: { abs($0.t.timeIntervalSince(t)) < abs($1.t.timeIntervalSince(t)) }), let px = proxy.position(forX: p.t), let py = proxy.position(forY: p.v) {
                    let sx = px + plot.minX
                    Rectangle().fill(.white.opacity(0.75)).frame(width: 1.5, height: plot.height).position(x: sx, y: plot.midY).allowsHitTesting(false)
                    Circle().fill(.white).overlay(Circle().stroke(.cyan, lineWidth: 3)).frame(width: 12, height: 12).position(x: sx, y: py + plot.minY).allowsHitTesting(false)
                    VStack(spacing: 1) {
                        Text(Fmt.stamp(p.t, snap.timeZone)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                        Text(valueText(p.v)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5).glassEffect(.regular, in: .rect(cornerRadius: 12)).fixedSize()
                    .position(x: min(max(sx, plot.minX + 48), plot.maxX - 48), y: plot.minY + 20).allowsHitTesting(false)
                }
            }
        }
    }
    var body: some View {
        let data = pts
        GlassCard(id: "\(pid).chart") {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(icon: "chart.xyaxis.line", text: "Next 48 Hours", trailing: AnyView(
                    Picker("Chart", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).frame(width: 190).accessibilityIdentifier("chart.mode")))
                chart(data)
                .chartYScale(domain: mode == .precip ? 0...100 : (data.map(\.v).min() ?? 0) - 3 ... (data.map(\.v).max() ?? 10) + 3)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { v in
                        AxisGridLine().foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel { if let d = v.as(Date.self) { Text(Fmt.hour(d, snap.timeZone)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7)) } }
                    }
                }
                .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(.white.opacity(0.12)); AxisValueLabel().foregroundStyle(.white.opacity(0.7)) } }
                .chartOverlay { proxy in inspector(proxy, data) }
                .frame(height: 170)
                .contentShape(Rectangle()).onTapGesture { openDetail(mode == .temp ? .temperature : mode == .precip ? .precip : .wind) }
                .accessibilityIdentifier("chart.view")
                Text(mode == .temp ? "Temperature (\(units.temp.rawValue))" : mode == .precip ? "Chance of precipitation (%)" : "Wind speed (\(units.speedUnit))")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).padding(.top, 6)
            }
        }
    }
}
