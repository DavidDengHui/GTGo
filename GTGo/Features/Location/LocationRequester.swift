import CoreLocation
import Foundation

@MainActor
final class LocationRequester: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Coordinate?, Never>?
    private var timeout: Task<Void, Never>?
    private var settled = false

    func locate() async -> Coordinate? {
        guard continuation == nil else { return nil }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            settled = false
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: finish(nil)
            @unknown default: finish(nil)
            }
            timeout = Task { [weak self] in
                try? await compatSleep(Double(10))
                guard !Task.isCancelled else { return }
                self?.finish(nil)
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        case .denied, .restricted: finish(nil)
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last,
              let coordinate = Coordinate.observedLocation(location) else { return }
        finish(coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }

    private func finish(_ coordinate: Coordinate?) {
        guard !settled else { return }
        settled = true
        timeout?.cancel()
        timeout = nil
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(returning: coordinate)
    }
}