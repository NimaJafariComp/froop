import Foundation

enum NutritionLogCheck {
    static func check() {
        typealias Log = NutritionLog
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let start = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        let next = calendar.date(byAdding: .day, value: 1, to: start)!
        let now = next.addingTimeInterval(3600)
        func grant(_ source: String, revoked: Date? = nil) -> ServiceGrant {
            ServiceGrant(provider: source, access: .free, scopes: ["energy", "protein", "fat"],
                         issued: start, expires: now.addingTimeInterval(1), revoked: revoked)
        }
        let grants = ["a": grant("a"), "b": grant("b")]
        let key = UUID()
        let meal = Log.Entry(occurred: next.addingTimeInterval(-1), zone: calendar.timeZone, servings: 1.5,
                             perServing: [.energy: .kJ(418.4), .protein: .mg(2000), .fat: .grams(0), .sodium: .mg(600)])
        let a = Log.Revision(id: .init(source: "a", record: key), number: 0, received: next, entry: meal)
        let b = Log.Revision(id: .init(source: "b", record: key), number: 1, received: now,
                             entry: .init(occurred: start, zone: calendar.timeZone, servings: 0.5,
                                          perServing: [.energy: .kcal(60)]))
        var journal = JournalReview(journal: BehaviorJournal())
        let question = journal.journal.questions[0]
        try! journal.set(.declined, for: question, on: start, calendar: calendar)
        func read(_ rows: [Log.Revision], on date: Date = start, using permissions: [String: ServiceGrant] = grants,
                  evidence: CalibrationTimeline.Evidence = .available) -> Log? {
            Log(rows, on: date, calendar: calendar, asOf: now, grants: permissions,
                evidence: evidence, habit: (journal, question))
        }

        var retry = a
        retry.received = now
        let result = read([a, retry, b, a])!
        precondition(result.progress.canShowResult && result.progress.basis == .external)
        precondition(result.entries.count == 2 && result.entries[a.id]?.servings == 1.5)
        precondition(abs(result.reported[.energy]! - 180) < 1e-9 && result.reported[.protein] == 3)
        precondition(result.reported[.fat] == 0 && result.reported[.carbohydrates] == nil)
        precondition(result.reported[.sodium] == nil && result.entries[a.id]?.perServing[.sodium] == nil)
        precondition(result.missingEntries(for: .protein) == 1 && result.missingEntries(for: .energy) == 0)
        precondition(result.habit == .declined)
        let missing = read([a, b], on: next)!
        precondition(missing.reported.isEmpty && missing.progress.action == .complete(.acceptedSample))
        precondition(missing.habit == .missing)

        var correction = a
        correction.number = 1
        correction.entry?.zone = TimeZone(secondsFromGMT: 0)!
        correction.entry?.servings = 2
        correction.entry?.perServing = [.protein: .grams(7)]
        precondition(read([correction, a, b])?.reported == [.energy: 30])
        precondition(read([a, correction], on: next)?.reported == [.protein: 14])
        var removed = correction
        removed.entry = nil
        precondition(read([removed, correction]) == nil)
        removed.number = 2
        precondition(read([removed, correction, a], on: next)?.reported.isEmpty == true)
        removed.received = now.addingTimeInterval(1)
        precondition(read([removed, correction], on: next)?.reported == [.protein: 14])

        let expired = ServiceGrant(provider: "a", access: .free, scopes: ["energy"], issued: start, expires: now, revoked: nil)
        for permissions in [[:], ["a": grant("b")], ["a": grant("a", revoked: now)], ["a": expired]] {
            let denied = read([a], using: permissions)!
            precondition(denied.progress.action == .complete(.partnerApproval))
            precondition(denied.entries.isEmpty && denied.reported.isEmpty && denied.habit == .declined)
        }
        precondition(read([a, b], using: ["b": grant("b")])?.reported == [.energy: 30])
        precondition(read([a], evidence: .unverified)?.reported.isEmpty == true)
        precondition(read([a], evidence: .syncing)?.entries.isEmpty == true)
        let newGrant = ServiceGrant(provider: "a", access: .free, scopes: ["protein"], issued: now,
                                    expires: now.addingTimeInterval(1), revoked: nil)
        precondition(read([a], using: ["a": newGrant])?.reported.isEmpty == true)
        precondition(read([retry], using: ["a": newGrant])?.reported == [.protein: 3])
        removed.received = next
        precondition(read([removed, retry], using: ["a": newGrant])?.reported.isEmpty == true)
        precondition(read([retry, correction], using: ["a": newGrant])?.reported.isEmpty == true)
        removed.number = retry.number
        precondition(read([removed, retry], using: ["a": newGrant]) == nil)
        var invalid = a
        invalid.received = start
        precondition(read([invalid]) == nil)
        invalid = a
        invalid.entry?.servings = 3
        precondition(read([a, invalid]) == nil)
        invalid.entry?.perServing = [.sodium: .mg(600)]
        precondition(read([invalid])?.progress.action == .complete(.acceptedSample))
        for quantity in [Log.Quantity.grams(1), .kcal(-1), .kcal(.nan), .kcal(.greatestFiniteMagnitude)] {
            invalid.entry?.perServing = [.energy: quantity]
            precondition(read([invalid]) == nil)
        }
        invalid = a
        for count in [0, -1, Double.infinity] {
            invalid.entry?.servings = count
            precondition(read([invalid]) == nil)
        }
    }
}
