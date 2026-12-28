import Foundation

@main
struct RunLogCheck {
    private static func checkActiveEnergy(effort: RunEffort) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = Date(timeIntervalSince1970: 86400)
        let walk = RunRecord(start: midnight - 1800, end: midnight + 1800, seconds: 1800,
                             source: .timer, effort: effort).labeled(.walk)
        func estimate(_ records: [RunRecord], kg: Double = 70) -> ActiveEnergy? {
            ActiveEnergy.workouts(on: midnight, records: records, weightKg: kg,
                                  through: midnight + 3600, calendar: calendar)
        }
        precondition(estimate([]) == nil && estimate([walk], kg: .nan) == nil)
        let clipped = estimate([walk, walk])!
        precondition(clipped.seconds == 900 && abs(clipped.activeKcal - 51.45) < 0.0001 && !clipped.usedGPS)
        precondition(ActiveEnergy.walkingKcal(steps: 2000, stepLengthMeters: 0.75, weightKg: 70) == 52.5)
        precondition(ActiveEnergy.walkingKcal(steps: 0, stepLengthMeters: 0.75, weightKg: 70) == nil)
        precondition(ActiveEnergy.walkingKcal(steps: 10, stepLengthMeters: .infinity, weightKg: 70) == nil)

        var route = WorkoutRoute()
        for i in 0...6 {
            let t = Double(i) * 10
            route.add(elapsed: t, latitude: 0, longitude: Double(i) * 0.00012,
                      horizontalAccuracy: 1, receivedElapsed: t)
        }
        let start = walk.end
        var routed = RunRecord(start: start, end: start + 60, seconds: 60,
                               source: .timer, effort: effort, route: route).labeled(.walk)
        let gps = estimate([routed])!
        precondition(gps.usedGPS && abs(gps.activeKcal - 0.5 * 70 * route.distanceMeters / 1000) < 0.0001)
        precondition(estimate([routed, walk])?.seconds == 960)
        routed.route?.trim(to: 10)
        precondition(estimate([routed])?.usedGPS == false)
        precondition(ActiveEnergy.workouts(on: start, records: [routed], weightKg: 70,
                                           through: start + 30, calendar: calendar) == nil)
    }

    private static func checkRoutes(folder: URL, start: Date) throws {
        let log = RunLog(folder: folder)
        let settings = RunLog.EnergyProfile(kg: 72, stepMeters: 0.74)
        try log.saveEnergyProfile(settings)
        let storedProfile = try log.energyProfile()
        precondition(storedProfile == settings)
        do {
            try log.saveEnergyProfile(.init(kg: -1, stepMeters: nil))
            preconditionFailure("Invalid weight accepted")
        } catch RunLog.Failure.invalid {}
        try log.saveEnergyProfile(nil)
        let removed = try log.energyProfile()
        precondition(removed == nil)
        let clock = ContinuousClock.now
        precondition(RunTimer().route == nil && RunTimer(sport: .strength, trackRoute: true).route == nil)
        var timer = RunTimer(date: start, at: clock, trackRoute: true)
        func position(_ n: Int, _ longitude: Double, age: Double = 0, drift: Double = 0) {
            let stamp = start.addingTimeInterval(Double(n) + drift)
            timer.receivePosition(latitude: 0, longitude: longitude, accuracy: 2,
                                  timestamp: stamp.addingTimeInterval(-age), received: stamp, at: clock + .seconds(n))
        }
        timer.receive(bpm: 80, at: clock, startsSegment: false)
        position(1, 0)
        position(2, 0.0001)
        timer.receive(bpm: 83, at: clock + .seconds(2), startsSegment: false)
        position(3, 0.0002)
        timer.pause(at: clock + .seconds(5), freshSignal: false)
        position(6, 0.0003)
        precondition(timer.route?.points.count == 2 && timer.summary?.route?.coveredSeconds == 1)
        timer.resume(at: clock + .seconds(9))
        position(10, 0.0004, age: 2)
        position(11, 0.0005, drift: 3)
        position(12, 0.0006)
        position(14, 0.0007)
        timer.receive(bpm: 85, at: clock + .seconds(14), startsSegment: false)
        timer.endHeartRate()
        let run = timer.summary!
        precondition(run.valid && run.seconds == 7 && run.route?.coveredSeconds == 3)
        precondition(run.route?.points.map(\.startsSegment) == [true, false, true, false])
        let saved = try log.save(run)[0]
        precondition((try? log.read()) == [run])
        let edited = try log.changeSport(saved, to: .cycling)[0]
        precondition(edited.route == run.route && (try? log.removeRoute(saved)) == nil)
        try log.mark(edited, as: .pending)
        let pending = try log.read()[0]
        let clean = try log.removeRoute(pending)[0]
        precondition(clean.strava == .pending)
        precondition(clean.route == nil && clean.effort == edited.effort && clean.sport == .cycling)
        precondition((try? log.read()) == [clean] && clean.healthSyncVersion == edited.healthSyncVersion)
        let data = try Data(contentsOf: log.file)
        precondition(data.range(of: Data("longitude".utf8)) == nil)
        try log.store([run], at: log.file)
        precondition((try? log.read()) == nil)
        var invalid = run
        var late = invalid.route!
        late.add(elapsed: 16, latitude: 0, longitude: 0.0008, horizontalAccuracy: 2, receivedElapsed: 16)
        invalid.route = late
        precondition(!invalid.valid)
    }

    private static func checkHome(in log: RunLog) throws {
        let original = try Data(contentsOf: log.file)
        let initial = try HomeLayout.read(from: log)
        precondition(initial.visible == [.heartRate, .shortcuts, .summary, .vitals, .stress, .activity, .myDay, .insights, .balance, .streak])
        let oldFile = log.folder.appending(path: "home-v1.json")
        var legacy = HomeLayout(hideMetrics: true, cards: [.streak, .shortcuts, .myDay, .heartRate].map { .init(id: $0) })
        legacy.cards[2].shown = false
        try log.store(legacy, at: oldFile)
        let oldBytes = try Data(contentsOf: oldFile)
        var draft = try HomeLayout.read(from: log)
        precondition(draft.hideMetrics && draft.visible == [.shortcuts])
        draft.hideMetrics = false
        precondition(draft.visible == [.summary, .stress, .vitals, .activity, .insights, .balance, .streak, .shortcuts, .heartRate])
        draft.cards.swapAt(0, 6)
        draft.cards[1].shown = false
        precondition((try? HomeLayout.read(from: log))?.hideMetrics == true)
        draft.weeklyWorkoutDays = 8
        do {
            try draft.save(in: log)
            preconditionFailure("Invalid weekly goal saved")
        } catch RunLog.Failure.invalid {}
        draft.weeklyWorkoutDays = 4
        try draft.save(in: log)
        var reopened = try HomeLayout.read(from: RunLog(folder: log.folder))
        precondition(reopened.weeklyWorkoutDays == 4)
        precondition(reopened.visible == [.streak, .vitals, .activity, .insights, .balance, .summary, .shortcuts, .heartRate])
        precondition((try? Data(contentsOf: oldFile)) == oldBytes)
        reopened.hideMetrics = true
        try reopened.save(in: log)
        precondition((try? HomeLayout.read(from: log))?.visible == [.shortcuts])
        reopened.cards[7].shown = false
        precondition(reopened.visible.isEmpty)
        reopened.cards[0] = reopened.cards[1]
        do {
            try reopened.save(in: log)
            preconditionFailure("Duplicate Home card saved")
        } catch RunLog.Failure.invalid {}
        precondition((try? HomeLayout.read(from: log))?.hideMetrics == true)
        let file = log.folder.appending(path: "home-v2.json")
        try log.store(reopened, at: file)
        precondition((try? HomeLayout.read(from: log)) == nil)
        try Data("incomplete".utf8).write(to: file)
        precondition((try? HomeLayout.read(from: log)) == nil)
        try FileManager.default.removeItem(at: file)
        legacy.cards[0] = legacy.cards[1]
        try log.store(legacy, at: oldFile)
        precondition((try? HomeLayout.read(from: log)) == nil)
        precondition((try? Data(contentsOf: log.file)) == original)
    }

    private static func checkTimerArchive(folder: URL, start: Date) throws {
        let log = RunLog(folder: folder)
        let clock = ContinuousClock.now
        typealias Archive = RunRecord.TimerArchive
        let first = Archive(recording: 9, firstOrdinal: 6)
        let second = Archive(recording: 9, firstOrdinal: 7)
        let third = Archive(recording: 9, firstOrdinal: 8)
        func draft(_ one: Archive?, _ two: Archive?, _ three: Archive?) -> RunTimer {
            var timer = RunTimer(date: start, at: clock)
            timer.receive(bpm: 84, at: clock, startsSegment: false, archive: one)
            timer.receive(bpm: 89, at: clock + .seconds(1), startsSegment: false, archive: two)
            timer.receive(bpm: 90, at: clock + .seconds(2), startsSegment: true, archive: three)
            timer.pause(at: clock + .seconds(3))
            return timer
        }
        var timer = draft(first, second, third)
        let item = timer.summary!
        precondition(item.timerArchive == first && item.effort?.count == 3 && item.effort?.tracked == 1)
        let saved = try log.save(item)[0]
        precondition(saved == item && (try? log.read()) == [item])
        let edited = try log.changeSport(saved, to: .hike)[0]
        precondition(edited.timerArchive == first && (try? log.read()) == [edited])
        let other = Archive(recording: 10, firstOrdinal: 7)
        for broken in [draft(nil, second, third), draft(first, nil, third), draft(first, second, nil),
                       draft(first, third, third), draft(first, first, third), draft(first, other, third)] {
            precondition(broken.summary?.timerArchive == nil && broken.summary?.effort == item.effort)
        }
        timer.resume(at: clock + .seconds(3))
        timer.receive(bpm: 91, at: clock + .seconds(4), startsSegment: false,
                      archive: Archive(recording: 9, firstOrdinal: 9))
        timer.pause(at: clock + .seconds(5))
        precondition(timer.summary?.valid == true && timer.summary?.timerArchive == nil)

        let paused = RunRecord(start: start, end: item.end + 1, seconds: 3, source: .timer,
                               effort: item.effort, timerArchive: first)
        let past = RunRecord(start: start, end: item.end, seconds: 3, source: .recording,
                             effort: item.effort, recordingIDs: [9], timerArchive: first)
        precondition(!paused.valid && !past.valid)
        for invalid in [Archive(recording: 0, firstOrdinal: 1), Archive(recording: 1, firstOrdinal: .min),
                        Archive(recording: 1, firstOrdinal: .max - 1)] {
            var damaged = item
            damaged.timerArchive = invalid
            try JSONEncoder().encode([damaged]).write(to: log.file)
            precondition((try? log.read()) == nil)
        }
    }

    private static func checkStrength(folder: URL, start: Date) throws {
        let log = RunLog(folder: folder)
        let kg = StrengthSet(exercise: "  Squat ", reps: "5", unit: .kg, weight: "82.5", locale: Locale(identifier: "en_US"))!
        let lb = StrengthSet(exercise: "squat", reps: "8", unit: .lb, weight: "100")!
        let plain = StrengthSet(exercise: "Push-up", reps: "12", unit: .bodyweight, weight: "")!
        let variant = StrengthSet(exercise: "Front squat", reps: "3", unit: .kg, weight: "50")!
        precondition(kg.exercise == "Squat" && kg.key == lb.key && variant.key != kg.key)
        precondition(lb.kilograms == Decimal(45359237) / 1000000)
        let mixed = StrengthTotals([kg, lb, plain])
        precondition(mixed.reps == 25 && mixed.bodyweightReps == 12 && mixed.bestBodyweight == 12)
        precondition(mixed.volume == Decimal(775373896) / 1000000 && mixed.heaviest == kg.kilograms)
        precondition(StrengthTotals([plain]).heaviest == nil && StrengthTotals([plain]).volume == 0)
        let persian = Locale(identifier: "fa_IR")
        precondition(StrengthSet(exercise: "Lift", reps: "۳", unit: .kg, weight: "۱٫۱۲۵", locale: persian)?.kilograms == Decimal(1125) / 1000)
        precondition(StrengthSet(exercise: "Lift", reps: "²", unit: .kg, weight: "5") == nil)
        let french = Locale(identifier: "fr_FR")
        precondition(StrengthSet(exercise: "Lift", reps: "3", unit: .kg, weight: "1,125", locale: french)?.kilograms == Decimal(1125) / 1000)
        for weight in ["", "0", "-1", "100x", "1.", "0.0001", "12.3.4", "2e3", "9999999999999999"] {
            precondition(StrengthSet(exercise: "Lift", reps: "3", unit: .lb, weight: weight) == nil)
        }
        for reps in ["", "0", "-1", "10.5", "2x", "9999999999999999"] {
            precondition(StrengthSet(exercise: "Lift", reps: reps, unit: .kg, weight: "10") == nil)
        }
        precondition(StrengthSet(exercise: " \n", reps: "1", unit: .kg, weight: "10") == nil)
        precondition(StrengthSet(exercise: "Lift", reps: "1", unit: .bodyweight, weight: "10") == nil)
        let clock = ContinuousClock.now
        var timer = RunTimer(date: start, at: clock, sport: .strength)
        try timer.setStrengthSets([kg])
        var noSignal = timer
        noSignal.pause(at: clock + .seconds(2))
        precondition(noSignal.summary?.valid == false)
        timer.receive(bpm: 90, at: clock, startsSegment: true)
        timer.receive(bpm: 94, at: clock + .seconds(1), startsSegment: false)
        timer.pause(at: clock + .seconds(2))
        let effort = timer.effort
        try timer.setStrengthSets([kg, lb, plain])
        precondition(timer.paused && timer.effort == effort)
        precondition((try? timer.setStrengthSets([kg, kg])) == nil)
        timer.resume(at: clock + .seconds(6))
        timer.receive(bpm: 102, at: clock + .seconds(7), startsSegment: true)
        timer.endHeartRate()
        let draft = timer.summary!
        precondition(draft.seconds == 3 && draft.effort?.count == 3 && draft.strengthSets == [kg, lb, plain])
        precondition(ActivityDay(date: start, records: [draft]).strengthCoverage == 1)
        let original = try log.save(draft)[0]
        let saved = try log.read()[0]
        precondition(saved == original && !saved.canEditSport && (try? log.changeSport(saved, to: .run)) == nil)
        let day = ActivityDay(date: start, records: [saved])
        let rest = RestWindow(kind: .main, start: start.addingTimeInterval(-3600), onset: nil,
                              end: start, zoneID: "UTC")
        let events = day.timeline(on: start, rests: [rest], through: saved.end)
        precondition(events.count == 2 && events[0].id != events[1].id)
        let nap = RestWindow(kind: .nap, start: saved.end, onset: nil,
                             end: saved.end.addingTimeInterval(60), zoneID: "UTC")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let tomorrow = start.addingTimeInterval(86400)
        let run = RunRecord(start: saved.end, end: saved.end.addingTimeInterval(3), seconds: 3,
                            source: .recording, effort: saved.effort, recordingIDs: [1])
        var badSets = saved
        badSets.strengthSets = [kg, kg]
        let review = ActivityDay(date: start, records: [saved, run], calendar: utc)
        precondition(review.latestWorkout(through: start) == nil)
        precondition(review.latestWorkout(through: saved.end) == saved)
        precondition(review.latestWorkout(through: run.end) == run)
        precondition(review.latestWorkout(through: run.end, sport: .strength)?.strengthSets == [kg, lb, plain])
        precondition(ActivityDay(date: tomorrow, records: [saved], calendar: utc).latestWorkout(through: tomorrow) == nil)
        precondition(ActivityDay(date: start, records: [badSets]).latestWorkout(through: tomorrow) == nil)
        let later = RestWindow.napEnding(on: tomorrow, now: tomorrow, calendar: utc)
        let timeline = day.timeline(on: start, rests: [later, nap, rest], through: tomorrow, calendar: utc)
        precondition(timeline.count == 3 && timeline.last?.id == nap.id.uuidString)
        precondition(timeline.map(\.time) == [start, start, nap.end])
        for event in timeline {
            switch event {
            case .workout(let record): precondition(record == saved)
            case .rest(let record): precondition(record == rest || record == nap)
            }
        }
        precondition(day.timeline(on: start, rests: [rest], through: start.addingTimeInterval(-1)).isEmpty)
        let full = DateInterval(start: saved.start, end: saved.end)
        precondition(ActivityDay.workoutCoverage(in: full, records: [saved]) == (1, 1))
        let clipped = DateInterval(start: saved.start.addingTimeInterval(1), end: saved.end)
        precondition(ActivityDay.workoutCoverage(in: clipped, records: [saved]) == (0, 0))
        struct OldLog: Decodable { let workouts: [RunRecord] }
        let bytes = try Data(contentsOf: log.file)
        precondition((try? JSONDecoder().decode(OldLog.self, from: bytes)) == nil)
        let repeated = lb.repeated()
        precondition(repeated.id != lb.id && repeated.unit == .lb && repeated.weight == lb.weight)
        let edited = try log.setStrengthSets([lb, variant, repeated], for: saved)
        let before = StrengthHistory(key: kg.key, records: [saved])
        let after = StrengthHistory(key: kg.key, records: try log.read())
        precondition(before.totals.heaviest == kg.kilograms && before.totals.reps == 13)
        precondition(after.totals.heaviest == lb.kilograms && after.totals.reps == 16)
        precondition(after.sessions.count == 1 && after.sessions[0].sets == [lb, repeated])
        precondition((try? log.read()) == [edited] && edited.healthSyncVersion == saved.healthSyncVersion)
        precondition(edited.healthSyncID == saved.healthSyncID && edited.effort == saved.effort)
        precondition((try? log.setStrengthSets([], for: saved)) == nil)
        precondition((try? log.setStrengthSets([lb, lb], for: edited)) == nil)
        let cleared = try log.setStrengthSets([], for: edited)
        precondition(cleared.strengthSets == nil && cleared.canEditSport)
        let old = try JSONDecoder().decode(OldLog.self, from: Data(contentsOf: log.file))
        precondition(old.workouts == [cleared])
        let hike = try log.changeSport(cleared, to: .hike)[0]
        precondition((try? log.setStrengthSets([kg], for: hike)) == nil)
        let strength = try log.changeSport(hike, to: .strength)[0]
        try log.mark(strength, as: .pending)
        let pending = try log.read()[0]
        precondition((try? log.setStrengthSets([kg], for: pending)) == nil)
        try log.mark(pending, as: .sent)
        let sent = try log.setStrengthSets([plain], for: log.read()[0])
        precondition(sent.strava == .sent)
        let removed = try log.remove(sent)
        precondition(removed.isEmpty && (try? log.read()) == [])
        let text = String(decoding: bytes, as: UTF8.self)
        let corrupt = Data(text.replacingOccurrences(of: "\"thousandths\":82500", with: "\"thousandths\":-5").utf8)
        precondition(corrupt != bytes)
        for data in [corrupt, try JSONEncoder().encode(["workouts": [saved]]),
                     try JSONEncoder().encode(["workouts": [cleared], "workoutsWithSets": [saved]]),
                     try JSONEncoder().encode(["workoutsWithSets": [cleared]])] {
            try data.write(to: log.file)
            precondition((try? log.read()) == nil && (try? log.save(draft)) == nil)
            precondition((try? Data(contentsOf: log.file)) == data)
        }
    }

    static func main() throws {
        let recent = Date(timeIntervalSinceReferenceDate: 812345678)
        let elapsed = recent.addingTimeInterval(60.3).timeIntervalSince(recent)
        precondition(elapsed < 60.3 && RunRecord.fitsElapsedTime(active: 60.3, elapsed: elapsed))
        precondition(!RunRecord.fitsElapsedTime(active: 60.302, elapsed: elapsed))
        precondition(!RunRecord.fitsElapsedTime(active: .infinity, elapsed: .infinity))
        let base = Date(timeIntervalSince1970: 1_000_000)
        let now = ContinuousClock.now
        var timer = RunTimer(date: base, at: now)
        timer.receive(bpm: 88, at: now, startsSegment: true)
        timer.receive(bpm: 89, at: now + .seconds(1), startsSegment: false)
        timer.pause(at: now + .seconds(45))
        timer.pause(at: now + .seconds(52))
        precondition(timer.elapsed(at: now + .seconds(55)) == .seconds(45))
        timer.resume(at: now + .seconds(60))
        timer.resume(at: now + .seconds(65))
        precondition(timer.elapsed(at: now + .seconds(90)) == .seconds(75))
        timer.pause(at: now + .seconds(100))
        let entry = timer.summary!
        checkActiveEnergy(effort: entry.effort!)
        precondition(entry.seconds == 85 && entry.end == base.addingTimeInterval(100))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try checkTimerArchive(folder: folder.appending(path: "archive"), start: base)
        try checkRoutes(folder: folder.appending(path: "routes"), start: base)
        try checkStrength(folder: folder.appending(path: "strength"), start: base)
        let log = RunLog(folder: folder)
        let prior = folder.appending(path: "runs-v1.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = Data(#"[{"start":0,"end":10,"seconds":10,"source":"motion"}]"#.utf8)
        try legacy.write(to: prior)
        let initial = try log.read()
        precondition(initial.isEmpty && prior != log.file)
        let saved = try log.save(entry)
        try checkHome(in: log)
        precondition(saved == [entry])
        let restored = try log.read()
        precondition(restored == [entry])
        do {
            _ = try log.save(entry)
            preconditionFailure("duplicate accepted")
        } catch RunLog.Failure.overlap {}
        do {
            _ = try log.save(RunRecord(start: base, end: base, seconds: 1, source: .timer, effort: entry.effort))
            preconditionFailure("empty window accepted")
        } catch RunLog.Failure.invalid {}
        let next = RunRecord(start: entry.end, end: entry.end.addingTimeInterval(300), seconds: 300, source: .timer, effort: entry.effort)
        let both = try log.save(next)
        precondition(both == [next, entry])
        let afterRemoval = try log.remove(entry)
        precondition(afterRemoval == [next])
        let remaining = try log.read()
        precondition(remaining == [next])
        precondition(!entry.canExportToHealth && next.canExportToHealth)
        precondition(next.healthSyncID == remaining[0].healthSyncID)
        try log.mark(next, as: .pending)
        do {
            try log.mark(next, as: .pending)
            preconditionFailure("unconfirmed upload repeated")
        } catch RunLog.Failure.invalid {}
        try log.mark(next, as: nil)
        try log.mark(next, as: .pending)
        try log.mark(next, as: .sent)
        let posted = try log.read()
        precondition(posted.first?.strava == .sent)
        let typed = RunLog(folder: folder.appending(path: "sports"))
        let oldRun = try typed.save(entry)[0]
        precondition(oldRun.sport == .run && oldRun.canEditSport)
        let updated = try typed.changeSport(oldRun, to: .walk)[0]
        precondition(updated.sport == .walk && updated.healthSyncID == oldRun.healthSyncID)
        precondition(updated.healthSyncVersion == 2 && updated.effort == oldRun.effort && !updated.canExportToHealth)
        precondition((try? typed.changeSport(oldRun, to: .cycling)) == nil)
        precondition((try? typed.changeSport(updated, to: .walk)) == nil)
        let mixed = try typed.save(next)
        precondition((try? typed.read()) == mixed && mixed.map(\.sport) == [.run, .walk])
        let typedData = try Data(contentsOf: typed.file)
        precondition((try? JSONDecoder().decode([RunRecord].self, from: typedData)) == nil)
        let changedBack = try typed.changeSport(updated, to: .run).last!
        precondition(changedBack.sport == .run && changedBack.healthSyncVersion == 3)
        do {
            try typed.mark(oldRun, as: .pending)
            preconditionFailure("Stale workout selected for export after restoring its sport")
        } catch RunLog.Failure.invalid {}
        precondition((try? typed.read()) == [next, changedBack])
        try typed.mark(next, as: .pending)
        let pending = try typed.read()[0]
        precondition(!pending.canEditSport && (try? typed.changeSport(pending, to: .hike)) == nil)
        try typed.mark(pending, as: .sent)
        let sent = try typed.read()[0]
        precondition(!sent.canEditSport && (try? typed.changeSport(sent, to: .walk)) == nil)
        // Malformed mixed-sport data must never default to running or be overwritten on failure.
        for badHistory: [WorkoutSport]? in [nil, [], [.hike, .hike]] {
            var invalid = entry
            invalid.sportHistory = badHistory
            let data = try JSONEncoder().encode(["workouts": [invalid]])
            try data.write(to: typed.file)
            precondition((try? typed.read()) == nil && (try? typed.save(next)) == nil)
            precondition((try? Data(contentsOf: typed.file)) == data)
        }
        for sport in WorkoutSport.allCases {
            let t = ContinuousClock.now
            var timer = RunTimer(date: base, at: t, sport: sport)
            timer.receive(bpm: 80, at: t, startsSegment: true)
            timer.receive(bpm: 90, at: t + .seconds(1), startsSegment: false)
            timer.pause(at: t + .seconds(2))
            precondition(timer.summary?.sport == sport && timer.summary?.healthSyncVersion == 1)
        }
        for source in [RunRecord.Source.motion, .health] {
            let outside = RunRecord(start: base, end: entry.end, seconds: 85, source: source, effort: entry.effort)
            precondition(!outside.valid && !outside.canExportToHealth && !outside.eligibleForSharing)
            precondition(ActivityDay(date: base, records: [outside]).runs.isEmpty)
            do {
                _ = try log.save(outside)
                preconditionFailure("accepted a non-band source")
            } catch RunLog.Failure.invalid {}
        }
        let noReadings = RunRecord(start: base, end: entry.end, seconds: 85, source: .timer)
        precondition(!noReadings.valid && !noReadings.eligibleForSharing)
        let unchangedPrior = try Data(contentsOf: prior)
        precondition(unchangedPrior == legacy)
        let zones = HeartZones(cutoffs: [110, 120, 130, 140], effective: base)
        try log.setZones(zones)
        try log.setZones(HeartZones(cutoffs: zones.cutoffs, effective: base.addingTimeInterval(1)))
        let preservedLimits = try log.zones()
        precondition(preservedLimits == zones)
        var run = RunTimer(date: base, at: now, zones: try log.zones())
        run.receive(bpm: 109, at: now + .seconds(1), startsSegment: false)
        run.receive(bpm: 110, at: now + .seconds(2), startsSegment: false)
        run.pause(at: now + .milliseconds(2500))
        run.receive(bpm: 1, at: now + .seconds(3), startsSegment: false)
        run.resume(at: now + .seconds(10))
        run.receive(bpm: 140, at: now + .milliseconds(10500), startsSegment: false)
        run.receive(bpm: 141, at: now + .milliseconds(11500), startsSegment: false)
        run.receive(bpm: 135, at: now + .seconds(12), startsSegment: true)
        run.endHeartRate()
        run.resume(at: now + .milliseconds(12200))
        precondition(run.paused && !run.tracking)
        run.receive(bpm: 150, at: now + .seconds(13), startsSegment: false)
        run.pause(at: now + .seconds(14))
        let measured = run.summary!
        precondition(measured.seconds == 4.5 && measured.end == base.addingTimeInterval(12) && measured.effort?.count == 5)
        precondition(measured.effort?.tracked == 2 && measured.effort?.times == [1, 0, 0, 0, 1])
        precondition(measured.effort?.average == 124.5 && measured.effort?.high == 141)
        let records = try log.save(measured)
        try log.setZones(nil)
        let profile = try log.zones()
        let reloaded = try log.read()
        precondition(profile == nil && records == reloaded && reloaded.last?.effort?.zones == zones)
        var emptyTimer = RunTimer(date: base, at: now)
        emptyTimer.pause(at: now + .seconds(3))
        precondition(emptyTimer.summary?.valid == false)
        var lost = RunTimer(date: base, at: now)
        lost.receive(bpm: 90, at: now + .seconds(2), startsSegment: true)
        lost.pause(at: now + .seconds(9), freshSignal: false)
        lost.endHeartRate()
        precondition(lost.summary?.seconds == 2 && lost.summary?.end == base.addingTimeInterval(2))
        lost.resume(at: now + .seconds(10))
        precondition(lost.paused && !lost.tracking)
        var resumed = RunTimer(date: base, at: now)
        resumed.receive(bpm: 90, at: now + .seconds(9), startsSegment: true)
        resumed.pause(at: now + .seconds(10))
        let original = resumed.summary
        resumed.resume(at: now + .seconds(600))
        precondition(resumed.summary == nil)
        resumed.endHeartRate()
        precondition(resumed.summary == original && resumed.summary?.end == base.addingTimeInterval(10))
        var boundary = RunTimer(date: base, at: now, zones: zones)
        boundary.receive(bpm: 95, at: now, startsSegment: true)
        boundary.receive(bpm: 105, at: now + .seconds(1), startsSegment: false)
        boundary.pause(at: now + .seconds(1))
        boundary.receive(bpm: 200, at: now + .seconds(4), startsSegment: false)
        boundary.resume(at: now + .seconds(9))
        boundary.receive(bpm: 145, at: now + .seconds(9), startsSegment: false)
        boundary.receive(bpm: 115, at: now + .seconds(10), startsSegment: false)
        boundary.pause(at: now + .seconds(10))
        precondition(boundary.summary?.valid == true && boundary.summary?.seconds == 2)
        precondition(boundary.effort.count == 4 && boundary.effort.tracked == 2)
        precondition(boundary.effort.average == 120 && boundary.effort.times == [1, 0, 0, 0, 1])
        precondition(boundary.summary?.canExportToHealth == false)
        let day = ActivityDay(date: base, records: reloaded)
        precondition(day.peak == 141 && day.seconds == 3)
        precondition(day.strengthCoverage == nil)
        let empty = ActivityDay(date: base.addingTimeInterval(86400), records: reloaded)
        precondition(empty.runs.isEmpty && empty.peak == nil && empty.seconds == 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
        var plan = BedtimePlan(wake: noon.addingTimeInterval(-5 * 3600), minutes: 480, zone: calendar.timeZone)
        let bedtime = plan.bedtime
        precondition(plan.reminder == bedtime.addingTimeInterval(-1800) && plan.wakeWindowStart == nil)
        plan.wakeMode = .sleep
        precondition(plan.wakeWindowStart == plan.wake.addingTimeInterval(-3600))
        let duration = DateInterval(start: bedtime, end: plan.wake)
        precondition(duration.duration == 28800 && duration.spansClockChange(in: plan.zone))
        precondition(calendar.component(.hour, from: bedtime) == 22)
        plan.zone = .gmt
        precondition(plan.bedtime == bedtime && !duration.spansClockChange(in: plan.zone))
        let start = noon.addingTimeInterval(-11 * 3600)
        let spring = RunRecord(start: start, end: noon, seconds: 240, source: .timer, effort: entry.effort)
        precondition(ActivityDay(date: noon, records: [spring], calendar: calendar).seconds == 1)
        calendar.firstWeekday = 1
        let weekly = ActivityDay.weekProgress(through: noon, records: [spring, spring, entry], calendar: calendar)
        precondition(weekly?.days == 1 && weekly?.daysLeft == 7)
        precondition(ActivityDay.weekProgress(through: start, records: [spring], calendar: calendar)?.days == 0)
        let other = noon.addingTimeInterval(-12 * 3600)
        precondition(ActivityDay(date: other, records: [spring], calendar: calendar).runs.isEmpty)
        let huge = RunRecord(start: base, end: Date(timeIntervalSince1970: 1e30),
                             seconds: 1e25, source: .timer, effort: entry.effort)
        try JSONEncoder().encode([huge]).write(to: log.file)
        do {
            _ = try log.read()
            preconditionFailure("out-of-range time accepted")
        } catch RunLog.Failure.invalid {}
        let damaged = Data("damaged".utf8)
        try damaged.write(to: log.file)
        do {
            _ = try log.save(entry)
            preconditionFailure("replaced corrupt file")
        } catch is DecodingError {}
        let unchanged = try Data(contentsOf: log.file)
        precondition(unchanged == damaged)
        print("Sport corrections, timer pauses, HR coverage, source isolation, legacy, mixed and damaged logs passed")
    }
}
