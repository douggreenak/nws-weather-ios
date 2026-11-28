import SwiftUI

enum SheetKind: Identifiable {
    case locations, settings, alert(WeatherAlert), discussion, detail(DetailKind)
    var id: String { switch self { case .locations: "loc"; case .settings: "set"; case .alert(let a): "alert\(a.id)"; case .discussion: "afd"; case .detail(let k): "detail\(k.id)" } }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: SheetKind?
    @State private var scrolled = false
    @State private var pageID: UUID?
    @State private var tilt = TiltSensor()

    var body: some View {
        let place = model.selectedPlace
        let sky = model.sky(for: place)
        let palette = SkyTheme.palette(altitude: sky.altitude, wx: sky.wx)
        GeometryReader { geo in
            ZStack {
                SkyBackground(palette: palette)
                FXBackLayer(engine: model.fx)
                pager
                topBar(place: place, sky: sky)
                FXFrontLayer(engine: model.fx)
                toast
            }
            .background(ShakeDetector { model.fx.shake(); UIImpactFeedbackGenerator(style: .medium).impactOccurred() }.frame(width: 1, height: 1))
            .onAppear { model.fx.topInset = geo.safeAreaInsets.top + 56 }
            .onChange(of: geo.safeAreaInsets.top) { _, v in model.fx.topInset = v + 56 }
        }
        .environment(\.glassDark, min(0.34, 0.08 + max(0, palette.luminance - 0.33) * 0.9))
        .preferredColorScheme(.dark)
        .environment(\.fxEngine, model.fx)
        .onChange(of: sheet == nil) { _, closed in model.fx.suspended = !closed }
        .onPreferenceChange(FXSurfaceKey.self) { list in model.fx.surfaces = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b }) }
        .onChange(of: sky, initial: true) { _, s in model.fx.apply(s) }
        .onChange(of: model.effects, initial: true) { _, m in model.fx.mode = m }
        .onChange(of: model.timelapse, initial: true) { _, v in model.fx.speed = v }
        
        .onChange(of: model.selectedID) { _, id in
            model.fx.activePrefix = id.uuidString.prefix(8).lowercased()
            model.fx.switchPlace(model.sky(for: model.selectedPlace))
            withAnimation(.snappy) { pageID = id }; Task { await model.load(model.selectedPlace) } }
        .onChange(of: pageID) { _, id in if let id, id != model.selectedID { model.selectedID = id } }
        .onChange(of: scenePhase) { _, p in
            if p == .active { model.loadAllStale(); model.applyPendingSelection(); if UserDefaults.standard.string(forKey: "demoTilt") == nil { tilt.start { model.fx.tilt = $0 } } }
            else { tilt.stop(); model.fx.tilt = 0 }
        }
        .onOpenURL { url in
            if url.scheme == "nwsweather", url.host == "place", let id = UUID(uuidString: url.lastPathComponent), model.places.contains(where: { $0.id == id }) { model.selectedID = id }
        }
        .task {
            pageID = model.selectedID
            model.fx.snap()
            model.fx.activePrefix = model.selectedID.uuidString.prefix(8).lowercased()
            if let t = UserDefaults.standard.string(forKey: "demoTilt").flatMap(Double.init) { model.fx.tilt = t }   // test hook: fixed tilt, no sensor
            else { tilt.start { model.fx.tilt = $0 } }
            Task.detached(priority: .utility) { _ = Cities.search("zz") }   // warm the place index so the first search opens instantly
            if UserDefaults.standard.bool(forKey: "prefillSnow") { try? await Task.sleep(for: .seconds(1.5)); model.fx.prefillSnow(9) }
            model.loadAllStale()
            if let s = UserDefaults.standard.string(forKey: "sheet") {   // demo/test hook: -sheet locations|settings|detail-wind|...
                try? await Task.sleep(for: .seconds(6))
                let k: [String: DetailKind] = ["detail-feels": .feels, "detail-wind": .wind, "detail-humidity": .humidity, "detail-pressure": .pressure, "detail-visibility": .visibility,
                                               "detail-precip": .precip, "detail-clouds": .clouds, "detail-sun": .sun, "detail-moon": .moon, "detail-station": .station, "detail-radar": .radar, "detail-temperature": .temperature]
                switch s {
                case "locations": sheet = .locations
                case "settings": sheet = .settings
                case "discussion": sheet = .discussion
                case "detail-day": if let d = model.selectedSnapshot?.days.dropFirst().first { sheet = .detail(.day(d)) }
                case "detail-hour": if let h = model.selectedSnapshot?.hourly.dropFirst(3).first { sheet = .detail(.hour(h)) }
                default: if let d = k[s], model.selectedSnapshot != nil { sheet = .detail(d) }
                }
            }
            Task { await model.refreshUserCoord() }
            if let d = UserDefaults.standard.object(forKey: "shakeAt") as? Double {
                let delay: Duration = .seconds(d)
                Task { try? await Task.sleep(for: delay); model.fx.shake() }
            }
            while !Task.isCancelled {                      // keep sun position + age labels fresh; auto-refresh
                try? await Task.sleep(for: .seconds(60)); model.now = Date()
                if let s = model.selectedSnapshot, Date().timeIntervalSince(s.fetchedAt) > 600 { model.refreshSelected(force: false) }
            }
        }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .locations: LocationsSheet().presentationDetents([.large])
            case .settings: SettingsSheet().presentationDetents([.large])
            case .alert(let a): AlertSheet(alert: a, tz: model.selectedSnapshot?.timeZone ?? .current).presentationDetents([.medium, .large])
            case .detail(let k):
                if let snap = model.selectedSnapshot { DetailSheet(kind: k, snap: snap, place: model.selectedPlace).presentationDetents([.large]) }
            case .discussion:
                if let d = model.selectedSnapshot?.discussion { DiscussionSheet(product: d, tz: model.selectedSnapshot?.timeZone ?? .current).presentationDetents([.large]) }
            }
        }
    }

    private var pager: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(model.places) { p in
                    LocationPage(place: p,
                                 onScroll: { y in if p.id == model.selectedID { model.fx.scrollY = Double(y) }; if p.id == model.selectedID { let s = y > 150; if s != scrolled { withAnimation(.snappy) { scrolled = s } } } },
                                 openAlert: { sheet = .alert($0) }, openDiscussion: { sheet = .discussion }, openDetail: { sheet = .detail($0) })
                        .containerRelativeFrame(.horizontal).id(p.id)
                }
            }.scrollTargetLayout()
        }
        .scrollPosition(id: $pageID).scrollTargetBehavior(.paging).scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .bottom)
    }

    private func topBar(place: Place, sky: SkyState) -> some View {
        VStack {
            HStack(spacing: 10) {
                Button { sheet = .locations } label: { Image(systemName: "list.bullet").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44) }
                    .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Locations").accessibilityIdentifier("btn.locations")
                pill(place: place, sky: sky).frame(maxWidth: .infinity)
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button { model.refreshSelected() } label: {
                            Group {
                                if model.loading.contains(place.id) { ProgressView().controlSize(.small).tint(.white) }
                                else { Image(systemName: "arrow.clockwise").font(.system(size: 17, weight: .semibold)) }
                            }.frame(width: 44, height: 44)
                        }.buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Refresh").accessibilityIdentifier("btn.refresh")
                        Button { sheet = .settings } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44) }
                            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Settings and simulator").accessibilityIdentifier("btn.settings")
                    }
                }
            }
            .padding(.horizontal, 14).padding(.top, 4)
            Spacer()
        }
    }

    private func pill(place: Place, sky: SkyState) -> some View {
        let c = model.selectedSnapshot?.current
        let name = Text(place.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
        let temp = c.map { Text(model.units.tStr($0.tempF)).font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1) }
        let icon = c.map { WXIcon(wx: model.sim.map(WX.scenario) ?? $0.wx, isDay: sky.isDay, size: 18) }
        // Use the richest variant that fits the space between the side buttons; never truncate the temperature.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) { icon; name; temp }.fixedSize()
            HStack(spacing: 7) { name; temp }.fixedSize()
            HStack(spacing: 7) { icon; temp }.fixedSize()
            HStack(spacing: 6) { name.minimumScaleFactor(0.6); temp.fixedSize() }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .glassEffect(.regular, in: .capsule)
        .fxSurface("pill.\(place.id.uuidString.prefix(8))", radius: 22, pinned: true, enabled: scrolled)
        .opacity(scrolled ? 1 : 0).offset(y: scrolled ? 0 : -12).scaleEffect(scrolled ? 1 : 0.9)
        .accessibilityHidden(!scrolled).accessibilityIdentifier("pill")
    }

    @ViewBuilder private var toast: some View {
        if let t = model.toastText {
            VStack { Spacer(); Text(t).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 12).glassEffect(.regular, in: .capsule).padding(.bottom, 40) }
                .transition(.move(edge: .bottom).combined(with: .opacity)).animation(.snappy, value: model.toastText)
                .accessibilityIdentifier("toast")
        }
    }
}
