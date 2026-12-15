import AgentCore
import CoreLocation
import Foundation
import Observation

/// One-shot foreground (`WhenInUse`) location provider with short-term caching.
///
/// Privacy invariant: never uses continuous tracking, never requests Always
/// authorization, and never prompts TCC from the model path.
@MainActor
@Observable
final class SystemLocation: NSObject, LocationProviding, CLLocationManagerDelegate {
    enum AccessState: Equatable {
        case notDetermined
        case authorized
        case denied

        var title: String {
            switch self {
            case .notDetermined: "未开启"
            case .authorized: "使用期间允许"
            case .denied: "已在系统关闭"
            }
        }
    }

    enum Failure: LocalizedError {
        case notAuthorized
        case unavailable
        case timedOut

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                "尚未开启定位权限。请前往「设置 → 系统能力」开启后再试。"
            case .unavailable:
                "当前无法获取位置信息，请稍后再试。"
            case .timedOut:
                "定位超时，请确认设备定位服务已开启后重试。"
            }
        }
    }

    private let manager = CLLocationManager()
    private(set) var accessState: AccessState = .notDetermined
    private(set) var lastSnapshot: LocationSnapshot?
    private var locationContinuations: [UUID: CheckedContinuation<CLLocation, Error>] = [:]
    private var authContinuation: CheckedContinuation<Bool, Never>?
    private static let cacheTTL: TimeInterval = 10 * 60

    var isAuthorizedForLocation: Bool { accessState == .authorized }
    var cachedDisplayLabel: String? {
        guard isAuthorizedForLocation, let snap = lastSnapshot,
              Date().timeIntervalSince(snap.timestamp) <= 6 * 3600 else { return nil }
        return snap.displayLabel
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        refreshAuthorization()
    }

    func refreshAuthorization() {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            accessState = .authorized
        case .denied, .restricted:
            accessState = .denied
        default:
            accessState = .notDetermined
        }
    }

    func requestAccess() async -> Bool {
        refreshAuthorization()
        if accessState == .authorized { return true }
        if accessState == .denied { return false }
        let granted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            authContinuation?.resume(returning: false)
            authContinuation = continuation
            manager.requestWhenInUseAuthorization()
        }
        refreshAuthorization()
        if granted {
            _ = try? await currentLocation()
        }
        return granted
    }

    func currentLocation() async throws -> LocationSnapshot {
        refreshAuthorization()
        guard isAuthorizedForLocation else { throw Failure.notAuthorized }
        if let cached = lastSnapshot, Date().timeIntervalSince(cached.timestamp) < Self.cacheTTL {
            return cached
        }
        let rawLocation = try await requestOneShotLocation()
        let snap = await reverseGeocode(rawLocation)
        lastSnapshot = snap
        return snap
    }

    private func requestOneShotLocation() async throws -> CLLocation {
        if let recent = manager.location, abs(recent.timestamp.timeIntervalSinceNow) < 120 {
            return recent
        }
        let reqID = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            let needsTrigger = locationContinuations.isEmpty
            locationContinuations[reqID] = continuation
            if needsTrigger {
                manager.requestLocation()
            }
            _Concurrency.Task { @MainActor [weak self] in
                try? await _Concurrency.Task.sleep(for: .seconds(8))
                guard let self, let pending = self.locationContinuations.removeValue(forKey: reqID) else { return }
                pending.resume(throwing: Failure.timedOut)
            }
        }
    }

    private func reverseGeocode(_ location: CLLocation) async -> LocationSnapshot {
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN"))
        let p = placemarks?.first
        return LocationSnapshot(
            city: p?.locality,
            subLocality: p?.subLocality,
            administrativeArea: p?.administrativeArea,
            country: p?.country,
            latitude: (location.coordinate.latitude * 1000).rounded() / 1000,
            longitude: (location.coordinate.longitude * 1000).rounded() / 1000,
            timestamp: Date()
        )
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        _Concurrency.Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshAuthorization()
            if let cont = self.authContinuation, self.accessState != .notDetermined {
                self.authContinuation = nil
                cont.resume(returning: self.accessState == .authorized)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        _Concurrency.Task { @MainActor [weak self] in
            guard let self else { return }
            let pending = Array(self.locationContinuations.values)
            self.locationContinuations.removeAll()
            for c in pending { c.resume(returning: latest) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        _Concurrency.Task { @MainActor [weak self] in
            guard let self else { return }
            let pending = Array(self.locationContinuations.values)
            self.locationContinuations.removeAll()
            for c in pending { c.resume(throwing: Failure.unavailable) }
        }
    }
}
