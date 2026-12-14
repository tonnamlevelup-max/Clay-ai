import CoreLocation
import Foundation

/// Where the user is, for "near me" questions, weather and directions. Asked only when a message needs it.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()

    private let manager = CLLocationManager()
    private var locationContinuation: CheckedContinuation<CLLocation?, Never>?
    private var authContinuation: CheckedContinuation<Void, Never>?
    private var cached: (text: String, at: Date)?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isAuthorized: Bool {
        let s = manager.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    var statusText: String {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: return tr("อนุญาตแล้ว")
        case .notDetermined: return tr("ยังไม่ได้ถาม")
        default: return tr("ไม่อนุญาต")
        }
    }

    /// A line for the system prompt, e.g. "The user's current location: Pathum Wan, Bangkok, Thailand (13.746, 100.534)".
    func context(allowPrompt: Bool = true) async -> String? {
        if let c = cached, Date().timeIntervalSince(c.at) < 600 { return c.text }
        if manager.authorizationStatus == .notDetermined {
            guard allowPrompt else { return nil }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                authContinuation = c
                manager.requestWhenInUseAuthorization()
            }
        }
        guard isAuthorized, let location = await currentLocation() else { return nil }

        var place = ""
        if let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            place = [mark.subLocality, mark.locality ?? mark.subAdministrativeArea, mark.administrativeArea, mark.country]
                .compactMap { $0 }
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                .joined(separator: ", ")
        }
        let coords = String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude)
        let text = "The user's current location: " + (place.isEmpty ? coords : "\(place) (\(coords))")
            + ". Use it for anything \"near me\", local weather, directions and local times; don't mention it otherwise."
        cached = (text, Date())
        return text
    }

    private func currentLocation() async -> CLLocation? {
        if let last = manager.location, Date().timeIntervalSince(last.timestamp) < 300 { return last }
        return await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            locationContinuation?.resume(returning: nil)
            locationContinuation = c
            manager.requestLocation()
            // Don't keep the reply waiting long.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self = self, let pending = self.locationContinuation else { return }
                self.locationContinuation = nil
                pending.resume(returning: self.manager.location)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in
            self.locationContinuation?.resume(returning: location)
            self.locationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.locationContinuation?.resume(returning: nil)
            self.locationContinuation = nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard status != .notDetermined else { return }
            self.authContinuation?.resume()
            self.authContinuation = nil
        }
    }
}
