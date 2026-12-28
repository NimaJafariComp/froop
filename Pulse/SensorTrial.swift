import Foundation

// One temporary 50.44 stream on an already verified link. The receiver owns
// consent, identity checks, frame integrity, subscriptions and disconnection.
@MainActor
final class SensorTrial {
    private enum Phase { case idle, observing, baseline, starting, active, settling, stopping, quiet, releasing, done }
    private let folder: URL
    private var phase = Phase.idle
    private var since = ContinuousClock.now
    private var controls = DeliveryWindow()
    private var kind: StreamKind?
    enum Wrist: UInt8 { case right = 1, left = 2 }
    private var wrist: Wrist?
    private var reply: StreamReply?
    private var uncertain = false
    private var cancelled = false
    private(set) var status = "Ready"
    var isFinished: Bool { phase == .done }
    var canRelease: Bool { phase == .releasing }
    var collecting: Bool { phase == .active || phase == .observing }
    var send: ((Data) -> Void)?

    init(folder: URL) { self.folder = folder }

    private static func marker(_ folder: URL) -> URL { folder.appending(path: "stop-v1") }

    static func pending(in folder: URL) throws -> StreamKind? {
        do {
            let data = try Data(contentsOf: marker(folder))
            guard let kinds = StreamKind.pending(data, updated: true), kinds.count == 1 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return kinds.first
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func mark(_ stream: StreamKind) throws {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        guard try Self.pending(in: folder) == nil else { throw CocoaError(.fileWriteFileExists) }
        try StreamKind.marker([stream], updated: true)
            .write(to: Self.marker(folder), options: [.atomic, .completeFileProtection])
    }

    func beginObservation(at now: ContinuousClock.Instant) {
        guard phase == .idle, send == nil else { return }
        do {
            guard try Self.pending(in: folder) == nil else { return finish("Stop the previous stream first.") }
            phase = .observing
            since = now
            status = "Listening for MG packets…"
        } catch { finish("Can’t read the pending stop. Unlock this iPhone.") }
    }

    // nil means stop-only recovery. No start is allowed over a pending marker.
    func begin(_ requested: StreamKind?, wrist: Wrist? = nil, at now: ContinuousClock.Instant) {
        guard phase == .idle else { return }
        do {
            if let saved = try Self.pending(in: folder) {
                guard requested == nil else { return finish("Stop the previous stream first.") }
                kind = saved
                issue(start: false, at: now)
            } else if let requested {
                guard requested != .ecg || wrist != nil else { return finish("Choose the wrist wearing your MG.") }
                self.wrist = wrist
                kind = requested
                phase = .baseline
                since = now
                status = "Checking heart rate and sensor silence…"
            } else {
                finish("No pending stop.")
            }
        } catch { finish("Can’t read the pending stop. Unlock this iPhone.") }
    }

    private func issue(start: Bool, at now: ContinuousClock.Instant) {
        guard let kind, let send else { return disconnect() }
        if start {
            do { try mark(kind) }
            catch { return finish("Couldn’t save the stop request. No stream started.") }
        }
        phase = start ? .starting : .stopping
        status = start ? "Starting stream…" : "Stopping stream…"
        since = now
        if kind == .ecg {
            // Live output only. Never request raw flash storage or a history transfer.
            if start, let wrist { issueECG(123, wrist.rawValue, sequence: 1, at: now) }
            else { issueECG(124, 1, sequence: 4, at: now) }
        } else {
            let sequence: UInt8 = start ? 1 : 2
            reply = StreamReply(command: kind.rawValue, sequence: sequence)
            send(kind.request(on: start, sequence: sequence))
        }
    }

    private func issueECG(_ command: UInt8, _ argument: UInt8, sequence: UInt8, at now: ContinuousClock.Instant) {
        since = now
        reply = StreamReply(command: command, sequence: sequence)
        send?(StreamKind.packet(command: command, argument: argument, sequence: sequence))
    }

    func heart(at now: ContinuousClock.Instant) {
        guard phase == .baseline || phase == .quiet, now >= since else { return }
        controls.control(Int((now - since) / .milliseconds(1)))
    }

    // StreamFrames supplies complete, CRC-checked inbound frames only.
    func frame(_ frame: ArraySlice<UInt8>, route: UInt8, at now: ContinuousClock.Instant) {
        guard frame.startIndex == 0, frame.count >= 16, (3...5).contains(route) else {
            return fault(at: now)
        }
        switch frame[8] {
        case 48, 50: return // Wear events and logs can arrive on a quiet link.
        case 36:
            guard route == 3, reply != nil else { return fault(at: now) }
            reply?.receive(frame)
            resolve(at: now)
        default:
            if phase == .quiet && now < since && kind?.matchesReport(frame) == true { return }
            if phase == .baseline || phase == .quiet || canRelease || kind?.matchesReport(frame) != true {
                fault(at: now)
            }
        }
    }

    func wrote(success: Bool, at now: ContinuousClock.Instant) {
        guard success, reply?.written == false else { return fault(at: now) }
        reply?.written = true
        resolve(at: now)
    }

    private func resolve(at now: ContinuousClock.Instant) {
        guard let reply else { return }
        guard !reply.invalid, now >= since, now - since < .seconds(5) else { return fault(at: now) }
        guard reply.written, reply.result != nil else { return }
        self.reply = nil
        if kind == .ecg, phase == .stopping, reply.sequence == 4, !reply.accepted {
            // A refused generation stop is not evidence that live output is off.
            // Close the independent output gate and preserve the recovery marker.
            uncertain = true
            return issueECG(139, 0, sequence: 5, at: now)
        }
        guard reply.accepted else { return fault(at: now) }
        if kind == .ecg {
            if phase == .starting {
                if cancelled && reply.sequence < 3 {
                    // Generation was never requested. Close only the live gate.
                    phase = .stopping
                    status = "Stopping ECG output…"
                    return issueECG(139, 0, sequence: 5, at: now)
                }
                if cancelled { return issue(start: false, at: now) }
                switch reply.sequence {
                case 1: return issueECG(139, 1, sequence: 2, at: now)
                case 2: return issueECG(124, 2, sequence: 3, at: now)
                default: break
                }
            } else if reply.sequence == 4 {
                return issueECG(139, 0, sequence: 5, at: now)
            }
        }
        if phase == .starting {
            phase = .active
            since = now
            status = kind == .ecg ? "Touch both contacts gently and stay still. Keep Froop open." : "Listening for sensor readings…"
            if cancelled { stop(at: now) }
        } else if uncertain {
            disconnect()
        } else {
            phase = .quiet
            controls = DeliveryWindow()
            since = now + .milliseconds(1700)
            status = "Checking that the stream stopped…"
        }
    }

    func tick(at now: ContinuousClock.Instant, clear: Bool = true) {
        let elapsed = now - since
        switch phase {
        case .observing:
            if elapsed >= .seconds(360) { stop(at: now) }
        case .baseline, .quiet:
            guard elapsed >= .milliseconds(17300) else { return }
            guard clear, elapsed < .seconds(20),
                  controls.matches([], elapsed: Int(elapsed / .milliseconds(1))) else { return disconnect() }
            if phase == .baseline {
                issue(start: true, at: now)
            } else {
                phase = .releasing
                since = now
                status = "Closing sensor channels…"
            }
        case .starting, .stopping, .releasing:
            if elapsed >= .seconds(5) { fault(at: now) }
        case .active:
            if elapsed >= .seconds(62) { stop(at: now) }
        case .settling:
            if elapsed >= .milliseconds(3500) { issue(start: false, at: now) }
        case .idle, .done: break
        }
    }

    func released(at now: ContinuousClock.Instant = .now) {
        guard canRelease else { return }
        guard now >= since, now - since < .seconds(5) else { return disconnect() }
        guard let kind else { return finish("Listening stopped.") }
        do {
            guard try Self.pending(in: folder) == kind else { return disconnect() }
            try FileManager.default.removeItem(at: Self.marker(folder))
            finish("Stream stopped.")
        } catch { disconnect() }
    }

    func stop(at now: ContinuousClock.Instant) {
        switch phase {
        case .observing:
            phase = .releasing
            since = now
            status = "Closing sensor channels…"
        case .baseline: finish("Cancelled before starting.")
        case .starting:
            // Do not overlap writes. An unreturned start can still take effect.
            cancelled = true
            status = "Waiting to stop…"
        case .active:
            if now - since < .milliseconds(3500) {
                phase = .settling
                status = "Waiting to stop…"
            } else {
                issue(start: false, at: now)
            }
        default: break
        }
    }

    func fault(at now: ContinuousClock.Instant) {
        switch phase {
        case .observing, .baseline, .stopping, .quiet, .releasing: disconnect()
        case .starting, .active, .settling:
            // A late callback could belong to the start. Attempt cleanup but
            // require stop-only recovery on a new link before clearing the marker.
            uncertain = true
            reply = nil
            phase = .active
            stop(at: now)
        case .idle, .done: break
        }
    }

    func disconnect() {
        guard !isFinished else { return }
        if kind == nil && (phase == .observing || phase == .releasing) {
            return finish("Listening interrupted. Reconnect before trying again.")
        }
        finish(phase == .baseline || phase == .idle ? "Couldn’t verify a quiet link. No stream started."
               : "Stop unconfirmed. Reconnect for a stop-only check.")
    }

    private func finish(_ message: String) {
        phase = .done
        status = message
        reply = nil
        send = nil
    }
}
