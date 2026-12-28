import Foundation

/// Explicit allowlist for the text shown before sharing. Never serialize a database row,
/// route, device identifier, raw signal, or user-defined label into the coach request.
@MainActor
enum CoachContext {
    static func read(receiver: Receiver, days: Int = 7, includeJournal: Bool = false, ending: Date? = nil, query: String = "") async throws -> String {
        let calendar = Calendar.current
        let today = Date.now
        let now = min(today, ending.flatMap { calendar.dateInterval(of: .day, for: $0)?.end.addingTimeInterval(-0.001) } ?? today)
        let log = RunLog()
        let layout = try HomeLayout.read(from: log)
        guard !layout.hideMetrics, !receiver.relaying, !FeatureContext(day: now).sample else {
            throw CocoaError(.fileReadNoPermission)
        }
        let database = receiver.recorder.database
        let workouts = try log.read().filter { $0.source != .health && $0.end <= now }
        let rests = try log.restWindows().filter { $0.end <= now }
        let journal = includeJournal ? try log.journal() : nil
        let zones = try log.zones()
        let maximum = receiver.strainMaximum
        let count = min(28, max(1, days))
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.calendar = Calendar(identifier: .gregorian)
        date.timeZone = calendar.timeZone
        date.dateFormat = "yyyy-MM-dd"
        var lines = [
            "Froop through \(date.string(from: now)) \(clock(now)) local. \(count) calendar days, newest first. Missing fields are unknown, never zero.",
            "HR is band heart rate in bpm. Night belongs to wake date. Scores, stages, stress, step counters, breathing, temperature and oxygen are experimental. No medical use. Do not add overlapping sources."
        ]
        if let target = layout.weeklyWorkoutDays { lines.append("Weekly workout goal: \(target) days.") }
        if ending == nil, let hr = receiver.session.current(at: .now), hr.contact != false {
            lines.append("Live HR at opening: \(hr.bpm) bpm.")
        }
        if ending == nil, let charge = receiver.batterySource.level { lines.append("Band battery: \(charge)%.") }
        var passages = [CoachRetrieval.Passage]()
        let inspectPackets = CoachRetrieval.wantsSensors(query)
        for offset in 0..<count {
            try Task.checkCancellation()
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  let period = calendar.dateInterval(of: .day, for: day) else { continue }
            var facts = [String]()
            let window = BandReceiptPeriod.observed(period, through: now)
            if window.duration > 0,
               let daily = try await database.dailyCoverage(in: window, zones: zones, maximum: maximum),
               daily.seconds > 0, !daily.overlap {
                facts.append("HR covered \(minutes(daily.seconds)) min, \(minutes(daily.missing)) min missing, \(minutes(daily.storedSeconds)) min from band history")
                if let avg = daily.average { facts.append("HR mean \(decimal(avg))") }
                if let strain = daily.loadProfile?.recordedStrain { facts.append("recorded strain \(decimal(strain))/21") }
                if let times = daily.zoneTimes {
                    facts.append("zones 1–5 min " + times.map(minutes).joined(separator: "/"))
                }
            }
            let steps = LiveDatabase.StepTotals(hours: try await database.stepHours(on: day, through: now))
            if let live = steps.live { facts.append("live step change \(live) over \(steps.liveSeconds)s") }
            if let stored = steps.stored { facts.append("stored step change \(stored) over \(steps.storedSeconds)s") }
            if offset == 0 {
                let stress = try await StressTimeline.estimate(day: period, through: now, database: database, workouts: workouts)
                if let last = stress.spans.last {
                    facts.append("last stress \(decimal(last.value))/3 at \(clock(last.time.end)) via \(stress.source)")
                }
            }
            if let night = NightWindow(offset: -offset, through: now, calendar: calendar) {
                facts += try await overnight(night, database: database, recent: offset < 2)
            }
            let activity = ActivityDay(date: day, records: workouts, calendar: calendar)
            for run in activity.runs.prefix(8) {
                var text = "\(run.sport.title) \(minutes(run.seconds)) min (\(run.source.rawValue))"
                if let average = run.effort?.average { text += " mean HR \(decimal(average))" }
                if let sets = run.strengthSets { text += " \(sets.count) sets" }
                facts.append(text)
            }
            if activity.runs.count > 8 { facts.append("\(activity.runs.count - 8) more workouts") }
            for rest in rests.filter({ calendar.isDate($0.end, inSameDayAs: day) }).prefix(4) {
                var text = "diary \(rest.kind.rawValue) rest \(minutes(rest.interval.duration)) min"
                if let asleep = rest.estimatedSleep { text += ", self-reported sleep \(minutes(asleep)) min" }
                facts.append(text)
            }
            if let journal {
                // Match all fields, including revision. A renamed question may contain private text.
                for question in BehaviorJournal().questions {
                    guard let answer = journal.answer(for: question, on: day, calendar: calendar) else { continue }
                    var text = "journal \(question.prompt) \(answer.yes ? "yes" : "no")"
                    if let amount = answer.amount, let unit = question.unit { text += " \(decimal(amount)) \(unit)" }
                    facts.append(text)
                }
            }
            let stamp = date.string(from: day)
            let relative = calendar.isDateInToday(day) ? "today" : calendar.isDateInYesterday(day) ? "yesterday" : ""
            lines.append(stamp + " · " + (facts.isEmpty ? "No qualifying data" : facts.joined(separator: ", ")))
            // Index the actual receipt windows, including short recordings that
            // cannot support a daily score. Never send the receipt rows.
            let observed = DateInterval(start: period.start, end: min(period.end, now))
            guard observed.duration > 0 else { continue }
            let quarters = try await database.dailyRates(in: observed)
            let high = quarters.map(\.high).max(), low = quarters.map(\.low).min()
            for part in quarters where part.count > 0 {
                let hour = calendar.component(.hour, from: part.start)
                let time = hour < 5 ? "overnight" : hour < 12 ? "morning" : hour < 18 ? "afternoon" : "evening"
                var tags = relative + " " + time
                if part.high == high { tags += " peak" }
                if part.low == low { tags += " minimum" }
                let end = min(observed.end, part.start.addingTimeInterval(RateWindow.quarterHour))
                passages.append(.init(text: "\(stamp) \(clock(part.start))–\(clock(end)) recorded HR \(part.low)–\(part.high) bpm from \(part.count) receipts", tags: tags, interval: DateInterval(start: part.start, end: end)))
            }
            if inspectPackets {
                try Task.checkCancellation()
                let packets = try await database.sensorWindow(in: observed)
                var signals = [String]()
                if packets.opticalPackets > 0 { signals.append("optical packets \(packets.opticalPackets)") }
                if packets.motionPackets > 0 { signals.append("motion packets \(packets.motionPackets)") }
                let ecg = packets.liveECG.raw + packets.liveECG.filtered
                if ecg > 0 { signals.append("ECG sample slots \(ecg) across raw and filtered reports") }
                for signal in signals {
                    passages.append(.init(text: "\(stamp) live \(signal), receipt time only", tags: relative))
                }
            }
            for fact in facts {
                passages.append(.init(text: stamp + " " + fact, tags: relative))
            }
        }
        try Task.checkCancellation()
        guard !receiver.relaying, try !HomeLayout.read(from: log).hideMetrics else {
            throw CocoaError(.fileReadNoPermission)
        }
        let evidence = try await CoachRetrieval.search(passages, question: query)
        if !evidence.isEmpty {
            lines.append("Selected evidence from the same dates. These excerpts can overlap the summaries. Never add them together or infer continuous coverage.")
            for hit in evidence {
                try Task.checkCancellation()
                if let interval = hit.interval {
                    guard let detail = try await database.coachEvidence(in: interval) else { continue }
                    lines.append("\(hit.text), sample mean \(decimal(detail.mean)) bpm, \(detail.beats) interval words, \(detail.breaks) segment starts")
                } else {
                    lines.append(hit.text)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func overnight(_ night: NightWindow, database: LiveDatabase, recent: Bool) async throws -> [String] {
        let window = night.observed
        let phone = try await database.overnightCoverage(in: window)
        let band = try await database.nightCoverage(in: window)
        var facts = [String]()
        if let phone, !phone.overlap, phone.seconds > 0 {
            facts.append("overnight iPhone HR coverage \(minutes(phone.seconds)) min")
            if let ms = phone.experimentalRMSSD { facts.append("iPhone RMSSD \(decimal(ms)) ms") }
            if let rate = phone.experimentalBreaths { facts.append("iPhone breathing \(decimal(rate))/min") }
        }
        if let bpm = band.restingBPM { facts.append("band resting HR \(decimal(bpm))") }
        if let ms = band.storedRMSSD { facts.append("band RMSSD \(decimal(ms)) ms") }
        if let rate = band.experimentalBreaths { facts.append("band breathing \(decimal(rate))/min") }
        if let temp = band.skinCelsius { facts.append("band wrist skin \(decimal(SkinTemperature.fahrenheit(temp))) °F") }
        if let oxygen = band.oxygenEstimate {
            facts.append("unverified oxygen estimate \(decimal(oxygen.percent))% from \(oxygen.reports) windows")
        }
        guard window == night.period else {
            facts.append("overnight window still open")
            return facts
        }
        if let sleep = try await database.storedSleep(in: window, includeRates: recent) {
            facts.append("band sleep \(minutes(sleep.asleep)) min, span \(clock(sleep.inBed.start))–\(clock(sleep.inBed.end))")
            if recent, let stages = PulseStageExperiment.estimate(window: sleep.inBed, rates: sleep.rates) {
                for stage in SleepTimeline.Stage.allCases {
                    if let seconds = stages.totals[stage] { facts.append("\(stage.rawValue) \(minutes(seconds)) min") }
                }
                facts.append("unclassified \(minutes(stages.missing)) min")
            }
        }
        // Restrict the seven-prior-night score lookups to the two most recent dates.
        if recent, let scores = await database.nightEstimate(night, summary: phone) {
            if let score = scores.sleep { facts.append("sleep score \(score)/100") }
            if let score = scores.recovery { facts.append("recovery \(score)/100 via \(scores.current.fromBand ? "band history" : "iPhone")") }
            if let usual = scores.usualSleep { facts.append("usual sleep \(minutes(usual)) min") }
            if let ms = scores.usualVariability { facts.append("usual RMSSD \(decimal(ms)) ms") }
        }
        return facts
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    private static func decimal(_ value: Double) -> String { String(format: "%.1f", value) }
    private static func minutes(_ seconds: Double) -> String { decimal(seconds / 60) }
}
