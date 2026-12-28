import zlib

// Local stand-ins only. This file is outside the iPhone target.
final class RouteTracker {
    private(set) var stopped = false
    func stop() { stopped = true }
}
protocol CBCentralManagerDelegate: AnyObject {}
protocol CBPeripheralDelegate: AnyObject {}
@MainActor enum SensorClock {
    static var instant: ContinuousClock.Instant?
    static var now: ContinuousClock.Instant { instant ?? .now }
}
let CBAdvertisementDataLocalNameKey = "Name"
let CBCentralManagerOptionRestoreIdentifierKey = "RestoreID"
let CBCentralManagerRestoredStatePeripheralsKey = "Peripherals"
struct CBUUID: Equatable { let string: String }
final class CBService {
    let uuid: CBUUID
    var characteristics: [CBCharacteristic]?
    init(_ uuid: CBUUID) { self.uuid = uuid }
}
final class CBCharacteristic {
    let uuid: CBUUID
    weak var service: CBService?
    var value: Data?
    enum Property { case read, notify, write }
    var properties: Set<Property> = [.read, .notify]
    var isNotifying = true
    init(_ uuid: CBUUID, _ service: CBService) {
        self.uuid = uuid
        self.service = service
    }
}
final class CBPeripheral {
    enum State { case connected, disconnected, connecting, disconnecting }
    var state = State.connected
    let identifier = UUID()
    var name: String? = "WHOOP MG TEST"
    var services: [CBService]?
    weak var delegate: CBPeripheralDelegate?
    var discoveries = 0, requests = 0
    enum WriteType { case withResponse }
    var writes: [Data] = []
    var lastRequest: (Bool, CBCharacteristic)?
    var reads: [CBCharacteristic] = []
    func discoverServices(_ list: [CBUUID]) { discoveries += 1 }
    func discoverCharacteristics(_ list: [CBUUID], for service: CBService) {}
    func readValue(for x: CBCharacteristic) { reads.append(x) }
    func setNotifyValue(_ b: Bool, for x: CBCharacteristic) {
        requests += 1
        lastRequest = (b, x)
    }
    func writeValue(_ data: Data, for item: CBCharacteristic, type: WriteType) {
        precondition(item.properties.contains(.write))
        writes.append(data)
    }
}
final class CBCentralManager {
    enum Access { case allowedAlways, denied }
    @MainActor static var authorization = Access.allowedAlways
    enum State { case unknown, poweredOn, unauthorized, poweredOff, unsupported, resetting }
    var state = State.poweredOn
    weak var delegate: CBCentralManagerDelegate?
    var connections = 0, cancellations = 0
    let restoreID: String?
    init(delegate: CBCentralManagerDelegate, queue: DispatchQueue?, options: [String: Any]? = nil) {
        self.delegate = delegate
        restoreID = options?[CBCentralManagerOptionRestoreIdentifierKey] as? String
    }
    var peripheral: CBPeripheral?
    var scans = 0
    func retrievePeripherals(withIdentifiers: [UUID]) -> [CBPeripheral] {
        [peripheral].compactMap { $0 }.filter { withIdentifiers.contains($0.identifier) }
    }
    func stopScan() {}
    func scanForPeripherals(withServices: [CBUUID]) { scans += 1 }
    func connect(_ b: CBPeripheral) {
        connections += 1
        b.state = .connecting
    }
    func cancelPeripheralConnection(_ b: CBPeripheral) {
        cancellations += 1
        b.state = .disconnecting
    }
}
@MainActor final class UIApplication {
    enum State { case active, inactive, background }
    var applicationState = State.active
    static let shared = UIApplication()
    var isProtectedDataAvailable = true
}

private enum LinkLoss: String, CaseIterable {
    case foreground, background, stop, optOut, changedKey, writerEnded, failed, setupExpired
    case manual, noBackground, silent, alreadyDisconnected, beforeFirst, fleeting, writerEndedForeground, duplicateDrop
}

private enum InvalidFirmware: CaseIterable {
    case duplicateService, duplicateItem, unreadable, notifying, discoveryError, absent
}

private enum CallbackCase: String, CaseIterable {
    case delayedStop, delayedRestore, delayedManual, tapBeforeUnlockNotice, damagedOnUnlock
    case changedSelection, recordingEnded
    case boundary, wrongManager, radio, discover, select, foreground, connect, services, channels, subscription
    case first, onTime, duplicateDiscovery, lateFailure, failedSetup, retry, lostAgain, silence, poorContact, invalid
}

private enum PassiveEnd: CaseIterable { case manual, expired, locked, ended, malformed, archive }

private enum Relaunch: String, CaseIterable {
    case absent, foregroundOnly, damaged, locked, denied, coldForeground, noEvent
    case noName, wrongName, wrongID, multiple, disconnected, revoked, relock, powerOff
    case stop, optOut, expired, connecting, connected, subscribed, activeFirst, writerStopped
    case delayedUnlock, renamed, lostNotification, noListener, vanishedActive
}

private let archiveStart = 1_700_006_280 // Two minutes before midnight UTC.

private func verifyArchiveReplay(complete: Bool = true) async throws {
    let database = LiveDatabase()
    let start = Date(timeIntervalSince1970: Double(archiveStart))
    let interval = DateInterval(start: start, duration: 600)
    let combined = try await database.dailyCoverage(in: interval, maximum: 120)
    precondition(combined?.storedSeconds == (complete ? 299 : 0))
    precondition(combined?.seconds == combined?.storedSeconds)
    precondition((combined?.loadProfile?.recordedStrain != nil) == complete)
    precondition(combined?.intervalSeconds == 0)
    let pulse = try await database.storedPulse(in: interval)
    let night = try await database.nightCoverage(in: interval)
    precondition(pulse.windows.map(\.count) == (complete ? [300] : []) && pulse.conflicts == 0)
    precondition(night.pulseMinutes == (complete ? 5 : 0) && night.temperatureMinutes == (complete ? 5 : 0))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let days = try await database.storedPulseDays(before: interval.end, calendar: calendar)
    let midnight = start.addingTimeInterval(120)
    for (date, count) in [(start, 120), (midnight, 180)] {
        let day = calendar.dateInterval(of: .day, for: date)!
        precondition(days.contains(day.start) == complete)
        let load = try await database.dailyCoverage(in: day, maximum: 120)
        precondition(load?.storedSeconds == (complete ? (date == start ? 120 : 179) : 0))
        let result = try await database.storedPulse(in: day)
        precondition(result.windows.map(\.count) == (complete ? [count] : []))
    }
}

extension Receiver {
    fileprivate func replaySensorLink(wrongHardware: Bool = false, unexpected: Bool = false, recovery: Bool = false, extra: Bool? = nil,
                                      passive: PassiveEnd? = nil, ecg: Bool = false) async throws {
        let central = CBCentralManager(delegate: self, queue: nil)
        let device = CBPeripheral()
        manager = central
        band = device
        defer { SensorClock.instant = nil; stop() }
        let hrs = CBService(heart), dis = CBService(info)
        let hr = CBCharacteristic(measurement, hrs)
        hrs.characteristics = [hr]
        func identity(_ id: CBUUID, _ value: String) -> CBCharacteristic {
            let item = CBCharacteristic(id, dis)
            item.properties = [.read]
            item.isNotifying = false
            item.value = Data(value.utf8)
            return item
        }
        func update(_ item: CBCharacteristic) {
            peripheral(device, didUpdateValueFor: item, error: nil)
        }
        let version = identity(revision, "50.44.1.0")
        let model = identity(CBUUID(string: "2A24"), "WS50")
        let hardware = identity(CBUUID(string: "2A27"), wrongHardware ? "other" : "WS50_r03")
        dis.characteristics = [version, model, hardware]
        device.services = [hrs, dis]
        centralManager(central, didConnect: device)
        peripheral(device, didDiscoverServices: nil)
        peripheral(device, didDiscoverCharacteristicsFor: hrs, error: nil)
        peripheral(device, didUpdateNotificationStateFor: hr, error: nil)
        peripheral(device, didDiscoverCharacteristicsFor: dis, error: nil)
        update(version)
        hr.value = Data([0, 73])
        update(hr)
        beginSensorObservation()
        beginSensors(.steps)
        precondition(!sensors.usedConnection && device.writes.isEmpty)
        recorder.start()
        UIApplication.shared.isProtectedDataAvailable = false
        beginSensorObservation()
        beginSensors(.steps)
        UIApplication.shared.isProtectedDataAvailable = true
        precondition(!sensors.usedConnection)
        UIApplication.shared.applicationState = .background
        beginSensorObservation()
        beginSensors(.steps)
        UIApplication.shared.applicationState = .active
        precondition(!sensors.usedConnection)
        if recovery {
            beginSensorObservation()
            precondition(!sensors.usedConnection && device.writes.isEmpty)
        }
        if ecg { beginSensors(.ecg, wrist: .right) }
        else if passive != nil { beginSensorObservation() }
        else { beginSensors(recovery ? nil : .steps, saveAdditional: extra == true) }
        #if !PULSE_SENSOR_WINDOW
        precondition(!sensors.running && !sensors.usedConnection && device.writes.isEmpty)
        await recorder.finish()?.value
        return
        #else
        precondition(sensors.running && !canRefreshFirmware)
        func vendor(_ number: Int) -> CBUUID {
            CBUUID(string: "FD4B000\(number)-CCE1-4033-93CE-002D5875F58A")
        }
        let service = CBService(vendor(1))
        device.services?.append(service)
        peripheral(device, didDiscoverServices: nil)
        peripheral(device, didDiscoverCharacteristicsFor: dis, error: nil)
        precondition(device.reads.last === model)
        update(model)
        precondition(device.reads.last === hardware)
        update(hardware)
        if wrongHardware {
            precondition(!sensors.running && !canCheckSensors && device.writes.isEmpty)
            await recorder.finish()?.value
            return
        }
        let tx = CBCharacteristic(vendor(2), service)
        tx.isNotifying = false
        tx.properties = [.write]
        let channels = (3...5).map { CBCharacteristic(vendor($0), service) }
        for item in channels { item.isNotifying = false }
        service.characteristics = passive == nil ? [tx] + channels : channels
        peripheral(device, didDiscoverCharacteristicsFor: service, error: nil)
        func confirm(_ item: CBCharacteristic, enabled: Bool) {
            precondition(device.lastRequest?.0 == enabled && device.lastRequest?.1 === item, "Subscription mismatch: \(sensors.status)")
            item.isNotifying = enabled
            peripheral(device, didUpdateNotificationStateFor: item, error: nil)
        }
        let start = ContinuousClock.now
        SensorClock.instant = start
        let packet = Data([170,1,28,0,1,0,35,209,41,1,1,0,0,0,41,0,0,0,0,0,5,0,1,0,0,0,0,0,0,0,0,0,36,95,64,80])
        for item in channels {
            confirm(item, enabled: true)
            if recovery && item === channels[1] {
                item.value = packet
                update(item)
            }
        }
        func summaryFrame() -> Data {
            var summary = Data(repeating: 0, count: 124)
            summary.replaceSubrange(0..<16, with: [170,1,116,0,1,0,63,177,47,18,0,3,0,0,0,51])
            summary[22] = 70
            summary[57] = 15
            summary[73] = 228
            summary[74] = 12
            summary[81] = 32
            summary[82] = 98
            summary.replaceSubrange(120..<124, with: [78,34,108,225])
            return summary
        }

        if let passive {
            SensorClock.instant = start + .seconds(1)
            update(hr)
            let summary = summaryFrame()
            let marker = Data([170,1,44,0,1,0,44,209,49,254,1,232,3,0,0,209,2,
                               3,0,0,128,82,0,0,0,3,0,0,0,50,0,0,0,44,0,0,0,1,0,0,0,0,0,0,0,
                               11,240,9,183,106,69,240])
            channels[1].value = marker.prefix(10)
            update(channels[1])
            channels[1].value = marker.dropFirst(10)
            update(channels[1])
            guard case .start(let version) = sensors.review.marker else { preconditionFailure() }
            precondition(version == SIMD4<UInt32>(50,44,1,0) && device.writes.isEmpty)
            channels[1].value = summary.prefix(18)
            update(channels[1])
            channels[1].value = summary.dropFirst(18)
            update(channels[1])
            guard case let .summary(row) = sensors.review.additional?.detail else { preconditionFailure() }
            precondition(row.ambiguousOxygenCode && recorder.hasSensorReceipts)
            channels[1].value = Data([170,1,16,0,1,0,32,129,50,0,10,0,123,0,0,0,0,0,0,0,251,115,223,101])
            update(channels[1])
            precondition(sensors.review.gaps == 1 && sensors.review.wearEvent == nil)
            channels[1].value = Data([170,1,16,0,1,0,32,129,48,0,9,0,39,0,0,0,0,0,0,0,238,176,90,96])
            update(channels[1])
            precondition(sensors.review.gaps == 2 && sensors.review.wearEvent == nil)
            let endMarker = Data([170,1,28,0,1,0,35,209,49,1,2,232,3,0,0,243,2,
                                      2,0,0,0,239,190,173,222,0,1,0,0,0,0,0,20,72,237,134])
            channels[1].value = endMarker
            update(channels[1])
            guard case .end(2) = sensors.review.marker else { preconditionFailure() }
            for _ in 0..<200 where sensors.historyCheck == nil { try await Task.sleep(for: .milliseconds(5)) }
            precondition(sensors.historyCheck == .differentCapture)
            var second = summary
            second[11] = 4
            second[15] = 52
            second.replaceSubrange(120..<124, with: [47,148,28,162])
            for data in [marker, summary, second, endMarker] {
                channels[1].value = data
                update(channels[1])
            }
            for _ in 0..<200 where sensors.historyCheck == nil { try await Task.sleep(for: .milliseconds(5)) }
            precondition(sensors.historyCheck == .matchedCapture(records: 2, events: 0) && device.writes.isEmpty)
            channels[1].value = Data([170,1,28,0,1,0,35,209,48,1,29,0,51,0,0,0,0,0,11,0,1,0,1,0,244,1,17,3,3,2,255,0,114,172,151,92])
            update(channels[1])
            precondition(sensors.review.power?.event == 29 && sensors.review.wearEvent == nil)
            channels[1].value = Data([170, 1, 36, 0, 1, 0, 46, 177, 48, 1, 3, 0, 51, 0, 0, 0, 0, 0, 19, 0, 2, 17, 3, 0, 0, 60, 15, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 72, 126, 250, 31])
            update(channels[1])
            precondition(sensors.review.power?.event == 3)
            channels[1].value = Data([170, 1, 28, 0, 1, 0, 35, 209, 48, 1, 63, 0, 51, 0, 0, 0, 0, 0, 12, 0, 3, 0, 128, 255, 255, 255, 255, 5, 0, 9, 0, 0, 231, 194, 199, 116])
            update(channels[1])
            precondition(sensors.review.power?.event == 63 && sensors.review.reportedOnBody == nil)
            channels[1].value = Data([170, 1, 44, 0, 1, 0, 44, 209, 48, 1, 109, 0, 51, 0, 0, 0, 0, 0, 28, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 237, 97, 214, 47])
            update(channels[1])
            precondition(sensors.review.power?.event == 63 && device.writes.isEmpty)
            for data in [Data([170, 1, 48, 0, 1, 0, 43, 65, 48, 1, 120, 0, 51, 0, 0, 0, 0, 0, 32, 0, 1, 2, 3, 0, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0, 205, 148, 251, 51]), Data([170, 1, 20, 0, 1, 0, 33, 177, 48, 1, 17, 0, 51, 0, 0, 0, 0, 0, 1, 0, 2, 0, 0, 0, 158, 247, 7, 93])] {
                channels[1].value = data
                update(channels[1])
                precondition(sensors.review.thermalReport != nil && sensors.review.reportedOnBody == nil)
            }
            precondition(batterySource.level == nil)
            channels[1].value = packet
            update(channels[1])
            precondition(sensors.review.stepCounter == 5 && sensors.review.frames == 13)
            channels[1].value = Data([170,1,16,0,1,0,32,129,48,0,9,0,39,0,0,0,0,0,0,0,238,176,90,96])
            update(channels[1])
            precondition(sensors.review.wearEvent == true && sensors.review.frames == 14)
            switch passive {
            case .archive:
                func patched(_ input: Data, _ offset: Int, _ value: Int) -> Data {
                    var frame = input
                    func put(_ position: Int, _ number: UInt32) {
                        for i in 0..<4 { frame[position + i] = UInt8(truncatingIfNeeded: number >> (8 * i)) }
                    }
                    put(offset, UInt32(value))
                    let tail = frame.count - 4
                    let checksum = frame[8..<tail].withUnsafeBytes { crc32(0, $0.baseAddress, UInt32(tail - 8)) }
                    put(tail, UInt32(checksum))
                    return frame
                }
                func deliver(_ frame: Data) {
                    channels[1].value = frame
                    update(channels[1])
                }
                let previousRevision = archiveRevision
                let previousStart = sensors.historyStartRevision
                // No artificial sleeps between packets. The writer must preserve the whole burst.
                deliver(marker)
                for i in 0..<300 {
                    let frame = patched(patched(summary, 11, i + 3), 15, archiveStart + i)
                    deliver(frame)
                    if i == 149 && CommandLine.arguments.last == "--interrupt" {
                        // Exit with committed rows on disk, before END or recorder cleanup.
                        let database = recorder.database
                        let id = try await database.recordings().first!.id
                        for _ in 0..<500 {
                            if try await database.recentSensors(in: id, limit: 1).last?.frame == frame {
                                precondition(device.writes.isEmpty)
                                _exit(0)
                            }
                            try await Task.sleep(for: .milliseconds(5))
                        }
                        preconditionFailure("Partial transfer did not reach storage")
                    }
                    if recorder.failure != nil {
                        print("History burst interrupted at record", i + 1)
                        exit(1)
                    }
                }
                deliver(patched(endMarker, 17, 300))
                for _ in 0..<500 where sensors.historyCheck == nil { try await Task.sleep(for: .milliseconds(5)) }
                precondition(sensors.historyCheck == .matchedCapture(records: 300, events: 0))
                precondition(archiveRevision == previousRevision + 1)
                guard case .saved(_, _, 300, let period?) = try await recorder.database.latestHistory() else {
                    preconditionFailure("The last complete transfer must use the band clock")
                }
                precondition(period.lowerBound.timeIntervalSince1970 == Double(archiveStart))
                precondition(period.upperBound.timeIntervalSince1970 == Double(archiveStart + 299))
                deliver(marker)
                deliver(patched(summary, 15, archiveStart + 300))
                deliver(patched(second, 15, archiveStart + 301))
                device.state = .disconnected
                centralManager(central, didDisconnectPeripheral: device, error: nil)
                precondition(!sensors.running && sensors.historyCheck == nil && central.connections == 1)
                device.state = .connected
                device.services = [hrs, dis]
                centralManager(central, didConnect: device)
                peripheral(device, didDiscoverServices: nil)
                peripheral(device, didDiscoverCharacteristicsFor: hrs, error: nil)
                peripheral(device, didUpdateNotificationStateFor: hr, error: nil)
                SensorClock.instant = start + .seconds(2)
                update(hr)
                deliver(endMarker)
                precondition(recorder.recording && !sensors.running && device.writes.isEmpty)
                await recorder.finish()?.value
                precondition(recorder.failure == nil && recorder.saved == 2)
                precondition(archiveRevision == previousRevision + 1)
                precondition(sensors.historyStartRevision == previousStart + 2)
                guard case .unfinished = try await recorder.database.latestHistory() else { preconditionFailure() }
                try await verifyArchiveReplay()
                return
            case .manual: stopFromControls()
            case .expired:
                SensorClock.instant = start + .seconds(359)
                sensors.tick(at: SensorClock.now)
                precondition(sensors.running && device.lastRequest?.0 == true)
                SensorClock.instant = start + .seconds(360)
            case .locked: UIApplication.shared.isProtectedDataAvailable = false
            case .ended:
                recorder.onStop = nil
                await recorder.finish()?.value
            case .malformed:
                var bad = summary
                bad[22] ^= 1
                channels[1].value = bad
            }
            if passive != .locked && passive != .ended { update(channels[1]) }
            sensors.tick(at: SensorClock.now)
            UIApplication.shared.isProtectedDataAvailable = true
            precondition(sensors.review.frames == 14)
            if passive != .malformed {
                for item in channels.reversed() { confirm(item, enabled: false) }
                precondition(sensors.status == "Listening stopped.")
            }
            let pending = try SensorTrial.pending(in: SensorLink.folder)
            precondition(!sensors.running && pending == nil && device.writes.isEmpty && !canCheckSensors)
            precondition(recorder.recording == (passive != .ended) && hr.isNotifying && central.cancellations == 0)
            await recorder.finish()?.value
            return
        }
        func quiet(from origin: ContinuousClock.Instant) {
            for second in 1...17 {
                SensorClock.instant = origin + .seconds(second)
                update(hr)
            }
            SensorClock.instant = origin + .milliseconds(17300)
            sensors.tick(at: SensorClock.now)
        }
        func acknowledge(_ bytes: [UInt8]) {
            peripheral(device, didWriteValueFor: tx, error: nil)
            channels[0].value = Data([170,1,12,0,1,0,39,17,36,7,160] + bytes)
            update(channels[0])
        }
        if recovery {
            precondition(device.writes == [StreamKind.steps.request(on: false, sequence: 2)])
            acknowledge([2,1,0,0,0,160,168,217,6])
            quiet(from: SensorClock.now + .milliseconds(1700))
            for item in channels.reversed() { confirm(item, enabled: false) }
            let pending = try SensorTrial.pending(in: SensorLink.folder)
            precondition(pending == nil && !recorder.hasSensorReceipts)
            await recorder.finish()?.value
            return
        }
        precondition(device.writes.isEmpty)
        quiet(from: start)
        if ecg {
            func deliver(_ payload: [UInt8], on channel: CBCharacteristic) {
                var frame = Data(payload)
                let crc = frame[8...].withUnsafeBytes { UInt32(truncatingIfNeeded: crc32(0, $0.baseAddress, UInt32($0.count))) }
                frame.append(contentsOf: withUnsafeBytes(of: crc.littleEndian, Array.init))
                channel.value = frame
                update(channel)
            }
            func ack(_ opcode: UInt8, _ sequence: UInt8) {
                precondition(device.writes.last?[10] == opcode)
                peripheral(device, didWriteValueFor: tx, error: nil)
                deliver([170,1,12,0,1,0,39,17,36,7,opcode,sequence,1,0,0,0], on: channels[0])
            }
            ack(123, 1)
            ack(139, 2)
            ack(124, 3)
            var frame = [UInt8](repeating: 0, count: 236)
            frame.replaceSubrange(0..<12, with: [170,1,232,0,1,0,17,225,43,17,0,1])
            frame[15] = 51
            frame[32] = 100
            frame[34] = 1
            deliver(frame, on: channels[1])
            precondition(recorder.hasSensorReceipts)
            // Maintain the receiver's independent heart-rate freshness control.
            for second in 18...80 {
                SensorClock.instant = start + .seconds(second)
                update(hr)
            }
            sensors.tick(at: SensorClock.now)
            ack(124, 4)
            ack(139, 5)
            quiet(from: SensorClock.now + .milliseconds(1700))
            for item in channels.reversed() { confirm(item, enabled: false) }
            precondition(sensors.status == "Stream stopped." && device.writes.count == 5)
            await recorder.finish()?.value
            return
        }
        precondition(device.writes == [StreamKind.steps.request(on: true, sequence: 1)])
        let marker = try SensorTrial.pending(in: SensorLink.folder)
        precondition(marker == .steps)
        channels[1].value = packet
        update(channels[1])
        precondition(!recorder.hasSensorReceipts)
        acknowledge([1,1,0,0,0,112,210,121,65])
        if let extra {
            let summary = summaryFrame()
            channels[1].value = summary
            update(channels[1])
            precondition(recorder.hasSensorReceipts == extra)
            if extra {
                guard case let .summary(row) = sensors.review.additional?.detail else { preconditionFailure() }
                precondition(row.ambiguousOxygenCode)
            }
            SensorClock.instant = start + .seconds(22)
            sensors.tick(at: SensorClock.now)
            precondition(device.writes.count == 2 && device.writes.last == StreamKind.steps.request(on: false, sequence: 2))
            sensors.disconnected()
            await recorder.finish()?.value
            return
        }
        if unexpected {
            // A pulse packet is outside the requested step stream.
            channels[1].value = Data([170,1,24,0,1,0,34,225,40,2,50,0,0,0,0,0,72,2,0,4,255,3,0,0,0,0,1,0,151,144,32,183])
            update(channels[1])
            precondition(sensors.review.frames == 0 && !recorder.hasSensorReceipts)
            sensors.disconnected()
            await recorder.finish()?.value
            return
        }
        // Earlier connection, same heart recording. Its wear event must not survive into this check.
        let wear = Data([170,1,16,0,1,0,32,129,48,0,9,0,39,0,0,0,0,0,0,0,238,176,90,96])
        precondition(recorder.receiveSensor(route: 5, revision: "50.44.1.0", frame: wear, at: SensorClock.now) != nil)
        // Fragmented C41 on route 4. Neither response should enter the sensor archive.
        SensorClock.instant = start + .seconds(18)
        channels[1].value = packet.prefix(12)
        update(channels[1])
        precondition(sensors.review.frames == 0)
        channels[1].value = packet.dropFirst(12)
        update(channels[1])
        precondition(sensors.review.stepCounter == 5 && sensors.review.frames == 1)
        for _ in 0..<200 where recorder.saved < 17 { try await Task.sleep(for: .milliseconds(5)) }
        precondition(recorder.saved == 17)
        SensorClock.instant = start + .seconds(22)
        stopFromControls()
        precondition(device.writes.count == 2 && device.writes.last == StreamKind.steps.request(on: false, sequence: 2))
        acknowledge([2,1,0,0,0,160,168,217,6])
        quiet(from: SensorClock.now + .milliseconds(1700))
        for item in channels.dropFirst().reversed() { confirm(item, enabled: false) }
        let stillPending = try SensorTrial.pending(in: SensorLink.folder)
        precondition(stillPending == .steps)
        confirm(channels[0], enabled: false)
        let cleared = try SensorTrial.pending(in: SensorLink.folder)
        precondition(cleared == nil && !sensors.running && device.writes.count == 2 && !canCheckSensors)
        precondition(recorder.recording && hr.isNotifying && central.cancellations == 0)
        await recorder.finish()?.value
        let sessions = try await recorder.completed()
        let recording = sessions.first { $0.count == 34 }!
        let rows = try await recorder.database.recentSensors(in: recording.id)
        precondition(rows.count == 3 && rows[1].frame.isEmpty && rows[2].frame == packet && rows[2].route == 4 && rows[2].anchor == 17)
        let page = try await recorder.database.sensorReplay(in: recording.id, after: 0, limit: 3)
        let replay = page[2]
        precondition(page[0].wearEvent == true && replay.wearEvent == nil && replay.gaps == 1)
        precondition(replay.stepCounter == sensors.review.stepCounter && replay.sourceSeconds == 41)
        #endif
    }

    fileprivate func replayFirmware() {
        let central = CBCentralManager(delegate: self, queue: nil)
        let device = CBPeripheral()
        manager = central
        band = device
        defer { stop() }
        func connect(_ services: [CBService]) -> CBCharacteristic {
            device.state = .connected
            let hrs = CBService(heart)
            let hr = CBCharacteristic(measurement, hrs)
            hrs.characteristics = [hr]
            device.services = [hrs] + services
            centralManager(central, didConnect: device)
            peripheral(device, didDiscoverServices: nil)
            peripheral(device, didDiscoverCharacteristicsFor: hrs, error: nil)
            peripheral(device, didUpdateNotificationStateFor: hr, error: nil)
            hr.value = Data([0, 73])
            peripheral(device, didUpdateValueFor: hr, error: nil)
            return hr
        }
        func channel(_ service: CBService) -> CBCharacteristic {
            let item = CBCharacteristic(revision, service)
            item.isNotifying = false
            item.properties = [.read]
            item.value = Data("1.2.3.4".utf8)
            service.characteristics = [item]
            return item
        }
        func disconnect() {
            device.state = .disconnected
            centralManager(central, didDisconnectPeripheral: device, error: nil)
            precondition(firmware == nil && firmwareError == nil && !firmwarePending && !canRefreshFirmware)
        }
        let service = CBService(info)
        let item = channel(service)
        let hr = connect([service])
        peripheral(device, didDiscoverCharacteristicsFor: service, error: nil)
        peripheral(device, didDiscoverCharacteristicsFor: service, error: nil)
        refreshFirmware()
        precondition(device.reads.count == 1 && device.reads.first === item && firmwarePending && !canRefreshFirmware)
        let unrelated = CBCharacteristic(revision, hr.service!)
        unrelated.value = item.value
        let alias = CBCharacteristic(revision, service)
        alias.value = item.value
        for other in [unrelated, alias] { peripheral(device, didUpdateValueFor: other, error: nil) }
        precondition(firmwarePending && firmware == nil)
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(firmware == "1.2.3.4" && !firmwarePending && canRefreshFirmware)
        item.value = Data("7.8.9".utf8)
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(firmware == "1.2.3.4")
        UIApplication.shared.applicationState = .background
        refreshFirmware()
        UIApplication.shared.applicationState = .active
        UIApplication.shared.isProtectedDataAvailable = false
        refreshFirmware()
        UIApplication.shared.isProtectedDataAvailable = true
        precondition(device.reads.count == 1)
        refreshFirmware()
        peripheral(device, didUpdateValueFor: item, error: CocoaError(.fileReadUnknown))
        precondition(firmware == nil && canRefreshFirmware && firmwareError != nil)
        refreshFirmware()
        item.value = Data("invalid".utf8)
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(firmware == nil && canRefreshFirmware && firmwareError != nil)
        refreshFirmware()
        item.value = Data("7.8.9".utf8)
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(firmware == "7.8.9" && firmwareError == nil && device.reads.count == 4)
        refreshFirmware()
        peripheral(device, didModifyServices: [CBService(info)])
        service.characteristics = [alias]
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(firmwarePending)
        peripheral(device, didModifyServices: [service])
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(!canRefreshFirmware && !firmwarePending && firmware == nil && firmwareError != nil)
        peripheral(device, didUpdateValueFor: hr, error: nil)
        precondition(session.count == 2 && central.cancellations == 0)

        disconnect()
        let next = CBService(info)
        let current = channel(next)
        _ = connect([next])
        peripheral(device, didDiscoverCharacteristicsFor: next, error: nil)
        peripheral(device, didUpdateValueFor: item, error: nil)
        precondition(firmwarePending && firmware == nil && device.reads.last === current)
        expireFirmware(at: firmwareRead!.deadline - .milliseconds(1))
        precondition(firmwarePending)
        // A queued reply can arrive before the delayed timer runs.
        firmwareRead?.deadline = .now
        peripheral(device, didUpdateValueFor: current, error: nil)
        refreshFirmware()
        peripheral(device, didDiscoverCharacteristicsFor: next, error: nil)
        precondition(!canRefreshFirmware && !firmwarePending && firmware == nil && firmwareError != nil)
        precondition(device.reads.count == 6)

        disconnect()
        let last = CBService(info)
        let pending = channel(last)
        _ = connect([last])
        peripheral(device, didDiscoverCharacteristicsFor: last, error: nil)
        precondition(firmwarePending && device.reads.count == 7)
        device.state = .disconnected
        centralManager(central, didDisconnectPeripheral: device, error: nil)
        peripheral(device, didUpdateValueFor: pending, error: nil)
        precondition(firmware == nil && !firmwarePending && !canRefreshFirmware && firmwareError == nil)
    }

    fileprivate func rejectFirmware(_ mode: InvalidFirmware) {
        let central = CBCentralManager(delegate: self, queue: nil)
        let device = CBPeripheral()
        manager = central
        band = device
        defer { stop() }
        let service = CBService(info)
        let item = CBCharacteristic(revision, service)
        item.isNotifying = mode == .notifying
        if mode == .unreadable { item.properties = [.notify] }
        service.characteristics = mode == .duplicateItem ? [item, CBCharacteristic(revision, service)] : [item]
        device.services = [CBService(heart), service]
        if mode == .duplicateService { device.services?.append(CBService(info)) }
        if mode == .absent { device.services = [CBService(heart)] }
        centralManager(central, didConnect: device)
        peripheral(device, didDiscoverServices: nil)
        let error = mode == .discoveryError ? CocoaError(.fileReadUnknown) : nil
        peripheral(device, didDiscoverCharacteristicsFor: service, error: error)
        item.value = Data("1.2.3".utf8)
        peripheral(device, didUpdateValueFor: item, error: nil)
        refreshFirmware()
        precondition(firmware == nil && firmwareError != nil && device.reads.isEmpty && !canRefreshFirmware && !firmwarePending)
    }

    fileprivate func replayTimerArchive() async throws {
        let start = ContinuousClock.now
        let sample = HeartRate(Data([0, 72]))!
        precondition(recorder.receive(sample, at: start, startsSegment: false) == nil)
        recorder.start()
        receiveHR(Data([0, 60]), at: start)
        run = RunTimer(at: start + .seconds(1))
        receiveHR(Data([0, 72]), at: start + .seconds(1))
        receiveHR(Data([0, 73]), at: start + .seconds(2))
        run?.pause(at: start + .seconds(3))
        receiveHR(Data([0, 67]), at: start + .seconds(4))
        guard let item = run?.summary, let archive = item.timerArchive else { preconditionFailure() }
        precondition(item.valid && item.effort?.count == 2 && archive.firstOrdinal == 2)

        // A stop must invalidate an unsaved draft even without another callback.
        let drained = recorder.finish()
        precondition(run?.summary?.timerArchive == nil)
        recorder.start()
        let next = recorder.receive(sample, at: start + .seconds(5), startsSegment: false)
        precondition(next?.firstOrdinal == 1 && next?.recording != archive.recording)
        await recorder.finish()?.value
        await drained?.value
        let rows = try await recorder.database.recent(in: archive.recording)
        precondition(rows.map(\.id) == [4, 3, 2, 1] && rows.map(\.bpm) == [67, 73, 72, 60])
        let restarted = try await recorder.database.recent(in: next!.recording)
        precondition(restarted.map(\.id) == [1])

        // No actor yield until the queue has filled. A dropped row cannot get an identity.
        recorder.start()
        for n in 1...(LiveRecorder.queueCapacity + 1) {
            let identity = recorder.receive(sample, at: start + .seconds(n), startsSegment: false)
            precondition((identity != nil) == (n <= LiveRecorder.queueCapacity))
        }
        precondition(!recorder.recording && recorder.failure != nil)
        await recorder.finish()?.value
        let tracker = RouteTracker()
        routeTracker = tracker
        stop()
        precondition(tracker.stopped && routeTracker == nil && run?.tracking == false)
    }

    fileprivate func replayOptIn(automaticFirst: Bool) async throws {
        let device = CBPeripheral()
        scan()
        guard let central = manager else { preconditionFailure() }
        central.peripheral = device
        centralManagerDidUpdateState(central)
        centralManager(central, didDiscover: device,
                       advertisementData: [CBAdvertisementDataLocalNameKey: "WHOOP MG TEST"], rssi: 0)
        select(device.identifier)
        device.state = .connected
        centralManager(central, didConnect: device)
        receiveHR(Data([0, 72]))
        if automaticFirst { setAutomatic(true) }
        setBackground(true)
        if !automaticFirst { setAutomatic(true) }
        precondition(automaticallyRecords && backgroundEnabled && !restorationRegistered)
        precondition(manager === central && central.restoreID == nil && central.cancellations == 0)
        stop()
        await recorder.finish()?.value
        enteredForeground()
        precondition(restorationRegistered && manager?.restoreID == "Pulse.MG.automatic")
        stopFromControls()
        let selection = try automatic.read()
        precondition(selection == nil && !restorationRegistered && !active)
    }

    fileprivate func replayRelaunch(_ mode: Relaunch) async throws -> Bool {
        let app = UIApplication.shared
        app.applicationState = .background
        let device = CBPeripheral()
        defer {
            app.applicationState = .active
            app.isProtectedDataAvailable = true
            CBCentralManager.authorization = .allowedAlways
            try? automatic.disable()
            stop()
        }
        if mode != .absent {
            _ = try automatic.enable(for: mode == .wrongID ? UUID() : device.identifier,
                                     background: mode != .foregroundOnly)
        }
        if mode == .damaged { try Data([0]).write(to: automatic.folder.appending(path: "automatic-v1")) }
        if mode == .locked || mode == .delayedUnlock { app.isProtectedDataAvailable = false }
        if mode == .denied { CBCentralManager.authorization = .denied }
        prepareForRestoration()
        if [.absent, .damaged, .locked, .denied, .foregroundOnly].contains(mode) {
            guard !active, !recorder.recording else { return false }
            if mode == .locked || mode == .foregroundOnly {
                app.applicationState = .active
                enteredForeground()
                if mode == .locked {
                    guard !active else { return false }
                    app.isProtectedDataAvailable = true
                    unlocked(active: true)
                }
                return active && ((manager?.restoreID != nil) == (mode == .locked))
            }
            return true
        }
        if mode == .delayedUnlock {
            app.applicationState = .active
            enteredForeground()
            guard !active else { return false }
            app.isProtectedDataAvailable = true
            unlocked(active: true)
        } else {
            enteredBackground()
        }
        guard let central = manager, central.restoreID == "Pulse.MG.automatic" else { return false }
        prepareForRestoration()
        guard manager === central else { return false }
        if mode == .coldForeground || mode == .activeFirst || mode == .vanishedActive {
            app.applicationState = .active
            enteredForeground()
        }
        if mode == .coldForeground || mode == .noEvent {
            centralManagerDidUpdateState(central)
            if mode == .noEvent { return !active && central.scans == 0 }
            enteredForeground()
            return manager === central && central.scans == 1 && !recorder.recording
        }
        if mode == .noName { device.name = nil }
        if mode == .wrongName { device.name = "WHOOP MG OTHER" }
        if mode == .disconnected { device.state = .disconnected }
        if mode == .connecting { device.state = .connecting }
        central.state = .unknown
        let devices = mode == .multiple ? [device, CBPeripheral()] : [device]
        let state = [CBCentralManagerRestoredStatePeripheralsKey: devices]
        centralManager(central, willRestoreState: state)
        guard !recorder.recording, device.discoveries == 0, central.connections == 0 else { return false }
        if mode == .revoked { try automatic.disable() }
        if mode == .relock { app.isProtectedDataAvailable = false }
        if mode == .vanishedActive { device.state = .disconnected }
        central.state = mode == .powerOff ? .poweredOff : .poweredOn
        centralManagerDidUpdateState(central)
        if mode == .vanishedActive {
            return manager === central && central.scans == 1 && !recorder.recording && device.discoveries == 0
        }
        if [.noName, .wrongName, .wrongID, .multiple, .disconnected, .revoked, .relock, .powerOff].contains(mode) {
            return !active && !recorder.recording && central.scans == 0 && device.discoveries == 0
                && central.cancellations == (mode == .multiple ? 2 : [.disconnected, .powerOff].contains(mode) ? 0 : 1)
        }
        guard band === device, recorder.recording, backgroundEnabled, central.scans == 0,
              let deadline = setupLimit?.deadline else { return false }
        if mode == .expired { return stopIfExpired(at: deadline) && !active }
        if mode == .connecting {
            guard device.discoveries == 0 else { return false }
            device.state = .connected
        }
        centralManager(central, didConnect: device)
        centralManager(central, willRestoreState: state)
        centralManagerDidUpdateState(central)
        guard device.discoveries == 1, central.connections == 0, central.scans == 0 else { return false }
        let service = CBService(heart)
        let item = CBCharacteristic(measurement, service)
        item.isNotifying = mode == .subscribed
        item.value = Data([0, 65])
        service.characteristics = [item]
        device.services = [service]
        peripheral(device, didDiscoverServices: nil)
        peripheral(device, didDiscoverCharacteristicsFor: service, error: nil)
        guard session.count == 0, device.requests == (mode == .subscribed ? 0 : 1) else { return false }
        if !item.isNotifying {
            peripheral(device, didUpdateValueFor: item, error: nil)
            guard session.count == 0 else { return false }
            item.isNotifying = true
            peripheral(device, didUpdateNotificationStateFor: item, error: nil)
        }
        if mode == .stop { stopFromControls() }
        if mode == .optOut { setAutomatic(false) }
        if mode == .writerStopped { recorder.finish() }
        if mode == .renamed { device.name = "WHOOP MG OTHER" }
        if mode == .lostNotification { item.isNotifying = false }
        if mode == .noListener { setBackground(false) }
        item.value = Data([0, 72])
        peripheral(device, didUpdateValueFor: item, error: nil)
        if [.stop, .optOut, .writerStopped, .renamed, .lostNotification, .noListener].contains(mode) {
            return !active && !recorder.recording && session.count == 0 && central.cancellations == 1
        }
        guard session.current(at: .now)?.bpm == 72, session.count == 1, setupLimit == nil else { return false }
        while recorder.saved + recorder.pending == 0 && recorder.failure == nil { try await Task.sleep(for: .milliseconds(2)) }
        guard recorder.pending == (app.applicationState == .active ? 0 : 1) else { return false }
        app.applicationState = .active
        enteredForeground()
        if mode == .delayedUnlock {
            stopFromControls()
            guard !active, central.cancellations == 1 else { return false }
        }
        await recorder.finish()?.value
        return recorder.saved == 1 && recorder.pending == 0 && recorder.failure == nil && central.scans == 0
    }

    fileprivate func replayLinkLoss(_ mode: LinkLoss) async throws -> Bool {
        let central = CBCentralManager(delegate: self, queue: nil)
        let device = CBPeripheral()
        manager = central
        band = device
        defer {
            UIApplication.shared.applicationState = .active
            try? automatic.disable()
            stop()
        }
        if mode != .manual {
            backgroundEnabled = mode == .background
            savedBand = try automatic.enable(for: device.identifier, background: backgroundEnabled)
        }
        func connect() -> CBCharacteristic {
            device.state = .connected
            let service = CBService(heart)
            let item = CBCharacteristic(measurement, service)
            service.characteristics = [item]
            device.services = [service]
            centralManager(central, didConnect: device)
            peripheral(device, didDiscoverServices: nil)
            peripheral(device, didDiscoverCharacteristicsFor: service, error: nil)
            peripheral(device, didUpdateNotificationStateFor: item, error: nil)
            return item
        }
        let old = connect()
        let start = ContinuousClock.now
        let bytes = Data([0, 72])
        recorder.start()
        run = RunTimer(at: start, trackRoute: true)
        let tracker = RouteTracker()
        routeTracker = tracker
        if mode != .beforeFirst { receiveHR(bytes, from: old, at: start) }
        if mode == .silent { checkForSilence(at: start + .seconds(35)) }
        device.state = .disconnected
        if mode == .alreadyDisconnected {
            checkForSilence(at: start + .seconds(35))
            guard central.cancellations == 0 else { return false }
        }
        centralManager(central, didDisconnectPeripheral: device, error: nil)
        guard tracker.stopped, routeTracker == nil, run?.paused == true else { return false }
        if mode == .beforeFirst { return !active && central.connections == 0 }
        guard central.connections == 1, session.current(at: start) == nil, !subscription.configured else { return false }
        if mode == .manual || mode == .silent {
            return stopIfExpired(at: start + .seconds(40)) && !active
        }
        if mode == .background || mode == .noBackground {
            UIApplication.shared.applicationState = .background
            enteredBackground()
            if mode == .noBackground { return !active && central.cancellations == 1 }
        }
        // Keep one pending request through ten minutes of absence. No extra scan or retry.
        guard !stopIfExpired(at: start + .seconds(600)), active, timeout == nil,
              central.connections == 1, central.scans == 0, session.reconnects == 1 else { return false }
        switch mode {
        case .stop, .optOut:
            if mode == .stop { stopFromControls() } else { setAutomatic(false) }
            device.state = .connected
            centralManager(central, didConnect: device)
            enteredForeground()
            return !active && !automaticallyRecords && central.cancellations == 1 && device.discoveries == 1
        case .failed:
            device.state = .disconnected
            centralManager(central, didFailToConnect: device, error: nil)
            return !active && central.connections == 1
        case .fleeting:
            device.state = .disconnected
            centralManager(central, didConnect: device)
            centralManager(central, didDisconnectPeripheral: device, error: nil)
            return !active && device.discoveries == 1 && central.connections == 1
        case .duplicateDrop:
            device.state = .disconnected
            centralManager(central, didDisconnectPeripheral: device, error: nil)
            guard active && central.connections == 1 && session.reconnects == 1 else { return false }
        case .writerEndedForeground:
            recorder.finish()
            enteredForeground()
            return manager !== central && !recorder.recording && central.cancellations == 1
        case .changedKey: savedBand = try automatic.enable(for: UUID())
        case .writerEnded: recorder.finish()
        default: break
        }
        let fresh = connect()
        if mode == .writerEnded || mode == .changedKey {
            return !active && device.discoveries == 1 && central.cancellations == 1
        }
        guard let deadline = setupLimit?.deadline, deadline > .now,
              !subscription.accepts(old), subscription.accepts(fresh) else { return false }
        if mode == .setupExpired { return stopIfExpired(at: deadline) && !active }
        receiveHR(bytes, from: fresh, at: start + .seconds(601))
        if mode == .background {
            UIApplication.shared.applicationState = .active
            enteredForeground()
        }
        await recorder.finish()?.value
        return run?.paused == true && run?.effort.count == 1 && routeTracker == nil &&
            session.count == 2 && session.gaps == 1 && session.trend.last?.startsSegment == true
            && recorder.pending == 0 && recorder.saved == 2 && recorder.failure == nil
            && setupLimit == nil && subscription.deadline != nil && central.connections == 1
    }

    fileprivate func replaySustainedDelivery() async throws {
        let central = CBCentralManager(delegate: self, queue: nil)
        let device = CBPeripheral()
        manager = central
        band = device
        savedBand = try automatic.enable(for: device.identifier)
        defer { try? automatic.disable(); stop() }
        func subscribe() -> CBCharacteristic {
            device.state = .connected
            let service = CBService(heart)
            let value = CBCharacteristic(measurement, service)
            service.characteristics = [value]
            device.services = [service]
            centralManager(central, didConnect: device)
            heartService = service
            peripheral(device, didDiscoverCharacteristicsFor: service, error: nil)
            peripheral(device, didUpdateNotificationStateFor: value, error: nil)
            precondition(subscription.accepts(value))
            return value
        }
        func disconnect() {
            device.state = .disconnected
            centralManager(central, didDisconnectPeripheral: device, error: nil)
        }
        let bytes = Data([0, 72])
        let t = ContinuousClock.now
        recorder.start()
        for n in 0...1 {
            let value = subscribe()
            receiveHR(bytes, from: value, at: t + .seconds(n))
            disconnect()
            precondition(central.connections == n+1)
        }
        let channel = subscribe()
        for n in 0...150 {
            receiveHR(bytes, from: channel, at: t + .seconds(2 + n*2))
            // Stay inside the actual recorder's bounded queue.
            if n.isMultiple(of: 16) {
                while recorder.saved < n+3 && recorder.failure == nil { try await Task.sleep(for: .milliseconds(2)) }
                precondition(recorder.failure == nil)
            }
        }
        precondition(central.connections == 2 && session.count == 153)
        disconnect()
        precondition(central.connections == 3, "A later independent loss could not reconnect")
        precondition(session.reconnects == 3 && session.current(at: t + .seconds(302)) == nil)
        precondition(!subscription.accepts(channel) && recorder.recording)
        let fresh = subscribe()
        receiveHR(bytes, from: fresh, at: t + .seconds(303))
        precondition(session.trend.last?.startsSegment == true && session.count == 154)
        stopFromControls()
        await recorder.finish()?.value
        precondition(!active && !automaticallyRecords && recorder.saved == 154 && recorder.failure == nil)
    }

    // Synchronous delivery lets the queued callback run before the timer task.
    fileprivate func replay(_ stage: CallbackCase) -> Bool {
        let central = CBCentralManager(delegate: self, queue: nil)
        let bandStub = CBPeripheral()
        let service = CBService(heart)
        let channel = CBCharacteristic(measurement, service)
        central.peripheral = bandStub
        service.characteristics = [channel]
        bandStub.services = [service]
        channel.value = Data([0, 72])
        let name = "WHOOP MG TEST"
        if [.delayedStop, .delayedRestore, .delayedManual, .tapBeforeUnlockNotice, .damagedOnUnlock].contains(stage) {
            defer {
                UIApplication.shared.isProtectedDataAvailable = true
                try? automatic.disable()
                stop()
            }
            do {
                let expected = stage == .delayedManual ? nil : try automatic.enable(for: bandStub.identifier, background: true)
                UIApplication.shared.isProtectedDataAvailable = false
                enteredForeground()
                scan()
                let scannedBeforeUnlock = active
                UIApplication.shared.isProtectedDataAvailable = true
                if stage == .tapBeforeUnlockNotice || stage == .damagedOnUnlock {
                    if stage == .damagedOnUnlock {
                        try Data([0]).write(to: automatic.folder.appending(path: "automatic-v1"))
                    }
                    scan()
                    let before = manager
                    unlocked(active: true)
                    guard !scannedBeforeUnlock, manager === before else { return false }
                    if stage == .damagedOnUnlock { return !active && !automaticallyRecords && settingError != nil }
                    return active && savedBand == expected && settingError == nil
                }
                if stage == .delayedStop { stopFromControls() }
                unlocked(active: true)
                let restored = manager
                unlocked(active: true)
                if stage == .delayedStop {
                    let persisted = try automatic.read()
                    enteredForeground()
                    return persisted == nil && !active && restored == nil && !automaticallyRecords
                }
                guard !scannedBeforeUnlock, manager === restored, savedBand == expected else { return false }
                if stage == .delayedManual {
                    guard !active else { return false }
                    scan()
                }
                return active && automaticallyRecords == (stage == .delayedRestore)
            } catch { return false }
        }
        manager = central
        var expired: Bool { !active && connectionStatus(at: .now) == "Fixture expired" }
        func timeOut() { limit(until: .now - .seconds(1), reason: "Fixture expired") }
        defer { stop() }
        switch stage {
        case .boundary:
            let instant = ContinuousClock.now + .seconds(30)
            limit(until: instant, reason: "Fixture expired")
            return !stopIfExpired(at: instant - .milliseconds(1)) && stopIfExpired(at: instant) && expired
        case .wrongManager:
            let old = CBCentralManager(delegate: self, queue: nil)
            timeOut()
            centralManagerDidUpdateState(old)
            return manager === central && old.scans == 0 && central.scans == 0
        case .radio:
            timeOut()
            centralManagerDidUpdateState(central)
            return expired && central.scans == 0
        case .discover:
            timeOut()
            centralManager(
                central, didDiscover: bandStub, advertisementData: [CBAdvertisementDataLocalNameKey: name], rssi: 0)
            return expired && nearby.isEmpty
        case .select:
            nearby[bandStub.identifier] = name
            timeOut()
            select(bandStub.identifier)
            return expired && central.connections == 0
        case .foreground:
            timeOut()
            enteredForeground()
            return expired
        default: break
        }
        band = bandStub
        if stage == .connect {
            timeOut()
            centralManager(central, didConnect: bandStub)
            return expired && bandStub.discoveries == 0 && central.cancellations == 1
        }
        bandStub.delegate = self
        if stage == .services {
            timeOut()
            peripheral(bandStub, didDiscoverServices: nil)
            return expired && central.cancellations == 1
        }
        heartService = service
        if stage == .channels {
            timeOut()
            peripheral(bandStub, didDiscoverCharacteristicsFor: service, error: nil)
            return expired && !subscription.matches(channel)
        }
        peripheral(bandStub, didDiscoverCharacteristicsFor: service, error: nil)
        guard bandStub.requests == 1, subscription.matches(channel) else { return false }
        if stage == .subscription {
            timeOut()
            peripheral(bandStub, didUpdateNotificationStateFor: channel, error: nil)
            return expired && !subscription.accepts(channel)
        }
        peripheral(bandStub, didUpdateNotificationStateFor: channel, error: nil)
        if stage == .duplicateDiscovery {
            peripheral(bandStub, didUpdateValueFor: channel, error: nil)
            let initial = subscription.deadline
            peripheral(bandStub, didDiscoverCharacteristicsFor: service, error: nil)
            guard initial != nil, subscription.deadline == initial, subscription.accepts(channel) else { return false }
            peripheral(bandStub, didUpdateValueFor: channel, error: nil)
            return active && bandStub.requests == 1 && session.count == 2
        }
        if stage == .first {
            timeOut()
            peripheral(bandStub, didUpdateValueFor: channel, error: nil)
            return expired && session.count == 0
        }
        if stage == .lateFailure {
            peripheral(bandStub, didUpdateValueFor: channel, error: nil)
            centralManager(central, didFailToConnect: bandStub, error: nil)
            return active && session.count == 1 && bandStub.delegate === self && central.cancellations == 0
        }
        if stage == .changedSelection || stage == .recordingEnded {
            let key = AutomaticRecording.key(for: stage == .changedSelection ? UUID() : bandStub.identifier)
            savedBand = AutomaticRecording.Selection(key: key, background: true)
            let now = ContinuousClock.now
            session.receive(Data([0, 72]), at: now - .seconds(301))
            if stage == .recordingEnded {
                guard session.prepareReconnect(automatic: true), session.prepareReconnect(automatic: true) else { return false }
                for n in 0...300 {
                    session.receive(Data([0, 72]), at: now - .seconds(300-n), automatic: true)
                }
                guard session.attemptsSinceRecovery == 0, !recorder.recording else { return false }
            }
            bandStub.state = .disconnected
            centralManager(central, didDisconnectPeripheral: bandStub, error: nil)
            return !active && central.connections == 0
        }
        if stage == .failedSetup {
            bandStub.delegate = nil
            bandStub.state = .disconnected
            centralManager(central, didFailToConnect: bandStub, error: nil)
            return !active && central.connections == 0
        }
        if stage == .onTime {
            limit(until: .now + .seconds(45), reason: "Fixture expired")
            peripheral(bandStub, didUpdateValueFor: channel, error: nil)
            return active && session.count == 1 && subscription.deadline != nil && setupLimit == nil
        }
        let old = ContinuousClock.now - .seconds(36)
        session.receive(Data([0, 72]), at: old)
        if stage == .retry || stage == .lostAgain {
            guard session.prepareReconnect() else { return false }
            timeOut()
            if stage == .retry {
                peripheral(bandStub, didUpdateValueFor: channel, error: nil)
            } else {
                bandStub.state = .disconnected
                centralManager(central, didDisconnectPeripheral: bandStub, error: nil)
            }
            return expired && central.connections == 0 && session.count == 0
        }
        precondition(subscription.note(channel, at: old, accepted: true))
        if stage == .poorContact { channel.value = Data([4, 79]) }
        if stage == .invalid { channel.value = Data() }
        peripheral(bandStub, didUpdateValueFor: channel, error: nil)
        let intact = session.count == 1 && session.rejected == 0 && session.current(at: .now) == nil
        let cancelled =
            central.cancellations == 1 && central.connections == 0 && bandStub.delegate == nil
            && subscription.disconnectDeadline != nil
        bandStub.state = .disconnected
        centralManager(central, didDisconnectPeripheral: bandStub, error: nil)
        return intact && cancelled && central.connections == 1 && session.reconnects == 1
    }
}
@main struct Timing {
    @MainActor static func main() async throws {
        if ["--interrupt", "--retry"].contains(CommandLine.arguments.last ?? "") {
            precondition(SensorLink.windowReleased)
            try await Receiver().replaySensorLink(passive: .archive)
            precondition(CommandLine.arguments.last == "--retry")
            return
        }
        if CommandLine.arguments.last == "--partial-readback" {
            precondition(!SensorLink.windowReleased)
            let database = LiveDatabase()
            let id = try await database.recordings().first!.id
            let saved = try await database.recentSensors(in: id, limit: 150)
            precondition(saved.count == 150 && saved.allSatisfy { $0.frame.count == 124 })
            guard case .unfinished = try await database.latestHistory() else { preconditionFailure() }
            try await verifyArchiveReplay(complete: false)
            print("Incomplete history survived restart without populating either day")
            return
        }
        if CommandLine.arguments.last == "--archive-readback" {
            precondition(!SensorLink.windowReleased)
            try await verifyArchiveReplay()
            print("Normal build reopened the synthetic archive for Home, calendar and Health Monitor")
            return
        }
        Receiver().replayFirmware()
        for mode in InvalidFirmware.allCases { Receiver().rejectFirmware(mode) }
        print("Receiver firmware read, retry, invalidation, timeout, disconnect and ambiguity checks passed")
        let cases = CallbackCase.allCases
        let failures = cases.filter { !Receiver().replay($0) }
        precondition(failures.isEmpty, "Unexpected callback outcome in \(failures)")
        try await Receiver().replaySustainedDelivery()
        var lost: [LinkLoss] = []
        for mode in LinkLoss.allCases {
            let receiver = Receiver()
            if try await !receiver.replayLinkLoss(mode) { lost.append(mode) }
            await receiver.recorder.finish()?.value
        }
        if !lost.isEmpty {
            print("Unexpected link loss outcomes", lost.map(\.rawValue))
            exit(1)
        }
        for mode in Relaunch.allCases {
            let receiver = Receiver()
            let passed = try await receiver.replayRelaunch(mode)
            await receiver.recorder.finish()?.value
            if !passed { print("Unexpected relaunch outcome", mode.rawValue); exit(1) }
        }
        print("Receiver relaunch checks passed for \(Relaunch.allCases.count) cold starts")
        try await Receiver().replayOptIn(automaticFirst: true)
        try await Receiver().replayOptIn(automaticFirst: false)
        try await Receiver().replayTimerArchive()
        #if PULSE_SENSOR_WINDOW
        for stop in PassiveEnd.allCases { try await Receiver().replaySensorLink(passive: stop) }
        print("Passive MG packet recording and release passed without command writes")
        try await Receiver().replaySensorLink(ecg: true)
        print("Synthetic ECG wrist selection, live delivery, saving and two-stage shutdown passed")
        try await Receiver().replaySensorLink(wrongHardware: true)
        try await Receiver().replaySensorLink(unexpected: true)
        try await Receiver().replaySensorLink(recovery: true)
        for save in [false, true] {
            try await Receiver().replaySensorLink(extra: save)
            try await Receiver().replaySensorLink(recovery: true)
        }
        try await Receiver().replaySensorLink(wrongHardware: false)
        print("Synthetic MG connection, opt-in, identity, C41 replay and stop checks passed")
        #else
        try await Receiver().replaySensorLink(wrongHardware: false)
        try await Receiver().replaySensorLink(passive: .manual)
        print("Normal build kept sensor requests disabled")
        #endif
        print("Receiver callback checks passed for \(cases.count) timing and identity cases, sustained delivery and \(LinkLoss.allCases.count) link losses")
    }
}
