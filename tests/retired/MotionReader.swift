import CoreMotion
import Observation

@MainActor @Observable
final class MotionReader {
    private var request: CMMotionActivityManager?
    private var refresh = MotionRefresh()
    private(set) var state = "Check the last seven days of iPhone motion."
    private(set) var candidates: [RunCandidate] = []
    var isLoading: Bool { request != nil }

    func enteredBackground() {
        clear()
        refresh = MotionRefresh()
    }

    func becameActive(automatic: Bool) {
        guard automatic else { return }
        let authorized = CMMotionActivityManager.authorizationStatus() == .authorized
        if refresh.beginIfNeeded(enabled: automatic, authorized: authorized), !isLoading {
            query()
        }
    }

    func clear() {
        request = nil
        candidates.removeAll()
        state = "Check the last seven days of iPhone motion."
    }

    func query() {
        guard !isLoading else { return }
        candidates.removeAll()
        guard CMMotionActivityManager.isActivityAvailable() else {
            state = "Motion history is unavailable on this device."
            return
        }
        guard canRead() else { return }
        let end = Date()
        let start = end.addingTimeInterval(-7 * 24 * 60 * 60)
        let manager = CMMotionActivityManager()
        request = manager
        state = "Checking motion history…"
        manager.queryActivityStarting(from: start, to: end, to: .main) { [weak self, weak manager] events, error in
            guard let self, let manager, self.request === manager else { return }
            self.request = nil
            guard self.canRead() else { return }
            guard error == nil else {
                self.state = "Couldn’t retrieve motion history. Try again in a few minutes."
                return
            }
            guard let events, !events.isEmpty else {
                self.state = "No motion history available. Recent activity can take a few minutes to appear."
                return
            }
            let changes = events.map {
                MotionChange(at: $0.startDate, confident: $0.confidence == .medium || $0.confidence == .high,
                             unknown: $0.unknown, running: $0.running,
                             other: [$0.walking, $0.stationary, $0.cycling, $0.automotive])
            }
            guard let results = RunCandidate.detect(changes, in: start...end) else {
                self.state = "Motion times overlap. No runs inferred."
                return
            }
            self.candidates = results
            self.state = results.isEmpty ? "No completed run candidates found." : "Possible runs from iPhone motion"
        }
    }

    private func canRead() -> Bool {
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized, .notDetermined: return true
        case .denied: state = "Allow Motion & Fitness for Pulse in Settings."
        case .restricted: state = "Motion access is restricted on this device."
        @unknown default: state = "Motion access is unavailable."
        }
        return false
    }
}
