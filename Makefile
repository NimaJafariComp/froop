.PHONY: check test replay
SESSION = scripts/HeartRate.swift Pulse/LiveSession.swift Pulse/IntervalQuality.swift
WORKOUT = Pulse/WorkoutRoute.swift Pulse/RunHeartRate.swift Pulse/StrengthSet.swift Pulse/RunLog.swift Pulse/RestWindow.swift
ARCHIVE = $(WORKOUT) Pulse/LiveDatabase.swift Pulse/WindowCoverage.swift
SENSORS = scripts/NotificationAudit.swift firmware/bench/Streams.swift firmware/bench/SensorStudy.swift firmware/bench/DetectionEpoch.swift \
    firmware/bench/StoredSummary.swift firmware/bench/ResearchRecord.swift firmware/bench/ElectricalStatus.swift
SWIFTC = swiftc -warnings-as-errors -module-cache-path .build/cache

check: test coach-check

.PHONY: sensor-receiver sensor-check
sensor-receiver:
	@mkdir -p .build
	python3 tests/receiver_timing.py $(SWIFTC) scripts/HeartRate.swift Pulse/IntervalQuality.swift $(ARCHIVE) Pulse/LiveRecorder.swift $(SENSORS) firmware/bench/WearEvents.swift Pulse/SensorTrial.swift Pulse/SensorReview.swift

sensor-check: sensor-receiver
	$(SWIFTC) scripts/NotificationAudit.swift firmware/bench/ElectricalStatus.swift firmware/tests/ElectricalCheck.swift -o .build/electrical-check
	.build/electrical-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) $(SENSORS) firmware/bench/WearEvents.swift Pulse/SensorReview.swift tests/SensorReviewCheck.swift -o .build/sensor-review-check
	.build/sensor-review-check
	$(SWIFTC) scripts/HeartRate.swift $(SENSORS) Pulse/SensorTrial.swift tests/SensorTrialCheck.swift -o .build/sensor-trial-check
	.build/sensor-trial-check

test: sensor-check
	python3 -m unittest discover -s tests -v
	@mkdir -p .build
	$(SWIFTC) scripts/HeartRate.swift tests/HeartRateCheck.swift -o .build/heart-check
	.build/heart-check
	$(SWIFTC) firmware/bench/CalibrationTimeline.swift Pulse/CalibrationSnapshot.swift Pulse/CalibrationLabels.swift Pulse/FeatureMeaning.swift tests/CalibrationSnapshotCheck.swift -o .build/calibration-check
	.build/calibration-check
	$(SWIFTC) $(SESSION) tests/SessionCheck.swift -o .build/session-check
	.build/session-check
	$(SWIFTC) $(SESSION) tests/IntervalQualityCheck.swift -o .build/interval-check
	.build/interval-check
	$(SWIFTC) scripts/NotificationAudit.swift scripts/StorageRange.swift tests/NotificationAuditCheck.swift -o .build/notify-check
	.build/notify-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/SleepTimeline.swift Pulse/StressTimeline.swift Pulse/NightSeries.swift tests/WindowCoverageCheck.swift -o .build/window-check
	.build/window-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/ActivityDay.swift tests/RecordedRunCheck.swift -o .build/recorded-run-check
	.build/recorded-run-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/FITWorkout.swift tests/FITWorkoutCheck.swift -o .build/fit-check
	.build/fit-check
	$(SWIFTC) $(SESSION) $(WORKOUT) tests/RestWindowCheck.swift -o .build/rest-window-check
	.build/rest-window-check
	$(SWIFTC) $(SESSION) $(WORKOUT) Pulse/BehaviorJournal.swift tests/BehaviorJournalCheck.swift -o .build/behavior-journal-check
	.build/behavior-journal-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/RestReview.swift tests/RestReviewCheck.swift -o .build/rest-review-check
	.build/rest-review-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/LiveRecorder.swift tests/ProtectionCheck.swift -o .build/protection-check
	.build/protection-check
	$(SWIFTC) scripts/RunCandidate.swift tests/RunCandidateCheck.swift -o .build/run-candidate-check
	.build/run-candidate-check
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/HeartExport.swift Pulse/LiveRecorder.swift tests/LiveDatabaseCheck.swift -o .build/live-db-check
	.build/live-db-check
	$(SWIFTC) tests/retired/RunDetection.swift tests/RunDetectionCheck.swift -o .build/run-detection-check
	.build/run-detection-check
	$(SWIFTC) Pulse/WorkoutRoute.swift tests/WorkoutRouteCheck.swift -o .build/workout-route-check
	.build/workout-route-check
	$(SWIFTC) $(SESSION) $(WORKOUT) Pulse/ActivityDay.swift Pulse/HomeLayout.swift tests/RunLogCheck.swift -o .build/run-log-check
	.build/run-log-check
	$(SWIFTC) $(SESSION) Pulse/RunHeartRate.swift tests/RunHeartRateCheck.swift -o .build/run-heart-check
	.build/run-heart-check
	$(SWIFTC) tests/retired/HealthSummary.swift tests/HealthSummaryCheck.swift -o .build/health-summary-check
	.build/health-summary-check
	$(SWIFTC) tests/retired/HealthSummary.swift tests/retired/HealthReader.swift tests/HealthAccessCheck.swift -o .build/health-access-check
	.build/health-access-check
	$(SWIFTC) $(SESSION) $(WORKOUT) Pulse/StravaAPI.swift tests/StravaCheck.swift -o .build/strava-check
	.build/strava-check
	plutil -lint Pulse/Pulse.entitlements Pulse/Info.plist Pulse.xcodeproj/project.pbxproj

replay:
	python3 scripts/replay.py

.PHONY: simulator iphone
simulator iphone:
	xcodebuild -quiet -project Pulse.xcodeproj -scheme Pulse -configuration Debug -destination 'generic/platform=iOS$(if $(filter simulator,$@), Simulator,)' -derivedDataPath .build/Pulse CODE_SIGNING_ALLOWED=NO build

.PHONY: ui
ui:
	@test -n "$(SIMULATOR_ID)" || { echo "Select an empty iPhone simulator with SIMULATOR_ID"; exit 2; }
	xcodebuild -quiet -project Pulse.xcodeproj -scheme Pulse -destination "platform=iOS Simulator,id=$(SIMULATOR_ID)" -parallel-testing-enabled NO test

.PHONY: overnight
overnight:
	@mkdir -p .build
	$(SWIFTC) $(SESSION) $(ARCHIVE) Pulse/HeartExport.swift tests/OvernightCheck.swift -o .build/overnight
	.build/overnight

.PHONY: coach-check
coach-check:
	@mkdir -p .build
	$(SWIFTC) Pulse/CoachAccount.swift tests/CoachAccountCheck.swift -o .build/coach-account-check
	.build/coach-account-check
	$(SWIFTC) Pulse/CoachCallback.swift tests/CoachCallbackCheck.swift -o .build/coach-callback-check
	.build/coach-callback-check
	$(SWIFTC) Pulse/CoachTransport.swift tests/CoachTransportCheck.swift -o .build/coach-transport-check
	.build/coach-transport-check
	$(SWIFTC) Pulse/CoachRetrieval.swift tests/CoachRetrievalCheck.swift -o .build/coach-retrieval-check
	.build/coach-retrieval-check
