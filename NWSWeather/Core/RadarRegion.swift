import Foundation

/// NWS base-reflectivity mosaics. Each region is a separate NCEP WMS layer with a time dimension (about two hours of history).
enum RadarRegion: String {
    case conus, alaska, hawaii
    var layer: String { "\(rawValue)_bref_qcd" }
    var title: String { switch self { case .conus: "Continental US"; case .alaska: "Alaska"; case .hawaii: "Hawaii" } }
    static func of(lat: Double, lon: Double) -> RadarRegion? {
        if lat > 50, lon < -128 || lon > 170 { return .alaska }
        if (18...23).contains(lat), (-161 ... -154).contains(lon) { return .hawaii }
        if (23...50).contains(lat), (-126 ... -65).contains(lon) { return .conus }
        return nil
    }
}

extension RadarRegion {
    /// The base-reflectivity mosaic for this region.
    var baseSource: RadarSource { RadarProduct.baseReflectivity.source(region: self, station: nil)! }
}

/// Fetches and caches the list of available frame times (ISO-8601 strings) per layer.
actor RadarFrameStore {
    static let shared = RadarFrameStore()
    private var cache: [String: (Date, [String])] = [:]

    func frames(for source: RadarSource) async -> [String] {
        let key = source.endpoint + source.layer
        if let (t, f) = cache[key], Date().timeIntervalSince(t) < 120 { return f }
        guard let url = URL(string: source.capsURL) else { return [] }
        var xml: String?
        for attempt in 0..<4 {                       // the NCEP server occasionally answers 403/5xx under load: back off and retry
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(600 * attempt)) }
            var req = URLRequest(url: url); req.setValue("NWSWeatherApp/1.0 (iOS; weather.gov radar viewer)", forHTTPHeaderField: "User-Agent"); req.timeoutInterval = 12
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200, let x = String(data: d, encoding: .utf8) { xml = x; break }
        }
        guard let xml, let r = xml.range(of: #"<Dimension name="time"[^>]*>([^<]+)</Dimension>"#, options: .regularExpression) else {
            return cache[key]?.1 ?? [""]          // "" = ask the tile server for its latest frame (no time parameter)
        }
        let inner = xml[r].drop(while: { $0 != ">" }).dropFirst().prefix(while: { $0 != "<" })
        let all = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !all.isEmpty else { return [""] }
        let out = Self.thin(all, count: source.count, stride: source.stride)
        cache[key] = (Date(), out)
        return out
    }
    func frames(for region: RadarRegion) async -> [String] { await frames(for: region.baseSource) }

    /// Newest frame last, keeping every `stride`th time so the loop covers a useful stretch.
    static func thin(_ all: [String], count: Int, stride step: Int) -> [String] {
        var picked: [String] = []
        var i = all.count - 1
        while i >= 0, picked.count < count { picked.append(all[i]); i -= step }
        return Array(picked.reversed())
    }
}
