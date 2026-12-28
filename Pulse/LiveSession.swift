import CryptoKit
import Foundation

/// Each connection discovers a new characteristic, even on the same peripheral.
struct HeartSubscription<Channel: AnyObject> {
    private var channel: Channel?
    private var confirmed = false
    private(set) var deadline: ContinuousClock.Instant?
    private(set) var disconnectDeadline: ContinuousClock.Instant?
    var configured: Bool { channel != nil }

    mutating func request(_ value: Channel) {
        clear()
        channel = value
    }

    mutating func clear() { self = Self() }
    mutating func confirm(_ value: Channel) {
        if matches(value) { confirmed = true }
    }

    func matches(_ value: Channel) -> Bool { channel === value }
    func accepts(_ value: Channel) -> Bool { confirmed && matches(value) }

    // Arm once per connection after a good reading. Subsequent notifications
    // prove transport activity even while the band reports lost contact.
    mutating func note(_ value: Channel, at time: ContinuousClock.Instant, accepted: Bool) -> Bool {
        guard accepts(value), accepted || deadline != nil else { return false }
        let first = deadline == nil
        deadline = time + .seconds(35)
        return first
    }

    mutating func expire(at time: ContinuousClock.Instant) -> Bool {
        guard let deadline, time >= deadline else { return false }
        clear()
        disconnectDeadline = time + .seconds(10)
        return true
    }

    func disconnectExpired(at time: ContinuousClock.Instant) -> Bool {
        disconnectDeadline.map { time >= $0 } ?? false
    }
}

/// Reads and notifications share a callback. Accept one outstanding read or
/// confirmed updates on the current connection.
struct BatterySubscription<Channel: AnyObject> {
    private static var lifetime: TimeInterval { 3600 }
    private enum Updates { case disabled, requested, active }
    private var channel: Channel?
    private var pendingRead = false
    private var lastReadRequest: ContinuousClock.Instant?
    private var updates = Updates.disabled
    private var receivedInstant: ContinuousClock.Instant?
    private(set) var level: Int?
    private(set) var receivedAt: Date?
    var configured: Bool { channel != nil }
    var subscribed: Bool { updates == .active }

    func recentLevel(at now: Date, instant: ContinuousClock.Instant = .now) -> Int? {
        guard let receivedAt, let receivedInstant, (0..<Self.lifetime).contains(now.timeIntervalSince(receivedAt)),
              instant >= receivedInstant, instant - receivedInstant < .seconds(Self.lifetime) else { return nil }
        return level
    }

    mutating func clear() { self = Self() }

    mutating func request(_ value: Channel, read: Bool, notify: Bool, at instant: ContinuousClock.Instant = .now) {
        clear()
        channel = value
        pendingRead = read
        lastReadRequest = read ? instant : nil
        updates = notify ? .requested : .disabled
    }

    // Wait for both the last request and the last valid report to age out.
    func refreshCandidate(at instant: ContinuousClock.Instant) -> Channel? {
        guard let lastReadRequest, !pendingRead,
              instant - max(lastReadRequest, receivedInstant ?? lastReadRequest) >= .seconds(Self.lifetime) else { return nil }
        return channel
    }

    mutating func beginRefresh(_ value: Channel, at instant: ContinuousClock.Instant) -> Bool {
        guard refreshCandidate(at: instant) === value else { return false }
        pendingRead = true
        lastReadRequest = instant
        return true
    }

    mutating func changed(_ value: Channel, notifying: Bool) {
        guard channel === value, updates != .disabled else { return }
        updates = notifying ? .active : .disabled
    }

    mutating func receive(_ value: Channel, data: Data?, at time: Date, instant: ContinuousClock.Instant = .now) {
        guard channel === value, pendingRead || subscribed else { return }
        pendingRead = false
        guard let data, data.count == 1, let percent = data.first, percent <= 100 else { return }
        level = Int(percent)
        receivedAt = time
        receivedInstant = instant
    }
}

struct LiveSession {
    static func isMG(_ name: String) -> Bool {
        let value = name.uppercased()
        return value.hasPrefix("WHOOP") &&
            value.dropFirst(5).drop(while: { !$0.isLetter && !$0.isNumber }).hasPrefix("MG")
    }

    static func digest(_ input: String) -> String? {
        let value = input.uppercased().filter { $0.isLetter || $0.isNumber }
        let code = value.hasPrefix("WHOOP") ? String(value.dropFirst(5)) : value
        guard code.hasPrefix("MG"), code.count > 2 else { return nil }
        return SHA256.hash(data: Data(code.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func matches(_ name: String, ownerDigest: String?) -> Bool {
        guard let ownerDigest else { return false }
        return isMG(name) && digest(name) == ownerDigest
    }

    static func matches(_ name: String, ownerCode: String) -> Bool {
        matches(name, ownerDigest: digest(ownerCode))
    }

    static let ownerDigest = Bundle.main.object(forInfoDictionaryKey: "MGNameDigest") as? String

    static func storage(for digest: String? = ownerDigest) -> URL {
        // A new band must not inherit the previous band's sessions, runs or thresholds.
        let key = SHA256.hash(data: Data(("Pulse.storage." + (digest ?? "")).utf8))
        let folder = key.map { String(format: "%02x", $0) }.joined()
        return URL.applicationSupportDirectory.appending(path: "Pulse").appending(path: folder)
    }

    static func version(_ bytes: Data) -> String? {
        guard bytes.count <= 15, let string = String(data: bytes, encoding: .ascii),
              string.wholeMatch(of: #/[0-9]{1,3}(\.[0-9]{1,3}){2,3}/#) != nil else { return nil }
        return string
    }

    static let maximumCoverageGap: TimeInterval = 2

    struct Point {
        let time: ContinuousClock.Instant
        let bpm: UInt16
        let startsSegment: Bool
    }
    private(set) var trend: [Point] = []
    private var latest: HeartRate?
    private(set) var lastReceipt: ContinuousClock.Instant?
    private(set) var count = 0
    private var firstReceipt: ContinuousClock.Instant?
    private(set) var intervalQuality = IntervalQuality()
    var intervalPackets: Int { intervalQuality.withRR }
    private(set) var rejected = 0
    enum SignalIssue { case poorContact, unreadable }
    private var lastIssue: (SignalIssue, ContinuousClock.Instant)?
    var hasNotifications: Bool { count > 0 || rejected > 0 }
    private(set) var gaps = 0
    static let maximumReconnects = 2
    private(set) var reconnects = 0

    private(set) var attemptsSinceRecovery = 0
    private var stableSince: ContinuousClock.Instant?

    mutating func endAutomaticRecovery() {
        stableSince = nil
        attemptsSinceRecovery = reconnects
    }

    mutating func prepareReconnect(automatic: Bool = false) -> Bool {
        latest = nil
        lastIssue = nil
        stableSince = nil
        if !automatic { attemptsSinceRecovery = reconnects }
        guard count > 0, attemptsSinceRecovery < Self.maximumReconnects else { return false }
        attemptsSinceRecovery += 1
        reconnects += 1
        return true
    }

    mutating func receive(_ bytes: Data, at time: ContinuousClock.Instant, automatic: Bool = false) {
        let inOrder = lastReceipt.map { time > $0 } ?? true
        let decoded = inOrder ? HeartRate(bytes) : nil
        guard let value = decoded, value.contact != false else {
            lastIssue = (decoded?.contact == false ? .poorContact : .unreadable, time)
            latest = nil
            stableSince = nil
            rejected += 1
            return
        }
        lastIssue = nil
        let gap = lastReceipt.map { time - $0 >= .seconds(5) } ?? false
        if gap { gaps += 1 }
        trend.removeAll { time - $0.time > .seconds(60) }
        if trend.count >= 240 { trend.removeFirst() }
        let startsSegment = latest == nil || lastReceipt.map { time - $0 > .seconds(Self.maximumCoverageGap) } == true
        // Only a continuous five-minute stretch of automatic recording earns another pair of retries.
        if automatic && attemptsSinceRecovery > 0 {
            let start = startsSegment ? time : (stableSince ?? time)
            stableSince = start
            if time - start >= .seconds(300) {
                attemptsSinceRecovery = 0
                stableSince = nil
            }
        } else {
            stableSince = nil
        }
        let origin = firstReceipt ?? time
        firstReceipt = origin
        intervalQuality.receive(value, elapsed: (time - origin) / .seconds(1), startsSegment: startsSegment)
        trend.append(Point(time: time, bpm: value.bpm, startsSegment: startsSegment))
        lastReceipt = time
        latest = value
        count += 1
    }

    func current(at time: ContinuousClock.Instant) -> HeartRate? {
        guard let lastReceipt, time >= lastReceipt, time - lastReceipt < .seconds(5) else { return nil }
        return latest
    }

    func signalIssue(at time: ContinuousClock.Instant) -> SignalIssue? {
        guard let (issue, receipt) = lastIssue, time >= receipt, time - receipt < .seconds(5) else { return nil }
        return issue
    }

    func waitingSinceLastReading(at time: ContinuousClock.Instant) -> Duration? {
        guard let lastReceipt, time >= lastReceipt, current(at: time) == nil else { return nil }
        return time - lastReceipt
    }
}

struct AutomaticRecording {
    struct Selection: Equatable {
        let key: Data
        let background: Bool
    }
    private static let backgroundMarker = Data("BG1".utf8)
    var folder = LiveSession.storage()
    private var file: URL { folder.appending(path: "automatic-v1") }

    static func key(for id: UUID) -> Data {
        Data(SHA256.hash(data: Data(id.uuidString.utf8)))
    }

    func read() throws -> Selection? {
        do {
            let data = try Data(contentsOf: file)
            // Existing 32-byte selections authorize foreground recording only.
            let flag = data.dropFirst(32)
            guard data.count >= 32, flag.isEmpty || flag == Self.backgroundMarker else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return Selection(key: data.prefix(32), background: !flag.isEmpty)
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func enable(for id: UUID, background: Bool = false) throws -> Selection {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let key = Self.key(for: id)
        let data = background ? key + Self.backgroundMarker : key
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return Selection(key: key, background: background)
    }

    func disable() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile {}
    }
}
