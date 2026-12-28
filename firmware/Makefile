SWIFT = swiftc -warnings-as-errors -module-cache-path .build/cache
.PHONY: check-features check-export
LOCAL_INPUTS = ../scripts/HeartRate.swift ../Pulse/LiveSession.swift ../Pulse/IntervalQuality.swift \
    ../Pulse/WorkoutRoute.swift ../Pulse/RunHeartRate.swift ../Pulse/StrengthSet.swift ../Pulse/RunLog.swift \
    ../Pulse/RestWindow.swift ../Pulse/SleepTimeline.swift ../Pulse/BehaviorJournal.swift ../Pulse/HomeLayout.swift \
    ../Pulse/StressTimeline.swift ../Pulse/LiveDatabase.swift ../Pulse/WindowCoverage.swift
FEATURES = bench/CalendarFeatures.swift bench/WorkoutFeatures.swift bench/ReviewFeatures.swift bench/SignalFeatures.swift \
    bench/CalibrationTimeline.swift bench/DetectionEpoch.swift bench/WorkoutDetection.swift bench/SleepDetection.swift \
    bench/RestingStudy.swift bench/SleepMetrics.swift bench/SleepReconciliation.swift bench/CuffCalibration.swift \
    bench/WorkoutReconciliation.swift bench/SleepNeed.swift bench/SetMotion.swift \
    bench/HealthMonitor.swift bench/RecoveryStudy.swift bench/BehaviorStudy.swift bench/StressStudy.swift \
    bench/StressSummary.swift bench/StageStudy.swift bench/EnergyStudy.swift bench/AerobicStudy.swift \
    bench/HealthspanStudy.swift bench/RhythmStudy.swift bench/CycleContext.swift bench/NutritionLog.swift bench/GoalCheckIn.swift \
    bench/TravelReview.swift bench/HabitGoals.swift bench/LevelHistory.swift bench/RideImport.swift bench/ScaleImport.swift \
    bench/CommunityReview.swift bench/PartnerReview.swift bench/LabDocumentReview.swift bench/PlatformReview.swift \
    bench/ThermalStudy.swift bench/CyclePartnerReview.swift bench/SessionExchange.swift bench/MemberServiceReview.swift
check-features:
	@mkdir -p .build
	xcrun --sdk iphoneos $(SWIFT) -swift-version 5 -typecheck -target arm64-apple-ios26.0 \
	    -sdk "$$(xcrun --sdk iphoneos --show-sdk-path)" $(LOCAL_INPUTS) $(FEATURES)
	$(SWIFT) $(LOCAL_INPUTS) $(FEATURES) ../scripts/NotificationAudit.swift bench/Streams.swift bench/SensorStudy.swift \
	    tests/FeatureCheck.swift tests/CalibrationCheck.swift \
	    tests/WorkoutDetectionCheck.swift tests/SleepDetectionCheck.swift \
	    tests/RestingStudyCheck.swift tests/SleepMetricsCheck.swift tests/SleepReconciliationCheck.swift \
	    tests/CuffCalibrationCheck.swift tests/WorkoutReconciliationCheck.swift tests/SleepNeedCheck.swift tests/SetMotionCheck.swift \
	    tests/HealthMonitorCheck.swift tests/RecoveryStudyCheck.swift tests/BehaviorStudyCheck.swift \
	    tests/StressStudyCheck.swift tests/StressSummaryCheck.swift tests/StageStudyCheck.swift \
	    tests/EnergyStudyCheck.swift tests/AerobicStudyCheck.swift tests/HealthspanStudyCheck.swift \
	    tests/RhythmStudyCheck.swift tests/CycleContextCheck.swift tests/NutritionLogCheck.swift \
	    tests/GoalCheckInCheck.swift tests/TravelReviewCheck.swift tests/HabitGoalsCheck.swift tests/LevelHistoryCheck.swift \
	    tests/RideImportCheck.swift tests/ScaleImportCheck.swift tests/CommunityReviewCheck.swift \
	    tests/PartnerReviewCheck.swift tests/LabDocumentReviewCheck.swift tests/PlatformReviewCheck.swift \
	    tests/CyclePartnerReviewCheck.swift tests/SessionExchangeCheck.swift tests/MemberServiceReviewCheck.swift \
	    -o .build/feature-check
	.build/feature-check

EXPORT_INPUTS = $(LOCAL_INPUTS) bench/ExportStudy.swift bench/StrainStudy.swift \
    bench/CalibrationTimeline.swift bench/SleepNeed.swift bench/RecoveryStudy.swift
check-export:
	@mkdir -p .build
	xcrun --sdk iphoneos $(SWIFT) -swift-version 5 -typecheck -target arm64-apple-ios26.0 \
	    -sdk "$$(xcrun --sdk iphoneos --show-sdk-path)" $(EXPORT_INPUTS)
	$(SWIFT) $(EXPORT_INPUTS) tests/ExportStudyCheck.swift -o .build/export-check
	.build/export-check
