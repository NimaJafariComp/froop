import HealthKit

@main
struct HealthAccessCheck {
    static func main() {
        typealias Review = HealthReader.Review
        let swim = HKQuantityType(.distanceSwimming)
        let ride = HKQuantityType(.distanceCycling)
        let walk = HKQuantityType(.distanceWalkingRunning)
        let workout = HKObjectType.workoutType()
        let sleep = HKCategoryType(.sleepAnalysis)
        precondition(Review.sleep.readTypes == [sleep] && Review.sleep.distances.isEmpty)
        precondition(Review.sessions.readTypes == [workout])
        precondition(Review.swims.readTypes == [workout, swim])
        precondition(Review.workouts.readTypes == [workout, swim, ride, walk])
        precondition(Review.overview.readTypes == Review.workouts.readTypes.union([sleep]))
        precondition(Review.swims.distances[.cycling] == nil)
        precondition(Review.workouts.distances[.running] == walk)
        precondition(Review.workouts.distances[.cycling] == ride)
        precondition(Review.workouts.distances[.swimming] == swim)
        precondition(Review.workouts.distances[.yoga] == nil)
        print("Health review permissions and sport-specific distances passed")
    }
}
