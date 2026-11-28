import AppIntents

/// A saved location, as offered in widget settings and Shortcuts.
struct PlaceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Location"
    static let defaultQuery = PlaceQuery()
    var id: String
    var title: String
    var subtitle: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: subtitle.isEmpty ? nil : "\(subtitle)") }

    init(_ p: Place) { id = p.id.uuidString; title = p.name; subtitle = p.isCurrentLocation ? "Current Location" : p.state }
    var place: Place? { SharedStore.places.first { $0.id.uuidString == id } }
}

struct PlaceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PlaceEntity] { SharedStore.places.filter { identifiers.contains($0.id.uuidString) }.map(PlaceEntity.init) }
    func suggestedEntities() async throws -> [PlaceEntity] { SharedStore.places.map(PlaceEntity.init) }
    func defaultResult() async -> PlaceEntity? { SharedStore.selectedPlace.map(PlaceEntity.init) }
}
