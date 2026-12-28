import Foundation

struct HomeLayout: Codable, Equatable {
    enum Section: String, CaseIterable, Codable {
        case heartRate, shortcuts, summary, vitals, stress, activity, myDay, insights, balance, streak
    }

    struct Card: Codable, Equatable, Identifiable {
        let id: Section
        var shown = true
    }

    var hideMetrics = false
    var displayName: String?
    var weeklyWorkoutDays: Int?
    var cards = Section.allCases.map { Card(id: $0) }

    var visible: [Section] {
        cards.filter { $0.shown && (!hideMetrics || $0.id == .shortcuts) }.map(\.id)
    }

    private var valid: Bool {
        (weeklyWorkoutDays.map { (1...7).contains($0) } ?? true) &&
        (displayName?.count ?? 0) <= 30 && cards.count == Section.allCases.count &&
        Set(cards.map(\.id)) == Set(Section.allCases)
    }

    static func read(from log: RunLog) throws -> Self {
        let file = log.folder.appending(path: "home-v2.json")
        let layout: Self
        do {
            layout = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            let data: Data
            do { data = try Data(contentsOf: log.folder.appending(path: "home-v1.json")) }
            catch CocoaError.fileReadNoSuchFile { return Self() }
            var previous = try JSONDecoder().decode(Self.self, from: data)
            // Only a complete v1 layout can inherit the newly adjustable cards.
            previous.cards.insert(contentsOf: [Card(id: .summary), Card(id: .stress), Card(id: .vitals),
                                               Card(id: .activity), Card(id: .insights), Card(id: .balance)], at: 0)
            layout = previous
        }
        guard layout.valid else { throw RunLog.Failure.invalid }
        return layout
    }

    func save(in log: RunLog) throws {
        guard valid else { throw RunLog.Failure.invalid }
        try log.store(self, at: log.folder.appending(path: "home-v2.json"))
    }
}
