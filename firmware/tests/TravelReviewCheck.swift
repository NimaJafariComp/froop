import Foundation

enum TravelReviewCheck {
    static func check() throws {
        typealias Review = TravelReview
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let ny = TimeZone(identifier: "America/New_York")!
        let auckland = TimeZone(identifier: "Pacific/Auckland")!
        let formatter = ISO8601DateFormatter()
        func utc(_ value: String) -> Date { formatter.date(from: value + ":00Z")! }
        let departure = utc("2024-03-09T15:00"), arrival = utc("2024-03-09T20:00")
        let trip = Review.Trip(origin: la, destination: ny, departed: departure, arrived: arrival)
        let goal = Review.Goal(wakeDay: utc("2024-03-10T12:00"), hour: 7, minute: 0, duration: 28800)
        let wake = utc("2024-03-09T14:00")
        let night = CalibrationTimeline.Night(id: "A", wake: wake, kind: .sleep)
        let owner = UUID()
        let sleep = Review.Sleep(scope: owner, night: night, zone: la, received: departure, evidence: .available)
        var journal = BehaviorJournal()
        let marker = try journal.define(prompt: "Travel today?", unit: nil, requiresAmount: false)
        func mark(_ answer: Bool?, for leg: Review.Trip) throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = leg.destination
            try journal.set(answer.map { .init(yes: $0) }, for: marker, on: leg.arrived, calendar: calendar)
        }
        func review(_ leg: Review.Trip? = trip, confirmed: TimeZone? = ny, consent: Bool = true,
                    asOf: Date = arrival, desired: Review.Goal? = goal,
                    evidence: CalibrationTimeline.Evidence = .available, scope: UUID? = owner,
                    history: [Review.Sleep] = [sleep]) -> Review? {
            Review(trip: leg, confirmedDestination: confirmed, consent: consent, asOf: asOf, journal: journal,
                   travelQuestion: marker, goal: desired, plannerEvidence: evidence, selectedScope: scope, history: history)
        }

        precondition(review() == nil)
        try mark(true, for: trip)
        let east = review()!
        precondition(east.progress.canShowResult && east.offsetChangeSeconds == 10800 && east.destination == ny)
        precondition(east.plan.wake == utc("2024-03-10T11:00") && east.plan.bedtime == utc("2024-03-10T03:00"))
        precondition(east.departureWake == wake && review(history: [sleep, sleep])?.departureWake == wake)
        for scope: UUID? in [nil, UUID()] {
            let manual = review(scope: scope)!
            precondition(manual.departureWake == nil && manual.plan.bedtime == east.plan.bedtime)
        }
        precondition(review(nil) == nil && review(confirmed: nil) == nil && review(confirmed: la) == nil)
        precondition(review(consent: false) == nil && review(desired: nil) == nil && review(asOf: departure) == nil)
        precondition(review(asOf: east.plan.bedtime) == nil && review(evidence: .accuracyPending) == nil)
        precondition(review(.init(origin: la, destination: ny, departed: arrival, arrived: departure)) == nil)
        let revised = Review.Goal(wakeDay: goal.wakeDay, hour: 8, minute: 30, duration: 27000)
        precondition(review(desired: revised)?.plan.bedtime == utc("2024-03-10T05:00"))
        precondition(review(desired: .init(wakeDay: goal.wakeDay, hour: 2, minute: 30, duration: 28800)) == nil)
        let tooLate = Review.Goal(wakeDay: utc("2024-03-11T12:00"), hour: 7, minute: 0, duration: 28800)
        precondition(review(desired: tooLate) == nil && review(asOf: goal.wakeDay, desired: tooLate) == nil)

        // A missing or ineligible signal cannot rewrite the hand-entered plan.
        var excluded = night
        excluded.excluded = [.travel]
        let corrected = Review.Sleep(scope: owner, night: .init(id: "A", wake: wake.addingTimeInterval(60), kind: .recovery),
                                     zone: la, received: arrival, evidence: .available)
        precondition(review(history: [corrected])?.departureWake == corrected.night.wake)
        for kind: CalibrationTimeline.Night.Kind in [.nap, .rejected, .accuracyPending] {
            let invalid = Review.Sleep(scope: owner, night: .init(id: "A", wake: wake, kind: kind), zone: la,
                                       received: arrival, evidence: .available)
            precondition(review(history: [invalid])!.departureWake == nil)
        }
        for inputs: [Review.Sleep] in [
            [], [sleep, corrected], [.init(scope: owner, night: excluded, zone: la, received: arrival, evidence: .available)],
            [.init(scope: owner, night: night, zone: ny, received: arrival, evidence: .available)],
            [.init(scope: owner, night: night, zone: la, received: arrival, evidence: .missingSignal)],
            [.init(scope: owner, night: night, zone: la, received: arrival.addingTimeInterval(1), evidence: .available)],
            [.init(scope: owner, night: night, zone: la, received: wake.addingTimeInterval(-1), evidence: .available)]
        ] {
            let result = review(history: inputs)!
            precondition(result.departureWake == nil && result.plan.bedtime == east.plan.bedtime)
        }
        try mark(false, for: trip)
        precondition(review() == nil)
        try mark(nil, for: trip)
        precondition(review() == nil)

        let across = Review.Trip(origin: la, destination: auckland, departed: utc("2024-03-09T05:00"), arrived: arrival)
        try mark(true, for: across)
        let next = Review.Goal(wakeDay: utc("2024-03-10T18:00"), hour: 7, minute: 0, duration: 28800)
        let eastDateLine = review(across, confirmed: auckland, desired: next)!
        precondition(eastDateLine.offsetChangeSeconds == 21 * 3600 && eastDateLine.plan.wake == next.wakeDay)
        precondition(eastDateLine.departureWake == nil && review() == nil)

        let fall = Review.Trip(origin: ny, destination: la, departed: utc("2024-11-02T14:00"), arrived: utc("2024-11-02T20:00"))
        try mark(true, for: fall)
        func west(_ hour: Int) -> Review? {
            review(fall, confirmed: la, asOf: fall.arrived,
                   desired: .init(wakeDay: utc("2024-11-03T15:00"), hour: hour, minute: 30, duration: 28800))
        }
        precondition(west(1) == nil && west(7)?.offsetChangeSeconds == -10800)
        precondition(west(7)?.plan.bedtime == utc("2024-11-03T07:30"))

        // LA changes clocks during the trip. Phoenix has the same offset at arrival.
        let afterDST = utc("2024-03-10T14:00")
        for zone in [la, TimeZone(identifier: "America/Phoenix")!] {
            let leg = Review.Trip(origin: la, destination: zone, departed: utc("2024-03-10T08:00"), arrived: afterDST)
            try mark(true, for: leg)
            let later = Review.Goal(wakeDay: utc("2024-03-11T14:00"), hour: 7, minute: 0, duration: 28800)
            precondition(review(leg, confirmed: zone, asOf: afterDST, desired: later) == nil)
        }
    }
}
