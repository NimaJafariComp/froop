import Foundation

/// B131 comparison rules. This evaluates progress, never a physiological measurement.
/// Supply one person's compatible, reconciled observations as of the selected reporting day.
struct CalibrationTimeline {
    // The ID and checklist name on each case are checked against parity.csv.
    enum Feature: String, CaseIterable, Sendable {
        case membership = "F01" // Membership and activation
        case pairing = "F02" // Setup and pairing
        case diagnostics = "F03" // Firmware and diagnostics
        case wear = "F04" // Wear and contact
        case battery = "F05" // Battery level
        case charging = "F06" // Charging while worn
        case backgroundSync = "F07" // Background sync and reconnect
        case disconnectedRecording = "F08" // Disconnected recording
        case gaps = "F09" // Missing data and late arrival
        case broadcast = "F10" // HR broadcast
        case liveHeartRate = "F11" // Live heart rate
        case today = "F12" // Home and My Day
        case dashboardPreferences = "F13" // Dashboard and hidden metrics
        case collectionStreak = "F14" // Collection streak
        case activity = "F15" // Activity start and finish
        case manualActivity = "F16" // Manual activities and corrections
        case autoDetection = "F17" // Automatic workout detection
        case classification = "F18" // Activity classification
        case merge = "F19" // Merge and provenance
        case route = "F20" // Route, distance and pace
        case heartRateZones = "F21" // Heart rate zone settings
        case timeInZones = "F22" // Time in heart rate zones
        case workoutStrain = "F23" // Workout strain
        case dayStrain = "F24" // Day strain
        case strainTarget = "F25" // Strain target
        case strength = "F26" // Strength Trainer logging
        case muscularLoad = "F27" // Muscular load
        case strengthRecords = "F28" // Strength records and progress
        case oneRepMax = "F29" // Estimated one-rep max
        case exerciseRecognition = "F30" // Automatic exercise recognition
        case steps = "F31" // Steps
        case calories = "F32" // Energy expenditure
        case vo2Max = "F33" // Aerobic capacity
        case sleepDetection = "F34" // Sleep detection
        case manualSleep = "F35" // Manual sleep and latency
        case sleepCycle = "F36" // Sleep cycle reconciliation
        case nap = "F37" // Nap handling
        case sleepStages = "F38" // Sleep staging
        case sleepEfficiency = "F39" // Sleep efficiency and disturbances
        case sleepConsistency = "F40" // Sleep consistency
        case sleepNeed = "F41" // Sleep need and debt
        case sleepStress = "F42" // Sleep stress
        case sleepInsights = "F43" // Sleep performance
        case sleepPlanner = "F44" // Sleep planning
        case wakeAlarm = "F45" // Haptic wake alarm
        case restingHeartRate = "F46" // Resting heart rate
        case hrv = "F47" // Heart rate variability
        case respiratoryRate = "F48" // Respiratory rate
        case skinTemperature = "F49" // Skin temperature
        case bloodOxygen = "F50" // Blood oxygen
        case recovery = "F51" // Daily recovery
        case healthMonitor = "F52" // Health Monitor and alerts
        case stress = "F53" // Real-time stress
        case breathing = "F54" // Guided breathing
        case healthspan = "F55" // Healthspan age
        case paceOfAging = "F56" // Pace of aging
        case ecg = "F57" // ECG recording and report
        case afib = "F58" // On-demand AFib screening
        case rhythm = "F59" // Irregular rhythm notifications
        case bloodPressure = "F60" // Blood Pressure Insights
        case cycleInsights = "F61" // Menstrual cycle and symptom insights
        case pregnancy = "F62" // Pregnancy and postpartum context
        case naturalCycles = "F63" // Natural Cycles integration
        case journal = "F64" // Journal
        case voiceJournal = "F65" // Voice and text journal
        case nutrition = "F66" // Nutrition logging
        case behaviorInsights = "F67" // Behavior insights
        case weeklyPlan = "F68" // Weekly plans
        case coaching = "F69" // Personalized coaching and check-ins
        case coachingMemory = "F70" // Coaching memory
        case activityEditing = "F71" // Conversational activity editing
        case workoutGeneration = "F72" // Workout generation
        case travel = "F73" // Travel coaching
        case glpCompanion = "F74" // GLP-1 companion
        case trends = "F75" // Trends and comparisons
        case monthInReview = "F76" // Month in Review
        case csv = "F77" // CSV data export and import
        case healthReport = "F78" // Health report
        case appleHealth = "F79" // Apple Health exchange
        case connectedApps = "F80" // Linked app access
        case strava = "F81" // Strava sync
        case peloton = "F82" // Peloton sync
        case zwift = "F83" // Zwift sync
        case form = "F84" // FORM swim coaching
        case connections = "F85" // Human connections
        case teams = "F86" // Teams and leaderboards
        case moments = "F87" // Moments
        case overlays = "F88" // Live overlays and route summaries
        case labs = "F89" // Advanced Labs
        case healthRecords = "F90" // Health records
        case consultations = "F91" // Clinician consultations
        case accountControls = "F92" // Account and data controls
        case web = "F93" // Web dashboard
        case support = "F94" // Support, research and commerce
        case firmwareUpdate = "F95" // Official firmware update
        case trainingPeaks = "F96" // TrainingPeaks
        case withings = "F97" // Withings
        case clue = "F98" // Clue Plus
        case healthConnect = "F99" // Health Connect
        case hyperice = "F100" // Hyperice
        case cronometer = "F101" // Cronometer
        case mobileDashboard = "F102" // Mobile daily dashboard
        case phoneSupport = "F103" // Priority phone support
        case widgets = "F104" // iOS Home and Lock Screen widgets
        case liveActivity = "F105" // Workout Live Activity
        case pliability = "F106" // Pliability
        case dailyOutlook = "F107" // Daily Outlook and activity commitments
        case activityInsights = "F108" // Activity Insights
        case dayReview = "F109" // Day in Review
        case notifications = "F110" // Daily and disconnect notifications
        case recoveryCalendar = "F111" // Recovery calendar
        case restorativeSleep = "F112" // Restorative sleep
        case recoveryActivity = "F113" // Recovery activity details
        case strengthRoutine = "F114" // Strength routines and supersets
        case exerciseLink = "F115" // Post-workout exercise linking
        case stressSummary = "F116" // Stress summary and reminders
        case symptomPredictions = "F117" // Hormonal symptom predictions
        case everydayStats = "F118" // Everyday Stats and Stealth Mode
        case levels = "F119" // WHOOP Levels
        case profile = "F120" // Profile and units
        case family = "F121" // Family plan
        case labUpload = "F122" // Existing lab upload
        case healthspanLabs = "F123" // Healthspan lab context
        case customJournal = "F124" // Custom Journal behaviors
        case yearInReview2025 = "F125" // Year in Review 2025

        var minimumAge: Int? {
            switch self {
            case .ecg, .afib, .rhythm: 22
            case .healthspan, .paceOfAging, .healthspanLabs, .bloodPressure,
                 .naturalCycles, .labs, .healthRecords: 18
            default: nil
            }
        }

        // Only isolated measurements and estimates. No alerts, screening, transfers or service grants.
        var supportsExperimentalResult: Bool {
            switch self {
            case .wear, .battery, .charging, .liveHeartRate, .autoDetection, .classification,
                 .route, .heartRateZones, .timeInZones, .workoutStrain, .dayStrain, .strainTarget,
                 .muscularLoad, .oneRepMax, .steps, .calories, .vo2Max, .sleepDetection, .nap,
                 .sleepStages, .sleepEfficiency, .sleepConsistency, .sleepNeed, .sleepStress,
                 .sleepInsights, .restingHeartRate, .hrv, .respiratoryRate, .skinTemperature,
                 .bloodOxygen, .recovery, .stress, .healthspan, .paceOfAging, .ecg, .bloodPressure,
                 .cycleInsights, .behaviorInsights, .restorativeSleep, .symptomPredictions:
                true
            default: false
            }
        }
    }

    struct Night: Equatable, Sendable {
        enum Kind: Sendable { case sleep, recovery, nap, rejected, accuracyPending }
        let id: String
        let wake: Date
        // A recovery is a qualifying main sleep with independently qualified recovery inputs.
        let kind: Kind
        var excluded: Set<Feature> = []
        var timeInBed: TimeInterval? = nil
    }

    /// Already accepted inputs only. Scope answers to one behavior and revision, cuff
    /// readings to the current validated setup and its subsequent refreshes.
    struct Setup {
        // Per feature and date, after authorization. Never share grants between partners.
        var confirmed: [Feature: Set<Prerequisite>] = [:]
        var ageInYears: Int?
        var collectionDays: Set<Date>?
        var lifetimeRecoveries: Int?
        var behaviorMode: BehaviorMode = .general
        var answers: [Date: Bool] = [:]
        // Keys are behavior dates, not entry timestamps. Supply a reviewed match to a later cycle.
        var outcomeByAnswer: [Date: String] = [:]
        var questionnaireCompleted = false
        var cuffReadings: [Date] = []
        var ecgOnboarded = false
        var screeningEnabled = false
        var cycleConfigured = false
        var lastCycleLog: Date?
        var regularCycleLogged = false
        var recentSymptomsLogged = false
        var cycleDatesUncertain = false
        var fullCycleLogged = false
        var phasePredictionsSupported = true
        var pregnancyDueDate: Date?
        var deliveryDate: Date?
        var pregnancyActive = false
        var healthspanReenabled = false
        var pressureUseExcluded = false
    }

    enum BehaviorMode { case general, recoveryImpact }
    enum Level: Int, CaseIterable { case beginner = 0, bronze = 30, silver = 100, gold = 300, platinum = 1000, diamond = 2000 }
    enum Basis {
        case published, trialPrompt, mixed, workflow, inherited, external, unpublished, unavailable, historical
    }
    enum Prerequisite: Hashable {
        case entitlement, selectedBand, connection, broadcastEnabled, permission, sync, history
        case activity, detectionEnabled, detectedActivity, overlappingRecords, routePermission, zoneSettings
        case workoutLoad, exerciseLog, movement, eligibleLift, sleepDetected, processedSleep, napDetected
        case alarmSetup, currentWakeGoal, finishedECG, audience, dueDate, partnerApproval, acceptedSample
        case serviceAccess, account, pairedOutcomes, featureEnabled, loggedMedication, selectedPeriod
        case sourceConfirmed, completedReport, datedLab, sharingConsent, selectedRecord, activeWorkout
        case providerAuthorization, verifiedUpload, eligibleMember, priorData
        case source(Feature)
    }

    /// Use .accuracyPending only for a computed candidate with valid inputs whose sole
    /// remaining check is independent accuracy. Only a qualified result may supply .available.
    enum Evidence { case unverified, ineligible, syncing, missingSignal, pending, accuracyPending, available, expired }
    enum Phase { case unavailable, needsAction, collecting, personalizing, ready, syncing, pending, recalibrationDue }
    enum Action: Equatable {
        case wearOvernight, logBehavior, questionnaire, cuffReading, ecgSetup, recordECG
        case enableScreening, cycleSetup, logCycle, logSymptoms, checkSignal, moreTimeInBed, recalibrate
        case complete(Prerequisite)
    }
    enum Unit { case sleeps, recoveries, consecutiveNights, days, answers, yes, no, cuffReadings, cycles, lifetimeRecoveries }
    enum Stage { case setup, firstResult, personalization, maturity, nextLevel }
    enum Refresh { case daily, weekly, usuallyTuesday, sunday, monthly }
    enum History { case days(Int), months(Int) }
    enum NightCredit { case noMainSleep, conflicting, rejected, excluded, sleep, recovery }

    struct Requirement {
        let stage: Stage
        let unit: Unit
        let current: Int
        let target: Int
        let windowDays: Int?
        /// Assumes one qualifying observation per future night. No forecast for manual inputs.
        let earliestNights: Int?
        var remaining: Int { max(0, target - current) }
    }

    struct Progress {
        let feature: Feature
        let basis: Basis
        let evidence: Evidence
        let phase: Phase
        let action: Action?
        let requirements: [Requirement]
        let canShowResult: Bool
        var experimentalLabel: String? {
            evidence == .accuracyPending && phase == .pending ? "Experimental — accuracy pending" : nil
        }
        let history: History?
        let refresh: Refresh?
        let reminderDate: Date?
        let missing: [Prerequisite]
        let level: Level?
        let streak: Int?
        var next: Requirement? { requirements.first { $0.remaining > 0 } }
    }

    let asOf: Date
    let calendar: Calendar
    private let started: Date?
    // Keys are local day offsets, with zero representing the selected day.
    private let byAge: [Int: Night]
    private let conflicts: Set<Int>
    private let rejected: Set<Int>
    private let pendingSleepDetection: Bool
    var sleeps: Int { byAge.count }
    var recoveries: Int { byAge.values.filter { $0.kind == .recovery }.count }

    init(asOf: Date, calendar: Calendar, nights: [Night] = [], started: Date? = nil) {
        self.asOf = asOf
        self.calendar = calendar
        self.started = started
        let today = calendar.startOfDay(for: asOf)
        let candidates = nights.filter {
            !$0.id.isEmpty && $0.wake > .distantPast && $0.wake < .distantFuture &&
            $0.wake <= asOf && $0.wake >= (started ?? .distantPast)
        }
        // Exact replay is harmless. Ambiguous revisions or competing main sleeps
        // need upstream reconciliation before that night can earn credit.
        var unique = [Int: Night]()
        var conflicts = Set<Int>()
        var pendingToday = [Night]()
        func offset(_ night: Night) -> Int? {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: night.wake), to: today).day
        }
        for group in Dictionary(grouping: candidates, by: \.id).values {
            guard let night = group.first else { continue }
            guard group.allSatisfy({ $0 == night }) else {
                conflicts.formUnion(group.filter { $0.kind != .nap }.compactMap(offset))
                continue
            }
            guard night.kind != .nap, let age = offset(night) else { continue }
            if night.kind == .accuracyPending {
                if age == 0 { pendingToday.append(night) }
                continue
            }
            if unique.updateValue(night, forKey: age) != nil { conflicts.insert(age) }
        }
        pendingSleepDetection = pendingToday.count == 1 && !pendingToday[0].excluded.contains(.sleepDetection)
            && unique[0] == nil && !conflicts.contains(0)
        self.conflicts = conflicts
        rejected = Set(unique.filter { $0.value.kind == .rejected }.keys)
        byAge = unique.filter { !conflicts.contains($0.key) && $0.value.kind != .rejected }
    }

    /// Inspect a day within the requirement's own window using the same rules as its count.
    func credit(on day: Date, for feature: Feature) -> NightCredit {
        guard let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: day),
                                                   to: calendar.startOfDay(for: asOf)).day else { return .noMainSleep }
        if conflicts.contains(offset) { return .conflicting }
        if rejected.contains(offset) { return .rejected }
        guard let night = byAge[offset] else { return .noMainSleep }
        if night.excluded.contains(feature) { return .excluded }
        return night.kind == .recovery ? .recovery : .sleep
    }

    static func cuffTimes(_ dates: [Date], through asOf: Date) -> [Date] {
        var readings = [Date]()
        for date in dates.sorted() where date <= asOf {
            if let previous = readings.last, date.timeIntervalSince(previous) < 60 { continue }
            readings.append(date)
        }
        return readings
    }

    func progress(for feature: Feature, evidence: Evidence = .unverified, setup: Setup = Setup()) -> Progress {
        let eligible = byAge.filter { !$0.value.excluded.contains(feature) }
        let today = calendar.startOfDay(for: asOf)
        func age(_ date: Date) -> Int? {
            guard date <= asOf else { return nil }
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day
        }
        var requirements = [Requirement]()
        var history: History?
        var refresh: Refresh?
        var reminderDate: Date?
        var setupAction: Action?
        var needsSignal = false
        var basis: Basis = .published
        var missing = [Prerequisite]()
        var unavailable = feature.minimumAge.map { (setup.ageInYears ?? -1) < $0 } ?? false
        var level: Level?
        var streak: Int?

        func require(_ type: Basis, _ inputs: Prerequisite...) {
            basis = type
            missing = inputs.filter { setup.confirmed[feature]?.contains($0) != true }
        }

        func add(_ unit: Unit, _ current: Int, _ target: Int, _ stage: Stage = .firstResult,
                 window: Int? = nil, earliest: Int? = nil) {
            requirements.append(Requirement(stage: stage, unit: unit, current: current, target: target,
                                            windowDays: window, earliestNights: earliest))
        }
        func nights(_ unit: Unit, _ target: Int, _ stage: Stage = .firstResult, window: Int? = nil) {
            let ages = eligible.compactMap { offset, night -> Int? in
                guard offset < (window ?? Int.max), unit != .recoveries || night.kind == .recovery else { return nil }
                return offset
            }
            let remaining = max(0, target - ages.count)
            var earliest = remaining
            if let window {
                while earliest < target && earliest + ages.filter({ $0 + earliest < window }).count < target {
                    earliest += 1
                }
            }
            add(unit, ages.count, target, stage, window: window, earliest: earliest)
        }

        switch feature {
        // Access to a tool or a screen never grants access to the numbers it contains.
        case .membership: require(.external, .entitlement)
        case .pairing: require(.workflow, .selectedBand)
        case .diagnostics, .battery: require(.workflow, .connection)
        case .wear, .charging: require(.workflow, .selectedBand)
        case .backgroundSync: require(.workflow, .connection, .sync)
        case .disconnectedRecording: require(.workflow, .selectedBand, .history)
        case .gaps: require(.workflow, .history)
        case .broadcast: require(.workflow, .connection, .broadcastEnabled)
        case .today, .mobileDashboard, .dashboardPreferences, .profile: require(.workflow)
        case .collectionStreak:
            // Eligibility of partial days must come from the caller, never elapsed wear time.
            basis = .mixed
            if let days = setup.collectionDays {
                let offsets = Set(days.compactMap(age))
                var count = 0
                while offsets.contains(count) { count += 1 }
                streak = count
            } else { unavailable = true }
        case .liveHeartRate, .activity, .manualActivity, .strength, .dayStrain, .steps, .journal:
            break
        // Bout duration is evaluated by the detector. No published training-night target.
        case .autoDetection: require(.unpublished, .detectionEnabled, .detectedActivity)
        case .classification: require(.inherited, .detectedActivity)
        case .merge: require(.workflow, .overlappingRecords)
        case .route: require(.workflow, .routePermission, .activity)
        case .heartRateZones:
            refresh = .monthly
        case .timeInZones: require(.inherited, .zoneSettings, .activity)
        case .workoutStrain: require(.inherited, .activity, .workoutLoad)
        case .muscularLoad: require(.inherited, .activity, .movement)
        case .strengthRecords: require(.workflow, .exerciseLog)
        case .oneRepMax: require(.workflow, .eligibleLift)
        case .exerciseRecognition, .healthConnect:
            // December 2026 iPhone snapshot. An announcement or an Android route is insufficient.
            basis = .unavailable
            unavailable = true
        case .calories:
            nights(.recoveries, 1)
            nights(.recoveries, 14, .maturity)
        case .sleepDetection:
            require(.mixed, .sleepDetected)
            // A first qualifying detection can be shown while adaptation continues.
            // Elapsed days are separate from the count of usable main sleeps.
            history = .days(30)
            nights(.sleeps, 1, window: 30)
            needsSignal = eligible[0] == nil
            add(.days, min(30, eligible.keys.max() ?? 0), 30, .personalization)
        case .manualSleep, .sleepPlanner: require(.workflow)
        case .sleepCycle: require(.workflow, .processedSleep)
        case .nap: require(.workflow, .napDetected)
        case .sleepStages: require(.inherited, .processedSleep)
        case .wakeAlarm: require(.workflow, .alarmSetup)
        case .sleepInsights, .sleepEfficiency, .sleepNeed, .restingHeartRate, .hrv, .respiratoryRate, .bloodOxygen:
            nights(.recoveries, 1)
            if feature == .sleepNeed { history = .days(28) }
            needsSignal = eligible[0]?.kind != .recovery
        case .sleepConsistency:
            basis = .mixed
            var streak = 0
            while eligible[streak] != nil { streak += 1 }
            add(.consecutiveNights, streak, 5, earliest: max(0, 5 - streak))
        case .sleepStress:
            nights(.recoveries, 1)
            nights(.recoveries, 3, .maturity)
            needsSignal = eligible[0]?.kind != .recovery
        case .recovery:
            // Published color threshold and the trial's personalization prompt use different units.
            basis = .mixed
            nights(.recoveries, 3)
            nights(.sleeps, 4, .personalization)
            history = .days(28)
            needsSignal = eligible[0]?.kind != .recovery
        case .strainTarget:
            require(.trialPrompt, .source(.recovery))
            nights(.sleeps, 4)
        case .stress, .stressSummary:
            if feature == .stressSummary { require(.inherited, .source(.stress)) }
            else { basis = .mixed }
            nights(.sleeps, 4, .personalization)
            history = .days(14)
        case .breathing: require(.workflow)
        case .skinTemperature:
            nights(.recoveries, 7)
            needsSignal = eligible[0]?.kind != .recovery
        case .healthMonitor:
            nights(.recoveries, 7, .personalization)
        case .healthReport:
            nights(.recoveries, 14)
        case .weeklyPlan:
            nights(.sleeps, 7)
            history = .days(30)
            refresh = .weekly
        case .behaviorInsights:
            nights(.recoveries, 10)
            var responses = [Int: Bool]()
            var conflicts = Set<Int>()
            for (date, answer) in setup.answers {
                guard let offset = age(date), offset < 90 else { continue }
                if let other = responses.updateValue(answer, forKey: offset), other != answer { conflicts.insert(offset) }
            }
            for offset in conflicts { responses.removeValue(forKey: offset) }
            if setup.behaviorMode == .general {
                add(.answers, responses.keys.filter { $0 < 30 }.count, 10, window: 30)
            } else {
                add(.yes, responses.values.filter { $0 }.count, 5, window: 90)
                add(.no, responses.values.filter { !$0 }.count, 5, window: 90)
                // Raw logging progress and usable comparisons are different. A shared
                // outcome or a contradictory mapping cannot count in either group.
                var matches = [Int: Set<String>]()
                for (date, id) in setup.outcomeByAnswer {
                    guard let offset = age(date), responses[offset] != nil else { continue }
                    matches[offset, default: []].insert(id)
                }
                let counts = matches.values.flatMap { $0 }.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
                let pairs = matches.compactMap { offset, ids -> Bool? in
                    guard ids.count == 1, let id = ids.first, counts[id] == 1,
                          eligible.contains(where: { $0.key < offset && $0.value.id == id && $0.value.kind == .recovery })
                    else { return nil }
                    return responses[offset]
                }
                if pairs.filter({ $0 }).count < 5 || pairs.filter({ !$0 }).count < 5 {
                    missing.append(.pairedOutcomes)
                }
                refresh = .daily
            }
            nights(.recoveries, 365, .maturity)
        case .vo2Max:
            nights(.sleeps, 14, window: 21)
            refresh = .usuallyTuesday
        case .healthspan, .paceOfAging:
            if setup.pregnancyActive && !setup.healthspanReenabled { unavailable = true }
            nights(.recoveries, 21, window: 31)
            if let elapsed = started.flatMap(age) { add(.days, elapsed, 90, .maturity) }
            history = feature == .healthspan ? .months(6) : .days(30)
            refresh = feature == .healthspan ? .sunday : .weekly
        case .ecg, .afib:
            if feature == .afib { require(.inherited, .finishedECG) }
            if !setup.ecgOnboarded { setupAction = .ecgSetup }
        case .rhythm:
            if !setup.screeningEnabled { setupAction = .enableScreening }
        case .bloodPressure:
            if setup.pregnancyActive || setup.pressureUseExcluded { unavailable = true }
            // Accept at most one reading per minute, including on refresh.
            let readings = Self.cuffTimes(setup.cuffReadings, through: asOf)
            if !setup.questionnaireCompleted { setupAction = .questionnaire }
            else if readings.count < 3 { setupAction = .cuffReading }
            add(.cuffReadings, readings.count, 3, .setup)
            nights(.recoveries, 1)
            if setup.questionnaireCompleted, readings.count >= 3, let last = readings.last {
                reminderDate = calendar.date(byAdding: .day, value: 30, to: calendar.startOfDay(for: last))
            }
            if eligible[0]?.kind == .recovery, let duration = eligible[0]?.timeInBed,
               duration.isFinite, duration >= 0 {
                if duration < 5 * 3600 && setupAction == nil { setupAction = .moreTimeInBed }
            } else { needsSignal = true }
            refresh = .daily
        case .cycleInsights, .symptomPredictions:
            history = .months(6)
            if setup.pregnancyActive || (feature == .cycleInsights && !setup.phasePredictionsSupported) {
                unavailable = true
            }
            if setup.cycleDatesUncertain {
                add(.cycles, setup.fullCycleLogged ? 1 : 0, 1)
            }
            if !setup.cycleConfigured { setupAction = .cycleSetup }
            else if let log = setup.lastCycleLog, log <= asOf,
                    let expiry = calendar.date(byAdding: .month, value: 6, to: calendar.startOfDay(for: log)),
                    expiry > today {
                if feature == .symptomPredictions {
                    if !setup.regularCycleLogged { setupAction = .logCycle }
                    else if !setup.recentSymptomsLogged { setupAction = .logSymptoms }
                }
            } else { setupAction = .logCycle }
        case .pregnancy:
            refresh = .weekly
            if setup.pregnancyActive {
                if setup.pregnancyDueDate == nil { setupAction = .complete(.dueDate) }
            } else if let delivered = setup.deliveryDate, let days = age(delivered), days < 12 * 7 {
                history = .days(84)
            } else { unavailable = true }
        case .naturalCycles:
            require(.external, .eligibleMember, .partnerApproval, .processedSleep, .acceptedSample)
        case .voiceJournal, .coachingMemory, .customJournal:
            require(.workflow)
        case .nutrition: require(.external, .partnerApproval, .acceptedSample)
        case .coaching, .workoutGeneration: require(.workflow, .selectedRecord)
        case .activityEditing: require(.workflow, .activity)
        case .travel: require(.workflow, .currentWakeGoal)
        case .glpCompanion: require(.workflow, .featureEnabled, .loggedMedication)
        case .trends: require(.inherited, .selectedPeriod, .priorData)
        case .monthInReview:
            require(.unpublished, .completedReport)
            refresh = .monthly
        case .csv: require(.workflow, .selectedRecord)
        case .appleHealth: require(.external, .permission, .acceptedSample)
        case .connectedApps: require(.external, .partnerApproval)
        case .strava, .peloton, .zwift, .withings, .hyperice:
            require(.external, .partnerApproval, .acceptedSample)
        case .trainingPeaks, .cronometer:
            require(.external, .partnerApproval, .acceptedSample, .processedSleep, .source(.recovery))
        case .clue:
            require(.external, .partnerApproval, .processedSleep, .source(.skinTemperature))
        case .pliability: require(.external, .partnerApproval, .source(.recovery))
        case .form: require(.external, .partnerApproval, .source(.recovery))
        case .connections: require(.external, .account, .serviceAccess)
        case .teams: require(.external, .account, .serviceAccess, .audience)
        case .moments: require(.workflow, .activity, .sharingConsent)
        case .overlays: require(.inherited, .activity, .selectedRecord)
        case .labs: require(.external, .eligibleMember, .datedLab)
        case .healthRecords: require(.external, .eligibleMember, .providerAuthorization, .acceptedSample)
        case .consultations: require(.external, .eligibleMember, .serviceAccess)
        case .accountControls, .web: require(.external, .account)
        case .support: require(.workflow)
        case .firmwareUpdate: require(.external, .selectedBand, .serviceAccess)
        case .phoneSupport: require(.external, .entitlement, .serviceAccess)
        case .widgets: require(.inherited, .selectedRecord)
        case .liveActivity: require(.workflow, .activeWorkout)
        case .dailyOutlook: require(.unpublished, .sourceConfirmed, .source(.recovery), .source(.dayStrain))
        case .activityInsights: require(.inherited, .activity, .selectedRecord)
        case .recoveryActivity: require(.inherited, .activity, .source(.recovery))
        case .dayReview: require(.inherited, .selectedPeriod)
        case .notifications: require(.workflow, .permission, .featureEnabled)
        case .recoveryCalendar: require(.inherited, .source(.recovery))
        case .restorativeSleep: require(.inherited, .source(.sleepStages))
        case .strengthRoutine: require(.workflow)
        case .exerciseLink: require(.workflow, .activity, .exerciseLog)
        case .everydayStats: require(.inherited, .selectedPeriod, .priorData, .audience)
        case .levels:
            if evidence == .available, let count = setup.lifetimeRecoveries, count >= 0 {
                level = Level.allCases.last { $0.rawValue <= count }
                if let next = Level.allCases.first(where: { $0.rawValue > count }) {
                    add(.lifetimeRecoveries, count, next.rawValue, .nextLevel)
                }
            } else if evidence == .available { unavailable = true }
        case .family: require(.external, .account, .entitlement)
        case .labUpload: require(.external, .sharingConsent, .verifiedUpload)
        case .healthspanLabs: require(.inherited, .source(.healthspan), .datedLab)
        case .yearInReview2025:
            require(.historical, .eligibleMember, .featureEnabled, .completedReport)
            var civil = Calendar(identifier: .gregorian)
            civil.timeZone = calendar.timeZone
            func key(_ date: Date) -> Int {
                civil.component(.year, from: date) * 10000 + civil.component(.month, from: date) * 100
                    + civil.component(.day, from: date)
            }
            unavailable = !(20251209...20260112).contains(key(asOf))
            let count = eligible.values.filter {
                $0.kind == .recovery && (20241201...20251130).contains(key($0.wake))
            }.count
            add(.recoveries, count, 60)
        }

        func result(_ phase: Phase, _ action: Action? = nil, show: Bool = false) -> Progress {
            let visible = show && evidence == .available
            return Progress(feature: feature, basis: basis, evidence: evidence, phase: phase, action: action,
                            requirements: requirements, canShowResult: visible, history: history, refresh: refresh,
                            reminderDate: reminderDate, missing: missing, level: visible ? level : nil,
                            streak: visible ? streak : nil)
        }
        if unavailable { return result(.unavailable) }
        switch evidence {
        case .unverified, .ineligible: return result(.unavailable)
        case .syncing: return result(.syncing)
        case .expired:
            if feature == .bloodPressure { return result(.recalibrationDue, .recalibrate) }
            return result(.unavailable)
        case .missingSignal: return result(.unavailable, .checkSignal)
        case .accuracyPending:
            guard feature.supportsExperimentalResult else { return result(.unavailable) }
            // B344. A first detected night can await accuracy review without crediting itself.
            if feature == .sleepDetection && pendingSleepDetection && missing.isEmpty { return result(.pending) }
        case .pending, .available: break
        }
        if let action = setupAction { return result(.needsAction, action) }
        if let missing = requirements.first(where: { $0.stage == .firstResult && $0.remaining > 0 }) {
            if basis == .historical { return result(.unavailable) }
            switch missing.unit {
            case .answers, .yes, .no: return result(.needsAction, .logBehavior)
            case .cycles: return result(.collecting, .logCycle)
            default: return result(.collecting, .wearOvernight)
            }
        }
        if let input = missing.first { return result(.needsAction, .complete(input)) }
        if needsSignal { return result(.unavailable, .checkSignal) }
        if evidence == .pending || evidence == .accuracyPending { return result(.pending) }
        if let date = reminderDate, date <= today { return result(.recalibrationDue, .cuffReading, show: true) }
        if feature == .ecg { return result(.ready, .recordECG, show: true) }
        let unknownStart = (feature == .healthspan || feature == .paceOfAging) && started == nil
        if unknownStart || requirements.contains(where: { $0.stage != .nextLevel && $0.remaining > 0 }) {
            return result(.personalizing, .wearOvernight, show: true)
        }
        return result(.ready, show: true)
    }
}
