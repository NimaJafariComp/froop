import Foundation

enum WorkoutReconciliationCheck {
    static func check() {
        typealias Log = WorkoutReconciliation
        typealias Revision = Log.Revision
        func at(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        func record(_ source: Log.Source, _ start: Double, _ end: Double, key: String = "a",
                    number: Int = 0, sport: WorkoutSport = .cycling) -> Revision {
            Revision(id: .init(source: source, key: key), number: number,
                     interval: DateInterval(start: at(start), end: at(end)), sport: sport)
        }
        func replay(_ history: [Revision], imports: Set<Log.Partner> = []) -> Log? {
            Log(history, asOf: at(100), authorized: imports)
        }

        let initial = record(.manual, 0, 20, sport: .walk)
        let manual = record(.manual, 2, 20, number: 1)
        let detected = record(.detected, 10, 25)
        let adjacent = record(.manual, 25, 30, key: "b")
        let separate = record(.manual, 40, 50, key: "c")
        let input = [manual, detected, initial, adjacent, separate]
        var log = replay(input)!
        precondition(log == replay(input.reversed() + [manual, initial]))
        precondition(log.history[manual.id] == [initial, manual])
        precondition(log.sessions.count == 4 && log.seconds == 38)
        precondition(log.overlaps == [manual.id: [detected.id], detected.id: [manual.id]])
        precondition(replay(input + [record(.manual, 1, 20, number: 1)]) == nil)
        precondition(replay([record(.manual, 1, 1)]) == nil)
        precondition(replay([record(.detected, 1, 101)]) == nil)
        precondition(replay([record(.manual, 1, 10, key: " ")]) == nil)
        precondition(replay([record(.manual, 1, 10, number: -1)]) == nil)

        let parallel = record(.manual, 2, 20, key: "parallel", sport: .strength)
        let distinct = replay([manual, parallel])!
        precondition(distinct.sessions.count == 2 && distinct.seconds == 18)
        precondition(distinct.overlaps[manual.id] == [parallel.id])

        let original = log
        precondition(!log.merge(primary: initial, others: [detected]))
        precondition(!log.merge(primary: manual, others: [manual]))
        precondition(!log.merge(primary: detected, others: [adjacent]))
        precondition(!log.merge(primary: manual, others: [detected, separate]))
        precondition(log == original)
        precondition(log.merge(primary: manual, others: [detected]))
        let merged = log.sessions[manual.id]!
        precondition(merged.interval == DateInterval(start: at(2), end: at(25)))
        precondition(merged.members == [manual, detected] && log.history == original.history)
        precondition(log.sessions.count == 3 && log.overlaps.isEmpty && log.seconds == 38)
        precondition(!log.merge(primary: manual, others: [detected]))
        precondition(log.separate(merged) && log == original)
        precondition(!log.separate(merged))

        let zwift = record(.imported(.zwift), 8, 12)
        let health = record(.imported(.health), 8, 12)
        let partnerInput = [manual, detected, zwift, health]
        precondition(replay(partnerInput) == replay([manual, detected]))
        precondition(replay(partnerInput, imports: [.health])?.history[zwift.id] == nil)
        var partners = replay(partnerInput, imports: [.health, .zwift])!
        precondition(partners.seconds == 23 && partners.sessions.count == 4)
        precondition(!partners.merge(primary: health, others: [zwift]))
        precondition(partners.merge(primary: zwift, others: [health]))
        precondition(partners.sessions[zwift.id]?.members == [health, zwift])
        precondition(partners.overlaps[manual.id] == [detected.id, zwift.id])
        precondition(!partners.merge(primary: detected, others: [health]))
        precondition(partners.seconds == 23)

        // Only an explicit review can link a chain of partially overlapping fragments.
        let last = record(.manual, 24, 30, key: "last")
        var chain = replay([manual, detected, last])!
        precondition(chain.merge(primary: detected, others: [last, manual]))
        precondition(chain.sessions.count == 1 && chain.seconds == 28)
        precondition(chain.sessions[detected.id]?.interval.duration == 28)
    }
}
