import Foundation

extension NWSClient {
    // MARK: Aviation text for the airport card
    private struct LatestObs: Decodable { struct P: Decodable { let rawMessage: String?; let timestamp: String? }; let properties: P }
    /// Raw METAR (from the station's latest NWS observation), the TAF from the NWS Aviation Weather Center, and the regional AIRMET bulletins.
    func loadAviation(stationId: String, lat: Double, lon: Double) async -> AviationBundle {
        var out = AviationBundle(metar: nil, metarTime: nil, taf: nil, advisories: [])
        let icao = stationId.uppercased()
        let isAirport = icao.count == 4 && icao.allSatisfy { $0.isLetter }
        async let obs: LatestObs? = { guard let u = URL(string: "\(Self.base)/stations/\(stationId)/observations/latest?require_qc=false") else { return nil }; return try? await self.decode(LatestObs.self, u, ttl: 120, retries: 1) }()
        async let taf: String? = {
            guard isAirport, let u = URL(string: "https://aviationweather.gov/api/data/taf?ids=\(icao)&format=raw"), let d = try? await self.data(u, ttl: 600, retries: 1),
                  let t = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), t.hasPrefix("TAF") else { return nil }
            return t
        }()
        async let adv: [AviationAdvisory] = self.advisories(lat: lat, lon: lon)
        if let o = await obs, let raw = o.properties.rawMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty { out.metar = raw; out.metarTime = o.properties.timestamp.flatMap(NWSDate.parse) }
        out.taf = await taf
        out.advisories = await adv
        return out
    }
    private struct ProductList: Decodable { struct I: Decodable { let id: String; let productName: String?; let issuanceTime: String? }; let graph: [I]; enum CodingKeys: String, CodingKey { case graph = "@graph" } }
    private func advisories(lat: Double, lon: Double) async -> [AviationAdvisory] {
        var result: [AviationAdvisory] = []
        for code in Aviation.airmetCodes(lat: lat, lon: lon) {
            guard let lu = URL(string: "\(Self.base)/products/types/\(code)"), let list = try? await decode(ProductList.self, lu, ttl: 300, retries: 1) else { continue }
            var seen = Set<String>()
            for item in list.graph.prefix(4) {
                guard let pu = URL(string: "\(Self.base)/products/\(item.id)"), let p = try? await decode(ProductResponse.self, pu, ttl: 300, retries: 1), let text = p.productText else { continue }
                let key = text.split(whereSeparator: \.isNewline).first(where: { $0.contains("AIRMET") || $0.contains("SIGMET") }).map(String.init) ?? item.id
                let kind = key.split(separator: " ").prefix(2).joined(separator: " ")
                guard seen.insert(kind).inserted else { continue }
                let issued = item.issuanceTime.flatMap(NWSDate.parse)
                if let issued, Date().timeIntervalSince(issued) > 14 * 3600 { continue }
                result.append(AviationAdvisory(id: item.id, title: item.productName ?? code, issued: issued, text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return result
    }
}
