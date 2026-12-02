import CoreLocation
import Foundation

enum FootprintLocationError: LocalizedError, Equatable {
    case permission, unavailable

    var errorDescription: String? {
        switch self {
        case .permission: "请在系统设置中允许 Miku Space 在使用期间访问位置。"
        case .unavailable: "暂时无法获取当前位置，请稍后重试。"
        }
    }
}

@MainActor
final class FootprintLocator: NSObject, @preconcurrency CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var pending: CheckedContinuation<CLLocationCoordinate2D, Error>?
    private var requested = false

    func currentPosition() async throws -> CLLocationCoordinate2D {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending == nil else {
                    continuation.resume(throwing: FootprintLocationError.unavailable)
                    return
                }
                let manager = CLLocationManager()
                self.manager = manager
                pending = continuation
                requested = false
                manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
                manager.delegate = self
                if manager.authorizationStatus == .notDetermined {
                    manager.requestWhenInUseAuthorization()
                } else {
                    requestIfAuthorized(manager)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finish(.failure(CancellationError()))
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        requestIfAuthorized(manager)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager else { return }
        guard let location = locations.last(where: {
            $0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < 90
                && CLLocationCoordinate2DIsValid($0.coordinate)
        }) else {
            finish(.failure(FootprintLocationError.unavailable))
            return
        }
        finish(.success(location.coordinate))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard manager === self.manager else { return }
        let denied = (error as? CLError)?.code == .denied
        finish(.failure(denied ? FootprintLocationError.permission : FootprintLocationError.unavailable))
    }

    private func requestIfAuthorized(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .authorizedWhenInUse, .authorizedAlways:
            guard !requested else { return }
            requested = true
            manager.requestLocation()
        case .restricted, .denied: finish(.failure(FootprintLocationError.permission))
        @unknown default: finish(.failure(FootprintLocationError.unavailable))
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        guard let pending else { return }
        self.pending = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
        pending.resume(with: result)
    }
}
