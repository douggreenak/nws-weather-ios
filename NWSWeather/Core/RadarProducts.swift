import Foundation
import Observation

/// A time-enabled NOAA WMS layer that can be drawn over the map.
struct RadarSource: Hashable, Sendable {
    let endpoint: String        // WMS GetMap endpoint
    let layer: String
    let capsURL: String         // GetCapabilities URL that lists the layer's time dimension
    var count = 10              // frames in the loop
    var stride = 3              // keep every nth available time
    var opacity = 0.82
}

/// Every NWS / NOAA product the radar page can show.
enum RadarProduct: String, CaseIterable, Identifiable {
    case baseReflectivity, compositeReflectivity, echoTops, precipType
    case siteReflectivity, siteVelocity, hydrometeor, stormTotal, oneHour
    case infrared, shortwave, waterVapor, visible
    var id: String { rawValue }

    enum Group: String, CaseIterable, Identifiable {
        case mosaic = "Radar · national mosaic", site = "Radar · nearest site", satellite = "Satellite · global mosaic"
        var id: String { rawValue }
    }
    var group: Group {
        switch self {
        case .baseReflectivity, .compositeReflectivity, .echoTops, .precipType: .mosaic
        case .siteReflectivity, .siteVelocity, .hydrometeor, .stormTotal, .oneHour: .site
        default: .satellite
        }
    }
    var title: String {
        switch self {
        case .baseReflectivity: "Base reflectivity"
        case .compositeReflectivity: "Composite reflectivity"
        case .echoTops: "Echo tops"
        case .precipType: "Precipitation type"
        case .siteReflectivity: "Base reflectivity (high-res)"
        case .siteVelocity: "Storm-relative velocity"
        case .hydrometeor: "Hydrometeor classification"
        case .stormTotal: "Storm-total precipitation"
        case .oneHour: "One-hour precipitation"
        case .infrared: "Infrared (thermal)"
        case .shortwave: "Shortwave infrared"
        case .waterVapor: "Water vapor"
        case .visible: "Visible"
        }
    }
    var detail: String {
        switch self {
        case .baseReflectivity: "Rain and snow intensity from the lowest radar scan, stitched across all NWS radars."
        case .compositeReflectivity: "The strongest echo in each column of air, so it also shows storms aloft."
        case .echoTops: "Height of the tops of precipitation echoes, in thousands of feet. Tall tops mean strong storms."
        case .precipType: "Whether the radar echo is rain, snow, mixed precipitation or hail."
        case .siteReflectivity: "Highest-resolution reflectivity from the nearest single radar."
        case .siteVelocity: "Wind motion toward or away from the nearest radar, with the storm's own movement removed. Shows rotation."
        case .hydrometeor: "The radar's best guess at what is falling: rain, snow, ice crystals, hail, or non-weather echoes."
        case .stormTotal: "Rain or melted-snow total since precipitation began, from the nearest radar."
        case .oneHour: "Estimated precipitation over the last hour, from the nearest radar."
        case .infrared: "Cloud-top and ground temperature. Colder (brighter) clouds are higher and often stormier. Works day and night."
        case .shortwave: "Short-wavelength infrared. Good at spotting fog, low cloud and fires at night."
        case .waterVapor: "Moisture in the middle and upper air; reveals jet streams and storm structure."
        case .visible: "Reflected sunlight, like a photograph from space. Dark at night."
        }
    }
    var isSatellite: Bool { group == .satellite }

    func source(region: RadarRegion?, station: String?) -> RadarSource? {
        let radarHost = "https://opengeo.ncep.noaa.gov/geoserver"
        func mosaic(_ suffix: String) -> RadarSource? {
            guard let r = region else { return nil }
            let l = "\(r.rawValue)_\(suffix)"
            let e = "\(radarHost)/\(r.rawValue)/\(l)/ows"
            return RadarSource(endpoint: e, layer: l, capsURL: "\(e)?service=wms&version=1.3.0&request=GetCapabilities")
        }
        func site(_ suffix: String) -> RadarSource? {
            guard let s = station?.lowercased(), s.count == 4, s.allSatisfy({ $0.isLetter }) else { return nil }
            let l = "\(s)_\(suffix)"
            let e = "\(radarHost)/\(s)/\(l)/ows"
            return RadarSource(endpoint: e, layer: l, capsURL: "\(e)?service=wms&version=1.3.0&request=GetCapabilities", count: 10, stride: 1)
        }
        func sat(_ l: String) -> RadarSource {
            RadarSource(endpoint: "https://nowcoast.noaa.gov/geoserver/satellite/ows", layer: l,
                        capsURL: "https://nowcoast.noaa.gov/geoserver/satellite/\(l)/ows?service=wms&version=1.3.0&request=GetCapabilities", count: 8, stride: 1, opacity: 0.78)
        }
        switch self {
        case .baseReflectivity: return mosaic("bref_qcd")
        case .compositeReflectivity: return mosaic("cref_qcd")
        case .echoTops: return mosaic("neet_v18")
        case .precipType: return mosaic("pcpn_typ")
        case .siteReflectivity: return site("sr_bref")
        case .siteVelocity: return site("sr_bvel")
        case .hydrometeor: return site("bdhc")
        case .stormTotal: return site("bdsa")
        case .oneHour: return site("boha")
        case .infrared: return sat("global_longwave_imagery_mosaic")
        case .shortwave: return sat("global_shortwave_imagery_mosaic")
        case .waterVapor: return sat("global_water_vapor_imagery_mosaic")
        case .visible: return sat("global_visible_imagery_mosaic")
        }
    }
    /// Layers offered for a place. Visible-light imagery is only offered in daylight (at night NOAA's feed is just noise).
    static func available(region: RadarRegion?, station: String?, daylight: Bool = true) -> [RadarProduct] {
        allCases.filter { $0.source(region: region, station: station) != nil && ($0 != .visible || daylight) }
    }
}

/// The map drawn underneath the weather layer.
enum RadarBase: String, CaseIterable, Identifiable {
    case apple, nws, satellite
    var id: String { rawValue }
    var title: String { switch self { case .apple: "Apple Maps"; case .nws: "National Weather Service"; case .satellite: "Apple Satellite" } }
    var icon: String { switch self { case .apple: "map"; case .nws: "map.fill"; case .satellite: "globe.americas.fill" } }
}

// MARK: - Playback model

@MainActor @Observable
final class RadarPlayer {
    var frames: [String] = []
    /// Fractional frame position (0 = oldest, count-1 = newest). The map cross-fades between neighbouring frames, so scrubbing and playback are smooth.
    var position = 0.0
    var playing = true
    var failed = false
    /// The layer isn't published for this location (not a network error).
    var notOffered = false
    var index: Int {
        get { Int(position.rounded()) }
        set { position = Double(max(0, min(newValue, max(0, frames.count - 1)))) }
    }
    func load(_ region: RadarRegion) async { await load(region.baseSource) }
    func load(_ source: RadarSource) async {
        frames = []; failed = false; notOffered = false
        let f = await RadarFrameStore.shared.frames(for: source)
        if Task.isCancelled { return }
        let missing = await RadarFrameStore.shared.isMissing(source)
        notOffered = f.isEmpty && missing
        frames = f; failed = f.isEmpty; position = Double(max(0, f.count - 1))
        if f == [""] { frames = f }
    }
    /// Advances playback ~24 times a second; holds on the newest frame, then loops.
    func run() async {
        let dt = 1.0 / 24, framesPerSecond = 2.4
        var hold = 0.0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(41))
            guard playing, frames.count > 1 else { hold = 0; continue }
            let last = Double(frames.count - 1)
            if position >= last {
                hold += dt
                if hold >= 1.3 { hold = 0; position = 0 }
            } else { position = min(last, position + framesPerSecond * dt) }
        }
    }
    /// Time of the frame shown, interpolated between the two frames being blended.
    var currentDate: Date? {
        guard !frames.isEmpty else { return nil }
        let lo = max(0, min(frames.count - 1, Int(position.rounded(.down)))), hi = min(frames.count - 1, lo + 1)
        guard let a = NWSDate.parse(frames[lo]) else { return nil }
        guard hi != lo, let b = NWSDate.parse(frames[hi]) else { return a }
        return a.addingTimeInterval(b.timeIntervalSince(a) * (position - Double(lo)))
    }
}
