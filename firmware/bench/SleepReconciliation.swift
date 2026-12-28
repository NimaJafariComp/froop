import Foundation

/// B232 · F36. Replay one person's immutable sleep edits against the current workout boundaries.
struct SleepReconciliation: Equatable {
    struct Revision: Equatable {
        enum Decision: Equatable {
            case proposed, confirmed, dismissed
            case join(to: UUID, revision: Int)
        }

        let rest: RestWindow
        let number: Int
        let decision: Decision
    }

    enum Issue: Hashable {
        case unconfirmed, workout, overlap(UUID), possibleSplit(UUID), staleJoin
    }

    struct Cycle: Equatable {
        let main: RestWindow
        let earlier: [RestWindow]

        // Keep split windows separate. Gaps are neither observed sleep nor known wake.
        var inBed: TimeInterval { earlier.reduce(main.interval.duration) { $0 + $1.interval.duration } }

        // A confirmed boundary does not qualify sleep, stages or recovery.
        var night: CalibrationTimeline.Night {
            .init(id: main.id.uuidString, wake: main.end, kind: .accuracyPending, timeInBed: inBed)
        }
    }

    let latest: [UUID: Revision]
    let issues: [UUID: Set<Issue>]
    let cycles: [Cycle]
    let naps: [RestWindow]

    init?(_ history: [Revision], workouts: [DateInterval], asOf: Date) {
        guard asOf > .distantPast, asOf < .distantFuture,
              workouts.allSatisfy({ $0.start > .distantPast && $0.duration > 0 && $0.end <= asOf })
        else { return nil }

        var latest = [UUID: Revision]()
        for (id, records) in Dictionary(grouping: history, by: \.rest.id) {
            var versions = [Int: Revision]()
            for record in records {
                guard record.number >= 0, record.decision != .proposed || record.number == 0,
                      record.rest.endDay != nil, record.rest.end <= asOf,
                      versions[record.number] == nil || versions[record.number] == record else { return nil }
                versions[record.number] = record
            }
            latest[id] = records.max { $0.number < $1.number }
        }
        self.latest = latest
        let active = latest.values.filter { $0.decision != .dismissed }.sorted { $0.rest.start < $1.rest.start }
        var issues = [UUID: Set<Issue>]()
        var earlier = [UUID: [RestWindow]]()
        var mains = [DateComponents: [RestWindow]]()
        for (index, record) in active.enumerated() {
            let rest = record.rest
            if workouts.contains(where: { $0.start < rest.end && rest.start < $0.end }) {
                issues[rest.id, default: []].insert(.workout)
            }
            for next in active[(index + 1)...] {
                guard next.rest.start < rest.end else { break }
                issues[rest.id, default: []].insert(.overlap(next.rest.id))
                issues[next.rest.id, default: []].insert(.overlap(rest.id))
            }

            switch record.decision {
            case .proposed:
                issues[rest.id, default: []].insert(.unconfirmed)
            case .confirmed:
                if rest.kind == .main { mains[rest.endDay!, default: []].append(rest) }
            case .join(let id, let number):
                // Pin the final wake to the reviewed revision, including across midnight.
                guard let target = latest[id], target.decision == .confirmed, target.number == number,
                      rest.kind == .main, target.rest.kind == .main, rest.end <= target.rest.start,
                      target.rest.end.timeIntervalSince(rest.start) <= 26 * 3600,
                      !active.contains(where: { intervening in
                          let part = intervening.rest
                          guard part.kind == .main, part.start >= rest.end, part.end <= target.rest.start
                          else { return false }
                          return intervening.decision != .join(to: id, revision: number)
                      }) else {
                    issues[rest.id, default: []].insert(.staleJoin)
                    issues[id, default: []].insert(.staleJoin)
                    continue
                }
                earlier[id, default: []].append(rest)
            case .dismissed: break
            }
        }
        for group in mains.values where group.count > 1 {
            for rest in group {
                for other in group where rest.end <= other.start || other.end <= rest.start {
                    issues[rest.id, default: []].insert(.possibleSplit(other.id))
                }
            }
        }
        self.issues = issues
        let accepted = active.filter { $0.decision == .confirmed && issues[$0.rest.id] == nil }.map(\.rest)
        naps = accepted.filter { $0.kind == .nap }
        cycles = accepted.compactMap { main in
            let parts = earlier[main.id] ?? []
            guard main.kind == .main, parts.allSatisfy({ issues[$0.id] == nil }) else { return nil }
            return Cycle(main: main, earlier: parts)
        }
    }
}
