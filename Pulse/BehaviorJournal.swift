import Foundation

/// Self-reported habits. An unanswered question has no entry for that civil day.
struct BehaviorJournal: Codable, Equatable, Sendable {
    enum Failure: Error, Equatable { case invalid, duplicate, stale, future }

    struct Answer: Codable, Equatable, Sendable {
        let yes: Bool
        let amount: Double?

        init(yes: Bool, amount: Double? = nil) {
            self.yes = yes
            self.amount = amount
        }
    }

    struct Question: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let prompt: String
        let unit: String?
        let requiresAmount: Bool
        let revision: Int

        fileprivate var valid: Bool {
            func clean(_ text: String, limit: Int) -> Bool {
                (1...limit).contains(text.count) && text.utf8.count <= 8 * limit &&
                text == text.trimmingCharacters(in: .whitespacesAndNewlines) &&
                text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            }
            return clean(prompt, limit: 100) && (unit.map { clean($0, limit: 20) } ?? !requiresAmount)
        }

        fileprivate func accepts(_ answer: Answer) -> Bool {
            guard answer.yes, unit != nil else { return answer.amount == nil }
            guard let value = answer.amount else { return !requiresAmount }
            return value > 0 && value <= 1_000_000
        }
    }

    private struct Response: Codable, Equatable, Sendable {
        let revision: Int
        let answer: Answer
    }

    private struct Habit: Codable, Equatable, Sendable {
        var versions: [Question]
        var archived = false
        var days: [Int: Response] = [:]

        var active: Question? { archived ? nil : versions.last }
        func question(on day: Int) -> Question? {
            guard let response = days[day] else { return active }
            return versions.first { $0.revision == response.revision }
        }
    }

    private var habits: [Habit]

    init() {
        // Stable starter identities let two reads of an absent file compare equal.
        func starter(_ key: UInt8, _ prompt: String, _ unit: String? = nil) -> Habit {
            let id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, key))
            return Habit(versions: [Question(id: id, prompt: prompt, unit: unit, requiresAmount: false, revision: 1)])
        }
        habits = [starter(1, "Did you read before bed?"), starter(2, "Did you have caffeine?", "servings"),
                  starter(3, "Did you practice mindfulness?", "min")]
    }

    var questions: [Question] { habits.compactMap(\.active) }

    // Store Gregorian YYYYMMDD in the selected local zone, never a midnight instant.
    private static func day(_ date: Date, _ calendar: Calendar) -> Int {
        guard date > .distantPast, date < .distantFuture else { return 0 }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        return local.component(.year, from: date) * 10_000 + local.component(.month, from: date) * 100
            + local.component(.day, from: date)
    }

    private static func date(_ day: Int, zone: TimeZone) -> Date? {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        guard (10101...99991231).contains(day),
              let date = local.date(from: DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100)),
              Self.day(date, local) == day else { return nil }
        return local.startOfDay(for: date)
    }

    var loggedDays: [Date] {
        Set(habits.flatMap { $0.days.keys }).sorted(by: >).compactMap { Self.date($0, zone: .current) }
    }

    func questions(on date: Date, calendar: Calendar = .current) -> [Question] {
        let day = Self.day(date, calendar)
        return habits.compactMap { $0.question(on: day) }
    }

    func answer(for question: Question, on date: Date, calendar: Calendar = .current) -> Answer? {
        let day = Self.day(date, calendar)
        return habits.first { $0.question(on: day) == question }?.days[day]?.answer
    }

    mutating func set(_ answer: Answer?, for question: Question, on date: Date,
                      calendar: Calendar = .current) throws {
        let day = Self.day(date, calendar)
        guard day > 0 else { throw Failure.invalid }
        guard day <= Self.day(.now, calendar) else { throw Failure.future }
        guard let index = habits.firstIndex(where: { $0.question(on: day) == question }) else { throw Failure.stale }
        if let answer, !question.accepts(answer) { throw Failure.invalid }
        habits[index].days[day] = answer.map { Response(revision: question.revision, answer: $0) }
    }

    @discardableResult
    mutating func define(prompt: String, unit: String?, requiresAmount: Bool,
                         replacing previous: Question? = nil) throws -> Question {
        let name = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = unit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let index = previous.flatMap { old in habits.firstIndex { $0.active == old } }
        guard previous == nil || index != nil else { throw Failure.stale }
        let item = Question(id: previous?.id ?? UUID(), prompt: name, unit: label.isEmpty ? nil : label,
                            requiresAmount: requiresAmount, revision: (index.map { habits[$0].versions.count } ?? 0) + 1)
        guard item.valid else { throw Failure.invalid }
        // A day can still show archived or superseded prompts beside today's active ones.
        guard !habits.contains(where: { habit in
            habit.versions.contains { $0.id != item.id && $0.prompt.lowercased() == name.lowercased() }
        }) else { throw Failure.duplicate }
        if let index { habits[index].versions.append(item) }
        else { habits.append(Habit(versions: [item])) }
        return item
    }

    mutating func archive(_ question: Question) throws {
        guard let index = habits.firstIndex(where: { $0.active == question }) else { throw Failure.stale }
        habits[index].archived = true
    }

    fileprivate func validate(replacing original: BehaviorJournal? = nil) throws {
        let today = Self.day(.now, .current)
        guard !habits.isEmpty, habits.count >= (original?.habits.count ?? 0) else { throw Failure.invalid }
        var ids = Set<UUID>()
        var prompts: [String: UUID] = [:]
        for (index, habit) in habits.enumerated() {
            guard let first = habit.versions.first, ids.insert(first.id).inserted else { throw Failure.invalid }
            if let original {
                // Travel may make a saved day appear future. Keep it readable but immutable.
                let prior = index < original.habits.count ? original.habits[index] : Habit(versions: [])
                guard habit.versions.starts(with: prior.versions), !prior.archived || habit.archived else {
                    throw Failure.stale
                }
                guard habit.days.filter({ $0.key > today }) == prior.days.filter({ $0.key > today }) else {
                    throw Failure.future
                }
            }
            for (i, version) in habit.versions.enumerated() {
                guard version.id == first.id, version.revision == i + 1, version.valid else { throw Failure.invalid }
                if let other = prompts.updateValue(version.id, forKey: version.prompt.lowercased()),
                   other != version.id { throw Failure.invalid }
            }
            for (day, response) in habit.days {
                guard Self.date(day, zone: .gmt) != nil, let question = habit.question(on: day),
                      question.accepts(response.answer) else { throw Failure.invalid }
            }
        }
    }
}

extension RunLog {
    private var journalFile: URL { folder.appending(path: "behavior-journal-v1.json") }

    func journal() throws -> BehaviorJournal {
        do {
            let result = try JSONDecoder().decode(BehaviorJournal.self, from: Data(contentsOf: journalFile))
            try result.validate()
            return result
        } catch CocoaError.fileReadNoSuchFile {
            return BehaviorJournal()
        } catch is DecodingError {
            throw BehaviorJournal.Failure.invalid
        }
    }

    @MainActor
    func saveJournal(_ journal: BehaviorJournal, replacing original: BehaviorJournal) throws {
        guard try self.journal() == original else { throw BehaviorJournal.Failure.stale }
        try journal.validate(replacing: original)
        try store(journal, at: journalFile)
    }
}
