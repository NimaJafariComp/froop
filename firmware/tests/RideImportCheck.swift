import Foundation

enum RideImportCheck {
    static func check() {
        typealias Log = WorkoutReconciliation
        let scope = UUID(), account = UUID(), other = UUID()
        func at(_ s: Double) -> Date { Date(timeIntervalSinceReferenceDate: s) }
        let ride = DateInterval(start: at(10), end: at(20))
        let peloton = RideImport.ID(provider: .peloton, account: account, workout: "A")
        let zwift = RideImport.ID(provider: .zwift, account: account, workout: "A")
        let item = RideImport.Activity(id: peloton, scope: scope, revision: 0, interval: ride,
                                       sport: .cycling, originalType: "Spin", name: "Intervals",
                                       classID: "Class", instructor: "Coach", power: .watts(215.5), cadence: .rpm(80))
        var feed = RideImport(scope: scope)
        func receive(_ row: RideImport.Activity, key: UUID = account, now: Double = 40,
                     revoked: Date? = nil, issued: Double = 5, scopeName: String = "workouts.read",
                     evidence: CalibrationTimeline.Evidence = .available) -> Bool {
            let grant = ServiceGrant(provider: row.id.provider.rawValue, access: .free, scopes: [scopeName],
                                     issued: at(issued), expires: at(50), revoked: revoked)
            return feed.receive(row, account: key, received: at(30), asOf: at(now), grant: grant, evidence: evidence)
        }
        precondition(!receive(item, key: other) && !receive(item, issued: 11))
        precondition(!receive(item, now: 50) && !receive(item, now: 29))
        precondition(!receive(item, scopeName: "workouts.write") && !receive(item, evidence: .pending))
        precondition(feed.activities.isEmpty && receive(item) && receive(item))
        var edited = item
        edited.power = nil
        precondition(!receive(edited))
        edited.revision += 1
        precondition(!receive(edited, revoked: at(40)) && feed.activities[peloton] == item)
        precondition(receive(edited) && !receive(item) && feed.activities == [peloton: edited])
        var invalid = edited
        invalid.revision += 1
        for value in [-1.0, .nan, .infinity] {
            invalid.cadence = .rpm(value)
            precondition(!receive(invalid))
        }
        invalid.cadence = .watts(80)
        precondition(!receive(invalid))
        invalid.cadence = nil
        invalid.power = .rpm(120)
        precondition(!receive(invalid))
        invalid.power = nil
        invalid.classID = " "
        precondition(!receive(invalid))
        invalid.classID = item.classID
        invalid.interval = DateInterval(start: at(10), end: at(31))
        precondition(!receive(invalid))

        let manual = Log.Revision(id: .init(source: .manual, key: "manual"), number: 1,
                                  interval: ride, sport: .cycling)
        let partial = Log.Revision(id: .init(source: .detected, key: "detected"), number: 0,
                                   interval: DateInterval(start: at(12), end: at(21)), sport: .cycling)
        let health = Log.Revision(id: .init(source: .imported(.health), key: "copy"), number: 0,
                                  interval: ride, sport: .cycling)
        func log(_ rows: [Log.Revision]) -> (scope: UUID, workouts: Log) {
            (scope, Log(rows, asOf: at(40), authorized: [.health])!)
        }
        let local = log([manual])
        precondition(feed.match(peloton, in: (other, local.workouts), selectedScope: scope) == nil)
        precondition(feed.match(peloton, in: local, selectedScope: other) == nil)
        precondition(feed.match(peloton, in: local, selectedScope: scope) == .keepLocal(manual, nil))
        precondition(feed.match(peloton, in: log([partial]), selectedScope: scope) == .review)
        precondition(feed.match(peloton, in: log([manual, partial]), selectedScope: scope) == .review)
        var effort = RunEffort(zones: nil)
        effort.receive(bpm: 100, elapsed: 0, startsSegment: true)
        effort.receive(bpm: 120, elapsed: 1, startsSegment: false)
        let run = RunRecord(start: at(10), end: at(20), seconds: 10, source: .recording,
                            effort: effort, recordingIDs: [1]).labeled(.cycling)
        precondition(feed.match(peloton, in: local, selectedScope: scope, mg: (other, run)) == .keepLocal(manual, nil))
        precondition(feed.match(peloton, in: local, selectedScope: scope, mg: (scope, run)) == .keepLocal(manual, effort))
        precondition(local.workouts.seconds == 10 && local.workouts.sessions.count == 1)

        var z = RideImport.Activity(id: zwift, scope: scope, revision: 0, interval: ride, sport: .cycling,
                                    originalType: "Ride", name: "Climb")
        precondition(receive(z) && feed.activities.count == 2)
        precondition(feed.match(zwift, in: local, selectedScope: scope) == .review)
        feed = RideImport(scope: scope)
        precondition(receive(z) && feed.activities[zwift]?.power == nil)
        precondition(feed.match(zwift, in: log([health]), selectedScope: scope) == .preferZwift(health.id))
        z.revision += 1
        z.sport = .run
        z.originalType = "Run"
        z.interval = DateInterval(start: at(20), end: at(30))
        z.power = .watts(80)
        precondition(!receive(z))
        z.power = nil
        precondition(receive(z) && !receive(z, revoked: at(31)))
        precondition(feed.match(zwift, in: local, selectedScope: scope) == .contextOnly)
        precondition(feed.activities == [zwift: z])
    }
}
