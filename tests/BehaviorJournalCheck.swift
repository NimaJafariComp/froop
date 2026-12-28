import Foundation

@main
struct BehaviorJournalCheck {
    @MainActor
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = RunLog(folder: folder)
        let blank = try log.journal()
        precondition(blank == BehaviorJournal() && blank.loggedDays.isEmpty && blank.questions.count == 3)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var utc = local
        utc.timeZone = .gmt
        let march = DateComponents(year: 2025, month: 3, day: 9)
        let early = local.date(from: march)!
        let late = early.addingTimeInterval(22 * 3600) // 23:00 after spring DST
        let next = late.addingTimeInterval(3600)
        var journal = blank
        let binary = journal.questions[0], optional = journal.questions[1]
        try journal.set(.init(yes: false), for: binary, on: late, calendar: local)
        precondition(journal.answer(for: binary, on: early, calendar: local)?.yes == false)
        precondition(journal.answer(for: binary, on: next, calendar: local) == nil)
        precondition(journal.answer(for: binary, on: late, calendar: utc) == nil)
        precondition(journal.answer(for: binary, on: utc.date(from: march)!, calendar: utc)?.yes == false)
        try journal.set(.init(yes: true), for: optional, on: next, calendar: local)
        precondition(journal.loggedDays.count == 2 && journal.loggedDays[0] > journal.loggedDays[1])
        for invalid in ["", " \n", "a\nb", String(repeating: "a", count: 101)] {
            try rejects(.invalid) { try journal.define(prompt: invalid, unit: nil, requiresAmount: false) }
        }
        try rejects(.invalid) { try journal.define(prompt: "Amount?", unit: " ", requiresAmount: true) }
        try rejects(.invalid) { try journal.set(.init(yes: true, amount: 1), for: binary, on: late) }
        try rejects(.invalid) { try journal.set(.init(yes: false, amount: 1), for: optional, on: late) }
        try rejects(.future) { try journal.set(.init(yes: true), for: binary, on: .now.addingTimeInterval(172800)) }
        let first = try journal.define(prompt: "  Test? ", unit: " min ", requiresAmount: true)
        precondition(first.prompt == "Test?" && first.unit == "min")
        try rejects(.duplicate) { try journal.define(prompt: "test?", unit: nil, requiresAmount: false) }
        for value: Double? in [nil, 0, -1, .infinity, .nan, 1_000_001] {
            try rejects(.invalid) { try journal.set(.init(yes: true, amount: value), for: first, on: early) }
        }
        try journal.set(.init(yes: true, amount: 30.5), for: first, on: early, calendar: local)
        let second = try journal.define(prompt: "Updated?", unit: "hours", requiresAmount: false, replacing: first)
        precondition(second.id == first.id && second.revision == 2 && journal.questions.last == second)
        try rejects(.duplicate) { try journal.define(prompt: " Test? ", unit: "h", requiresAmount: false) }
        try rejects(.stale) { try journal.set(.init(yes: true), for: second, on: early, calendar: local) }
        try rejects(.stale) { try journal.archive(first) }
        try journal.set(.init(yes: false), for: second, on: next, calendar: local)
        try log.saveJournal(journal, replacing: blank)
        try rejects(.stale) { try log.saveJournal(blank, replacing: blank) }
        var reopened = try RunLog(folder: folder).journal()
        precondition(reopened == journal && reopened.questions(on: late, calendar: local).last == first)
        precondition(reopened.answer(for: first, on: late, calendar: local)?.amount == 30.5)
        try reopened.archive(second)
        try rejects(.duplicate) { try reopened.define(prompt: "UPDATED?", unit: "", requiresAmount: false) }
        try rejects(.duplicate) {
            try reopened.define(prompt: first.prompt, unit: nil, requiresAmount: false, replacing: binary)
        }
        precondition(!reopened.questions.contains(second) && reopened.questions(on: next, calendar: local).last == second)
        try reopened.set(.init(yes: false), for: first, on: early, calendar: local)
        precondition(reopened.answer(for: first, on: early, calendar: local)?.amount == nil)
        try reopened.set(nil, for: first, on: late, calendar: local)
        try reopened.set(nil, for: binary, on: late, calendar: local)
        try log.saveJournal(reopened, replacing: journal)
        precondition((try? log.journal()) == reopened && reopened.loggedDays.count == 1)
        precondition(!reopened.questions(on: early, calendar: local).contains(first))

        let file = folder.appending(path: "behavior-journal-v1.json")
        let saved = try String(contentsOf: file, encoding: .utf8)
        let future = saved.replacingOccurrences(of: "\"20250310\"", with: "\"29990101\"")
        let edited = try JSONDecoder().decode(BehaviorJournal.self, from: Data(future.utf8))
        try rejects(.future) { try log.saveJournal(edited, replacing: reopened) }
        precondition((try? log.journal()) == reopened)
        let invalidDate = saved.replacingOccurrences(of: "\"20250310\"", with: "\"20250230\"")
        let duplicate = saved.replacingOccurrences(of: second.prompt, with: binary.prompt)
        precondition(invalidDate != saved && duplicate != saved)
        for bad in ["{", "{\"habits\":[]}", invalidDate, duplicate] {
            let data = Data(bad.utf8)
            try data.write(to: file)
            try rejects(.invalid) { try log.saveJournal(blank, replacing: reopened) }
            precondition((try? Data(contentsOf: file)) == data)
        }
        print("Journal checks passed for civil days, answers, amounts, revisions, archiving and storage")
    }

    private static func rejects(_ expected: BehaviorJournal.Failure, _ action: () throws -> Void) throws {
        do {
            try action()
            preconditionFailure("Unexpected journal mutation")
        } catch let failure as BehaviorJournal.Failure {
            precondition(failure == expected)
        }
    }
}
