import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

@MainActor @Observable
final class LiveRecorder {
    /// In-memory evidence of successive staged writes during one protection window.
    struct ProtectedSpan {
        let count: Int
        let duration: TimeInterval
        let largestGap: TimeInterval
        fileprivate let epoch: Int
        fileprivate let ordinal: Int64
        fileprivate let elapsed: TimeInterval
    }

    let database: LiveDatabase
    @ObservationIgnored var onStop: (@MainActor () -> Void)?
    private enum Work: Sendable {
        case prepare, recover, close
        case insert(Sample, background: Bool)
    }
    private enum Sample: Sendable {
        case heart(PhoneReceipt, protectedEpoch: Int?)
        case sensor(SensorReceipt, (@MainActor @Sendable (SensorReceipt) -> Void)?)

        func write(to database: isolated LiveDatabase, background: Bool) throws {
            switch self {
            case let .heart(receipt, _): try database.insert(receipt, background: background)
            case let .sensor(receipt, _): try database.insert(receipt, background: background)
            }
        }
    }
    private let isProtectedDataAvailable: @MainActor () -> Bool
    @ObservationIgnored private var protectionEpoch = 0
    private(set) var protectedSpan: ProtectedSpan?
    private(set) var longestProtectedSpan: ProtectedSpan?
    private var recoveryDeferred = false
    private var continuation: AsyncStream<Work>.Continuation?
    private var backgroundEnabled = false
    private var away = false
    private(set) var prepared = false
    private(set) var pending = 0
    private(set) var recoveryRevision = 0
    private var writer: Task<Void, Never>?
    // Accept notifications immediately, but only one writer may use staging at a time.
    private var restartAfterDrain: (id: Int64, stream: AsyncStream<Work>, background: Bool)?
    private var origin: ContinuousClock.Instant?
    private var identifier: Int64 = 0
    private var ordinal: Int64 = 0
    private var sensorOrdinal: Int64 = 0
    var hasSensorReceipts: Bool { sensorOrdinal > 0 }
    private var lastReceipt: ContinuousClock.Instant?
    private var sensorsPending = false
    private(set) var saved = 0
    private(set) var failure: String?
    var recording: Bool { continuation != nil }
    var saving: Bool { writer != nil }

    init(database: LiveDatabase = LiveDatabase(),
         isProtectedDataAvailable: @escaping @MainActor () -> Bool = {
             #if os(iOS)
             UIApplication.shared.isProtectedDataAvailable
             #else
             true
             #endif
         }) {
        self.database = database
        self.isProtectedDataAvailable = isProtectedDataAvailable
    }

    func completed() async throws -> [Recording] {
        let sessions = try await database.recordings()
        return sessions.filter { !saving || $0.id != identifier }
    }

    func enableBackground(_ enabled: Bool) {
        guard backgroundEnabled != enabled else { return }
        protectionEpoch += 1
        backgroundEnabled = enabled
        if recording { enqueue(enabled ? .prepare : .close) }
    }

    func enteredBackground() {
        protectionEpoch += 1
        protectedSpan = nil
        longestProtectedSpan = nil
        away = backgroundEnabled
    }

    // Unlock can happen while another app is still visible.
    func protectedDataBecameAvailable() {
        protectionEpoch += 1
        if recoveryDeferred && !away { enteredForeground() }
    }

    @discardableResult
    func enteredForeground() -> Task<Void, Never>? {
        protectionEpoch += 1
        guard away || recoveryDeferred else { return nil }
        away = false
        recoveryDeferred = !isProtectedDataAvailable()
        guard !recoveryDeferred else { return nil }
        if recording { enqueue(.recover) }
        guard !recording else { return nil }
        // A disconnect can end the writer while locked, leaving no stream for .recover.
        let session = restartAfterDrain?.id ?? identifier
        return Task { [weak self, writer, database] in
            await writer?.value
            guard let self, self.identifier == session, !self.away else { return }
            guard self.isProtectedDataAvailable() else {
                self.recoveryDeferred = true
                return
            }
            do {
                try await database.recover()
                if self.identifier == session { self.didRecover() }
            } catch {
                guard self.identifier == session, !self.away else { return }
                guard self.isProtectedDataAvailable() else {
                    self.recoveryDeferred = true
                    return
                }
                self.failure = "Couldn’t restore background readings. Unlock this iPhone and open Band to retry."
            }
        }
    }

    #if PULSE_SENSOR_WINDOW && !PULSE_OBSERVE && !targetEnvironment(simulator)
    // A foreground history burst can arrive before the writer runs. Budget one
    // bounded transfer plus START and END alongside the normal recording queue.
    static let queueCapacity = 32 + 4096 + 2
    #else
    static let queueCapacity = 32
    #endif

    func start() {
        guard !recording else { return }
        guard restartAfterDrain == nil else {
            failure = "Earlier recordings are still saving. Start recording again when they finish."
            return
        }
        let (stream, sink) = AsyncStream<Work>.makeStream(bufferingPolicy: .bufferingOldest(Self.queueCapacity))
        let id = Int64.random(in: 1...Int64.max)
        ordinal = 0
        sensorOrdinal = 0
        lastReceipt = nil
        origin = nil
        protectionEpoch += 1
        protectedSpan = nil
        longestProtectedSpan = nil
        failure = nil
        continuation = sink
        if backgroundEnabled { enqueue(.prepare) }
        if saving {
            restartAfterDrain = (id, stream, backgroundEnabled)
        } else {
            beginWriting(id: id, stream: stream)
        }
    }

    private func beginWriting(id: Int64, stream: AsyncStream<Work>) {
        identifier = id
        saved = 0
        pending = 0
        sensorsPending = false
        writer = Task { [weak self, database] in
            do {
                for await work in stream {
                    switch work {
                    case .prepare:
                        if self?.prepared == true { continue }
                        try await database.prepareBackground()
                        self?.prepared = true
                    case .recover:
                        // A quick relock can overtake a queued foreground transition.
                        if self?.shouldDeferRecovery() == true { continue }
                        do { try await database.recover() }
                        catch {
                            if self?.shouldDeferRecovery() == true { continue }
                            throw error
                        }
                        self?.didRecover()
                    case .close:
                        self?.prepared = false
                        await database.closeBackground()
                    case let .insert(sample, background):
                        var stage = background || self?.shouldDeferRecovery() == true
                        do { try await sample.write(to: database, background: stage) }
                        catch {
                            // A lock may overtake an in-flight archive write. Preserve the
                            // original ordinal so recovery can verify an uncertain commit.
                            guard !stage, let self, self.prepared,
                                  !self.isProtectedDataAvailable() else { throw error }
                            if !self.away { self.recoveryDeferred = true }
                            try await sample.write(to: database, background: true)
                            stage = true
                        }
                        guard case let .heart(receipt, epoch) = sample else {
                            if stage { self?.sensorsPending = true }
                            else if case let .sensor(row, didSave) = sample { didSave?(row) }
                            continue
                        }
                        if stage {
                            self?.pending += 1
                            if let epoch { self?.confirmStaging(receipt, epoch: epoch) }
                        } else {
                            self?.saved += 1
                        }
                    }
                }
            } catch {
                self?.failure = "Recording stopped. Unlock your phone and check available storage. Earlier saved readings remain in History."
                self?.restartAfterDrain = nil
                self?.finish()
            }
            // A waiting opted-in session may need the open staging handle while locked.
            if self?.restartAfterDrain?.background != true {
                self?.prepared = false
                await database.closeBackground()
            }
            self?.writer = nil
            if let self, let next = self.restartAfterDrain {
                self.restartAfterDrain = nil
                self.beginWriting(id: next.id, stream: next.stream)
                // Stop may already have closed the new stream. Its caller awaits
                // this task, so flush accepted work before reporting completion.
                if !self.recording { await self.writer?.value }
            }
        }
    }

    @discardableResult
    func receive(_ rate: HeartRate, at time: ContinuousClock.Instant,
                 startsSegment: Bool) -> RunRecord.TimerArchive? {
        guard recording else { return nil }
        let start = origin ?? time
        origin = start
        ordinal += 1
        let bytes = rate.rrTicks.map(\.littleEndian).withUnsafeBytes { Data($0) }
        let receipt = PhoneReceipt(recording: restartAfterDrain?.id ?? identifier, id: ordinal, received: .now,
                                   elapsed: (time - start) / .seconds(1), bpm: Int(rate.bpm),
                                   startsSegment: ordinal > 1 && startsSegment, rrBytes: bytes,
                                   contactConfirmed: rate.contact == true)
        let background = away && backgroundEnabled
        let unavailable = background && !isProtectedDataAvailable()
        if background && !unavailable { protectionEpoch += 1 }
        let epoch = unavailable ? protectionEpoch : nil
        guard enqueue(.insert(.heart(receipt, protectedEpoch: epoch), background: background)) else { return nil }
        lastReceipt = time
        return RunRecord.TimerArchive(recording: receipt.recording, firstOrdinal: receipt.id)
    }

    @discardableResult
    func receiveSensor(route: UInt8, revision: String, frame: Data, at time: ContinuousClock.Instant,
                       didSave: (@MainActor @Sendable (SensorReceipt) -> Void)? = nil) -> SensorReceipt? {
        guard recording, let origin, let lastReceipt, time >= lastReceipt else { return nil }
        let receipt = SensorReceipt(recording: restartAfterDrain?.id ?? identifier, id: sensorOrdinal + 1,
                                    anchor: ordinal, received: .now, elapsed: (time - origin) / .seconds(1),
                                    route: route, revision: revision, frame: frame)
        guard receipt.valid, enqueue(.insert(.sensor(receipt, didSave), background: away && backgroundEnabled)) else { return nil }
        sensorOrdinal = receipt.id
        self.lastReceipt = time
        return receipt
    }

    private func didRecover() {
        guard pending > 0 || sensorsPending else { return }
        sensorsPending = false
        saved += pending
        pending = 0
        // A foreground history query can finish before the writer drains its queue.
        recoveryRevision += 1
    }

    private func shouldDeferRecovery() -> Bool {
        // The queue can still be draining authorized work after Stop clears the toggle.
        guard prepared else { return false }
        if away { return true }
        if !isProtectedDataAvailable() { recoveryDeferred = true }
        return recoveryDeferred
    }

    private func confirmStaging(_ receipt: PhoneReceipt, epoch: Int) {
        guard epoch == protectionEpoch, away, backgroundEnabled, !isProtectedDataAvailable() else { return }
        var count = 1
        var duration: TimeInterval = 0
        var largest: TimeInterval = 0
        if let previous = protectedSpan, previous.epoch == epoch, !receipt.startsSegment,
           receipt.id == previous.ordinal + 1 {
            let gap = receipt.elapsed - previous.elapsed
            if gap > 0 && gap <= LiveSession.maximumCoverageGap {
                count += previous.count
                duration = previous.duration + gap
                largest = max(previous.largestGap, gap)
            }
        }
        protectedSpan = ProtectedSpan(count: count, duration: duration, largestGap: largest,
                                      epoch: epoch, ordinal: receipt.id, elapsed: receipt.elapsed)
        // Keep the result through foreground recovery, but never compare across protection windows.
        if let best = longestProtectedSpan, best.epoch == epoch, best.duration >= duration { return }
        longestProtectedSpan = protectedSpan
    }

    @discardableResult
    private func enqueue(_ work: Work) -> Bool {
        guard let continuation else { return false }
        guard case .enqueued = continuation.yield(work) else {
            failure = "Recording stopped because storage fell behind. Check History for saved readings."
            finish()
            return false
        }
        return true
    }

    @discardableResult
    func finish() -> Task<Void, Never>? {
        guard let continuation else { return writer }
        if ordinal == 0 { restartAfterDrain = nil }
        continuation.finish()
        self.continuation = nil
        onStop?()
        return writer
    }
}
