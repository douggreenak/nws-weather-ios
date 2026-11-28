import Foundation

struct Place: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var state: String
    var lat: Double
    var lon: Double
    var isCurrentLocation = false
    /// ISO country code for places outside the U.S. (nil = a U.S. place, or unknown: those are tried on the NWS first).
    var countryCode: String? = nil
    /// Uses api.weather.gov (the NWS). Places in other countries use Open-Meteo.
    /// A named U.S. place from the bundled list (state is a two-letter code); these never fall back to another provider.
    var isFromUSList: Bool { !isCurrentLocation && state.count == 2 && state == state.uppercased() }
    var usesNWS: Bool { countryCode.map { OpenMeteo.nwsCountryCodes.contains($0) } ?? true }
    var title: String { state.isEmpty ? name : "\(name), \(state)" }
}

/// Bundled US places (Census Gazetteer: ~32,000 cities, towns, villages and census-designated places), names + coordinates only,
/// so searching never needs a non-NWS service. Falls back to a small built-in list if the resource is missing (unit tests).
enum Cities {
    static let all: [Place] = {
        var text = raw
        if let url = Bundle.main.url(forResource: "places", withExtension: "csv"), let t = try? String(contentsOf: url, encoding: .utf8) { text = t }
        return text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4, let la = Double(f[2]), let lo = Double(f[3]) else { return nil }
            return Place(name: f[0], state: f[1], lat: la, lon: lo)
        }
    }()
    private static let index: [(Place, String)] = all.map { ($0, "\($0.name), \($0.state)".lowercased()) }

    /// Great-circle distance in miles.
    static func miles(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let r = 3958.8, p = Double.pi / 180
        let dLat = (bLat - aLat) * p, dLon = (bLon - aLon) * p
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(aLat * p) * cos(bLat * p) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }

    /// The `count` places closest to a point.
    static func nearest(to ref: (lat: Double, lon: Double), count: Int = 25) -> [Place] {
        Array(all.sorted { miles(ref.lat, ref.lon, $0.lat, $0.lon) < miles(ref.lat, ref.lon, $1.lat, $1.lon) }.prefix(count))
    }

    /// Search by name/state, or parse "lat, lon". Name matches that start a word come first; within each group results are
    /// sorted by distance from `near` (alphabetical when no reference point is known).
    static func search(_ q: String, near ref: (lat: Double, lon: Double)? = nil, limit: Int = 60) -> [Place] {
        let s = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !s.isEmpty else { return [] }
        let nums = s.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }
        if nums.count == 2, abs(nums[0]) <= 90, abs(nums[1]) <= 180 {
            return [Place(name: String(format: "%.3f, %.3f", nums[0], nums[1]), state: "", lat: nums[0], lon: nums[1])]
        }
        var starts: [Place] = [], inside: [Place] = []
        for (p, key) in index {
            if key.hasPrefix(s) || key.contains(" " + s) { starts.append(p) }
            else if key.contains(s) || p.state.lowercased() == s { inside.append(p) }
        }
        func order(_ l: [Place]) -> [Place] {
            guard let ref else { return l.sorted { $0.name < $1.name } }
            return l.sorted { miles(ref.lat, ref.lon, $0.lat, $0.lon) < miles(ref.lat, ref.lon, $1.lat, $1.lon) }
        }
        return Array((order(starts) + order(inside)).prefix(limit))
    }

    private static let raw = """
Anchorage,AK,61.2181,-149.9003
Fairbanks,AK,64.8378,-147.7164
Juneau,AK,58.3019,-134.4197
Utqiagvik,AK,71.2906,-156.7886
Nome,AK,64.5011,-165.4064
Kodiak,AK,57.79,-152.4072
Sitka,AK,57.0531,-135.33
Ketchikan,AK,55.3422,-131.6461
Bethel,AK,60.7922,-161.7558
Homer,AK,59.6425,-151.5483
Wasilla,AK,61.5814,-149.4394
Valdez,AK,61.1308,-146.3483
Birmingham,AL,33.5207,-86.8025
Huntsville,AL,34.7304,-86.5861
Mobile,AL,30.6954,-88.0399
Montgomery,AL,32.3668,-86.3
Little Rock,AR,34.7465,-92.2896
Phoenix,AZ,33.4484,-112.074
Tucson,AZ,32.2226,-110.9747
Flagstaff,AZ,35.1983,-111.6513
Yuma,AZ,32.6927,-114.6277
Los Angeles,CA,34.0522,-118.2437
San Francisco,CA,37.7749,-122.4194
San Diego,CA,32.7157,-117.1611
Sacramento,CA,38.5816,-121.4944
San Jose,CA,37.3382,-121.8863
Fresno,CA,36.7378,-119.7871
Redding,CA,40.5865,-122.3917
Eureka,CA,40.8021,-124.1637
Bakersfield,CA,35.3733,-119.0187
Santa Barbara,CA,34.4208,-119.6982
Lake Tahoe,CA,38.9399,-119.9772
Denver,CO,39.7392,-104.9903
Colorado Springs,CO,38.8339,-104.8214
Boulder,CO,40.015,-105.2705
Grand Junction,CO,39.0639,-108.5506
Aspen,CO,39.1911,-106.8175
Hartford,CT,41.7658,-72.6734
New Haven,CT,41.3083,-72.9279
Washington,DC,38.9072,-77.0369
Wilmington,DE,39.7391,-75.5398
Miami,FL,25.7617,-80.1918
Orlando,FL,28.5383,-81.3792
Tampa,FL,27.9506,-82.4572
Jacksonville,FL,30.3322,-81.6557
Tallahassee,FL,30.4383,-84.2807
Key West,FL,24.5551,-81.78
Pensacola,FL,30.4213,-87.2169
Atlanta,GA,33.749,-84.388
Savannah,GA,32.0809,-81.0912
Honolulu,HI,21.3069,-157.8583
Hilo,HI,19.7297,-155.09
Kahului,HI,20.8893,-156.4729
Lihue,HI,21.9811,-159.3711
Boise,ID,43.615,-116.2023
Idaho Falls,ID,43.4917,-112.0339
Chicago,IL,41.8781,-87.6298
Springfield,IL,39.7817,-89.6501
Peoria,IL,40.6936,-89.589
Indianapolis,IN,39.7684,-86.1581
Fort Wayne,IN,41.0793,-85.1394
Des Moines,IA,41.5868,-93.625
Cedar Rapids,IA,41.9779,-91.6656
Wichita,KS,37.6872,-97.3301
Topeka,KS,39.0473,-95.6752
Louisville,KY,38.2527,-85.7585
Lexington,KY,38.0406,-84.5037
New Orleans,LA,29.9511,-90.0715
Baton Rouge,LA,30.4515,-91.1871
Shreveport,LA,32.5252,-93.7502
Portland,ME,43.6591,-70.2568
Bangor,ME,44.8016,-68.7712
Caribou,ME,46.8606,-68.012
Baltimore,MD,39.2904,-76.6122
Boston,MA,42.3601,-71.0589
Worcester,MA,42.2626,-71.8023
Detroit,MI,42.3314,-83.0458
Grand Rapids,MI,42.9634,-85.6681
Marquette,MI,46.5436,-87.3954
Minneapolis,MN,44.9778,-93.265
Duluth,MN,46.7867,-92.1005
International Falls,MN,48.6011,-93.411
Jackson,MS,32.2988,-90.1848
Gulfport,MS,30.3674,-89.0928
Kansas City,MO,39.0997,-94.5786
St. Louis,MO,38.627,-90.1994
Springfield,MO,37.209,-93.2923
Billings,MT,45.7833,-108.5007
Missoula,MT,46.8721,-113.994
Helena,MT,46.5891,-112.0391
Great Falls,MT,47.5053,-111.3008
Omaha,NE,41.2565,-95.9345
Lincoln,NE,40.8136,-96.7026
Las Vegas,NV,36.1699,-115.1398
Reno,NV,39.5296,-119.8138
Manchester,NH,42.9956,-71.4548
Mount Washington,NH,44.2706,-71.3033
Newark,NJ,40.7357,-74.1724
Atlantic City,NJ,39.3643,-74.4229
Albuquerque,NM,35.0844,-106.6504
Santa Fe,NM,35.687,-105.9378
New York,NY,40.7128,-74.006
Buffalo,NY,42.8864,-78.8784
Albany,NY,42.6526,-73.7562
Syracuse,NY,43.0481,-76.1474
Rochester,NY,43.1566,-77.6088
Charlotte,NC,35.2271,-80.8431
Raleigh,NC,35.7796,-78.6382
Asheville,NC,35.5951,-82.5515
Wilmington,NC,34.2257,-77.9447
Cape Hatteras,NC,35.2321,-75.6254
Fargo,ND,46.8772,-96.7898
Bismarck,ND,46.8083,-100.7837
Columbus,OH,39.9612,-82.9988
Cleveland,OH,41.4993,-81.6944
Cincinnati,OH,39.1031,-84.512
Oklahoma City,OK,35.4676,-97.5164
Tulsa,OK,36.154,-95.9928
Portland,OR,45.5152,-122.6784
Eugene,OR,44.0521,-123.0868
Bend,OR,44.0582,-121.3153
Medford,OR,42.3265,-122.8756
Philadelphia,PA,39.9526,-75.1652
Pittsburgh,PA,40.4406,-79.9959
Harrisburg,PA,40.2732,-76.8867
Providence,RI,41.824,-71.4128
Charleston,SC,32.7765,-79.9311
Columbia,SC,34.0007,-81.0348
Sioux Falls,SD,43.5446,-96.7311
Rapid City,SD,44.0805,-103.231
Nashville,TN,36.1627,-86.7816
Memphis,TN,35.1495,-90.049
Knoxville,TN,35.9606,-83.9207
Houston,TX,29.7604,-95.3698
Dallas,TX,32.7767,-96.797
Austin,TX,30.2672,-97.7431
San Antonio,TX,29.4241,-98.4936
El Paso,TX,31.7619,-106.485
Amarillo,TX,35.222,-101.8313
Corpus Christi,TX,27.8006,-97.3964
Lubbock,TX,33.5779,-101.8552
Salt Lake City,UT,40.7608,-111.891
Moab,UT,38.5733,-109.5498
Burlington,VT,44.4759,-73.2121
Montpelier,VT,44.2601,-72.5754
Richmond,VA,37.5407,-77.436
Virginia Beach,VA,36.8529,-75.978
Seattle,WA,47.6062,-122.3321
Spokane,WA,47.6588,-117.426
Olympia,WA,47.0379,-122.9007
Yakima,WA,46.6021,-120.5059
Charleston,WV,38.3498,-81.6326
Milwaukee,WI,43.0389,-87.9065
Madison,WI,43.0731,-89.4012
Green Bay,WI,44.5192,-88.0198
Cheyenne,WY,41.14,-104.8202
Jackson,WY,43.4799,-110.7624
Casper,WY,42.8666,-106.3131
San Juan,PR,18.4655,-66.1057
Charlotte Amalie,VI,18.3419,-64.9307
Hagåtña,GU,13.4443,144.7937
Pago Pago,AS,-14.2756,-170.702
"""
}
