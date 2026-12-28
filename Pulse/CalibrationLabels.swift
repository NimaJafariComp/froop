import Foundation

/// A workflow describes the required input. It never supplies evidence to the calibration timeline.
struct MeasurementRoute {
    enum Timing: String {
        case live = "While connected"
        case retrieval = "After reconnecting"
        case overnight = "During sleep"
        case onDemand = "On demand"
        case afterRecording = "After an ECG"
        case periodic = "Periodic checks"
        case afterCalibration = "Daily after calibration"
        case daily = "After sleep"
    }

    enum Input: String {
        case heartRate = "Heart rate"
        case intervals = "Beat intervals"
        case respiration = "Breathing signal"
        case wristTemperature = "Wrist temperature"
        case redAndInfrared = "Red and infrared light"
        case electrodes = "ECG electrodes"
        case tracing = "Saved ECG"
        case pulse = "Optical pulse"
        case cuff = "Cuff readings and sleep data"
        case vitals = "Overnight measurements"
        case history = "Time-stamped band records"
    }

    let timing: Timing
    let input: Input
    let explanation: String

    init(_ timing: Timing, _ input: Input, _ explanation: String) {
        self.timing = timing
        self.input = input
        self.explanation = explanation
    }
}

extension CalibrationTimeline.Feature {
    /// Only iPhone receipt coverage, never a sensor value or an eligible night.
    enum ReceiptWindow { case day, overnight }

    var packetWindow: ReceiptWindow? {
        switch self {
        case .ecg, .steps, .autoDetection, .wear, .battery, .charging, .disconnectedRecording: .day
        case .skinTemperature, .bloodOxygen, .restingHeartRate, .hrv, .respiratoryRate, .bloodPressure, .sleepDetection: .overnight
        default: nil
        }
    }

    var receiptWindow: ReceiptWindow? {
        switch self {
        case .disconnectedRecording, .autoDetection, .stress, .stressSummary, .rhythm:
            .day
        case .sleepDetection, .sleepStress, .restingHeartRate, .hrv, .respiratoryRate,
             .recovery, .recoveryCalendar, .healthMonitor, .bloodPressure:
            .overnight
        default: nil
        }
    }

    var usesBeatIntervals: Bool {
        switch self {
        case .hrv, .respiratoryRate, .recovery, .recoveryCalendar, .healthMonitor, .sleepStress, .stress,
             .stressSummary, .rhythm, .bloodPressure: true
        default: false
        }
    }

    var measurementRoute: MeasurementRoute? {
        switch self {
        case .liveHeartRate:
            .init(.live, .heartRate, "Keep your band connected to save heart rate readings on this iPhone.")
        case .disconnectedRecording:
            .init(.retrieval, .history, "Keep your iPhone nearby while recording. Saved band history can fill gaps in daily strain and zones, but Froop can’t request missing history yet.")
        case .restingHeartRate:
            .init(.overnight, .heartRate, "To find your resting heart rate, Froop needs to know when you were asleep.")
        case .hrv:
            .init(.overnight, .intervals, "Froop checks overnight beat timing before estimating HRV. Saved band history needs five clear minutes. The estimate can include awake time.")
        case .respiratoryRate:
            .init(.overnight, .respiration, "Froop estimates breathing from overnight beat timing. The estimate can include time awake.")
        case .skinTemperature:
            .init(.overnight, .wristTemperature, "Froop can’t yet confirm your skin temperature or whether your band stayed in contact overnight.")
        case .bloodOxygen:
            .init(.overnight, .redAndInfrared, "Overnight estimates use an experimental band field. The red and infrared channels are still unconfirmed.")
        case .ecg:
            .init(.onDemand, .electrodes, "Live recording requires a research build. Experimental signals do not provide a rhythm assessment.")
        case .afib:
            .init(.afterRecording, .tracing, "AFib screening requires a clear ECG. Froop can’t screen for AFib.")
        case .rhythm:
            .init(.periodic, .pulse, "Froop doesn’t monitor your heart rhythm in the background or send irregular rhythm alerts.")
        case .bloodPressure:
            .init(.afterCalibration, .cuff, "Froop can’t estimate blood pressure yet. Calibration requires a questionnaire and three morning readings with an upper-arm cuff.")
        case .healthMonitor, .recovery:
            .init(.daily, .vitals, "Froop needs reliable overnight readings across several nights to learn what’s typical for you.")
        case .stress:
            .init(.periodic, .intervals, "Froop compares pulse and beat timing with at least three days in the previous week. Exercise can also raise this estimate.")
        default: nil
        }
    }

    var title: String {
        switch self {
        case .membership: "Membership and activation"
        case .pairing: "Setup and pairing"
        case .diagnostics: "Firmware and diagnostics"
        case .wear: "Band fit and skin contact"
        case .battery: "Battery level"
        case .charging: "Charging while worn"
        case .backgroundSync: "Background sync and reconnect"
        case .disconnectedRecording: "Recording while disconnected"
        case .gaps: "Missing and delayed data"
        case .broadcast: "Heart rate broadcast"
        case .liveHeartRate: "Live heart rate"
        case .today: "Today"
        case .dashboardPreferences: "Dashboard settings"
        case .collectionStreak: "Collection streak"
        case .activity: "Activity start and finish"
        case .manualActivity: "Manual activities and edits"
        case .autoDetection: "Automatic workout detection"
        case .classification: "Activity types"
        case .merge: "Activity merging and sources"
        case .route: "Route, distance and pace"
        case .heartRateZones: "Heart rate zones"
        case .timeInZones: "Time in heart rate zones"
        case .workoutStrain: "Workout strain"
        case .dayStrain: "Day strain"
        case .strainTarget: "Strain Target"
        case .strength: "Strength training log"
        case .muscularLoad: "Muscular load"
        case .strengthRecords: "Strength records"
        case .oneRepMax: "Estimated one-rep max"
        case .exerciseRecognition: "Automatic exercise recognition"
        case .steps: "Steps"
        case .calories: "Calories burned"
        case .vo2Max: "VO₂ Max"
        case .sleepDetection: "Sleep detection"
        case .manualSleep: "Bedtimes and time to fall asleep"
        case .sleepCycle: "Matching sleep records"
        case .nap: "Naps"
        case .sleepStages: "Sleep stages"
        case .sleepEfficiency: "Sleep efficiency and disturbances"
        case .sleepConsistency: "Sleep consistency"
        case .sleepNeed: "Sleep need and debt"
        case .sleepStress: "Sleep stress"
        case .sleepInsights: "Sleep Insights"
        case .sleepPlanner: "Sleep Planner"
        case .wakeAlarm: "Haptic wake alarm"
        case .restingHeartRate: "Resting heart rate"
        case .hrv: "Heart rate variability"
        case .respiratoryRate: "Respiratory rate"
        case .skinTemperature: "Skin temperature"
        case .bloodOxygen: "Blood oxygen"
        case .recovery: "Recovery"
        case .healthMonitor: "Health Monitor"
        case .stress: "Stress Monitor"
        case .breathing: "Guided breathing"
        case .healthspan: "Healthspan"
        case .paceOfAging: "Pace of aging"
        case .ecg: "ECG recording and report"
        case .afib: "On-demand AFib screening"
        case .rhythm: "Irregular rhythm notifications"
        case .bloodPressure: "Blood Pressure Insights"
        case .cycleInsights: "Menstrual cycle insights"
        case .pregnancy: "Pregnancy and postpartum"
        case .naturalCycles: "Natural Cycles"
        case .journal: "Journal"
        case .voiceJournal: "Voice and text journal"
        case .nutrition: "Nutrition logging"
        case .behaviorInsights: "Behavior insights"
        case .weeklyPlan: "Weekly Plans"
        case .coaching: "Coaching and check-ins"
        case .coachingMemory: "Coaching memory"
        case .activityEditing: "Activity edits in chat"
        case .workoutGeneration: "Workout generation"
        case .travel: "Travel coaching"
        case .glpCompanion: "GLP-1 companion"
        case .trends: "Trends and comparisons"
        case .monthInReview: "Month in Review"
        case .csv: "CSV data export and import"
        case .healthReport: "Health report"
        case .appleHealth: "Apple Health exchange"
        case .connectedApps: "Linked app access"
        case .strava: "Strava sync"
        case .peloton: "Peloton sync"
        case .zwift: "Zwift sync"
        case .form: "FORM swim coaching"
        case .connections: "Friends"
        case .teams: "Teams and leaderboards"
        case .moments: "Moments"
        case .overlays: "Live overlays and route summaries"
        case .labs: "Advanced Labs"
        case .healthRecords: "Health records"
        case .consultations: "Clinician consultations"
        case .accountControls: "Account and data controls"
        case .web: "Web dashboard"
        case .support: "Support, research and commerce"
        case .firmwareUpdate: "Band firmware update"
        case .trainingPeaks: "TrainingPeaks"
        case .withings: "Withings"
        case .clue: "Clue Plus"
        case .healthConnect: "Health Connect"
        case .hyperice: "Hyperice"
        case .cronometer: "Cronometer"
        case .mobileDashboard: "Daily dashboard"
        case .phoneSupport: "Priority phone support"
        case .widgets: "Home and Lock Screen widgets"
        case .liveActivity: "Workout Live Activity"
        case .pliability: "Pliability"
        case .dailyOutlook: "Daily Outlook"
        case .activityInsights: "Activity Insights"
        case .dayReview: "Day in Review"
        case .notifications: "Daily and disconnect notifications"
        case .recoveryCalendar: "Recovery calendar"
        case .restorativeSleep: "Restorative sleep"
        case .recoveryActivity: "Recovery activity details"
        case .strengthRoutine: "Strength routines and supersets"
        case .exerciseLink: "Linking exercises to workouts"
        case .stressSummary: "Stress summary and reminders"
        case .symptomPredictions: "Hormonal symptom predictions"
        case .everydayStats: "Everyday Stats and Stealth Mode"
        case .levels: "WHOOP Levels"
        case .profile: "Profile and units"
        case .family: "Family plan"
        case .labUpload: "Lab result uploads"
        case .healthspanLabs: "Lab results in Healthspan"
        case .customJournal: "Custom Journal behaviors"
        case .yearInReview2025: "Year in Review 2025"
        }
    }

    var icon: String {
        switch self {
        case .pairing, .diagnostics, .wear, .firmwareUpdate: "antenna.radiowaves.left.and.right"
        case .battery, .charging: "battery.100"
        case .backgroundSync, .disconnectedRecording, .gaps, .broadcast: "arrow.triangle.2.circlepath"
        case .today, .dashboardPreferences, .mobileDashboard, .widgets, .liveActivity, .web: "rectangle.grid.2x2"
        case .route: "map"
        case .activity, .manualActivity, .autoDetection, .classification, .merge, .activityInsights,
             .recoveryActivity, .activityEditing, .workoutGeneration: "figure.run"
        case .steps: "figure.walk"
        case .workoutStrain, .dayStrain, .strainTarget, .calories: "flame"
        case .strength, .muscularLoad, .strengthRecords, .oneRepMax, .exerciseRecognition,
             .strengthRoutine, .exerciseLink: "dumbbell"
        case .sleepDetection, .manualSleep, .sleepCycle, .nap, .sleepStages, .sleepEfficiency,
             .sleepConsistency, .sleepNeed, .sleepStress, .sleepInsights, .sleepPlanner, .restorativeSleep: "moon.stars"
        case .wakeAlarm: "alarm"
        case .liveHeartRate, .heartRateZones, .timeInZones, .restingHeartRate, .hrv, .healthMonitor,
             .ecg, .afib, .rhythm, .bloodPressure: "waveform.path.ecg"
        case .respiratoryRate, .vo2Max, .bloodOxygen: "lungs"
        case .skinTemperature: "thermometer.medium"
        case .recovery: "sun.max"
        case .stress, .stressSummary, .breathing: "wind"
        case .healthspan, .paceOfAging, .healthspanLabs: "heart"
        case .cycleInsights, .pregnancy, .symptomPredictions, .weeklyPlan, .recoveryCalendar,
             .dailyOutlook, .dayReview, .monthInReview, .yearInReview2025: "calendar"
        case .journal, .voiceJournal, .nutrition, .behaviorInsights, .customJournal: "book.closed"
        case .coaching, .coachingMemory, .travel, .glpCompanion, .support, .phoneSupport: "bubble.left.and.bubble.right"
        case .trends, .everydayStats, .overlays: "chart.xyaxis.line"
        case .collectionStreak, .levels: "medal"
        case .csv, .healthReport, .labs, .healthRecords, .consultations, .labUpload: "doc.text"
        case .membership, .accountControls, .profile: "person.crop.circle"
        case .connections, .teams, .moments, .family: "person.2"
        case .notifications: "bell"
        case .naturalCycles, .appleHealth, .connectedApps, .strava, .peloton, .zwift, .form,
             .trainingPeaks, .withings, .clue, .healthConnect, .hyperice, .cronometer, .pliability: "link"
        }
    }
}

extension CalibrationTimeline.Prerequisite {
    var title: String { wording.title }

    fileprivate var wording: (title: String, instruction: String) {
        switch self {
        case .entitlement: ("Membership access", "Check your membership access.")
        case .selectedBand: ("Your band", "Choose your band in Live.")
        case .connection: ("Band connection", "Check the connection to your MG.")
        case .broadcastEnabled: ("Heart rate broadcast", "Check your heart rate broadcast setting.")
        case .permission: ("App permission", "Check Froop’s permissions in Settings.")
        case .sync: ("Completed sync", "Check that syncing has finished.")
        case .history: ("Recording history", "Check for saved recordings.")
        case .activity: ("Recorded activity", "Choose a recorded activity.")
        case .detectionEnabled: ("Workout detection", "Check your workout detection setting.")
        case .detectedActivity: ("Detected workout", "Check for an automatically detected workout.")
        case .overlappingRecords: ("Overlapping activities", "Choose activities that overlap in time.")
        case .routePermission: ("Location permission", "Review location access for route tracking.")
        case .zoneSettings: ("Heart rate zone settings", "Review your heart rate zones.")
        case .workoutLoad: ("Workout load", "Check for a workout with a measured load.")
        case .exerciseLog: ("Logged exercises", "Log your exercises.")
        case .movement: ("Band movement data", "Check for movement data from your MG.")
        case .eligibleLift: ("Qualifying lift", "Log a qualifying lift.")
        case .sleepDetected: ("Detected sleep", "Check for automatically detected sleep.")
        case .processedSleep: ("Sleep summary", "Check whether your sleep summary is ready.")
        case .napDetected: ("Detected nap", "Check for an automatically detected nap.")
        case .alarmSetup: ("Alarm setup", "Set up a wake alarm.")
        case .currentWakeGoal: ("Current wake goal", "Set your wake goal.")
        case .finishedECG: ("Completed ECG", "Complete an ECG recording.")
        case .audience: ("Audience selection", "Review who can see your data.")
        case .dueDate: ("Due date", "Enter your due date.")
        case .partnerApproval: ("Partner authorization", "Review access for the connected app.")
        case .acceptedSample: ("Accepted data", "Check whether the service accepted the data.")
        case .serviceAccess: ("Service access", "Check your access to the service.")
        case .account: ("Account access", "Check your account access.")
        case .pairedOutcomes: ("Journal entries with a later recovery score", "Each answer needs its own recovery score from a later night.")
        case .featureEnabled: ("Feature enabled", "Check whether this feature is turned on.")
        case .loggedMedication: ("Medication entry", "Log your medication.")
        case .selectedPeriod: ("Date range", "Select a date range.")
        case .sourceConfirmed: ("Available data", "Check that your readings are available.")
        case .completedReport: ("Completed report", "Check whether the report is ready.")
        case .datedLab: ("Dated lab result", "Choose a lab result with a date.")
        case .sharingConsent: ("Sharing consent", "Review your sharing preferences.")
        case .selectedRecord: ("Selected record", "Choose a saved record.")
        case .activeWorkout: ("Active workout", "Start a workout when you’re ready.")
        case .providerAuthorization: ("Provider authorization", "Review access with your provider.")
        case .verifiedUpload: ("Confirmed upload", "Check whether your upload went through.")
        case .eligibleMember: ("Member eligibility", "Check whether you’re eligible.")
        case .priorData: ("Earlier data", "Check for earlier data to compare.")
        case let .source(feature): ("Result from \(feature.title)", "Check whether you have a result for \(feature.title).")
        }
    }
}

extension CalibrationTimeline.Action {
    var instruction: String {
        switch self {
        case .wearOvernight: "Wear your MG overnight."
        case .logBehavior: "Answer the question about this behavior in your Journal."
        case .questionnaire: "Complete the blood pressure questionnaire."
        case .cuffReading: "Record a morning reading with your upper-arm cuff."
        case .ecgSetup: "Complete ECG setup."
        case .recordECG: "Record an ECG when you’re ready."
        case .enableScreening: "Review the option to turn on rhythm screening."
        case .cycleSetup: "Set up cycle tracking."
        case .logCycle: "Log your latest cycle."
        case .logSymptoms: "Log your recent symptoms."
        case .checkSignal: "Check that your band sits snugly against your skin and look for gaps in your recording."
        case .moreTimeInBed: "Allow more time in bed for the next overnight reading."
        case .recalibrate: "Repeat calibration with your upper-arm cuff."
        case let .complete(input): input.wording.instruction
        }
    }
}

extension CalibrationTimeline.Basis {
    var explanation: String {
        switch self {
        case .published: "These are WHOOP’s published guidelines. Timing may differ in Froop."
        case .trialPrompt: "This target appeared in a WHOOP trial. Timing may vary."
        case .mixed: "This estimate uses WHOOP’s guidance. Your timing may vary."
        case .workflow: "Timing depends on your setup and the readings available."
        case .inherited: "This uses your existing results and needs no extra calibration."
        case .external: "The connected service needs to confirm access first."
        case .unpublished: "WHOOP hasn’t published how long calibration takes."
        case .unavailable: "This feature is unavailable in Froop on iPhone."
        case .historical: "These requirements applied only to the 2025 recap."
        }
    }
}

extension CalibrationTimeline.Refresh {
    var title: String {
        switch self {
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .usuallyTuesday: "Weekly, usually on Tuesday"
        case .sunday: "Every Sunday"
        case .monthly: "Monthly"
        }
    }
}

extension CalibrationTimeline.History {
    var title: String {
        switch self {
        case let .days(count): "\(count) \(CalibrationTimeline.Unit.days.label(count))"
        case let .months(count): count == 1 ? "1 month" : "\(count) months"
        }
    }
}

extension CalibrationTimeline.Stage {
    var title: String {
        switch self {
        case .setup: "Setup"
        case .firstResult: "First result"
        case .personalization: "Personalized result"
        case .maturity: "Full calibration"
        case .nextLevel: "Next level"
        }
    }
}

extension CalibrationTimeline.Unit {
    func label(_ amount: Int) -> String {
        switch self {
        case .sleeps: amount == 1 ? "sleep" : "sleeps"
        case .recoveries: amount == 1 ? "recovery" : "recoveries"
        case .consecutiveNights: amount == 1 ? "night in a row" : "nights in a row"
        case .days: amount == 1 ? "day" : "days"
        case .answers: amount == 1 ? "answer" : "answers"
        case .yes: amount == 1 ? "“Yes” answer" : "“Yes” answers"
        case .no: amount == 1 ? "“No” answer" : "“No” answers"
        case .cuffReadings: amount == 1 ? "cuff reading" : "cuff readings"
        case .cycles: amount == 1 ? "cycle" : "cycles"
        case .lifetimeRecoveries: amount == 1 ? "lifetime recovery" : "lifetime recoveries"
        }
    }
}

extension CalibrationTimeline.Feature {
    var setupNote: String? {
        switch self {
        case .sleepStages: "Explore experimental stages from saved band history. They don’t affect your sleep or recovery score."
        case .autoDetection: "Workout detection looks for at least 10 minutes of steady movement with a higher heart rate. No workout history is needed. A suggestion may take longer while your heart rate settles."
        case .classification: "When the sport is unclear, your movement and past workout choices can help identify it."
        case .sleepDetection: "To tell sleep from quiet rest, Froop needs both movement and heart rate readings."
        case .sleepConsistency: "This compares sleep and wake times across consecutive nights."
        case .sleepEfficiency: "This compares time asleep with time in bed. Awake time is excluded from sleep."
        case .ecg, .afib: "ECG setup and a compatible clasp are required before recording."
        case .rhythm: "Background rhythm checks require your permission and periods when you’re still."
        case .bloodPressure: "A morning estimate would require enough time in bed and reliable readings while you sleep."
        case .cycleInsights, .symptomPredictions: "Cycle tracking requires setup and recent entries. Symptom forecasts also need a symptom history."
        case .healthspan, .paceOfAging: "Calibration time depends on when you started tracking with a compatible band."
        case .collectionStreak: "One heart rate reading isn’t enough to extend your streak."
        case .levels: "Your level depends on how many recovery scores you’ve earned."
        default: nil
        }
    }
}
