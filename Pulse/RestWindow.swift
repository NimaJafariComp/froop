import Foundation

/// User annotations only. A rest interval does not measure time asleep.
struct RestWindow: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case main, nap }
    enum Failure: Error, Equatable { case invalid, overlap, mainExists, workout, stale }

    let id: UUID
    let kind: Kind
    let start: Date
    let onset: Date?
    let end: Date
    let zoneID: String
    /// Diary total after estimated onset, including time awake before getting up.
    let awakeMinutes: Int?

    init(id: UUID = UUID(), kind: Kind, start: Date, onset: Date?, end: Date, zoneID: String,
         awakeMinutes: Int? = nil) {
        self.id = id
        self.kind = kind
        self.start = start
        self.onset = onset
        self.end = end
        self.zoneID = zoneID
        self.awakeMinutes = awakeMinutes
    }

    var latency: TimeInterval? {
        guard let onset, start <= onset, onset < end else { return nil }
        return onset.timeIntervalSince(start)
    }

    // Diary only. An omitted awake total is unknown, even when onset is recorded.
    var estimatedSleep: TimeInterval? {
        guard let onset, let awakeMinutes, end <= .now, endDay != nil else { return nil }
        return end.timeIntervalSince(onset) - TimeInterval(awakeMinutes) * 60
    }

    var estimatedEfficiency: Double? {
        guard let estimatedSleep else { return nil }
        return estimatedSleep / end.timeIntervalSince(start)
    }

    var interval: DateInterval {
        // A picker may transiently put the end before the start. Validation still rejects it.
        let duration = end.timeIntervalSince(start)
        return DateInterval(start: start, duration: duration.isFinite && duration > 0 ? duration : 0)
    }

    static func napEnding(on day: Date, now: Date = .now, calendar: Calendar = .current) -> RestWindow {
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        let target = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day)
        let end = min(target ?? day, now)
        return RestWindow(kind: .nap, start: end.addingTimeInterval(-1800), onset: nil, end: end,
                          zoneID: calendar.timeZone.identifier)
    }

    // Compare local dates in each annotation's saved zone, even after travel.
    var endDay: DateComponents? {
        guard start > .distantPast, start < end, end < .distantFuture,
              end.timeIntervalSince(start) <= 26 * 3600, onset == nil || latency != nil,
              let zone = TimeZone(identifier: zoneID) else { return nil }
        if let awakeMinutes {
            guard let onset, awakeMinutes >= 0,
                  TimeInterval(awakeMinutes) * 60 <= end.timeIntervalSince(onset) else { return nil }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return DateComponents(year: calendar.component(.year, from: end),
                              month: calendar.component(.month, from: end),
                              day: calendar.component(.day, from: end))
    }
}

extension RunLog {
    private var restFile: URL { folder.appending(path: "mg-rest-v1.json") }

    func restWindows() throws -> [RestWindow] {
        let entries: [RestWindow]
        do {
            entries = try JSONDecoder().decode([RestWindow].self, from: Data(contentsOf: restFile))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch is DecodingError {
            throw RestWindow.Failure.invalid
        }
        return try checkedRest(entries)
    }

    private func checkedRest(_ entries: [RestWindow]) throws -> [RestWindow] {
        let sorted = entries.sorted { $0.end > $1.end }
        var ids = Set<UUID>()
        var mainDays = Set<DateComponents>()
        var nextStart = Date.distantFuture
        var workouts = try read()[...]
        for entry in sorted {
            guard let day = entry.endDay, ids.insert(entry.id).inserted else { throw RestWindow.Failure.invalid }
            guard entry.end <= nextStart else { throw RestWindow.Failure.overlap }
            nextStart = entry.start
            if entry.kind == .main, !mainDays.insert(day).inserted { throw RestWindow.Failure.mainExists }
            // Both lists are newest first. Touching endpoints are allowed.
            while let workout = workouts.first, workout.start >= entry.end { workouts = workouts.dropFirst() }
            if let workout = workouts.first, workout.end > entry.start { throw RestWindow.Failure.workout }
        }
        return sorted
    }

    func reviewRest(_ item: RestWindow, replacing original: RestWindow?) throws -> [RestWindow] {
        // A clock correction must not block review or removal of older saves.
        guard item.end <= .now else { throw RestWindow.Failure.invalid }
        var entries = try restWindows()
        if let original {
            guard original.id == item.id, let index = entries.firstIndex(of: original) else {
                throw RestWindow.Failure.stale
            }
            entries[index] = item
        } else {
            guard !entries.contains(where: { $0.id == item.id }) else { throw RestWindow.Failure.stale }
            entries.append(item)
        }
        return try checkedRest(entries)
    }

    func saveRest(_ item: RestWindow, replacing original: RestWindow?) throws -> [RestWindow] {
        let entries = try reviewRest(item, replacing: original)
        try store(entries, at: restFile)
        return entries
    }

    func removeRest(_ item: RestWindow) throws -> [RestWindow] {
        var entries = try restWindows()
        guard let index = entries.firstIndex(of: item) else { throw RestWindow.Failure.stale }
        entries.remove(at: index)
        try store(entries, at: restFile)
        return entries
    }
}
