import Foundation
import HealthKit
import Observation

@MainActor @Observable
final class HealthReader {
    private var request: Task<Void, Never>?
    private(set) var scope = Review.overview
    private(set) var workouts: [HealthWorkout] = []
    var workoutSource: String?
    private(set) var sleep: SleepSummary?
    private(set) var status = ""
    var loading: Bool { request != nil }

    func clear() {
        request?.cancel()
        request = nil
        scope = .overview
        workouts = []
        workoutSource = nil
        sleep = nil
        status = ""
    }

    enum Review {
        case overview, workouts, swims, sessions, sleep

        var distances: [HKWorkoutActivityType: HKQuantityType] {
            let swimming = HKQuantityType(.distanceSwimming)
            let walking = HKQuantityType(.distanceWalkingRunning)
            switch self {
            case .sessions, .sleep: return [:]
            case .swims: return [.swimming: swimming]
            case .overview, .workouts:
                return [.swimming: swimming, .cycling: HKQuantityType(.distanceCycling),
                        .running: walking, .walking: walking, .hiking: walking]
            }
        }

        var readTypes: Set<HKObjectType> {
            if self == .sleep { return [HKCategoryType(.sleepAnalysis)] }
            var types: Set<HKObjectType> = [.workoutType()]
            for type in distances.values { types.insert(type) }
            if self == .overview { types.insert(HKCategoryType(.sleepAnalysis)) }
            return types
        }
    }

    func load(_ review: Review = .overview, requestAccess: Bool = true) {
        guard !loading else { return }
        clear()
        scope = review
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health is unavailable on this device."
            return
        }
        status = "Checking Apple Health…"
        request = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let store = HKHealthStore()
            let sleepType = HKCategoryType(.sleepAnalysis)
            let distances = review.distances
            do {
                if requestAccess {
                    try await store.requestAuthorization(toShare: [], read: review.readTypes)
                }
                try Task.checkCancellation()
                let end = Date.now
                let start = end.addingTimeInterval(-7 * SleepSummary.day)
                var workouts: [HKWorkout] = []
                if review != .sleep {
                    let completed = HKQuery.predicateForSamples(withStart: start, end: end,
                                                               options: [.strictStartDate, .strictEndDate])
                    let predicate = review == .swims
                        ? NSCompoundPredicate(andPredicateWithSubpredicates: [
                            completed, HKQuery.predicateForWorkouts(with: .swimming)
                        ]) : completed
                    workouts = try await HKSampleQueryDescriptor(
                        predicates: [.workout(predicate)],
                        sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
                    ).result(for: store)
                    try Task.checkCancellation()
                }
                var records: [HKCategorySample] = []
                if review == .overview || review == .sleep {
                    let period = HKQuery.predicateForSamples(withStart: start, end: end)
                    records = try await HKSampleQueryDescriptor(
                        predicates: [.categorySample(type: sleepType, predicate: period)],
                        sortDescriptors: []
                    ).result(for: store)
                    try Task.checkCancellation()
                }

                self?.workouts = workouts.filter {
                    (review != .swims || $0.workoutActivityType == .swimming) &&
                    $0.startDate < $0.endDate && $0.duration.isFinite &&
                    $0.duration > 0 && $0.duration <= $0.endDate.timeIntervalSince($0.startDate) + 0.001
                }.map { workout in
                    let source = workout.sourceRevision.source
                    let meters = distances[workout.workoutActivityType].flatMap {
                        workout.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter())
                    }
                    return HealthWorkout(id: workout.uuid, sport: Self.label(workout.workoutActivityType),
                                         start: workout.startDate, end: workout.endDate, duration: workout.duration,
                                         source: HealthSource(id: source.bundleIdentifier, name: source.name),
                                         meters: meters)
                }
                if review == .overview || review == .sleep {
                    self?.sleep = SleepSummary(samples: records.map(Self.sleepSample), endingAt: end)
                }
                let description = switch review {
                case .overview: ""
                case .sleep: "Sleep only. "
                case .workouts: "Workouts only. "
                case .swims: "Swims only. "
                case .sessions: "Workouts without distance. "
                }
                self?.status = description + "Missing records can mean there’s no matching data or read access is limited."
            } catch {
                guard !Task.isCancelled else { return }
                self?.status = "Couldn’t read Apple Health. Unlock your iPhone and check Health access."
            }
            self?.request = nil
        }
    }

    private static func label(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: "Walk"
        case .running: "Run"
        case .cycling: "Ride"
        case .hiking: "Hike"
        case .swimming: "Swim"
        case .rowing: "Row"
        case .yoga: "Yoga"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength"
        case .highIntensityIntervalTraining: "Intervals"
        default: "Workout"
        }
    }

    private static func sleepSample(_ record: HKCategorySample) -> SleepSample {
        let state: SleepSample.State = switch HKCategoryValueSleepAnalysis(rawValue: record.value) {
        case .asleepCore: .core
        case .asleepDeep: .deep
        case .asleepREM: .rem
        case .asleepUnspecified: .asleep
        case .awake: .awake
        case .inBed: .inBed
        default: .unknown
        }
        let source = record.sourceRevision.source
        return SleepSample(start: record.startDate, end: record.endDate, state: state,
                           sourceID: source.bundleIdentifier, source: source.name)
    }
}
