import Foundation

@main
struct RestReviewCheck {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = LiveDatabase(folder: folder)
        let log = RunLog(folder: folder)
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        let item = RestWindow(kind: .nap, start: base, onset: at(20), end: at(120), zoneID: "UTC")
        func read(_ item: RestWindow, workout: Date? = nil) async throws -> RestReview {
            try await RestReview.inspect(item, replacing: nil, workoutStart: workout, log: log, database: db)
        }
        func insert(_ key: Int64, _ ordinal: Int64, _ time: Double, _ elapsed: Double, split: Bool = false) async throws {
            try await db.insert(PhoneReceipt(recording: key, id: ordinal, received: at(time),
                elapsed: elapsed, bpm: 70, startsSegment: split, rrBytes: Data()))
        }
        do {
            _ = try await read(item)
            preconditionFailure("Empty window counted as MG coverage")
        } catch RestReview.Failure.empty {}
        try await insert(1, 1, 0, 0)
        try await insert(1, 2, 1, 1, split: true)
        do {
            _ = try await read(item)
            preconditionFailure("Isolated points counted as MG coverage")
        } catch RestReview.Failure.empty {}
        try await insert(1, 3, 3, 3)
        let initial = try await read(item, workout: at(120))
        precondition(initial.seconds == 2 && initial.average == 70 && initial.item.latency == 20)
        try await insert(1, 4, 114, 114)
        try await insert(1, 5, 115, 115)
        let updated = try await read(item)
        precondition(initial != updated && updated.seconds == 3 && updated.missing == 117)
        do {
            _ = try await read(item, workout: at(119))
            preconditionFailure("Workout time was eligible for a nap")
        } catch RestWindow.Failure.workout {}
        let before = try log.restWindows()
        precondition(before.isEmpty)
        try await insert(2, 1, 1, 0)
        try await insert(2, 2, 2, 1)
        do {
            _ = try await read(item)
            preconditionFailure("Ambiguous rate accepted")
        } catch RestReview.Failure.inconsistent {}
        try await db.delete(2)
        try await insert(1, 6, 116, 119)
        do {
            _ = try await read(item)
            preconditionFailure("Conflicting clocks accepted")
        } catch RestReview.Failure.inconsistent {}
        try await db.delete(1)
        do {
            _ = try await read(item)
            preconditionFailure("Deleted MG readings still counted")
        } catch RestReview.Failure.empty {}

        func main(_ bed: Int, _ rise: Int, _ zone: String = "UTC") -> RestWindow {
            RestWindow(kind: .main, start: at(Double(bed * 3600)), onset: nil,
                       end: at(Double(rise * 3600)), zoneID: zone)
        }
        // End dates Jan 2, Jan 3, Jan 5. 23:00 to 01:00 is two hours across midnight.
        let a = main(23, 31)
        let b = main(49, 56)
        let c = main(95, 104)
        precondition(RestSchedule([item, a, c]) == nil)
        let review = RestSchedule([a, item, c, b])
        precondition(review?.pairs == 1 && review?.bedMinutes == 120 && review?.riseMinutes == 60)
        let travel = RestSchedule([a, main(55, 63, "America/Los_Angeles")])
        precondition(travel?.bedMinutes == 0 && travel?.riseMinutes == 0)
        let week = RestSchedule([a, b, main(216, 224)])
        precondition(week == nil)
        print("Rest timing, partial MG coverage, clock disagreement, source deletion, travel and midnight checks passed")
    }
}
