import Foundation

extension CalibrationTimeline.Feature {
    var meaning: String {
        switch self {
        case .membership:
            "Your membership determines which WHOOP services are available."
        case .pairing:
            "Pairing links your MG to a phone. Live heart rate alone doesn’t confirm pairing."
        case .diagnostics:
            "The version identifies the software running on your band."
        case .wear:
            "Steady skin contact helps the band read your signals."
        case .battery:
            "Battery percentage shows charge at the last reading."
        case .charging:
            "A compatible charger can power your band while worn."
        case .backgroundSync:
            "Background sync lets readings arrive while you use another app."
        case .disconnectedRecording:
            "Offline history requires readings saved on the band while disconnected."
        case .gaps:
            "Blank periods have no recorded readings."
        case .broadcast:
            "Broadcasting shares your live heart rate with nearby devices."
        case .liveHeartRate:
            "BPM counts heartbeats per minute."
        case .today:
            "Today brings your readings and workouts together for the selected date."
        case .dashboardPreferences:
            "Choose which readings appear on your dashboard."
        case .collectionStreak:
            "Days in a row with enough recorded data."
        case .activity:
            "Workout times separate active time from pauses."
        case .manualActivity:
            "Manual entries add or correct workout times and sport."
        case .autoDetection:
            "Movement and heart rate can suggest when a workout happened."
        case .classification:
            "Suggested sports are based on movement and heart rate patterns."
        case .merge:
            "Merging combines entries that describe the same workout."
        case .route:
            "GPS estimates distance. Less time per mile or kilometer means faster pace."
        case .heartRateZones:
            "Heart rate zones group beats per minute into effort ranges."
        case .timeInZones:
            "Higher zones mean harder effort. Minutes show how long it lasted."
        case .workoutStrain:
            "A higher score on the 0–21 scale means a harder workout."
        case .dayStrain:
            "A higher score means more effort across the day."
        case .strainTarget:
            "The strain target suggests a daily effort range based on recovery."
        case .strength:
            "Sets, reps and weight show how much you lifted."
        case .muscularLoad:
            "Muscular load estimates effort from lifting and movement."
        case .strengthRecords:
            "Strength records track your heaviest lifts and total weight lifted."
        case .oneRepMax:
            "Estimated one-rep max is the weight you might lift once."
        case .exerciseRecognition:
            "Repeated movements can suggest exercises and count repetitions."
        case .steps:
            "Your MG estimates steps from wrist movement."
        case .calories:
            "Active calories estimate energy used above rest in saved workouts and recorded walking."
        case .vo2Max:
            "VO₂ max estimates how much oxygen you can use during intense exercise."
        case .sleepDetection:
            "The suggested sleep window estimates when you fell asleep and woke."
        case .manualSleep:
            "Sleep onset is the time you fell asleep after going to bed."
        case .sleepCycle:
            "A sleep cycle can include separate records from an interrupted night."
        case .nap:
            "A nap is sleep outside your main sleep period."
        case .sleepStages:
            "Time awake and time in light, deep and REM sleep."
        case .sleepEfficiency:
            "Sleep efficiency is the percentage of time in bed spent asleep."
        case .sleepConsistency:
            "A higher score means more regular bedtimes and wake times."
        case .sleepNeed:
            "Sleep need is your target. Sleep debt is sleep you missed."
        case .sleepStress:
            "Sleep stress estimates physical strain during sleep from heart signals."
        case .sleepInsights:
            "How much you slept, how often you woke and how close you came to your goal."
        case .sleepPlanner:
            "Your wake time and sleep goal set your suggested bedtime."
        case .wakeAlarm:
            "“Wake by” is the latest time in the alarm window."
        case .restingHeartRate:
            "How fast your heart beats at rest during sleep."
        case .hrv:
            "Higher HRV means more variation in the time between heartbeats."
        case .respiratoryRate:
            "Estimated breaths per minute overnight."
        case .skinTemperature:
            "Change in wrist skin temperature from your usual night. This can’t detect a fever."
        case .bloodOxygen:
            "SpO₂ estimates how much of your blood’s oxygen capacity is in use."
        case .recovery:
            "A higher score suggests you’re more ready for physical effort."
        case .healthMonitor:
            "Which readings are above, below or within your usual range."
        case .stress:
            "A higher score means more physical stress. Exercise can raise it too."
        case .breathing:
            "The breathing timer guides the length of each inhale and exhale."
        case .healthspan:
            "An age estimate based on your long-term fitness and habits."
        case .paceOfAging:
            "At 1×, estimated age rises one year per calendar year."
        case .ecg:
            "An ECG records your heart’s electrical activity."
        case .afib:
            "An ECG screening looks for signs of an irregular rhythm called AFib."
        case .rhythm:
            "Irregular beats can occur without triggering an alert."
        case .bloodPressure:
            "A wrist estimate can’t replace a cuff reading."
        case .cycleInsights:
            "Cycle insights compare symptoms and readings across menstrual cycle phases."
        case .pregnancy:
            "Pregnancy tracking places symptoms and habits along your pregnancy timeline."
        case .naturalCycles:
            "Natural Cycles uses eligible shared readings for its fertility estimates."
        case .journal:
            "The journal records daily habits alongside your readings."
        case .voiceJournal:
            "Voice entries turn spoken notes into dated journal answers."
        case .nutrition:
            "Nutrition totals show energy and nutrients from logged foods."
        case .behaviorInsights:
            "Recovery after “Yes” days compared with “No” days. A pattern can’t prove cause."
        case .weeklyPlan:
            "Weekly plans show completed workouts and habits against your goals."
        case .coaching:
            "Coaching uses your goals and recent readings to suggest actions."
        case .coachingMemory:
            "Saved coaching preferences shape later suggestions."
        case .activityEditing:
            "Activity editing changes the date, time or sport of a workout."
        case .workoutGeneration:
            "Workout suggestions list exercises based on your goals and equipment."
        case .travel:
            "Bedtime and wake time in your destination’s time zone."
        case .glpCompanion:
            "This tracker groups strength, hydration and protein habits during GLP-1 treatment."
        case .trends:
            "Each average covers the dates shown. Blank days have no reading."
        case .monthInReview:
            "Monthly averages compare the same number of days."
        case .csv:
            "CSV exports put dated records into spreadsheet rows."
        case .healthReport:
            "A health report collects readings and missing days over a chosen period."
        case .appleHealth:
            "You choose which workouts to copy to Apple Health."
        case .connectedApps:
            "Connected apps have permission to read or receive selected data."
        case .strava:
            "Strava can receive workout details and your route."
        case .peloton:
            "Peloton class matching links a class to your recorded workout."
        case .zwift:
            "Watts measure cycling power. Cadence is pedal turns per minute."
        case .form:
            "FORM can use shared recovery data to suggest swim sessions."
        case .connections:
            "Followers can see the health summaries you choose to share."
        case .teams:
            "Team rankings compare shared results within a group."
        case .moments:
            "Moments attach photos and captions to workouts."
        case .overlays:
            "Overlays place workout numbers or routes on a photo."
        case .labs:
            "Lab results show measurements from the day your sample was taken."
        case .healthRecords:
            "Health records show entries supplied by your care provider."
        case .consultations:
            "Consultations let you discuss results with a clinician by video."
        case .accountControls:
            "Account controls manage access to and deletion of your data."
        case .web:
            "The web dashboard shows your charts on a larger screen."
        case .support:
            "Support connects you with help for your band or account."
        case .firmwareUpdate:
            "Firmware updates change the software running on your band."
        case .trainingPeaks:
            "TrainingPeaks can show shared sleep and recovery beside training plans."
        case .withings:
            "Withings scales estimate weight and body composition."
        case .clue:
            "Clue can receive selected sleep and temperature readings for cycle tracking."
        case .healthConnect:
            "Health Connect exchanges health data between Android apps."
        case .hyperice:
            "Hyperice sessions record when you used a recovery device."
        case .cronometer:
            "Cronometer can display shared sleep and activity beside food entries."
        case .mobileDashboard:
            "The mobile dashboard groups daily readings and workouts."
        case .phoneSupport:
            "Priority support gives eligible members faster access to phone help."
        case .widgets:
            "Widgets show recent readings on your phone’s screen."
        case .liveActivity:
            "Live Activities show ongoing workout details on your Lock Screen."
        case .pliability:
            "Pliability can use shared recovery scores to suggest mobility sessions."
        case .dailyOutlook:
            "Daily Outlook suggests training times based on your schedule."
        case .activityInsights:
            "Activity insights show where effort was highest during a workout."
        case .dayReview:
            "The day review brings activities, habits and bedtime plans together."
        case .notifications:
            "Notifications can signal new results or a lost band connection."
        case .recoveryCalendar:
            "Each day shows the recovery score from the previous night."
        case .restorativeSleep:
            "Time in deep sleep plus time in REM sleep."
        case .recoveryActivity:
            "Recovery activity shows heart rate during a lighter workout."
        case .strengthRoutine:
            "Strength routines organize exercises, sets, reps and rest."
        case .exerciseLink:
            "Exercise links match logged lifts to a workout."
        case .stressSummary:
            "Stress summaries show when higher stress overlapped with activity."
        case .symptomPredictions:
            "Symptom predictions estimate when recurring cycle symptoms may return."
        case .everydayStats:
            "Stealth Mode temporarily hides selected readings from followers."
        case .levels:
            "Your level depends on the total number of days with a recovery score."
        case .profile:
            "Your profile stores details used in estimates."
        case .family:
            "Family plans share billing while keeping individual accounts separate."
        case .labUpload:
            "Lab uploads add dated results from an existing report."
        case .healthspanLabs:
            "Lab results shown alongside your sleep and fitness trends."
        case .customJournal:
            "Custom journal questions track habits you define."
        case .yearInReview2025:
            "The 2025 recap shows highlights from that year’s records."
        }
    }
}
