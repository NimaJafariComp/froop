import Foundation

/// A reporting cutoff and its independently admitted inputs. No diary, HR receipt or view visit earns night credit.
struct CalibrationSnapshot {
    typealias Timeline = CalibrationTimeline
    let timeline: Timeline
    private let evidence: [Timeline.Feature: Timeline.Evidence]
    private let setup: Timeline.Setup
    let sample: Bool

    var reportingDay: Date { timeline.calendar.startOfDay(for: timeline.asOf) }

    static func cutoff(day: Date, now: Date, calendar: Calendar) -> Date {
        guard let end = calendar.dateInterval(of: .day, for: day)?.end else { return min(day, now) }
        return min(now, Date(timeIntervalSinceReferenceDate: end.timeIntervalSinceReferenceDate.nextDown))
    }

    init(day: Date, now: Date, calendar: Calendar = .current) {
        timeline = Timeline(asOf: Self.cutoff(day: day, now: now, calendar: calendar), calendar: calendar)
        // The local one-minute guide needs only a clock. It supplies no stress measurement.
        evidence = calendar.isDate(day, inSameDayAs: now) ? [.breathing: .available] : [:]
        setup = .init()
        sample = false
    }

    func timeline(for feature: Timeline.Feature) -> Timeline {
        #if DEBUG && targetEnvironment(simulator)
        if feature == .sleepDetection, let replay { return replay.timeline }
        #endif
        return timeline
    }

    func progress(_ feature: Timeline.Feature, impact: Bool = false) -> Timeline.Progress {
        var inputs = setup
        if impact { inputs.behaviorMode = .recoveryImpact }
        return timeline(for: feature).progress(for: feature, evidence: evidence[feature] ?? .unverified, setup: inputs)
    }

    var rows: [Timeline.Progress] { Timeline.Feature.allCases.map { progress($0) } }

    var summary: String {
        let items = rows
        let actions = items.filter { $0.group == .attention }.count
        let learning = items.filter { $0.group == .learning }.count
        var parts = [String]()
        if actions > 0 { parts.append(actions == 1 ? "1 needs attention" : "\(actions) need attention") }
        if learning > 0 { parts.append("\(learning) calibrating") }
        if items.contains(where: { $0.group == .waiting }) { parts.append("Updates pending") }
        if parts.isEmpty { return "See what each feature needs" }
        return parts.joined(separator: "  ·  ")
    }

    #if DEBUG && targetEnvironment(simulator)
    private(set) var replay: DetectionReplay?

    @MainActor
    init(exampleDay day: Date, now: Date, gaps: Bool, calendar: Calendar = .current) {
        let anchor = calendar.startOfDay(for: now)
        func ago(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: anchor) ?? anchor }
        let cutoff = Self.cutoff(day: day, now: now, calendar: calendar)
        // Anchor the study once to the current day. Choosing an earlier day must not move the nights.
        let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: cutoff), to: anchor).day ?? 0
        var nights = [Timeline.Night]()
        for index in 0..<365 {
            let wake = ago(index)
            let id = "sample-\(index)"
            if gaps && index % 8 == 2 {
                if index == 10 { nights.append(.init(id: id, wake: wake, kind: .rejected)) }
                if index == 18 {
                    nights.append(.init(id: id, wake: wake, kind: .sleep))
                    nights.append(.init(id: "conflict", wake: wake, kind: .recovery))
                }
                continue
            }
            var exclusions = Set<Timeline.Feature>()
            if gaps {
                if (14...17).contains(index) || index == 19 { exclusions.insert(.vo2Max) }
                if index.isMultiple(of: 5) { exclusions.formUnion([.hrv, .recovery]) }
            }
            nights.append(.init(id: id, wake: wake, kind: .recovery, excluded: exclusions, timeInBed: 27_000))
        }
        timeline = Timeline(asOf: cutoff, calendar: calendar, nights: nights, started: ago(365))
        var inputs = Timeline.Setup()
        inputs.ageInYears = 36
        inputs.questionnaireCompleted = ago(33) <= cutoff
        inputs.cuffReadings = [ago(32), ago(31), ago(30)].filter { $0 <= cutoff }
        for age in 1...(gaps ? 8 : 10) where ago(age) <= cutoff {
            inputs.answers[ago(age)] = age.isMultiple(of: 2)
            if ago(age - 1) <= cutoff { inputs.outcomeByAnswer[ago(age)] = "sample-\(age - 1)" }
        }
        var states: [Timeline.Feature: Timeline.Evidence] = [:]
        if cutoff >= ago(364) {
            for feature: Timeline.Feature in [.sleepInsights, .recovery, .stress, .healthMonitor, .weeklyPlan,
                .vo2Max, .healthspan, .paceOfAging, .sleepConsistency, .sleepEfficiency, .sleepNeed, .sleepStress,
                .restingHeartRate, .hrv, .respiratoryRate, .bloodOxygen, .skinTemperature, .behaviorInsights,
                .healthReport, .calories, .bloodPressure, .breathing, .ecg, .rhythm] {
                states[feature] = .available
            }
            if gaps {
                states[.bloodPressure] = .expired
                if age.isMultiple(of: 5) { states[.hrv] = .missingSignal }
                states[.recovery] = Self.recoveryEvidence(age: age)
                states[.sleepInsights] = .pending
                states[.sleepEfficiency] = .pending
                states[.sleepStress] = .pending
            }
            if timeline.progress(for: .recovery, evidence: states[.recovery] ?? .unverified).canShowResult && !gaps {
                inputs.confirmed[.strainTarget] = [.source(.recovery)]
                states[.strainTarget] = .available
            }
        }
        let recording = DetectionReplay(anchor: anchor, cutoff: cutoff, calendar: calendar, gaps: gaps)
        replay = recording
        inputs.confirmed[.autoDetection] = [.detectionEnabled]
        if recording.workoutEvidence == .available {
            inputs.confirmed[.autoDetection]?.insert(.detectedActivity)
            inputs.confirmed[.classification] = [.detectedActivity]
        }
        if recording.sleepEvidence == .available { inputs.confirmed[.sleepDetection] = [.sleepDetected] }
        states[.autoDetection] = recording.workoutEvidence
        states[.classification] = recording.sportEvidence
        states[.sleepDetection] = recording.sleepEvidence
        setup = inputs
        evidence = states
        sample = true
    }
    // Shared with the dated health examples, including the delayed overnight assessment.
    static func recoveryEvidence(age: Int) -> Timeline.Evidence {
        if age % 8 == 2 || age.isMultiple(of: 5) { return .missingSignal }
        if age == 1 { return .syncing }
        if age == 3 { return .pending }
        return .available
    }
    #endif
}

extension CalibrationTimeline.Feature: Identifiable {
    var id: String { rawValue }

    init?(number: Int) { self.init(rawValue: String(format: "F%02d", number)) }
}

extension CalibrationTimeline.Progress {
    enum Group: String, CaseIterable {
        case attention = "Needs attention", learning = "Calibrating", waiting = "Waiting for updates"
        case ready = "Available", milestones = "Reference milestones", setup = "Setup and workflows"
        case services = "Accounts and services", unknown = "No published timing", unavailable = "Unavailable"
    }

    var referenceOnly: Bool { evidence == .unverified }

    var group: Group {
        switch phase {
        case .needsAction, .recalibrationDue: return .attention
        case .collecting, .personalizing: return .learning
        case .pending, .syncing: return .waiting
        case .ready: return .ready
        case .unavailable:
            guard referenceOnly else { return action == .checkSignal ? .attention : .unavailable }
            if feature == .autoDetection { return .setup }
            switch basis {
            case .external: return .services
            case .unpublished: return .unknown
            case .historical, .unavailable: return .unavailable
            default: return requirements.isEmpty ? .setup : .milestones
            }
        }
    }

    var status: String {
        switch phase {
        case .collecting: "Building a baseline"
        case .personalizing: "Available · Still learning"
        case .needsAction: "Action needed"
        case .recalibrationDue: canShowResult ? "Available · Refresh due" : "Recalibration needed"
        case .pending: "Result pending"
        case .syncing: "Waiting for sync"
        case .ready: "Available"
        case .unavailable:
            if action == .checkSignal { "Signal missing" }
            else if basis == .historical { "Past event" }
            else if referenceOnly && basis != .unavailable { "Reference only" }
            else { "Unavailable" }
        }
    }

    var subtitle: String {
        if feature == .autoDetection && referenceOnly { return "10 min within a workout · No training nights" }
        if feature == .sleepDetection, let first = requirements.first, let learning = requirements.last {
            if referenceOnly { return "1 eligible main sleep · Up to \(learning.target) days of learning" }
            if canShowResult { return "\(first.current) eligible \(first.unit.label(first.current)) · \(learning.current) \(learning.unit.label(learning.current)) elapsed" }
        }
        if referenceOnly {
            if basis == .historical || basis == .unavailable { return status }
            if !requirements.isEmpty { return requirements.map { $0.caption(reference: true) }.joined(separator: "  ·  ") }
            if basis == .unpublished { return "Timing unknown" }
            return missing.first?.title ?? "Requirements unverified"
        }
        if let action, phase == .needsAction || phase == .recalibrationDue || phase == .unavailable {
            return action.instruction
        }
        if let next, phase == .collecting || phase == .personalizing {
            return next.caption(reference: false)
        }
        return status
    }
}

extension CalibrationTimeline.Requirement {
    var nightBased: Bool {
        switch unit {
        case .sleeps, .recoveries, .consecutiveNights: true
        default: false
        }
    }

    func caption(reference: Bool) -> String {
        let total = "\(target) \(unit.label(target))"
        let personal = current > target ? "\(current) \(unit.label(current)) · \(total) required" : "\(current) of \(total)"
        let amount = reference ? total : personal
        return amount + (windowDays.map { " in \($0) days" } ?? "")
    }

    var forecast: String? {
        guard remaining > 0 else { return nil }
        guard let nights = earliestNights else { return "\(remaining) \(unit.label(remaining)) remaining." }
        let time = nights == 1 ? "1 more night" : "\(nights) more nights"
        let loss = nights > remaining ? "Older nights will leave this window. " : ""
        return "\(loss)At least \(time) if every night counts."
    }
}

extension CalibrationTimeline.Progress {
    /// A ring represents one countable milestone. Elapsed time and service checks never earn an arc.
    var ringRequirement: CalibrationTimeline.Requirement? {
        guard evidence == .available, feature != .sleepDetection,
              phase == .collecting || phase == .personalizing || phase == .ready || phase == .needsAction else { return nil }
        let counts = requirements.filter { step in
            step.target > 0 && (step.nightBased || step.unit == .cuffReadings)
        }
        if phase == .needsAction && action != .cuffReading { return nil }
        return counts.first { $0.remaining > 0 } ?? (canShowResult ? counts.last : nil)
    }
}
