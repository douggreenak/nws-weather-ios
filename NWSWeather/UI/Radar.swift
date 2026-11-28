import SwiftUI
import MapKit

// MARK: - NWS radar mosaics (NOAA/NCEP WMS) on an Apple Maps base

/// Tile overlay that asks the NCEP WMS server for a transparent PNG per Web-Mercator tile.
final class WMSRadarOverlay: MKTileOverlay {
    let region: RadarRegion, time: String
    init(region: RadarRegion, time: String) {
        self.region = region; self.time = time
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256); canReplaceMapContent = false
    }
    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let world = 20037508.342789244, n = Double(1 << path.z), size = world * 2 / n
        let minX = -world + Double(path.x) * size, maxY = world - Double(path.y) * size
        let bbox = "\(minX),\(maxY - size),\(minX + size),\(maxY)"
        return URL(string: "https://opengeo.ncep.noaa.gov/geoserver/\(region.rawValue)/\(region.layer)/ows?service=WMS&version=1.1.1&request=GetMap&layers=\(region.layer)&styles=&format=image/png&transparent=true&srs=EPSG:3857&bbox=\(bbox)&width=256&height=256\(time.isEmpty ? "" : "&time=\(time)")")!
    }
}

struct RadarMap: UIViewRepresentable {
    let center: CLLocationCoordinate2D
    let placeName: String
    let region: RadarRegion
    let frames: [String]
    let index: Int
    var interactive = false
    var spanMeters: Double = 450_000

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        cfg.pointOfInterestFilter = .excludingAll
        m.preferredConfiguration = cfg
        m.overrideUserInterfaceStyle = .dark
        m.showsCompass = false; m.showsScale = false
        m.isScrollEnabled = interactive; m.isZoomEnabled = interactive; m.isRotateEnabled = false; m.isPitchEnabled = false
        m.region = MKCoordinateRegion(center: center, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters)
        let a = MKPointAnnotation(); a.coordinate = center; a.title = placeName
        m.addAnnotation(a)
        return m
    }

    func updateUIView(_ m: MKMapView, context: Context) {
        let c = context.coordinator
        m.isScrollEnabled = interactive; m.isZoomEnabled = interactive
        if c.frames != frames || c.regionKey != region {
            m.removeOverlays(m.overlays); c.renderers.removeAll()
            c.frames = frames; c.regionKey = region
            c.overlays = frames.map { WMSRadarOverlay(region: region, time: $0) }
            for o in c.overlays { m.addOverlay(o, level: .aboveRoads) }
        }
        c.index = index
        for (i, o) in c.overlays.enumerated() { c.renderers[ObjectIdentifier(o)]?.alpha = i == index ? 0.82 : 0 }
        if c.centerKey != "\(center.latitude),\(center.longitude)" {
            c.centerKey = "\(center.latitude),\(center.longitude)"
            m.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters), animated: false)
            m.removeAnnotations(m.annotations)
            let a = MKPointAnnotation(); a.coordinate = center; a.title = placeName; m.addAnnotation(a)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var frames: [String] = [], overlays: [WMSRadarOverlay] = [], index = 0, centerKey = "", regionKey: RadarRegion?
        var renderers: [ObjectIdentifier: MKTileOverlayRenderer] = [:]
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let t = overlay as? WMSRadarOverlay else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKTileOverlayRenderer(tileOverlay: t)
            r.alpha = overlays.firstIndex(where: { $0 === t }) == index ? 0.82 : 0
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
    func load(_ region: RadarRegion) async {
        let f = await RadarFrameStore.shared.frames(for: region)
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
    var body: some View {
        VStack(spacing: 4) {
            LinearGradient(colors: [Color(red: 0.2, green: 0.9, blue: 0.9), .green, .yellow, .orange, .red, Color(red: 0.8, green: 0, blue: 0.7)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 8).clipShape(Capsule())
            HStack { Text("Light"); Spacer(); if !compact { Text("Moderate"); Spacer() }; Text("Heavy") }.font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The radar surface used in the card (static) and in the sheet (interactive). Falls back to the station GIF outside the mosaic regions.
struct RadarPanel: View {
    let snap: WeatherSnapshot
    let player: RadarPlayer
    let region: RadarRegion
    var interactive = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            RadarMap(center: .init(latitude: snap.lat, longitude: snap.lon), placeName: "", region: region, frames: player.frames, index: player.index, interactive: interactive,
                     spanMeters: interactive ? 600_000 : 420_000)
            if player.frames.isEmpty && !player.failed { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            if player.failed {
                VStack(spacing: 10) {
                    Text("Radar imagery is unavailable right now.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                    Button("Try again") { Task { await player.load(region) } }.buttonStyle(.glass)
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
