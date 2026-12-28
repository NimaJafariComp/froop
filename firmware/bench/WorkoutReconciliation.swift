import Foundation

/// B238 · F19. One wearer's activity context, without sensor samples or effort estimates.
struct WorkoutReconciliation: Equatable {
    enum Partner { case health, zwift }
    enum Source: Hashable { case manual, detected, imported(Partner) }
    struct ID: Hashable {
        let source: Source
        let key: String
    }
    struct Revision: Hashable {
        let id: ID
        let number: Int
        let interval: DateInterval
        let sport: WorkoutSport
    }
    struct Session: Equatable {
        let primary: Revision
        let members: Set<Revision>
        let interval: DateInterval

        fileprivate static func single(_ record: Revision) -> Self {
            Self(primary: record, members: [record], interval: record.interval)
        }
    }

    let history: [ID: [Revision]]
    private(set) var sessions: [ID: Session]
    let seconds: TimeInterval

    init?(_ records: [Revision], asOf: Date, authorized: Set<Partner>) {
        guard asOf > .distantPast, asOf < .distantFuture else { return nil }
        var history = [ID: [Revision]]()
        for (id, versions) in Dictionary(grouping: records, by: \.id) {
            if case .imported(let partner) = id.source, !authorized.contains(partner) { continue }
            let edits = Set(versions).sorted { $0.number < $1.number }
            guard !id.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  Set(edits.map(\.number)).count == edits.count,
                  edits.allSatisfy({ $0.number >= 0 && $0.interval.start > .distantPast
                      && $0.interval.duration > 0 && $0.interval.end <= asOf }) else { return nil }
            history[id] = edits
        }
        self.history = history
        sessions = history.mapValues { .single($0.last!) }

        // Review only changes grouping. Credit the union of the current half-open ranges once.
        var end = Date.distantPast
        var total: TimeInterval = 0
        for range in sessions.values.map(\.interval).sorted(by: { $0.start < $1.start }) {
            total += max(0, range.end.timeIntervalSince(max(end, range.start)))
            end = max(end, range.end)
        }
        seconds = total
    }

    var overlaps: [ID: Set<ID>] {
        let ordered = sessions.values.sorted { $0.interval.start < $1.interval.start }
        var matches = [ID: Set<ID>]()
        for (index, item) in ordered.enumerated() {
            for next in ordered[(index + 1)...] {
                guard next.interval.start < item.interval.end else { break }
                matches[item.primary.id, default: []].insert(next.primary.id)
                matches[next.primary.id, default: []].insert(item.primary.id)
            }
        }
        return matches
    }

    // The reviewer supplies the exact revisions and chooses the retained identity.
    mutating func merge(primary: Revision, others: Set<Revision>) -> Bool {
        let members = others.union([primary])
        guard !others.isEmpty, !others.contains(primary),
              members.allSatisfy({ sessions[$0.id] == .single($0) }),
              !(primary.id.source == .imported(.health) && others.contains { $0.id.source == .imported(.zwift) })
        else { return false }
        let ranges = members.map(\.interval).sorted { $0.start < $1.start }
        var interval = ranges[0]
        for range in ranges.dropFirst() {
            guard range.start < interval.end else { return false }
            interval.end = max(interval.end, range.end)
        }
        for record in others { sessions[record.id] = nil }
        sessions[primary.id] = Session(primary: primary, members: members, interval: interval)
        return true
    }

    mutating func separate(_ merged: Session) -> Bool {
        guard merged.members.count > 1, sessions[merged.primary.id] == merged else { return false }
        for record in merged.members { sessions[record.id] = .single(record) }
        return true
    }
}
