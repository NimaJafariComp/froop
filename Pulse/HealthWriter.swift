import Foundation
import HealthKit
import Observation

@MainActor @Observable
final class HealthWriter {
    private(set) var busy = false
    private(set) var status = ""
    private(set) var recordingID: Int64?

    func shareHeartRate(_ recording: Recording, from database: LiveDatabase) async {
        guard !busy else { return }
        recordingID = recording.id
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health is unavailable on this device."
            return
        }
        busy = true
        defer { busy = false }
        let store = HKHealthStore()
        let type = HKQuantityType(.heartRate)
        var attempted = false
        status = "Checking the full recording…"
        do {
            try await recording.checkHeartRate(in: database)
            try Task.checkCancellation()
            try await store.requestAuthorization(toShare: [type], read: [])
            guard store.authorizationStatus(for: type) == .sharingAuthorized else {
                status = "Allow Froop to write Heart Rate in Apple Health to export."
                return
            }
            try await recording.checkHeartRate(in: database) { [self] batch in
                attempted = true
                try await store.save(batch.map(recording.heartRateSample))
                status = "Processed \(batch.last?.id ?? 0) of \(recording.count) readings…"
            }
            status = "Sent to Apple Health. Previously shared readings keep their original timestamps."
        } catch {
            status = attempted
                ? "Export interrupted. Check Apple Health for a partial copy before retrying."
                : "Nothing sent. Unlock your phone and check access and the recording’s timestamps."
        }
    }

    func save(_ record: RunRecord) {
        guard !busy else { return }
        guard record.canExportToHealth else {
            status = "Only completed workouts without pauses can be saved to Apple Health."
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health is unavailable on this device."
            return
        }
        busy = true
        status = "Saving to Apple Health…"
        Task {
            defer { busy = false }
            let store = HKHealthStore()
            let type = HKObjectType.workoutType()
            let denied = "Allow Froop to write Workouts in Apple Health before exporting."
            var unfinished: HKWorkoutBuilder?
            do {
                try await store.requestAuthorization(toShare: [type], read: [])
                guard store.authorizationStatus(for: type) == .sharingAuthorized else {
                    status = denied
                    return
                }
                let configuration = HKWorkoutConfiguration()
                configuration.activityType = record.sport.healthType
                let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
                unfinished = builder
                try await builder.beginCollection(at: record.start)
                // Retrying one revision keeps the same key and version.
                try await builder.addMetadata([
                    HKMetadataKeySyncIdentifier: record.healthSyncID,
                    HKMetadataKeySyncVersion: NSNumber(value: record.healthSyncVersion)
                ])
                try await builder.endCollection(at: record.end)
                _ = try await builder.finishWorkout()
                status = "Sent to Apple Health. Check Workouts for the saved workout."
            } catch {
                unfinished?.discardWorkout()
                status = store.authorizationStatus(for: type) == .sharingDenied
                    ? denied : "Couldn’t confirm the export. Check Workouts in Apple Health."
            }
        }
    }
}

extension WorkoutSport {
    var healthType: HKWorkoutActivityType {
        switch self {
        case .run: .running
        case .walk: .walking
        case .hike: .hiking
        case .cycling: .cycling
        case .strength: .traditionalStrengthTraining
        case .rowing: .rowing
        case .swim: .swimming
        case .yoga: .yoga
        }
    }
}
