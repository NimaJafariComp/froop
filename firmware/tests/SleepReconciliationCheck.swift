import Foundation

enum SleepReconciliationCheck {
    static func check() {
        typealias Revision = SleepReconciliation.Revision
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var midnight = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        func at(_ hour: Int) -> Date { midnight.addingTimeInterval(Double(hour * 3600)) }
        func entry(_ start: Int, _ end: Int, _ kind: RestWindow.Kind = .main,
                   id: UUID = UUID(), number: Int = 1, zone: String = calendar.timeZone.identifier,
                   decision: Revision.Decision = .confirmed) -> Revision {
            let rest = RestWindow(id: id, kind: kind, start: at(start), onset: nil, end: at(end), zoneID: zone)
            return Revision(rest: rest, number: number, decision: decision)
        }
        func replay(_ history: [Revision], _ workouts: [DateInterval] = []) -> SleepReconciliation? {
            SleepReconciliation(history, workouts: workouts, asOf: at(60))
        }

        let proposal = entry(-2, 7, number: 0, decision: .proposed)
        let id = proposal.rest.id
        let main = entry(-2, 6, id: id)
        let nap = entry(12, 13, .nap)
        let shift = entry(30, 37)
        let log = [proposal, main, nap, shift]
        let result = replay(log)!
        precondition(replay([proposal])?.issues[id] == [.unconfirmed])
        precondition(replay([proposal])?.cycles.isEmpty == true)
        precondition(result == replay(log.reversed() + [main, proposal]))
        precondition(result.cycles.map(\.main) == [main.rest, shift.rest] && result.naps == [nap.rest])
        precondition(calendar.component(.hour, from: main.rest.end) == 7 && result.cycles[0].inBed == 8 * 3600)
        let timeline = CalibrationTimeline(asOf: at(60), calendar: calendar, nights: result.cycles.map(\.night))
        precondition(timeline.sleeps == 0 && timeline.recoveries == 0)
        precondition(replay(log + [entry(-2, 5, id: id)]) == nil)
        precondition(replay(log + [entry(-2, 7, id: id, number: 2, decision: .proposed)]) == nil)
        precondition(replay(log, [DateInterval(start: at(1), duration: 0)]) == nil)
        precondition(replay([entry(5, 5)]) == nil && replay([entry(59, 61)]) == nil)
        precondition(replay([entry(1, 3, zone: "Invalid")]) == nil)

        let duplicate = entry(-2, 6)
        let conflict = replay([main, duplicate, shift])!
        precondition(conflict.issues[id] == [.overlap(duplicate.rest.id)])
        precondition(conflict.cycles.map(\.main) == [shift.rest])
        let dismissed = Revision(rest: duplicate.rest, number: 2, decision: .dismissed)
        precondition(replay([dismissed, main, duplicate])?.cycles.first?.main == main.rest)
        let overlappingNap = entry(5, 7, .nap)
        let overlap = replay([main, overlappingNap])!
        precondition(overlap.naps.isEmpty && overlap.cycles.isEmpty)
        let workout = DateInterval(start: at(5), end: at(7))
        precondition(replay(log, [workout])?.issues[id] == [.workout])
        let shortened = entry(-2, 5, id: id, number: 2)
        let corrected = replay(log + [shortened], [workout])!
        precondition(corrected.issues.isEmpty && corrected.cycles.first?.night.wake == at(5))
        precondition(corrected.cycles.first?.inBed == 7 * 3600)

        let first = entry(-2, 1)
        let second = entry(2, 6)
        let split = replay([first, second])!
        precondition(split.cycles.isEmpty && split.issues[first.rest.id] == [.possibleSplit(second.rest.id)])
        let join = Revision(rest: first.rest, number: 2, decision: .join(to: second.rest.id, revision: 1))
        let joined = replay([first, second, join], [DateInterval(start: at(1), end: at(2))])!
        precondition(joined.cycles.count == 1 && joined.cycles[0].main == second.rest)
        precondition(joined.cycles[0].earlier == [first.rest] && joined.cycles[0].inBed == 7 * 3600)
        precondition(replay([join, second], [DateInterval(start: at(0), end: at(1))])?.cycles.isEmpty == true)
        let reedited = entry(2, 7, id: second.rest.id, number: 2)
        let stale = replay([join, second, reedited])!
        precondition(stale.issues[first.rest.id] == [.staleJoin] && stale.cycles.isEmpty)
        let joinedWake = entry(0, 8)
        let cross = entry(-6, -5, decision: .join(to: joinedWake.rest.id, revision: 1))
        let intervening = entry(-4, -1)
        let conflictAcrossDays = replay([cross, intervening, joinedWake])!
        precondition(conflictAcrossDays.issues[cross.rest.id] == [.staleJoin])
        precondition(conflictAcrossDays.cycles.map(\.main) == [intervening.rest])
        let part = entry(-4, -1, decision: .join(to: joinedWake.rest.id, revision: 1))
        precondition(replay([cross, part, joinedWake])?.cycles.first?.earlier == [cross.rest, part.rest])

        // At this instant it is already March 11 in Tokyo, still March 10 in California.
        let travel = entry(10, 14, zone: "Asia/Tokyo")
        precondition(replay([travel, main])?.cycles.count == 2)
        precondition(replay([travel, shift])?.cycles.isEmpty == true)
        let relabeled = entry(10, 14, .nap, id: travel.rest.id, number: 2, zone: "Asia/Tokyo")
        let reviewed = replay([shift, relabeled, travel])!
        precondition(reviewed.cycles.map(\.main) == [shift.rest] && reviewed.naps == [relabeled.rest])

        midnight = calendar.date(from: DateComponents(year: 2024, month: 11, day: 3))!
        let repeatedHour = entry(1, 2, .nap)
        precondition(calendar.component(.hour, from: at(1)) == calendar.component(.hour, from: at(2)))
        precondition(replay([repeatedHour])?.naps.first?.interval.duration == 3600)
        let final = entry(0, 8)
        let evening = entry(-4, -1, decision: .join(to: final.rest.id, revision: 1))
        let overnight = replay([evening, final])!
        precondition(overnight == replay([final, evening, evening]))
        precondition(overnight.cycles.map(\.main) == [final.rest] && overnight.cycles[0].inBed == 11 * 3600)
    }
}
