import Foundation

// F64. Match BehaviorJournal's civil dates without storing a midnight instant.
private func journalDay(_ date: Date, _ calendar: Calendar) -> DateComponents {
    var local = Calendar(identifier: .gregorian)
    local.timeZone = calendar.timeZone
    return local.dateComponents([.year, .month, .day], from: date)
}

struct JournalReview: Codable {
    enum Response: Equatable { case missing, declined, no, yes(amount: Double?) }
    private struct Decline: Codable, Equatable {
        let day: DateComponents
        let question: BehaviorJournal.Question
    }

    private(set) var journal: BehaviorJournal
    private var declines = [Decline]()

    init(journal: BehaviorJournal) { self.journal = journal }

    func response(for question: BehaviorJournal.Question, on date: Date, calendar: Calendar) -> Response {
        if let answer = journal.answer(for: question, on: date, calendar: calendar) {
            return answer.yes ? .yes(amount: answer.amount) : .no
        }
        let key = Decline(day: journalDay(date, calendar), question: question)
        return declines.contains(key) ? .declined : .missing
    }

    mutating func set(_ response: Response, for question: BehaviorJournal.Question,
                      on date: Date, calendar: Calendar) throws {
        let answer: BehaviorJournal.Answer? = switch response {
        case .missing, .declined: nil
        case .no: .init(yes: false)
        case .yes(let amount): .init(yes: true, amount: amount)
        }
        // Validate the date, version and quantity before changing any decline.
        try journal.set(answer, for: question, on: date, calendar: calendar)
        let day = journalDay(date, calendar)
        declines.removeAll { $0.day == day && $0.question.id == question.id }
        if response == .declined { declines.append(Decline(day: day, question: question)) }
    }
}

// Manual answers are independent of this optional post-sleep prompt.
struct JournalPrompt: Codable {
    private var shownDays = Set<DateComponents>()
    private var shownNights = Set<String>()

    mutating func takeYesterday(asOf now: Date, calendar: Calendar, nights: [CalibrationTimeline.Night],
                                verifiedProcessed: CalibrationTimeline.Night?) -> Date? {
        guard let night = verifiedProcessed, night.kind == .sleep || night.kind == .recovery,
              !night.id.isEmpty, night.wake <= now, calendar.isDate(night.wake, inSameDayAs: now),
              nights.contains(night), !shownNights.contains(night.id) else { return nil }
        let timeline = CalibrationTimeline(asOf: now, calendar: calendar, nights: nights)
        for feature in [CalibrationTimeline.Feature.sleepDetection, .journal] {
            switch timeline.credit(on: now, for: feature) {
            case .sleep, .recovery: break
            default: return nil
            }
        }
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              shownDays.insert(journalDay(yesterday, calendar)).inserted else { return nil }
        shownNights.insert(night.id)
        return yesterday
    }
}

// F65. Only a reviewed local transcript reaches this parser. Never open the microphone.
struct JournalProposal {
    let question: BehaviorJournal.Question
    let day: Date
    let calendar: Calendar
    let previous: BehaviorJournal.Answer?
    let proposed: BehaviorJournal.Answer

    init?(text: String, fromSpeech: Bool, speechConsent: Bool, question: BehaviorJournal.Question,
          day: Date, calendar: Calendar, journal: BehaviorJournal) {
        guard (!fromSpeech || speechConsent), calendar.startOfDay(for: day) <= Date.now,
              journal.questions(on: day, calendar: calendar).contains(question) else { return nil }
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let answer: BehaviorJournal.Answer
        switch words {
        case ["no"], ["i", "did", "not"]: answer = .init(yes: false)
        case ["yes"], ["i", "did"]: answer = .init(yes: true)
        default:
            guard let unit = question.unit?.lowercased(), !words.isEmpty else { return nil }
            let quantity = words.starts(with: ["i", "had"]) ? words.dropFirst(2) : words[...]
            guard quantity.count >= 2, quantity.dropFirst().joined(separator: " ") == unit,
                  let raw = quantity.first, raw.allSatisfy({ $0.isNumber || $0 == "." }),
                  let amount = Double(raw) else { return nil }
            answer = .init(yes: true, amount: amount)
        }
        var preview = journal
        guard (try? preview.set(answer, for: question, on: day, calendar: calendar)) != nil else { return nil }
        self.day = day
        self.question = question
        self.calendar = calendar
        previous = journal.answer(for: question, on: day, calendar: calendar)
        proposed = answer
    }

    func apply(to journal: inout BehaviorJournal, confirmed: Bool, correction: BehaviorJournal.Answer? = nil) throws {
        guard confirmed else { return }
        guard journal.answer(for: question, on: day, calendar: calendar) == previous else {
            throw BehaviorJournal.Failure.stale
        }
        try journal.set(correction ?? proposed, for: question, on: day, calendar: calendar)
    }
}

// F01 and F80. Read-only decisions from dated provider evidence. No credentials.
struct ServiceGrant {
    enum Access { case trial, paid, free }
    let provider: String
    let access: Access
    let scopes: Set<String>
    let issued: Date
    let expires: Date
    let revoked: Date?

    func access(for provider: String, scope: String, at date: Date) -> Access? {
        guard !provider.isEmpty, self.provider == provider, !scope.isEmpty, scopes.contains(scope),
              date >= issued, date < expires, revoked.map({ date < $0 }) ?? true else { return nil }
        return access
    }
}

// F118. Only show the intersection of local choices and an exact audience decision.
struct StatVisibility {
    let selected: Set<String>
    let hidden: [DateInterval]
    enum Surface: Hashable { case local, widget, lockScreen, liveActivity, report, group(String), publicProfile }
    let authorized: [Surface: Set<String>]

    func visible(on surface: Surface, at date: Date) -> Set<String> {
        guard !hidden.contains(where: { $0.start <= date && date < $0.end }) else { return [] }
        if surface == .local { return selected }
        return selected.intersection(authorized[surface] ?? [])
    }
}

// F78. Only explicitly selected, already qualified daily values enter the local report.
// Exclude today because a partial day has a different denominator.
struct TrendReport {
    struct Point {
        let day: Date
        let value: Double
    }
    struct Summary {
        let field: String
        let coveredDays: Int
        let days: Int
        let mean: Double
    }

    static func prepare(_ series: [String: [Point]], days: Int, now: Date, calendar: Calendar,
                        privacy: StatVisibility, confirmed: Bool) -> [Summary]? {
        let end = calendar.startOfDay(for: now)
        guard confirmed, [30, 180].contains(days),
              let start = calendar.date(byAdding: .day, value: -days, to: end) else { return nil }
        return privacy.visible(on: .report, at: now).sorted().compactMap { field in
            guard let points = series[field] else { return nil }
            var seen = Set<Date>()
            var sum = 0.0
            for point in points where point.day >= start && point.day < end {
                guard let day = calendar.dateInterval(of: .day, for: point.day) else { return nil }
                if privacy.hidden.contains(where: { $0.start < day.end && day.start < $0.end }) { continue }
                guard point.value.isFinite, seen.insert(day.start).inserted else { return nil }
                sum += point.value
            }
            guard sum.isFinite, !seen.isEmpty else { return nil }
            return Summary(field: field, coveredDays: seen.count, days: days, mean: sum / Double(seen.count))
        }
    }
}

// F104 and F105. Project from current permissions on every refresh. Never cache a private display.
struct DisplaySnapshot {
    let bpm: Int?
    let battery: Int?
    let distanceMeters: Double?

    static func make(surface: StatVisibility.Surface, privacy: StatVisibility, now: Date,
                     sessionStart: Date?, connected: Bool, latest: (at: Date, bpm: Int)?,
                     battery: (at: Date, percent: Int)?, route: WorkoutRoute? = nil) -> Self? {
        guard [.widget, .lockScreen, .liveActivity].contains(surface),
              surface != .liveActivity || sessionStart != nil else { return nil }
        let allowed = privacy.visible(on: surface, at: now)
        var pulse: Int?
        if connected, let latest, allowed.contains("hr"), privacy.visible(on: surface, at: latest.at).contains("hr") {
            pulse = WorkoutOverlay.current(latest, since: sessionStart ?? .distantPast, at: now)
        }
        var level: Int?
        if let battery, allowed.contains("battery"), (0...100).contains(battery.percent),
           privacy.visible(on: surface, at: battery.at).contains("battery"),
           (0..<3600).contains(now.timeIntervalSince(battery.at)) { level = battery.percent }
        var distance: Double?
        if surface == .liveActivity, allowed.contains("distance"), let sessionStart, let route,
           !privacy.hidden.contains(where: { $0.start < now && sessionStart < $0.end }),
           route.coveredSeconds > 0, route.valid(elapsed: now.timeIntervalSince(sessionStart)) {
            distance = route.distanceMeters
        }
        guard pulse != nil || level != nil || distance != nil else { return nil }
        return Self(bpm: pulse, battery: level, distanceMeters: distance)
    }
}

// F110. A reconnect rearms a disconnect alert. A changing score cannot repeat a day.
struct NotificationHistory: Codable {
    private var connected = false
    private var notified = Set<Date>()

    mutating func link(online: Bool, enabled: Bool, permitted: Bool) -> Bool {
        defer { connected = online }
        return connected && !online && enabled && permitted
    }

    mutating func daily(_ entry: RecoveryCalendar.Entry?, calendar: Calendar, now: Date,
                        enabled: Bool, permitted: Bool) -> Bool {
        guard enabled, permitted, let entry, entry.sleep.end <= now,
              RecoveryCalendar([entry], calendar: calendar)?[now] != nil else { return false }
        return notified.insert(calendar.startOfDay(for: entry.sleep.end)).inserted
    }
}

// F120. Persist the preference separately from the original SI measurement.
enum UnitPreference: String, Codable {
    case metric, customary

    func mass(fromKilograms value: Decimal) -> Decimal {
        self == .metric ? value : value * 100_000_000 / 45_359_237
    }
    func kilograms(fromMass value: Decimal) -> Decimal {
        self == .metric ? value : value * 45_359_237 / 100_000_000
    }
    func distance(fromMeters value: Double) -> Double {
        value / (self == .metric ? 1000 : 1609.344)
    }
    func temperature(fromCelsius value: Double) -> Double {
        self == .metric ? value : value * 1.8 + 32
    }
}

// F92 and F94. The output is a local review, never a provider acknowledgement or deletion.
struct AccountReview {
    enum Scope: Hashable { case local, provider(String) }
    enum Action { case access, export, deletion }
    let scope: Scope
    let action: Action
    private(set) var confirmed = false

    mutating func review(scope: Scope, confirmed: Bool) {
        guard scope == self.scope else { return }
        self.confirmed = confirmed
    }

    enum Issue: String { case pairing, synchronization, missingSignal, app }
    static func diagnostic(issue: Issue, connected: Bool, recording: Bool) -> String {
        "Issue \(issue.rawValue). Connection \(connected ? "active" : "inactive"). Collection \(recording ? "on" : "off")."
    }
}
