import Foundation

/// Picks the weather source for a place. Shared by the app, the widgets and the Shortcuts actions.
/// U.S. places use only the NWS. Other countries use Open-Meteo, as does any place of unknown country that the NWS reports as out of its coverage.
enum WeatherLoader {
    static func snapshot(for place: Place, cacheOnly: Bool = false) async throws -> WeatherSnapshot {
        if place.usesNWS {
            do { return try await NWSClient.shared.loadSnapshot(lat: place.lat, lon: place.lon, cacheOnly: cacheOnly) }
            catch NWSError.outOfCoverage where place.countryCode == nil && !place.isFromUSList { }
        }
        return try await OpenMeteo.loadSnapshot(lat: place.lat, lon: place.lon, name: place.name, cacheOnly: cacheOnly)
    }
}
