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

/// Fetches and caches the list of available radar frame times (ISO-8601 strings) per region.
actor RadarFrameStore {
    static let shared = RadarFrameStore()
    private var cache: [RadarRegion: (Date, [String])] = [:]

    func frames(for region: RadarRegion, count: Int = 10, stride step: Int = 3) async -> [String] {
        if let (t, f) = cache[region], Date().timeIntervalSince(t) < 120 { return f }
        guard let url = URL(string: "https://opengeo.ncep.noaa.gov/geoserver/\(region.rawValue)/\(region.layer)/ows?service=wms&version=1.3.0&request=GetCapabilities") else { return [] }
        var xml: String?
        for attempt in 0..<4 {                       // the NCEP server occasionally answers 403/5xx under load: back off and retry
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(600 * attempt)) }
            var req = URLRequest(url: url); req.setValue("NWSWeatherApp/1.0 (iOS; weather.gov radar viewer)", forHTTPHeaderField: "User-Agent"); req.timeoutInterval = 12
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200, let x = String(data: d, encoding: .utf8) { xml = x; break }
        }
        guard let xml, let r = xml.range(of: #"<Dimension name="time"[^>]*>([^<]+)</Dimension>"#, options: .regularExpression) else {
            return cache[region]?.1 ?? [""]          // "" = ask the tile server for its latest frame (no time parameter)
        }
        let inner = xml[r].drop(while: { $0 != ">" }).dropFirst().prefix(while: { $0 != "<" })
        let all = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !all.isEmpty else { return [""] }
        // newest frame last, thinned so the loop covers roughly the last hour
        var picked: [String] = []
        var i = all.count - 1
        while i >= 0, picked.count < count { picked.append(all[i]); i -= step }
        let out = Array(picked.reversed())
        cache[region] = (Date(), out)
        return out
    }
}

