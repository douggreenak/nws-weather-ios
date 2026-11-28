import CoreLocation

@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let mgr = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation, Error>?

    override init() { super.init(); mgr.delegate = self; mgr.desiredAccuracy = kCLLocationAccuracyKilometer }

    var isAuthorized: Bool { mgr.authorizationStatus == .authorizedWhenInUse || mgr.authorizationStatus == .authorizedAlways }

    func requestOnce() async throws -> CLLocation {
        switch mgr.authorizationStatus {
        case .denied, .restricted: throw NWSError.network("Location access is turned off. Enable it in Settings > Privacy > Location Services, or search for a city instead.")
        default: break
        }
        return try await withCheckedThrowingContinuation { c in
            cont?.resume(throwing: CancellationError())
            cont = c
            if mgr.authorizationStatus == .notDetermined { mgr.requestWhenInUseAuthorization() } else { mgr.requestLocation() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: if cont != nil { manager.requestLocation() }
            case .denied, .restricted: cont?.resume(throwing: NWSError.network("Location access was denied. Search for a city instead.")); cont = nil
            default: break
            }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in if let l = locations.last { cont?.resume(returning: l); cont = nil } }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in cont?.resume(throwing: NWSError.network("Couldn't determine your location.")); cont = nil }
    }
}
