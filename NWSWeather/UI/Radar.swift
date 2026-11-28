import SwiftUI
import MapKit

// MARK: - NWS radar mosaics (NOAA/NCEP WMS) on an Apple Maps base

/// Tile overlay that knows how many of its tiles are still downloading (so the map can show a loading wheel).
class CountingTileOverlay: MKTileOverlay, @unchecked Sendable {
    private let lock = NSLock()
    private var inflight = 0
    var onChange: (() -> Void)?
    var isLoading: Bool { lock.lock(); defer { lock.unlock() }; return inflight > 0 }
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        lock.lock(); inflight += 1; lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
        let finish: (Data?, Error?) -> Void = { [weak self] d, e in
            result(d, e)
            guard let self else { return }
            self.lock.lock(); self.inflight -= 1; self.lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.onChange?() }
        }
        let delay = UserDefaults.standard.double(forKey: "radarDelay")      // demo/test hook: -radarDelay <seconds> slows tile loading
        if delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + delay) { super.loadTile(at: path, result: finish) } }
        else { super.loadTile(at: path, result: finish) }
    }
}

/// Tile overlay that asks the NCEP WMS server for a transparent PNG per Web-Mercator tile.
final class WMSRadarOverlay: CountingTileOverlay, @unchecked Sendable {
    let source: RadarSource, time: String
    init(source: RadarSource, time: String) {
        self.source = source; self.time = time
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256); canReplaceMapContent = false
    }
    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let world = 20037508.342789244, n = Double(1 << path.z), size = world * 2 / n
        let minX = -world + Double(path.x) * size, maxY = world - Double(path.y) * size
        let bbox = "\(minX),\(maxY - size),\(minX + size),\(maxY)"
        return URL(string: "\(source.endpoint)?service=WMS&version=1.1.1&request=GetMap&layers=\(source.layer)&styles=&format=image/png&transparent=true&srs=EPSG:3857&bbox=\(bbox)&width=256&height=256\(time.isEmpty ? "" : "&time=\(time)")")!
    }
}

/// NWS-style base map: NOAA's geopolitical fill, state and county lines, drawn in place of Apple's map.
final class NWSBaseOverlay: CountingTileOverlay, @unchecked Sendable {
    init() { super.init(urlTemplate: nil); tileSize = CGSize(width: 256, height: 256); canReplaceMapContent = true }
    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let world = 20037508.342789244, n = Double(1 << path.z), size = world * 2 / n
        let minX = -world + Double(path.x) * size, maxY = world - Double(path.y) * size
        let bbox = "\(minX),\(maxY - size),\(minX + size),\(maxY)"
        return URL(string: "https://opengeo.ncep.noaa.gov/geoserver/ows?service=WMS&version=1.1.1&request=GetMap&layers=geopolitical_fill,geopolitical,us_counties,state_boundary&styles=&format=image/png&transparent=false&srs=EPSG:3857&bbox=\(bbox)&width=256&height=256")!
    }
}

struct RadarMap: UIViewRepresentable {
    let center: CLLocationCoordinate2D
    let placeName: String
    let source: RadarSource
    var base: RadarBase = .apple
    let frames: [String]
    let index: Int
    var interactive = false
    var spanMeters: Double = 450_000
    var onLoading: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.preferredConfiguration = Self.configuration(base)
        m.overrideUserInterfaceStyle = .dark
        m.showsCompass = false; m.showsScale = false
        m.isScrollEnabled = interactive; m.isZoomEnabled = interactive; m.isRotateEnabled = false; m.isPitchEnabled = false
        m.region = MKCoordinateRegion(center: center, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters)
        let a = MKPointAnnotation(); a.coordinate = center; a.title = placeName
        m.addAnnotation(a)
        return m
    }

    static func configuration(_ base: RadarBase) -> MKMapConfiguration {
        switch base {
        case .apple, .nws:
            let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            cfg.pointOfInterestFilter = .excludingAll
            return cfg
        case .satellite:
            let cfg = MKHybridMapConfiguration(elevationStyle: .flat)
            cfg.pointOfInterestFilter = .excludingAll
            return cfg
        }
    }

    func updateUIView(_ m: MKMapView, context: Context) {
        let c = context.coordinator
        m.isScrollEnabled = interactive; m.isZoomEnabled = interactive
        if c.baseKey != base { c.baseKey = base; m.preferredConfiguration = Self.configuration(base); c.frames = ["\u{0}"] }   // force the overlays to be rebuilt
        if c.frames != frames || c.sourceKey != source {
            m.removeOverlays(m.overlays); c.renderers.removeAll()
            c.frames = frames; c.sourceKey = source
            c.baseOverlay = nil
            if base == .nws { let b = NWSBaseOverlay(); b.onChange = { [weak c] in c?.report() }; c.baseOverlay = b; m.addOverlay(b, level: .aboveLabels) }
            c.overlays = frames.map { f in let o = WMSRadarOverlay(source: source, time: f); o.onChange = { [weak c] in c?.report() }; return o }
            for o in c.overlays { m.addOverlay(o, level: .aboveLabels) }
        }
        c.onLoading = onLoading
        c.index = index
        DispatchQueue.main.async { c.report() }
        for (i, o) in c.overlays.enumerated() { c.renderers[ObjectIdentifier(o)]?.alpha = i == index ? source.opacity : 0 }
        if c.centerKey != "\(center.latitude),\(center.longitude)" {
            c.centerKey = "\(center.latitude),\(center.longitude)"
            m.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters), animated: false)
            m.removeAnnotations(m.annotations)
            let a = MKPointAnnotation(); a.coordinate = center; a.title = placeName; m.addAnnotation(a)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var frames: [String] = [], overlays: [WMSRadarOverlay] = [], index = 0, centerKey = "", sourceKey: RadarSource?, baseKey: RadarBase?
        var renderers: [ObjectIdentifier: MKTileOverlayRenderer] = [:]
        var baseOverlay: NWSBaseOverlay?
        var onLoading: (Bool) -> Void = { _ in }
        private var lastLoading: Bool?
        /// Loading = the frame being shown (or the NWS base map) still has tiles in flight.
        func report() {
            let shown = overlays.indices.contains(index) ? overlays[index].isLoading : false
            let l = shown || (baseOverlay?.isLoading ?? false)
            guard l != lastLoading else { return }
            lastLoading = l; onLoading(l)
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let b = overlay as? NWSBaseOverlay { return MKTileOverlayRenderer(tileOverlay: b) }
            guard let t = overlay as? WMSRadarOverlay else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKTileOverlayRenderer(tileOverlay: t)
            r.alpha = overlays.firstIndex(where: { $0 === t }) == index ? t.source.opacity : 0
            renderers[ObjectIdentifier(t)] = r
            return r
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let v = MKAnnotationView(annotation: annotation, reuseIdentifier: "dot")
            let d: CGFloat = 16
            v.image = UIGraphicsImageRenderer(size: CGSize(width: d, height: d)).image { c in
                UIColor.white.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: d, height: d))
                UIColor.systemBlue.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 3, y: 3, width: d - 6, height: d - 6))
            }
            v.layer.shadowColor = UIColor.black.cgColor; v.layer.shadowOpacity = 0.4; v.layer.shadowRadius = 3; v.layer.shadowOffset = .zero
            v.displayPriority = .required
            return v
        }
    }
}

// MARK: - Playback model + panel

@MainActor @Observable
final class RadarPlayer {
    var frames: [String] = []
    var index = 0
    var playing = true
    var failed = false
    func load(_ region: RadarRegion) async { await load(region.baseSource) }
    func load(_ source: RadarSource) async {
        frames = []; failed = false
        let f = await RadarFrameStore.shared.frames(for: source)
        if Task.isCancelled { return }
        frames = f; failed = f.isEmpty; index = max(0, f.count - 1)
        if f == [""] { frames = f }
    }
    func run() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(index == frames.count - 1 ? 1300 : 450))
            if playing, frames.count > 1 { index = (index + 1) % frames.count }
        }
    }
    func date(_ i: Int) -> Date? { frames.indices.contains(i) ? NWSDate.parse(frames[i]) : nil }
}

struct RadarLegend: View {
    var compact = false
    var product: RadarProduct = .baseReflectivity
    private var spec: (colors: [Color], labels: [String]) {
        let rain: [Color] = [Color(red: 0.2, green: 0.9, blue: 0.9), .green, .yellow, .orange, .red, Color(red: 0.8, green: 0, blue: 0.7)]
        switch product {
        case .baseReflectivity, .compositeReflectivity, .siteReflectivity: return (rain, compact ? ["Light", "Heavy"] : ["Light", "Moderate", "Heavy"])
        case .echoTops: return ([.blue, .cyan, .green, .yellow, .orange, .red, .purple], ["Low tops", "Medium", "Tall tops"])
        case .precipType: return ([.green, .blue, .pink, .orange, .red], ["Rain", "Snow", "Mix", "Hail"])
        case .siteVelocity: return ([.green, Color(white: 0.5), .red], ["Toward radar", "Calm", "Away from radar"])
        case .hydrometeor: return ([.gray, .green, .cyan, .yellow, .orange, .red], ["Non-weather", "Rain", "Snow", "Hail"])
        case .stormTotal, .oneHour: return ([Color(red: 0.2, green: 0.9, blue: 0.9), .green, .yellow, .orange, .red, .purple], ["Little", "Moderate", "A lot"])
        case .infrared, .shortwave: return ([.white, .cyan, .blue, Color(white: 0.45), Color(white: 0.1)], ["Cold, high cloud", "", "Warm surface"])
        case .waterVapor: return ([.white, .cyan, .blue, .orange, .brown], ["Moist", "", "Dry"])
        case .visible: return ([.white, Color(white: 0.55), .black], ["Bright cloud", "", "Dark surface"])
        }
    }
    var body: some View {
        let sp = spec
        VStack(spacing: 4) {
            LinearGradient(colors: sp.colors, startPoint: .leading, endPoint: .trailing).frame(height: 8).clipShape(Capsule())
            HStack { ForEach(Array(sp.labels.enumerated()), id: \.offset) { i, l in if i > 0 { Spacer() }; Text(l) } }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The radar surface used in the card (static) and in the sheet (interactive). Falls back to the station GIF outside the mosaic regions.
struct RadarPanel: View {
    let snap: WeatherSnapshot
    let player: RadarPlayer
    let region: RadarRegion
    var source: RadarSource? = nil
    var base: RadarBase = .apple
    var interactive = false
    @State private var tilesLoading = false
    var body: some View {
        let src = source ?? region.baseSource
        ZStack(alignment: .topLeading) {
            RadarMap(center: .init(latitude: snap.lat, longitude: snap.lon), placeName: "", source: src, base: base, frames: player.frames, index: player.index, interactive: interactive,
                     spanMeters: interactive ? 600_000 : 420_000, onLoading: { tilesLoading = $0 })
            if (player.frames.isEmpty && !player.failed) || (tilesLoading && !player.failed) {
                ProgressView().controlSize(interactive ? .large : .regular).tint(.white)
                    .padding(interactive ? 18 : 12).background(.black.opacity(0.45), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity).accessibilityIdentifier("radar.loading")
            }
            if player.failed {
                VStack(spacing: 10) {
                    Text("Radar imagery is unavailable right now.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                    Button("Try again") { Task { await player.load(src) } }.buttonStyle(.glass)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.35))
            }
            if let d = player.date(player.index) {
                Text(Fmt.stamp(d, snap.timeZone)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.5), in: Capsule()).padding(10)
                    .accessibilityIdentifier("radar.time")
            }
        }
    }
}

/// Station-GIF fallback for places the mosaics don't cover (e.g. Puerto Rico, Guam).
struct RadarGIFView: View {
    let station: String?
    let loop: Bool
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.3)
            if let image { AnimatedGIF(image: image) }
            else if failed || station == nil { Text("Radar imagery is unavailable for this location right now.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding() }
            else { ProgressView().tint(.white) }
        }
        .task(id: "\(station ?? "")\(loop)") {
            image = nil; failed = false
            guard let s = station, let url = NWSClient.radarURL(station: s, loop: loop) else { failed = true; return }
            var req = URLRequest(url: url); req.setValue("NWSWeatherApp/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
            if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200, let img = GIFDecoder.decode(d) { image = img } else { failed = true }
        }
    }
}
