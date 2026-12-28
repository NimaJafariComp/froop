import Foundation

@main struct FeatureCheck {
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        cal.firstWeekday = 2
        return cal
    }

    static let day = calendar.date(from: DateComponents(year: 2024, month: 2, day: 20))!
    static func at(_ seconds: Int) -> Date { day.addingTimeInterval(Double(seconds)) }
    static func span(_ begin: Int, _ end: Int) -> DateInterval { DateInterval(start: at(begin), end: at(end)) }

    static func workout(_ offset: Int) -> RunRecord {
        var effort = RunEffort(zones: nil)
        for (second, bpm) in [(0, 100), (1, 120), (3, 130), (9, 120)] {
            effort.receive(bpm: bpm, elapsed: Double(second), startsSegment: false)
        }
        return RunRecord(start: at(offset), end: at(offset + 10), seconds: 10, source: .timer, effort: effort)
    }

    private static func opticalPairActivity() {
        func frame(_ i: UInt8, on: Bool = true, hz: UInt8 = 25, stored: Bool = false,
                   edit: (inout [UInt8]) -> Void = { _ in }) -> OpticalFrame {
            var bytes = [UInt8](repeating: 0, count: 2140)
            bytes[8...11] = [stored ? 47 : 43, 20, hz == 25 ? 129 : 0, i]
            bytes[15] = i
            bytes[23] = hz
            bytes[26] = hz
            for base in [448, 870] {
                bytes[base] = on ? hz : 0
                bytes[base + 1] = base == 448 ? 3 : 2
                bytes[base + 2] = i // changing drive, fixed selector
                bytes[base + 7] = 1
                bytes[base + 14] = 2
                bytes[base + 21] = 11
                bytes[base + 221] = 12
            }
            edit(&bytes)
            return OpticalFrame(bytes[...])!
        }
        precondition(frame(1).inputs == [1, 2, 3, 6, 5] && frame(1, hz: 50).inputs == [1, 2, 3, 4, 5])
        for hz: UInt8 in [25, 50] {
            var activity = OpticalFrame.PairActivity()
            for i: UInt8 in 1...23 {
                activity.add(frame(i, on: i != 1 && i != 23, hz: hz, stored: hz == 50), channel: 4)
                if i < 23 { precondition(activity.boundedRuns == 0) }
            }
            precondition(activity.pairedFrames == 21 && activity.screenedFrames == 21)
            precondition(activity.longestRun == 21 && activity.longestBoundedRun == 21 && activity.boundedRuns == 1)
            activity.interrupt()
            activity.add(frame(1), channel: 4)
            activity.add(frame(1), channel: 4)
            precondition(activity.screenedFrames == 21 && activity.boundedRuns == 1)
        }
        for bad in [frame(3) { $0[447] = 1 }, frame(3) { $0[448] = 24 }, frame(3) { $0[449] = 2 },
                    frame(3) { $0[469...472] = [255, 255, 7, 0] }, frame(3) { $0[23] = 50 },
                    frame(3) { $0[19] = 1 }, frame(3) { $0[875] = 1 }, frame(3) { $0[870] = 0 }] {
            var activity = OpticalFrame.PairActivity()
            for f in [frame(1, on: false), frame(2), bad, frame(4), frame(5, on: false)] {
                activity.add(f, channel: 4)
            }
            precondition(activity.screenedFrames == 2 && activity.longestRun == 1 && activity.boundedRuns == 0)
        }
        for split in [frame(3, stored: true), frame(3) { $0[455] = 3 }, frame(4), frame(3, hz: 50)] {
            var activity = OpticalFrame.PairActivity()
            for f in [frame(1, on: false), frame(2), split, frame(5, on: false)] { activity.add(f, channel: 4) }
            precondition(activity.longestRun == 1 && activity.boundedRuns == 0)
        }
    }

    static func main() throws {
        opticalPairActivity()
        try workouts()
        try workoutDetection()
        sleepDetection()
        SleepMetricsCheck.check()
        SleepReconciliationCheck.check()
        SleepNeedCheck.check()
        RestingStudyCheck.check()
        CuffCalibrationCheck.check()
        WorkoutReconciliationCheck.check()
        SetMotionCheck.check()
        HealthMonitorCheck.check()
        RecoveryStudyCheck.check()
        try BehaviorStudyCheck.check()
        StressStudyCheck.check()
        StressSummaryCheck.check()
        stageStudy()
        EnergyStudyCheck.check()
        AerobicStudyCheck.check()
        HealthspanStudyCheck.check()
        RhythmStudyCheck.check()
        CycleContextCheck.check()
        NutritionLogCheck.check()
        GoalCheckInCheck.check()
        try TravelReviewCheck.check()
        try HabitGoalsCheck.check()
        LevelHistoryCheck.check()
        RideImportCheck.check()
        ScaleImportCheck.check()
        CommunityReviewCheck.check()
        PartnerReviewCheck.check()
        LabDocumentReviewCheck.check()
        CyclePartnerReviewCheck.check()
        SessionExchangeCheck.check()
        MemberServiceReviewCheck.check()
        try planning()
        try journalResponses()
        try review()
        try displays()
        signals()
        calibration()
        calibrationActions()
        checklistCalibration()
        print("Local feature checks passed. Synthetic records only. No sensor, service or clinical qualification.")
    }

    static func calibrationActions() {
        typealias T = CalibrationTimeline
        func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: day)! }
        let nights = (0..<20).map { T.Night(id: String($0), wake: date(-$0), kind: .recovery, timeInBed: 18000) }
        let timeline = T(asOf: day, calendar: calendar, nights: nights + [
            .init(id: "88", wake: date(-88), kind: .recovery)
        ])
        for feature in T.Feature.allCases {
            precondition(!timeline.progress(for: feature).canShowResult)
            for evidence: T.Evidence in [.syncing, .ineligible, .missingSignal, .expired, .pending] {
                precondition(!timeline.progress(for: feature, evidence: evidence).canShowResult)
            }
        }
        var setup = T.Setup()
        setup.ageInYears = 30
        func status(_ feature: T.Feature) -> T.Progress {
            timeline.progress(for: feature, evidence: .available, setup: setup)
        }
        precondition(status(.bloodPressure).action == .questionnaire)
        setup.questionnaireCompleted = true
        setup.cuffReadings = [at(-119), at(-60), day]
        precondition(!status(.bloodPressure).canShowResult)
        setup.cuffReadings = [at(-120), at(-60), day]
        precondition(status(.bloodPressure).canShowResult)
        setup.cuffReadings = [date(-32), date(-31), date(-31), date(1)]
        precondition(status(.bloodPressure).action == .cuffReading)
        precondition(!status(.bloodPressure).canShowResult)
        setup.cuffReadings.append(date(-30))
        precondition(status(.bloodPressure).phase == .recalibrationDue && status(.bloodPressure).canShowResult)
        precondition(timeline.progress(for: .bloodPressure, evidence: .pending, setup: setup).phase == .pending)
        precondition(timeline.progress(for: .bloodPressure, evidence: .expired, setup: setup).action == .recalibrate)
        setup.cuffReadings.append(day)
        precondition(status(.bloodPressure).phase == .ready)
        let short = T(asOf: day, calendar: calendar, nights: [
            .init(id: "short", wake: day, kind: .recovery, timeInBed: 17999)
        ])
        let overnight = short.progress(for: .bloodPressure, evidence: .available, setup: setup)
        precondition(!overnight.canShowResult && overnight.action == .moreTimeInBed)
        precondition(status(.ecg).action == .ecgSetup && !status(.rhythm).canShowResult)
        setup.ecgOnboarded = true
        precondition(timeline.progress(for: .ecg, evidence: .pending, setup: setup).phase == .pending)
        precondition(status(.ecg).action == .recordECG && !status(.rhythm).canShowResult)
        setup.screeningEnabled = true
        precondition(status(.rhythm).phase == .ready)
        for i in 1...10 { setup.answers[date(-i)] = i <= 5 }
        precondition(status(.behaviorInsights).canShowResult && status(.behaviorInsights).phase == .personalizing)
        setup.behaviorMode = .recoveryImpact
        precondition(!status(.behaviorInsights).canShowResult && status(.behaviorInsights).missing == [.pairedOutcomes])
        for i in 1...10 { setup.outcomeByAnswer[date(-i)] = String(i - 1) }
        setup.outcomeByAnswer[date(-1)] = "1"
        precondition(!status(.behaviorInsights).canShowResult)
        setup.outcomeByAnswer[date(-1)] = "0"
        precondition(status(.behaviorInsights).canShowResult)
        setup.answers[date(-9).addingTimeInterval(3600)] = true
        precondition(!status(.behaviorInsights).canShowResult)
        setup.answers.removeValue(forKey: date(-9).addingTimeInterval(3600))
        setup.answers.removeValue(forKey: date(-9))
        setup.answers[date(-90)] = false
        precondition(!status(.behaviorInsights).canShowResult)
        setup.answers[date(-89)] = false
        setup.outcomeByAnswer[date(-89)] = "88"
        precondition(status(.behaviorInsights).canShowResult)
        setup.behaviorMode = .general
        precondition(!status(.behaviorInsights).canShowResult)
        setup.cycleConfigured = true
        setup.lastCycleLog = calendar.date(byAdding: .month, value: -6, to: day)
        precondition(status(.cycleInsights).action == .logCycle)
        setup.lastCycleLog = day
        precondition(status(.cycleInsights).canShowResult && !status(.symptomPredictions).canShowResult)
        setup.regularCycleLogged = true
        setup.recentSymptomsLogged = true
        precondition(status(.symptomPredictions).canShowResult)
        let rolling = T(asOf: day, calendar: calendar, nights: Array(nights.suffix(13)) +
            [.init(id: "edge", wake: date(-20), kind: .rejected)])
        precondition(rolling.progress(for: .vo2Max).requirements.first?.earliestNights == 1)
        let expires = T(asOf: day, calendar: calendar, nights: Array(nights.prefix(12)) +
            [.init(id: "edge", wake: date(-20), kind: .sleep)])
        precondition(expires.progress(for: .vo2Max).requirements.first?.earliestNights == 2)
    }

    static func workouts() throws {
        let log = RunLog(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: log.folder) }
        let one = workout(0), two = workout(30)
        let saved = try log.save(one)
        let request = "change my run to walk"
        precondition(WorkoutEdit(request: request, day: day, calendar: calendar, records: [one, two]) == nil)
        let edit = WorkoutEdit(request: request, day: day, calendar: calendar, records: saved)!
        let cancelled = try edit.apply(to: log, confirmed: false)
        precondition(cancelled == nil && (try? log.read()) == saved)
        let applied = try edit.apply(to: log, confirmed: true)
        precondition(applied?.sport == .walk && (try? edit.apply(to: log, confirmed: true)) == nil)
        let undone = try edit.undo(in: log, confirmed: true)
        precondition(undone?.sport == .run && undone?.effort == one.effort)
        let summary = WorkoutInsights(one)!
        precondition(summary.value(.maximum) == 130 && summary.value(.minimum) == 100)
        precondition(summary.value(.mean) == 340.0 / 3 && summary.value(.unobservedSeconds) == 7)
        precondition(summary.value(.zoneSeconds(1)) == nil)
        let live = WorkoutOverlay.svg(sport: .run, capture: at(8), started: day, latest: (at(7), 80))!
        let stale = WorkoutOverlay.svg(sport: .run, capture: at(8), started: day, latest: (at(5), 80))!
        precondition(live.contains("80 bpm") && !live.contains(" m<") && !stale.contains("bpm"))
        precondition(!live.contains("latitude") && !live.contains("longitude"))
        let set = StrengthSet(exercise: "Row", reps: "6", unit: .kg, weight: "50")!
        precondition(set.estimatedMaximumKg == 60)
        precondition(StrengthSet(exercise: "Row", reps: "13", unit: .kg, weight: "50")!.estimatedMaximumKg == nil)
        precondition(StrengthSet(exercise: "Pull", reps: "1", unit: .bodyweight, weight: "")!.estimatedMaximumKg == nil)
        var lifted = one.labeled(.strength)
        let second = set.repeated()
        lifted.strengthSets = [set, second]
        var links = ExerciseLinks(workout: lifted)
        precondition(!links.set(set.id, to: span(0, 11), current: lifted, confirmed: true))
        precondition(links.set(set.id, to: span(1, 4), current: lifted, confirmed: true))
        precondition(!links.set(second.id, to: span(3, 6), current: lifted, confirmed: true))
        precondition(links.set(second.id, to: span(4, 8), current: lifted, confirmed: true))
        precondition(links.set(set.id, to: nil, current: lifted, confirmed: true))
        let routine = StrengthRoutine(goal: "A", groups: [[.init(name: "Row", equipment: ["band"]),
                                                          .init(name: "Squat", equipment: [])]])
        let selected: Set<String> = ["Row", "Squat"]
        precondition(routine.lastSets(before: at(10), records: [lifted]) == ["Row": second])
        precondition(routine.lastSets(before: at(9), records: [lifted])?.isEmpty == true)
        precondition(routine.lastSets(before: at(30), records: [lifted, lifted]) == nil)
        precondition(routine.plan(for: "A", available: [], selected: selected, rounds: 2) == nil)
        precondition(routine.plan(for: "A", available: ["band"], selected: selected, rounds: 2) ==
                     [["Row", "Squat"], ["Row", "Squat"]])
        var progress = RoutineProgress(order: ["Row", "Row"])
        precondition(progress.record(set) && !progress.record(set))
        let encoded = try JSONEncoder().encode(progress)
        var resumed = try JSONDecoder().decode(RoutineProgress.self, from: encoded)
        precondition(!resumed.record(StrengthSet(exercise: "Squat", reps: "1", unit: .bodyweight, weight: "")!))
        precondition(resumed.record(second) && resumed.next == nil && !resumed.record(set.repeated()))
        precondition(!RoutineProgress(order: ["Row"], completed: [set, second]).valid)
    }

    static func planning() throws {
        let spring = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        let fall = calendar.date(from: DateComponents(year: 2024, month: 11, day: 3))!
        func plan(_ date: Date, _ hour: Int) -> SleepPlan? {
            SleepPlan(on: date, hour: hour, minute: 30, duration: 28800, calendar: calendar)
        }
        precondition(plan(spring, 2) == nil && plan(fall, 1) == nil)
        let sleep = plan(spring, 7)!
        precondition(sleep.wake.timeIntervalSince(sleep.bedtime) == 28800)
        precondition(calendar.component(.hour, from: sleep.bedtime) == 22)
        let journal = BehaviorJournal()
        precondition(sleep.review(at: sleep.wake, journal: journal, calendar: calendar) == nil)
        precondition(sleep.review(at: sleep.bedtime, journal: journal, calendar: calendar)?.remaining == 0)
        let week = ActivityPeriod(containing: day, unit: .weekOfYear, calendar: calendar,
                                  records: [workout(0), workout(0)], coveredDays: [day], journal: journal)!
        precondition(week.sessions.count == 1 && week.missingDays.count == 6 && week.sessionsPerDay == nil)
        var goal = WeeklyGoal(on: day, calendar: calendar)!
        precondition(goal.revise(.init(changed: day, sessions: 1, sleepNights: 3)))
        precondition(goal.revise(.init(changed: at(5), sessions: 3, sleepNights: 5)))
        let status = goal.progress(week, qualifiedSleepGoals: [day, at(100)])!
        precondition(status.nights == 1 && status.goal.sessions == 3 && goal.history.count == 2)
        let copy = try JSONDecoder().decode(WeeklyGoal.self, from: JSONEncoder().encode(goal))
        precondition(copy.progress(week, qualifiedSleepGoals: [])?.sessions == 1 && copy.history == goal.history)
        for (unit, n) in [(Calendar.Component.month, 29), (.year, 366)] {
            let period = ActivityPeriod(containing: day, unit: unit, calendar: calendar, records: [],
                                        coveredDays: [], journal: journal)!
            precondition(period.days.count == n && period.missingDays.count == n && period.journalDays == 0)
        }
        func month(_ offset: Int, complete: Bool) -> ActivityPeriod {
            let date = calendar.date(byAdding: .month, value: offset, to: day)!
            let start = calendar.dateInterval(of: .month, for: date)!.start
            let dates = (0..<31).map { calendar.date(byAdding: .day, value: $0, to: start)! }
            return ActivityPeriod(containing: date, unit: .month, calendar: calendar, records: [workout(0)],
                                  coveredDays: complete ? Set(dates) : [], journal: journal)!
        }
        let february = month(0, complete: true)
        precondition(february.change(from: month(-1, complete: true))?.sessionsPerDay == 1.0 / 29)
        precondition(february.change(from: month(-1, complete: false)) == nil)
        precondition(february.change(from: month(-2, complete: true)) == nil)
        PlatformReviewCheck.check(month: month)
        let match = ActivityCommitment.suggest(sport: .run, eligible: [span(0, 60)], now: day, duration: 10,
                                               conflicts: [span(0, 25), span(20, 30)], weatherKnown: false)!
        precondition(!match.weatherKnown && match.completed(by: [workout(0), workout(30)], accepted: true) == at(30))
        precondition(match.completed(by: [workout(30)], accepted: false) == nil)
        precondition(match.completed(by: [workout(30).labeled(.walk)], accepted: true) == nil)
        let entry = RecoveryCalendar.Entry(sleep: span(-1000, 0), score: 0, inputs: ["fixture": 1])
        let book = RecoveryCalendar([entry], calendar: calendar)!
        precondition(book[at(-1)] == nil && book[day]?.score == 0)
        precondition(RecoveryCalendar([entry, entry], calendar: calendar) == nil)
        precondition(book.following(WorkoutInsights(workout(-1500))!) == entry)
        precondition(book.following(WorkoutInsights(workout(-500))!) == nil)
    }

    static func journalResponses() throws {
        func reopen<T: Codable>(_ value: T) throws -> T {
            try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
        }
        let spring = calendar.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        let late = spring.addingTimeInterval(23 * 3600 - 1)
        let midnight = late.addingTimeInterval(1)
        var original = BehaviorJournal()
        let old = try original.define(prompt: "Amount?", unit: "cups", requiresAmount: true)
        try original.set(.init(yes: true, amount: 2), for: old, on: day, calendar: calendar)
        let q = try original.define(prompt: "Volume?", unit: "ml", requiresAmount: true, replacing: old)
        var review = JournalReview(journal: original)
        precondition(review.response(for: q, on: late, calendar: calendar) == .missing)
        try review.set(.declined, for: q, on: late, calendar: calendar)
        review = try reopen(review)
        precondition(review.response(for: q, on: spring, calendar: calendar) == .declined)
        precondition(review.response(for: q, on: midnight, calendar: calendar) == .missing)
        precondition(review.journal.answer(for: q, on: late, calendar: calendar) == nil)
        do { try review.set(.yes(amount: nil), for: q, on: late, calendar: calendar); preconditionFailure() }
        catch BehaviorJournal.Failure.invalid {}
        do { try review.set(.declined, for: old, on: spring, calendar: calendar); preconditionFailure() }
        catch BehaviorJournal.Failure.stale {}
        let future = calendar.date(byAdding: .day, value: 1, to: Date.now)!
        do { try review.set(.declined, for: q, on: future, calendar: calendar); preconditionFailure() }
        catch BehaviorJournal.Failure.future {}
        precondition(review.response(for: q, on: late, calendar: calendar) == .declined)
        for response in [JournalReview.Response.no, .yes(amount: 250), .declined, .missing] {
            try review.set(response, for: q, on: spring, calendar: calendar)
            review = try reopen(review)
            precondition(review.response(for: q, on: late, calendar: calendar) == response)
            precondition(review.response(for: old, on: day, calendar: calendar) == .yes(amount: 2))
        }

        typealias Night = CalibrationTimeline.Night
        let now = midnight.addingTimeInterval(3600)
        let sleep = Night(id: "main", wake: midnight, kind: .sleep)
        let correction = Night(id: "main", wake: now, kind: .sleep)
        let other = Night(id: "other", wake: midnight, kind: .recovery)
        let nap = Night(id: "nap", wake: now, kind: .nap)
        var prompt = JournalPrompt()
        func take(_ nights: [Night], _ processed: Night?) -> Date? {
            prompt.takeYesterday(asOf: now, calendar: calendar, nights: nights, verifiedProcessed: processed)
        }
        precondition(take([], nil) == nil && take([sleep], nil) == nil && take([nap], nap) == nil)
        for invalid in [Night(id: "past", wake: late, kind: .sleep),
                        Night(id: "future", wake: now.addingTimeInterval(1), kind: .sleep),
                        Night(id: "rejected", wake: midnight, kind: .rejected)] {
            precondition(take([invalid], invalid) == nil)
        }
        precondition(take([correction], sleep) == nil && take([sleep, correction], sleep) == nil)
        precondition(take([sleep, other], sleep) == nil && take([sleep], other) == nil)
        for excluded in [CalibrationTimeline.Feature.journal, .sleepDetection] {
            var blocked = sleep
            blocked.excluded = [excluded]
            precondition(take([blocked], blocked) == nil)
        }
        precondition(take([sleep, sleep, nap], sleep) == spring)
        prompt = try reopen(prompt)
        precondition(take([sleep], sleep) == nil && take([correction], correction) == nil && take([other], other) == nil)
        let fall = calendar.date(from: DateComponents(year: 2024, month: 11, day: 3))!
        let next = fall.addingTimeInterval(25 * 3600)
        let moved = Night(id: sleep.id, wake: next, kind: .sleep)
        let recovered = Night(id: "fall", wake: next, kind: .recovery)
        precondition(prompt.takeYesterday(asOf: next, calendar: calendar, nights: [moved], verifiedProcessed: moved) == nil)
        precondition(prompt.takeYesterday(asOf: next, calendar: calendar, nights: [recovered],
                                          verifiedProcessed: recovered) == fall)
    }

    static func review() throws {
        var journal = BehaviorJournal()
        let q = try journal.define(prompt: "Quantity?", unit: "cups", requiresAmount: true)
        func draft(_ words: String, _ consent: Bool = true) -> JournalProposal? {
            JournalProposal(text: words, fromSpeech: true, speechConsent: consent, question: q,
                            day: day, calendar: calendar, journal: journal)
        }
        precondition(draft("2 cups", false) == nil && draft("2 or 3 cups") == nil && draft("yes") == nil)
        let request = draft("I had 2 cups")!
        try request.apply(to: &journal, confirmed: false)
        precondition(journal.loggedDays.isEmpty)
        try request.apply(to: &journal, confirmed: true, correction: .init(yes: true, amount: 3))
        precondition(journal.answer(for: q, on: day, calendar: calendar)?.amount == 3)
        do { try request.apply(to: &journal, confirmed: true); preconditionFailure() }
        catch BehaviorJournal.Failure.stale {}
        let privacy = StatVisibility(selected: ["hr", "sleep"], hidden: [span(1, 3)], authorized: [.widget: ["hr"]])
        precondition(privacy.visible(on: .widget, at: day) == ["hr"])
        precondition(privacy.visible(on: .widget, at: at(2)).isEmpty && privacy.visible(on: .local, at: at(3)).count == 2)
        precondition(privacy.visible(on: .publicProfile, at: day).isEmpty)
        let grant = ServiceGrant(provider: "example", access: .paid, scopes: ["summary"], issued: day,
                                 expires: at(50), revoked: at(30))
        precondition(grant.access(for: "example", scope: "summary", at: day) == .paid)
        precondition(grant.access(for: "example", scope: "live", at: day) == nil)
        precondition(grant.access(for: "example", scope: "summary", at: at(30)) == nil)
        var review = AccountReview(scope: .local, action: .deletion)
        review.review(scope: .local, confirmed: false)
        review.review(scope: .provider("example"), confirmed: true)
        precondition(!review.confirmed)
        precondition(AccountReview.diagnostic(issue: .app, connected: true, recording: false).contains("Collection off"))
    }

    static func displays() throws {
        let privacy = StatVisibility(selected: ["hr", "battery", "sleep"], hidden: [span(5, 8)],
                                     authorized: [.widget: ["hr"], .lockScreen: ["battery"],
                                                  .liveActivity: ["hr"], .report: ["sleep"]])
        func display(_ surface: StatVisibility.Surface, _ time: Int, online: Bool = true,
                     start: Date? = day, stamp: Int = 3) -> DisplaySnapshot? {
            DisplaySnapshot.make(surface: surface, privacy: privacy, now: at(time),
                                 sessionStart: start, connected: online, latest: (at(stamp), 70),
                                 battery: (day, 65))
        }
        precondition(display(.widget, 4)?.bpm == 70 && display(.widget, 4)?.battery == nil)
        precondition(display(.lockScreen, 4)?.bpm == nil && display(.lockScreen, 4)?.battery == 65)
        precondition(display(.widget, 5) == nil && display(.widget, 8, stamp: 7) == nil)
        precondition(display(.widget, 4, online: false) == nil && display(.widget, 9) == nil)
        precondition(display(.liveActivity, 4, start: nil) == nil && display(.liveActivity, 4)?.bpm == 70)
        precondition(display(.lockScreen, 3600) == nil)
        let points = [TrendReport.Point(day: at(-86400 * 40), value: 6),
                      .init(day: at(-1), value: 8), .init(day: day, value: 12), .init(day: at(86400), value: 1)]
        func report(_ days: Int, _ values: [TrendReport.Point], _ confirmed: Bool = true) -> [TrendReport.Summary]? {
            TrendReport.prepare(["hr": points, "sleep": values], days: days, now: at(86410),
                                calendar: calendar, privacy: privacy, confirmed: confirmed)
        }
        precondition(report(30, points)?.first?.mean == 8 && report(180, points)?.first?.mean == 7)
        precondition(report(180, points)?.first?.coveredDays == 2 && report(30, points)?.count == 1)
        precondition(report(30, points + [points[1]])!.isEmpty && report(30, points, false) == nil)
        precondition(report(30, [])!.isEmpty && report(7, points) == nil)
        var alerts = NotificationHistory()
        precondition(!alerts.link(online: false, enabled: true, permitted: true))
        for allowed in [false, true, true] {
            precondition(!alerts.link(online: true, enabled: true, permitted: true))
            precondition(alerts.link(online: false, enabled: true, permitted: allowed) == allowed)
            precondition(!alerts.link(online: false, enabled: true, permitted: true))
        }
        let entry = RecoveryCalendar.Entry(sleep: span(-100, 0), score: 0, inputs: ["fixture": 2])
        precondition(!alerts.daily(entry, calendar: calendar, now: day, enabled: false, permitted: true))
        precondition(alerts.daily(entry, calendar: calendar, now: day, enabled: true, permitted: true))
        let saved = try JSONEncoder().encode(alerts)
        var restored = try JSONDecoder().decode(NotificationHistory.self, from: saved)
        precondition(!restored.daily(entry, calendar: calendar, now: at(2), enabled: true, permitted: true))
        let units = UnitPreference.customary
        precondition(units.mass(fromKilograms: units.kilograms(fromMass: 1)) == 1)
        precondition(units.distance(fromMeters: 1609.344) == 1 && units.temperature(fromCelsius: 0) == 32)
        precondition(UnitPreference.metric.distance(fromMeters: 1000) == 1)
    }

    static func signals() {
        let charge = ChargingCoverage(window: span(0, 10), charging: span(2, 7),
                                      validReceipts: [day, at(1), at(6), at(8)])!
        precondition(charge.gaps == [span(1, 6), span(8, 10)] && charge.missingWhileCharging == 4)
        let series = [ActivationSummary.Epoch(interval: span(0, 2), activation: 2, lowMotion: true, goodContact: true),
                      .init(interval: span(2, 4), activation: 1, lowMotion: false, goodContact: true),
                      .init(interval: span(4, 8), activation: 1, lowMotion: true, goodContact: true)]
        let activation = ActivationSummary(window: span(0, 10), epochs: series, excluded: [span(5, 6)])!
        precondition(activation.mean == 2 && activation.missing == 8)
        precondition(ActivationSummary(window: span(0, 10), epochs: [], excluded: [])?.mean == nil)
        precondition(ActivationSummary(window: span(0, 10), epochs: series.reversed(), excluded: []) == nil)
        var readings = (1...60).map { n in
            FactorChange.Reading(day: calendar.date(byAdding: .day, value: -n, to: day)!,
                                 definition: "v1", unit: "min", value: n <= 30 ? 12 : 10)
        }
        readings.insert(.init(day: day, definition: "v2", unit: "s", value: 0), at: 0)
        let change = FactorChange(readings: readings, endingBefore: day, calendar: calendar, baselineDays: 30)!
        precondition(change.recent == 12 && change.baseline == 10)
        readings.removeLast()
        precondition(FactorChange(readings: readings, endingBefore: day, calendar: calendar, baselineDays: 30) == nil)
        let cycles = [CycleHistory(start: day, nextStart: at(86400 * 28), symptoms: [1: true]),
                      CycleHistory(start: at(86400 * 28), nextStart: at(86400 * 55), symptoms: [1: false])]
        precondition(CycleHistory.recurrence(cycles, day: 1, calendar: calendar, consent: true)?.reported == 1)
        precondition(CycleHistory.recurrence(cycles, day: 1, calendar: calendar, consent: false) == nil)
        let reading = ReviewedMarker(source: "fixture", collected: day, marker: "x", unit: "u", value: 1)
        precondition(reading.aligned(to: span(0, 10), marker: "x", unit: "u") == reading)
        precondition(reading.aligned(to: span(-10, 0), marker: "x", unit: "u") == nil)
    }
}
