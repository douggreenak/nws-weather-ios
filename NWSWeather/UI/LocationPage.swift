import SwiftUI

struct LocationPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hsc
    let place: Place
    var onScroll: (CGFloat) -> Void
    var openAlert: (WeatherAlert) -> Void
    var openDiscussion: () -> Void
    var openDetail: (DetailKind) -> Void
    @State private var scrollPos = ScrollPosition(edge: .top)

    private var pid: String { place.id.uuidString.prefix(8).lowercased() }
    private var wide: Bool { hsc == .regular }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    hero
                    if let err = model.errors[place.id], model.snapshots[place.id] == nil { errorCard(err) }
                    else if let snap = model.snapshots[place.id] { content(snap) }
                    else { skeleton }
                }
                .frame(maxWidth: wide ? 1100 : 640)
                .padding(.horizontal, 14).padding(.bottom, 50)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($scrollPos)
            .scrollIndicators(.hidden)
            // Choosing a place always shows it from the top (never left part-way down by layout changes while it loads).
            .onChange(of: model.selectedID) { _, id in if id == place.id, UserDefaults.standard.string(forKey: "scrollTo") == nil { scrollPos.scrollTo(edge: .top) } }
            .onChange(of: model.snapshots[place.id] == nil) { _, _ in
                if place.id == model.selectedID, UserDefaults.standard.string(forKey: "scrollTo") == nil { scrollPos.scrollTo(edge: .top) }
            }
            .environment(\.openDetail, openDetail)
            .refreshable { await model.load(place, force: true) }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, y in onScroll(y) }
            .task(id: model.snapshots[place.id]?.fetchedAt) {
                // Test/demo hook: -scrollTo hourly|daily|radar|tiles|text
                if place.id == model.selectedID, let target = UserDefaults.standard.string(forKey: "scrollTo"), model.snapshots[place.id] != nil {
                    try? await Task.sleep(for: .milliseconds(600))
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
    }

    // MARK: Hero
    @ViewBuilder private var hero: some View {
        let snap = model.snapshots[place.id]
        let units = model.units
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if place.isCurrentLocation { Image(systemName: "location.fill").font(.system(size: 14)) }
                Text(place.name).font(.system(size: 32, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .accessibilityIdentifier("hero.place")
            if let snap {
                let c = snap.current
                Text(units.tStr(c.tempF)).font(.system(size: 104, weight: .thin)).tracking(-2).padding(.leading, 18)
                    .accessibilityIdentifier("hero.temp").contentTransition(.numericText())
                    .contentShape(Rectangle()).onTapGesture { openDetail(.temperature) }
                    .accessibilityAddTraits(.isButton).accessibilityHint("Shows temperature details")
                Text(model.sim?.title ?? c.text).font(.system(size: 22, weight: .medium)).accessibilityIdentifier("hero.condition")
                if let d = snap.days.first { Text("H:\(units.tStr(d.hi))  L:\(units.tStr(d.lo))").font(.system(size: 20, weight: .medium)).padding(.top, 2).accessibilityIdentifier("hero.hilo") }
                HStack(spacing: 14) {
                    Label("Feels " + units.tStr(c.feelsF), systemImage: "thermometer.medium")
                    if let h = c.humidity { Label("\(Int(h.rounded()))%", systemImage: "humidity.fill") }
                    Label(units.speedStr(c.windMph), systemImage: "wind")
                }.font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.9)).padding(.top, 8).accessibilityIdentifier("hero.stats")
                if let sim = model.sim {
                    Label("Simulating \(sim.title)", systemImage: "wand.and.stars").font(.system(size: 12, weight: .bold)).textCase(.uppercase)
                        .padding(.horizontal, 12).padding(.vertical, 6).foregroundStyle(.yellow).glassEffect(.regular.tint(.yellow.opacity(0.25)), in: .capsule).padding(.top, 10)
                        .accessibilityIdentifier("hero.simtag")
                }
            } else {
                Text("--°").font(.system(size: 104, weight: .thin)).opacity(0.5).padding(.leading, 18)
                Text(model.loading.contains(place.id) ? "Loading…" : " ").font(.system(size: 22, weight: .medium))
            }
            if model.places.count > 1 {
                HStack(spacing: 7) { ForEach(model.places) { p in Circle().fill(.white.opacity(p.id == place.id ? 1 : 0.35)).frame(width: 7, height: 7) } }.padding(.top, 14)
                    .accessibilityHidden(true)
            }
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 1)
        .padding(.top, 62).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .id("hero")
    }

    // MARK: Content
    @ViewBuilder private func content(_ snap: WeatherSnapshot) -> some View {
        let units = model.units
        VStack(spacing: 14) {
            if !snap.alerts.isEmpty {
                VStack(spacing: 10) {
                    ForEach(snap.alerts.prefix(5)) { a in
                        Button { openAlert(a) } label: { AlertBanner(alert: a, tz: snap.timeZone, id: "\(pid).alert.\(a.id.suffix(10))") }.buttonStyle(.plain)
                            .accessibilityIdentifier("alert.row")
                    }
                }
            }
            HourlyCard(snap: snap, units: units, pid: pid).id("hourly").zIndex(20)
            if wide {
                HStack(alignment: .top, spacing: 14) {
                    DailyCard(snap: snap, units: units, pid: pid).frame(maxWidth: .infinity).id("daily")
                    VStack(spacing: 14) { if snap.usesNWS { RadarCard(snap: snap, pid: pid).id("radar") }; ChartCard(snap: snap, units: units, pid: pid) }.frame(maxWidth: .infinity)
                }
            } else {
                DailyCard(snap: snap, units: units, pid: pid).id("daily").zIndex(19)
                if snap.usesNWS { RadarCard(snap: snap, pid: pid).id("radar").zIndex(18) }
                ChartCard(snap: snap, units: units, pid: pid).zIndex(17)
            }
            let cols = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)] + (wide ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)] : [])
            LazyVGrid(columns: cols, spacing: 14) {
                FeelsLikeTile(snap: snap, units: units, pid: pid).zIndex(30)
                WindTile(snap: snap, units: units, pid: pid).zIndex(29)
                HumidityTile(snap: snap, units: units, pid: pid).zIndex(28)
                PressureTile(snap: snap, units: units, pid: pid).zIndex(27)
                VisibilityTile(snap: snap, units: units, pid: pid).zIndex(26)
                PrecipTile(snap: snap, units: units, pid: pid).zIndex(25)
                CloudTile(snap: snap, pid: pid).zIndex(24)
                SunTile(snap: snap, pid: pid).zIndex(23)
                MoonTile(snap: snap, pid: pid).zIndex(22)
                StationTile(snap: snap, pid: pid).zIndex(21)
            }.id("tiles").zIndex(16)
            ForecastTextCard(snap: snap, pid: pid, onDiscussion: openDiscussion).id("text").zIndex(15)
            VStack(spacing: 4) {
                Text("Data: \(snap.source)").font(.system(size: 12, weight: .semibold))
                Text("Forecast updated \(snap.updated.map { Fmt.stamp($0, snap.timeZone) } ?? "—") · \(snap.office ?? (snap.usesNWS ? "NWS" : "global models"))").font(.system(size: 12))
            }.foregroundStyle(.white.opacity(0.7)).padding(.top, 12).accessibilityIdentifier("footer")
        }
    }

    private var skeleton: some View {
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.clear).frame(height: i == 0 ? 190 : 260)
                    .glassEffect(.regular, in: .rect(cornerRadius: 26)).opacity(0.7)
                    .overlay { ProgressView().tint(.white).opacity(i == 0 ? 1 : 0) }
            }
        }.accessibilityIdentifier("skeleton")
    }

    private func errorCard(_ msg: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "cloud.bolt.rain.fill").symbolRenderingMode(.multicolor).font(.system(size: 36))
            Text("Can't load the forecast").font(.system(size: 20, weight: .semibold))
            Text(msg).font(.system(size: 15)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
            Button { Task { await model.load(place, force: true) } } label: { Label("Try Again", systemImage: "arrow.clockwise").padding(.horizontal, 8) }
                .buttonStyle(.glassProminent).accessibilityIdentifier("btn.retry")
        }
        .padding(24).frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .accessibilityIdentifier("error.card")
    }
}
