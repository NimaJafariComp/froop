import CoreBluetooth
import Observation
import UIKit

/// One foreground trial on Receiver's existing MG connection. Never auto-start or auto-retry.
@MainActor @Observable
final class SensorLink {
    // A dedicated build for a coordinated single-collector window only.
    #if PULSE_SENSOR_WINDOW && !PULSE_OBSERVE && !targetEnvironment(simulator)
    static let windowReleased = true
    #else
    static let windowReleased = false
    #endif
    static let folder = LiveSession.storage().appending(path: "SensorTrial")
    private static func vendor(_ n: Int) -> CBUUID { CBUUID(string: "FD4B000\(n)-CCE1-4033-93CE-002D5875F58A") }
    private let identity = ["2A24", "2A27"].map { CBUUID(string: $0) }
    private var identityReads = [CBCharacteristic]()
    private weak var device: CBPeripheral?
    private weak var recorder: LiveRecorder?
    private var info: CBService?
    private var service: CBService?
    private var control: CBCharacteristic?
    private var requests = ProbeRequests<CBCharacteristic>()
    private var buffers = [UInt8: StreamFrames]()
    enum Request: Equatable { case stream(StreamKind, SensorTrial.Wrist?), recovery, observation }
    private var requested: Request = .recovery
    private var saveAdditional = false
    private var firstPacket = true
    private var historyRoutes = Set<UInt8>()
    @ObservationIgnored private var incomingHistory = [SensorReceipt]()
    private var historyGeneration = UUID()
    private(set) var historyCheck: LiveDatabase.HistoryCheck?
    private(set) var historyRevision = 0
    private(set) var historyStartRevision = 0
    private var trial: SensorTrial?
    private var timer: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    private(set) var status = ""
    private(set) var review = SensorReview()
    private(set) var usedConnection = false
    var running: Bool { device != nil }

    func begin(_ request: Request, saveAdditional: Bool, device: CBPeripheral, info: CBService, recorder: LiveRecorder) {
        guard Self.windowReleased, !usedConnection, !running else { return }
        if request == .observation {
            do {
                guard try SensorTrial.pending(in: Self.folder) == nil else {
                    status = "Stop the previous stream first."
                    return
                }
            } catch { status = "Can’t read the pending stop. Unlock this iPhone."; return }
        }
        usedConnection = true
        requested = request
        self.saveAdditional = saveAdditional
        firstPacket = true
        historyRoutes.removeAll()
        incomingHistory = []
        historyGeneration = UUID()
        historyCheck = nil
        self.device = device
        self.info = info
        self.recorder = recorder
        review = SensorReview()
        deadline = .now + .seconds(15)
        status = "Checking your MG…"
        device.discoverServices([Self.vendor(1)])
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, self.running else { return }
                self.tick(at: .now)
            }
        }
    }

    private var verified: CBPeripheral? {
        guard let device, device.state == .connected,
              LiveSession.matches(device.name ?? "", ownerDigest: LiveSession.ownerDigest),
              let info, let services = device.services,
              services.filter({ $0.uuid == info.uuid }).count == 1,
              services.contains(where: { $0 === info }) else { return nil }
        if let service {
            guard services.filter({ $0.uuid == service.uuid }).count == 1,
                  services.contains(where: { $0 === service }) else { return nil }
        }
        return device
    }

    func discovered(_ error: Error?) {
        guard error == nil, service == nil, let device = verified, let info,
              let vendor = device.services?.filter({ $0.uuid == Self.vendor(1) }),
              vendor.count == 1, let service = vendor.first else { return end() }
        self.service = service
        device.discoverCharacteristics(identity, for: info)
    }

    private func unique(_ uuid: CBUUID, in source: CBService) -> CBCharacteristic? {
        guard let items = source.characteristics?.filter({ $0.uuid == uuid }),
              items.count == 1, let item = items.first, item.service === source else { return nil }
        return item
    }

    func discovered(_ source: CBService, error: Error?) {
        guard let device = verified, let service, error == nil, control == nil else { return end() }
        if source === info {
            guard identityReads.isEmpty else { return end() }
            identityReads = identity.compactMap { unique($0, in: source) }
            guard identityReads.count == 2,
                  identityReads.allSatisfy({ $0.properties.contains(.read) && !$0.isNotifying }) else { return end() }
            device.readValue(for: identityReads[0])
        } else if source === service {
            guard requests.hasControl, requests.channels.isEmpty else { return end() }
            if requested != .observation {
                guard let tx = unique(Self.vendor(2), in: service),
                      tx.properties.contains(.write), !tx.isNotifying else { return end() }
                control = tx
            }
            requests.channels = (3...5).compactMap { unique(Self.vendor($0), in: service) }
            guard requests.channels.count == 3,
                  requests.channels.allSatisfy({ $0.properties.contains(.notify) && !$0.isNotifying }),
                  let first = requests.nextEnable() else { return end() }
            device.setNotifyValue(true, for: first)
        }
    }

    func handles(_ source: CBService?) -> Bool {
        running && source != nil && (source === service || source === info)
    }

    func changed(_ item: CBCharacteristic, error: Error?) {
        guard let device = verified, let service, unique(item.uuid, in: service) === item,
              requests.confirm(item, notifying: item.isNotifying, error: error) == nil else { return end() }
        if requests.releasing {
            if let next = requests.nextDisable() { device.setNotifyValue(false, for: next) }
            else {
                guard !buffers.values.contains(where: \.partial) else { return end() }
                trial?.released()
                end()
            }
        } else if let next = requests.nextEnable() {
            device.setNotifyValue(true, for: next)
        } else {
            deadline = nil
            let trial = SensorTrial(folder: Self.folder)
            self.trial = trial
            if requested == .observation {
                trial.beginObservation(at: .now)
            } else {
                trial.send = { [weak self] data in self?.write(data) }
                if case let .stream(kind, wrist) = requested { trial.begin(kind, wrist: wrist, at: .now) }
                else { trial.begin(nil, at: .now) }
            }
            status = trial.status
        }
    }

    private func write(_ data: Data) {
        guard let device = verified, let control, let service,
              unique(control.uuid, in: service) === control, control.properties.contains(.write),
              requests.enabled == 3, !requests.releasing, requests.channels.allSatisfy({
                  unique($0.uuid, in: service) === $0 && $0.isNotifying
              }) else { return end() }
        device.writeValue(data, for: control, type: .withResponse)
    }

    private func checkECGConsent(at now: ContinuousClock.Instant) {
        guard case .stream(.ecg, _) = requested else { return }
        if UIApplication.shared.applicationState != .active ||
            !UIApplication.shared.isProtectedDataAvailable || recorder?.recording != true {
            trial?.stop(at: now)
        }
    }

    func wrote(_ item: CBCharacteristic, error: Error?) {
        guard verified != nil, item === control, let trial else { return end() }
        checkECGConsent(at: .now)
        trial.wrote(success: error == nil, at: .now)
    }

    func receive(_ item: CBCharacteristic, error: Error?, at now: ContinuousClock.Instant) {
        guard let device = verified, let service else { return end() }
        if item.service === info {
            guard error == nil, identityReads.first === item, let info, unique(item.uuid, in: info) === item,
                  let value = WearEvents.identityText(item.value) else { return end() }
            identityReads.removeFirst()
            if let next = identityReads.first {
                guard ["WHOOP MG", "MG", "WS50"].contains(value) else { return end() }
                device.readValue(for: next)
            } else {
                guard WearEvents.eligible("50.44.1.0", hardware: value, recheck: true) else { return end() }
                requests.hasControl = true
                let first = requested == .observation ? 3 : 2
                device.discoverCharacteristics((first...5).map(Self.vendor), for: service)
            }
            return
        }
        guard let index = requests.channels.firstIndex(where: { $0 === item }),
              unique(item.uuid, in: service) === item, item.isNotifying else { return end() }
        // A stream still running after an interrupted start can arrive before recovery subscribes to all routes.
        guard let trial else {
            if case .stream = requested { end() }
            return
        }
        if requested == .observation {
            guard UIApplication.shared.applicationState == .active,
                  UIApplication.shared.isProtectedDataAvailable, recorder?.recording == true
            else { return stop() }
            trial.tick(at: now)
            guard trial.collecting else { return }
        }
        checkECGConsent(at: now)
        guard index < requests.enabled else { return end() }
        let route = UInt8(index + 3)
        var parser = buffers[route] ?? StreamFrames()
        let valid = parser.receive(error == nil ? item.value ?? Data() : Data()) { frame in
            if requested == .observation {
                guard trial.collecting else { return }
                if let marker = SensorReview.HistoryMarker(frame) {
                    switch marker {
                    case .start:
                        historyRoutes.insert(route)
                        incomingHistory = []
                        historyGeneration = UUID()
                        historyCheck = nil
                    case .end:
                        historyRoutes.remove(route)
                        historyGeneration = UUID()
                        historyCheck = nil
                    }
                    save(Data(frame), route: route, at: now)
                } else if historyRoutes.contains(route), frame[8] == 48 || frame[8] == 50 {
                    // Preserve the interruption without retaining unclassified event contents
                    // or treating a possible historical wear event as live contact.
                    save(Data(), route: route, at: now)
                } else if SensorReview.accepts(frame, revision: "50.44.1.0") ||
                            SensorReview.AdditionalRecord(frame) != nil || SensorReview.PowerReport(frame) != nil ||
                            SensorReview.ThermalReport(frame) != nil {
                    save(Data(frame), route: route, at: now)
                } else if [40, 41, 43, 47, 49].contains(frame[8]) {
                    reject(route, at: now)
                }
                return
            }
            // Preserve only the triggering packet during an opted-in active trial.
            // The state machine must still stop on unexpected traffic.
            if case .stream(.ecg, _) = requested, StreamKind.ecg.matchesReport(frame) {
                trial.frame(frame, route: route, at: now)
                guard trial.collecting else { return }
                guard SensorReview.AdditionalRecord(frame) != nil else { return reject(route, at: now) }
                save(Data(frame), route: route, at: now)
                return
            }
            if saveAdditional, trial.collecting, SensorReview.AdditionalRecord(frame) != nil {
                save(Data(frame), route: route, at: now)
            }
            trial.frame(frame, route: route, at: now)
            let wear = frame[8] == 48 && [9, 10].contains(frame[10])
            guard trial.collecting, case let .stream(kind, _) = requested, kind.matchesReport(frame) || wear else { return }
            if SensorReview.accepts(frame, revision: "50.44.1.0") {
                save(Data(frame), route: route, at: now)
            } else { reject(route, at: now) }
        }
        buffers[route] = parser
        if !valid { reject(route, at: now) }
    }

    private func reject(_ route: UInt8, at now: ContinuousClock.Instant) {
        save(Data(), route: route, at: now)
        trial?.fault(at: now)
    }

    private func save(_ frame: Data, route: UInt8, at now: ContinuousClock.Instant) {
        guard trial?.collecting == true, requested != .recovery, let recorder, recorder.recording else { return }
        if firstPacket && recorder.hasSensorReceipts && !frame.isEmpty {
            guard recorder.receiveSensor(route: route, revision: "50.44.1.0", frame: Data(), at: now) != nil
            else { return stop() }
        }
        firstPacket = false
        // A saved-count comparison is weaker than readback against this exact capture.
        // Only retain a bounded, uninterrupted foreground transfer until its END commits.
        var didSave: (@MainActor @Sendable (SensorReceipt) -> Void)?
        if requested == .observation, frame.count == 52, frame[8] == 49, frame[10] == 1 {
            didSave = { [weak self] _ in self?.historyStartRevision += 1 }
        } else if requested == .observation, frame.count == 36, frame[8] == 49, frame[10] == 2 {
            // Never pool receipts from overlapping notification routes.
            let captured = incomingHistory.first?.route == route ? incomingHistory : []
            if incomingHistory.first?.route == route { incomingHistory = [] }
            let generation = historyGeneration
            didSave = { [weak self, database = recorder.database] end in
                // Invalidate cached day queries even if the connection closed during the write.
                self?.historyRevision += 1
                Task { @MainActor [weak self] in
                    guard self?.historyGeneration == generation else { return }
                    let result = try? await database.checkHistory(in: end.recording, endingAt: end.id,
                                                                  received: captured + [end])
                    guard self?.historyGeneration == generation else { return }
                    self?.historyCheck = result ?? .incomplete
                }
            }
        }
        guard let receipt = recorder.receiveSensor(route: route, revision: "50.44.1.0", frame: frame, at: now,
                                                   didSave: didSave) else { return stop() }
        review.append(receipt)
        if requested == .observation, historyRoutes.contains(route) {
            if frame.isEmpty || incomingHistory.count >= 4097 {
                incomingHistory = []
            } else if incomingHistory.first?.route == route || review.marker != nil {
                incomingHistory.append(receipt)
            }
        }
    }

    func heart(valid: Bool, at now: ContinuousClock.Instant) {
        guard let trial else { return }
        if valid { trial.heart(at: now) } else { trial.fault(at: now) }
    }

    func tick(at now: ContinuousClock.Instant) {
        guard let device = verified, deadline.map({ now < $0 }) ?? true else { return end() }
        let foreground = UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
        let stopObservation = requested == .observation && (!foreground || recorder?.recording != true)
        guard let trial else {
            if stopObservation { end() }
            return
        }
        if !foreground || stopObservation { trial.stop(at: now) }
        if case .stream(.ecg, _) = requested, recorder?.recording != true { trial.stop(at: now) }
        trial.tick(at: now, clear: !buffers.values.contains(where: \.partial))
        status = trial.status
        if trial.isFinished { end() }
        else if trial.canRelease, !requests.releasing, let item = requests.nextDisable() {
            device.setNotifyValue(false, for: item)
        }
    }

    func stop() {
        if let trial { trial.stop(at: .now) }
        else if running { end() }
    }

    func end() {
        guard running else { return }
        timer?.cancel()
        timer = nil
        if let partial = buffers.first(where: { $0.value.partial }) {
            save(Data(), route: partial.key, at: .now)
        }
        trial?.disconnect()
        status = trial?.status ?? "Couldn’t verify this connection. Reconnect and try again."
        if let device = verified {
            for item in requests.cancel() { device.setNotifyValue(false, for: item) }
        }
        device = nil
        control = nil
        service = nil
        identityReads = []
        info = nil
        buffers = [:]
        incomingHistory = []
        requests = ProbeRequests()
        trial = nil
        saveAdditional = false
        recorder = nil
    }

    func disconnected() {
        end()
        historyGeneration = UUID()
        historyCheck = nil
        usedConnection = false
        review = SensorReview()
    }
}
