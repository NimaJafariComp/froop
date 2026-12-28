import Foundation

// B288 · F73. Rebuild on arrival from the current itinerary, journal and wake goal.
struct TravelReview {
    struct Trip {
        let origin, destination: TimeZone
        let departed, arrived: Date
    }

    struct Goal {
        let wakeDay: Date
        let hour, minute: Int
        let duration: TimeInterval // User-chosen elapsed seconds, never estimated sleep need.
    }

    struct Sleep: Equatable {
        let scope: UUID // Selected MG and wearer.
        let night: CalibrationTimeline.Night
        let zone: TimeZone
        let received: Date
        let evidence: CalibrationTimeline.Evidence
    }

    let offsetChangeSeconds: Int
    let destination: TimeZone
    let plan: SleepPlan
    let departureWake: Date?
    let progress: CalibrationTimeline.Progress

    init?(trip: Trip?, confirmedDestination: TimeZone?, consent: Bool, asOf: Date,
          journal: BehaviorJournal, travelQuestion: BehaviorJournal.Question, goal: Goal?,
          plannerEvidence: CalibrationTimeline.Evidence, selectedScope: UUID?, history: [Sleep]) {
        guard consent, let trip, confirmedDestination == trip.destination,
              trip.origin.identifier != trip.destination.identifier,
              trip.departed > .distantPast, trip.departed < trip.arrived,
              trip.arrived <= asOf, asOf < .distantFuture, let goal,
              goal.wakeDay > .distantPast, goal.wakeDay < .distantFuture else { return nil }
        // Compare both clocks at arrival so a DST change in transit isn't counted as travel.
        offsetChangeSeconds = trip.destination.secondsFromGMT(for: trip.arrived)
            - trip.origin.secondsFromGMT(for: trip.arrived)
        destination = trip.destination
        var local = Calendar(identifier: .gregorian)
        local.timeZone = destination
        guard offsetChangeSeconds != 0, local.isDate(asOf, inSameDayAs: trip.arrived),
              journal.answer(for: travelQuestion, on: trip.arrived, calendar: local)?.yes == true,
              let plan = SleepPlan(on: goal.wakeDay, hour: goal.hour, minute: goal.minute,
                                   duration: goal.duration, calendar: local),
              plan.bedtime > asOf,
              let tomorrow = local.date(byAdding: .day, value: 1, to: asOf),
              local.isDate(plan.wake, inSameDayAs: asOf) || local.isDate(plan.wake, inSameDayAs: tomorrow)
        else { return nil }
        let timeline = CalibrationTimeline(asOf: asOf, calendar: local)
        var setup = CalibrationTimeline.Setup()
        setup.confirmed[.travel] = [.currentWakeGoal]
        progress = timeline.progress(for: .travel, evidence: .available, setup: setup)
        guard progress.canShowResult,
              timeline.progress(for: .sleepPlanner, evidence: plannerEvidence).canShowResult else { return nil }
        self.plan = plan
        departureWake = selectedScope.flatMap { scope in
            Self.departureWake(trip, history: history.filter { $0.scope == scope }, asOf: asOf)
        }
    }

    // Only the reviewed origin-day main sleep can supply context. It never changes the goal.
    private static func departureWake(_ trip: Trip, history: [Sleep], asOf: Date) -> Date? {
        var origin = Calendar(identifier: .gregorian)
        origin.timeZone = trip.origin
        let known = history.filter { $0.received <= asOf }
        let matches = known.filter {
            $0.night.kind != .nap && $0.night.wake > .distantPast && $0.night.wake < .distantFuture &&
            origin.isDate($0.night.wake, inSameDayAs: trip.departed)
        }
        guard let row = matches.first, row.zone == trip.origin, row.evidence == .available,
              row.night.wake <= trip.departed, row.night.wake <= row.received,
              matches.allSatisfy({ $0 == row }),
              known.allSatisfy({ $0.night.id != row.night.id || $0 == row }) else { return nil }
        let timeline = CalibrationTimeline(asOf: trip.departed, calendar: origin, nights: [row.night])
        for feature in [CalibrationTimeline.Feature.sleepDetection, .sleepPlanner, .travel] {
            let credit = timeline.credit(on: trip.departed, for: feature)
            guard credit == .sleep || credit == .recovery else { return nil }
        }
        return row.night.wake
    }
}
