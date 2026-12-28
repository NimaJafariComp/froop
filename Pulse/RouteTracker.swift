import CoreLocation
import Observation
import UIKit

@MainActor @Observable
final class RouteTracker: NSObject, @MainActor CLLocationManagerDelegate {
    private(set) var status = "Phone GPS off"
    private let onFix: (CLLocation) -> Void
    private let onGap: () -> Void
    @ObservationIgnored private var manager: CLLocationManager?
    // Exclusive lower bound for the next fix, set only once updates actually start.
    @ObservationIgnored private var timestampFloor: Date?

    init(onFix: @escaping (CLLocation) -> Void, onGap: @escaping () -> Void) {
        self.onFix = onFix
        self.onGap = onGap
    }

    // Receiver calls this only for an opted-in, running workout. Each resume
    // gets a new delegate source, so callbacks queued before pause are inert.
    func start() {
        guard manager == nil else { return }
        guard UIApplication.shared.applicationState != .background else {
            status = "Start phone GPS with Froop open"
            return
        }
        let source = CLLocationManager()
        manager = source
        source.delegate = self
        if source.authorizationStatus == .notDetermined {
            status = "Waiting for location permission"
            source.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(source)
        }
    }

    func stop() {
        finish("Phone GPS off")
    }

    private func finish(_ message: String) {
        status = message
        guard let source = manager else { return }
        manager = nil
        timestampFloor = nil
        source.delegate = nil
        source.stopUpdatingLocation()
        source.allowsBackgroundLocationUpdates = false
        onGap()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        if manager.authorizationStatus == .notDetermined && timestampFloor == nil { return }
        guard canTrack(manager), timestampFloor == nil else { return }
        guard UIApplication.shared.applicationState != .background else {
            finish("Start phone GPS with Froop open")
            return
        }
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        manager.allowsBackgroundLocationUpdates = true
        status = "Waiting for a phone GPS fix"
        timestampFloor = .now
        manager.startUpdatingLocation()
    }

    private func canTrack(_ source: CLLocationManager) -> Bool {
        let permission = source.authorizationStatus
        guard permission == .authorizedWhenInUse || permission == .authorizedAlways else {
            finish("Phone GPS off · No location access")
            return false
        }
        guard source.accuracyAuthorization == .fullAccuracy else {
            finish("Phone GPS off · Precise Location required")
            return false
        }
        return true
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager, timestampFloor != nil, canTrack(manager) else { return }
        let now = Date.now
        for fix in locations {
            // Either callback may synchronously stop or replace the current session.
            guard manager === self.manager, let timestampFloor else { return }
            guard fix.timestamp.timeIntervalSinceReferenceDate.isFinite,
                  fix.timestamp > timestampFloor, fix.timestamp <= now,
                  fix.horizontalAccuracy.isFinite, fix.horizontalAccuracy > 0,
                  CLLocationCoordinate2DIsValid(fix.coordinate),
                  fix.sourceInformation?.isSimulatedBySoftware != true,
                  fix.sourceInformation?.isProducedByAccessory != true else {
                status = "Waiting for a phone GPS fix"
                onGap()
                continue
            }
            self.timestampFloor = fix.timestamp
            status = "Phone GPS on"
            onFix(fix)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard manager === self.manager else { return }
        if (error as? CLError)?.code == .locationUnknown, let timestampFloor {
            self.timestampFloor = max(timestampFloor, .now)
            status = "Waiting for a phone GPS fix"
            onGap()
        } else {
            finish("Phone GPS unavailable")
        }
    }
}

extension Receiver {
    func startRouteIfNeeded() {
        guard run?.paused == false, run?.route?.full == false, routeTracker == nil else { return }
        let tracker = RouteTracker(onFix: { [weak self] fix in
            guard let self else { return }
            run?.receivePosition(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                 accuracy: fix.horizontalAccuracy, timestamp: fix.timestamp)
            if run?.route?.full == true { routeTracker?.stop() }
        }, onGap: { [weak self] in self?.run?.endRouteSegment() })
        routeTracker = tracker
        tracker.start()
    }

    func pauseWorkout() {
        let now = ContinuousClock.now
        run?.pause(at: now, freshSignal: session.current(at: now) != nil)
        routeTracker?.stop()
        routeTracker = nil
    }
}
