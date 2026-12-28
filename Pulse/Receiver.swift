import CoreBluetooth
import Observation
import UIKit

@MainActor @Observable
final class Receiver: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let ownerDigest = LiveSession.ownerDigest
    private let heart = CBUUID(string: "180D")
    private let charge = CBUUID(string: "180F")
    private let measurement = CBUUID(string: "2A37")
    private let level = CBUUID(string: "2A19")
    private let info = CBUUID(string: "180A")
    private let revision = CBUUID(string: "2A26")
    private var manager: CBCentralManager?
    private enum Restoration {
        case waiting([CBPeripheral])
        case starting
    }
    private var restoration: Restoration?
    private(set) var restorationRegistered = false
    private var hasEnteredForeground = false
    private var band: CBPeripheral?
    private var heartService: CBService?
    private var subscription = HeartSubscription<CBCharacteristic>()
    private var cancellationRequested = false
    private var batteryService: CBService?
    private(set) var batterySource = BatterySubscription<CBCharacteristic>()
    private var firmwareService: CBService?
    private var firmwareItem: CBCharacteristic?
    private var firmwareRead: (deadline: ContinuousClock.Instant, timeout: Task<Void, Never>)?
    private var timeout: Task<Void, Never>?
    private var setupLimit: (deadline: ContinuousClock.Instant, reason: String)?
    private static let disconnectFailure = "Couldn’t restart the connection. Scan again."

    private(set) var nearby: [UUID: String] = [:]
    private var status: String? = "Ready to scan"
    private(set) var session = LiveSession()
    let recorder = LiveRecorder()
    // Opt-in measured maximum for this app session. Never inferred from a peak.
    var strainMaximum: Int?
    let sensors = SensorLink()
    var energyRevision = 0
    var archiveRevision: Int { recorder.recoveryRevision + sensors.historyRevision }
    var run: RunTimer?
    var routeTracker: RouteTracker?
    private(set) var firmware: String?
    private(set) var firmwareError: String?
    var firmwarePending: Bool { firmwareRead != nil }
    var canRefreshFirmware: Bool { !sensors.running && !firmwarePending && firmwareChannel != nil }
    private(set) var relaying = false
    var active: Bool { manager != nil || relaying }
    private(set) var backgroundEnabled = false {
        didSet { recorder.enableBackground(backgroundEnabled) }
    }
    private let automatic = AutomaticRecording()
    private var savedBand: AutomaticRecording.Selection?
    #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
    private var observation: PhoneObservation?
    #endif
    private(set) var settingError: String?
    private var blocked = false
    private var waitingForUnlock = false
    private var waitingForRadio = false
    private var waitingForBand = false
    var automaticallyRecords: Bool { savedBand != nil }

    override init() {
        super.init()
        recorder.onStop = { [weak self] in
            self?.run?.endArchive()
            self?.sensors.stop()
        }
    }

    var canCheckSensors: Bool {
        guard SensorLink.windowReleased, !sensors.usedConnection, !blocked, !relaying, !firmwarePending,
              firmware == "50.44.1.0", let (device, _) = firmwareChannel,
              LiveSession.matches(device.name ?? "", ownerDigest: ownerDigest),
              savedBand.map({ $0.key == AutomaticRecording.key(for: device.identifier) }) ?? true,
              session.current(at: .now) != nil else { return false }
        return true
    }

    func beginSensors(_ kind: StreamKind?, wrist: SensorTrial.Wrist? = nil, saveAdditional: Bool = false) {
        beginSensorRequest(kind.map { .stream($0, wrist) } ?? .recovery, saveAdditional: saveAdditional)
    }

    func beginSensorObservation() {
        beginSensorRequest(.observation, saveAdditional: false)
    }

    private func beginSensorRequest(_ request: SensorLink.Request, saveAdditional: Bool) {
        guard canCheckSensors, UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable, let band, let firmwareService,
              request == .recovery || recorder.recording else { return }
        sensors.begin(request, saveAdditional: saveAdditional, device: band, info: firmwareService, recorder: recorder)
    }

    func connectionStatus(at time: ContinuousClock.Instant) -> String {
        if !active && waitingForUnlock { return "Waiting for access to saved MG settings." }
        var state = status
        switch session.signalIssue(at: time) {
        case .poorContact: state = "Sensor reports poor contact. Check the band’s fit."
        case .unreadable: state = "Couldn’t use this reading. Waiting for another."
        case nil: break
        }
        guard let wait = session.waitingSinceLastReading(at: time) else { return state ?? "Connected" }
        let message = state ?? "Waiting for heart rate"
        guard wait >= .seconds(1) else { return message }
        let age = wait.formatted(.units(allowed: [.hours, .minutes, .seconds], maximumUnitCount: 2))
        return "\(message)\nLast reading \(age) ago"
    }

    func enteredForeground() {
        hasEnteredForeground = true
        recorder.enteredForeground()
        if !stopIfExpired() { checkForSilence() }
        waitingForUnlock = !UIApplication.shared.isProtectedDataAvailable
        guard !waitingForUnlock else { return }
        resumeAutomaticRecording()
    }

    func unlocked(active: Bool) {
        recorder.protectedDataBecameAvailable()
        if active && waitingForUnlock && UIApplication.shared.isProtectedDataAvailable {
            waitingForUnlock = false
            resumeAutomaticRecording()
        }
    }

    private func restoreSelection() -> Bool {
        do {
            savedBand = try automatic.read()
            settingError = nil
            return true
        } catch {
            savedBand = nil
            settingError = "Couldn’t read automatic recording. Unlock your phone and try again."
            return false
        }
    }

    private func resumeAutomaticRecording() {
        guard !relaying, !blocked else { return }
        if !active {
            if restoreSelection() && automaticallyRecords { scan() }
        } else if automaticallyRecords, band != nil, !recorder.recording {
            if waitingForBand || restoration != nil { return stop("Recording ended. Scan again.") }
            recorder.start()
        }
    }

    func setAutomatic(_ enabled: Bool) {
        do {
            if enabled {
                guard !relaying, let band, session.current(at: .now) != nil else {
                    settingError = "Wait for a fresh reading from your MG."
                    return
                }
                savedBand = try automatic.enable(for: band.identifier, background: backgroundEnabled)
                recorder.start()
            } else {
                session.endAutomaticRecovery()
                try automatic.disable()
                savedBand = nil
                recorder.finish()
                if waitingForRadio || waitingForBand || restoration != nil { stop() }
            }
            blocked = false
            settingError = nil
        } catch {
            if !enabled {
                blocked = true
                stop()
            }
            settingError = enabled ? "Couldn’t save automatic recording settings." :
                "Stopped for now. Unlock your phone and turn off automatic recording again before relaunching."
        }
    }

    func setBackground(_ enabled: Bool) {
        guard let band, !relaying else { return }
        if let savedBand {
            guard !blocked, savedBand.key == AutomaticRecording.key(for: band.identifier) else { return }
            do {
                self.savedBand = try automatic.enable(for: band.identifier, background: enabled)
                settingError = nil
            } catch {
                if !enabled {
                    backgroundEnabled = false
                    setAutomatic(false)
                    if !blocked { settingError = "Automatic recording stopped because the setting couldn’t be saved." }
                } else {
                    settingError = "Couldn’t save background listening. Unlock your phone and try again."
                }
                return
            }
        }
        backgroundEnabled = enabled
        if !enabled && restoration != nil { stop() }
    }

    func stopFromControls() {
        if sensors.running { return sensors.stop() }
        if automaticallyRecords || waitingForUnlock || settingError != nil { setAutomatic(false) }
        waitingForUnlock = false
        stop()
    }

    func enteredBackground() {
        sensors.stop()
        waitingForUnlock = false
        // A background relaunch can create a scene before the central delivers its state.
        if restoration != nil && !hasEnteredForeground { return }
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        observation?.abort(.background)
        #endif
        if active && (!backgroundEnabled || band == nil || session.count == 0) {
            stop("Session ended in background")
        } else if active && !relaying {
            recorder.enteredBackground()
        }
    }

    func scan() {
        guard !active else { return }
        guard UIApplication.shared.isProtectedDataAvailable else {
            waitingForUnlock = true
            return
        }
        // A tap can precede the unlock notification. Honor the stored MG before starting discovery.
        if waitingForUnlock {
            waitingForUnlock = false
            guard !blocked, restoreSelection() else { return }
        }
        guard ownerDigest?.count == 64 else { return stop("This private build has no MG configured.") }
        status = "Checking Bluetooth…"
        manager = makeCentral()
        limit(until: .now + .seconds(30), reason: "No band selected. Try again near your MG.")
    }

    private func makeCentral() -> CBCentralManager {
        guard savedBand?.background == true else { return CBCentralManager(delegate: self, queue: nil) }
        // A single stable, non-personal identifier across launches of an opted-in central.
        restorationRegistered = true
        restoration = .waiting([])
        return CBCentralManager(delegate: self, queue: nil,
                                options: [CBCentralManagerOptionRestoreIdentifierKey: "Pulse.MG.automatic"])
    }

    func prepareForRestoration() {
        guard !active, !blocked, !hasEnteredForeground, ownerDigest?.count == 64,
              UIApplication.shared.isProtectedDataAvailable, CBCentralManager.authorization == .allowedAlways,
              restoreSelection(), savedBand?.background == true else { return }
        status = "Checking for a restored MG connection…"
        manager = makeCentral()
        limit(until: .now + .seconds(30), reason: "Couldn’t restore the connection. Scan again.")
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard central === manager, case .waiting = restoration else { return }
        // Bluetooth commands must wait for the subsequent powered-on callback.
        restoration = .waiting(dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [])
    }

    private func matchesRestoredBand(_ device: CBPeripheral) -> Bool {
        guard let name = device.name, let savedBand, savedBand.background, !blocked else { return false }
        return LiveSession.matches(name, ownerDigest: ownerDigest)
            && AutomaticRecording.key(for: device.identifier) == savedBand.key
    }

    private func resumeRestoredConnection(_ central: CBCentralManager, devices: [CBPeripheral]) {
        central.stopScan()
        let prior = savedBand
        guard UIApplication.shared.isProtectedDataAvailable, restoreSelection(),
              savedBand == prior, savedBand?.background == true else {
            return stop("Open Froop to check automatic recording.")
        }
        if !devices.isEmpty && (devices.count != 1 || !matchesRestoredBand(devices[0])) {
            return stop("Couldn’t verify the restored MG. Scan again.")
        }
        guard let device = devices.first, device.state == .connected || device.state == .connecting else {
            // Without a restored link, only a foreground launch can start new discovery.
            if UIApplication.shared.applicationState == .active {
                restoration = nil
                status = "Looking for your MG…"
                central.scanForPeripherals(withServices: [heart])
            } else {
                stop("Open Froop to reconnect to your MG.")
            }
            return
        }
        restoration = .starting
        band = device
        backgroundEnabled = true
        if UIApplication.shared.applicationState != .active { recorder.enteredBackground() }
        recorder.start()
        status = "Restoring MG connection…"
        limitReconnectSetup()
        if device.state == .connected { centralManager(central, didConnect: device) }
    }

    func select(_ id: UUID) {
        guard let manager, manager.state == .poweredOn, band == nil, let name = nearby[id],
              !stopIfExpired() else { return }
        guard LiveSession.matches(name, ownerDigest: ownerDigest), nearby.count == 1 else {
            return stop("Two bands have the same name. Move closer to yours and scan again.")
        }
        guard let selected = manager.retrievePeripherals(withIdentifiers: [id]).first else {
            return stop("Band unavailable. Scan again.")
        }
        if let savedBand {
            guard AutomaticRecording.key(for: id) == savedBand.key, !blocked else {
                return stop("MG identity changed. Turn off automatic recording and select your band again.")
            }
            backgroundEnabled = savedBand.background
            recorder.start()
        }
        manager.stopScan()
        nearby.removeAll()
        band = selected
        status = "Connecting…"
        manager.connect(selected)
        limit(until: .now + .seconds(45), reason: "No readings. Check fit and Heart Rate Broadcast.")
    }

    private func limit(until deadline: ContinuousClock.Instant, reason: String) {
        setupLimit = (deadline, reason)
        scheduleStop(until: deadline, reason: reason)
    }

    private func limitReconnectSetup() {
        limit(until: .now + .seconds(35), reason: "Couldn’t reconnect. Scan again.")
    }

    private func scheduleStop(until deadline: ContinuousClock.Instant, reason: String) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            let remaining = deadline - ContinuousClock.now
            if remaining > .zero { try? await Task.sleep(for: remaining) }
            if !Task.isCancelled { self?.stop(reason) }
        }
    }

    private func monitorDelivery() {
        setupLimit = nil
        timeout?.cancel()
        timeout = Task { [weak self] in
            // Recheck the moving deadline without creating a timer for every beat.
            while !Task.isCancelled, let deadline = self?.subscription.deadline {
                let remaining = deadline - ContinuousClock.now
                if remaining <= .zero {
                    self?.checkForSilence()
                    return
                }
                do { try await Task.sleep(for: remaining) } catch { return }
            }
        }
    }

    private func pauseRouteOnLoss() {
        guard run?.route != nil else { return }
        run?.pause(freshSignal: false)
        routeTracker?.stop()
        routeTracker = nil
    }

    private func checkForSilence(at time: ContinuousClock.Instant = .now) {
        guard subscription.expire(at: time), let deadline = subscription.disconnectDeadline else { return }
        guard let manager, let band else { return stop("Band unavailable. Scan again.") }
        pauseRouteOnLoss()
        // Only the disconnect callback may spend a retry or start a new connection.
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        observation?.abort(.disconnect)
        #endif
        band.delegate = nil
        heartService = nil
        clearBattery()
        clearFirmware()
        status = "Restarting connection…"
        scheduleStop(until: deadline, reason: Self.disconnectFailure)
        if manager.state == .poweredOn, band.state == .connected {
            cancellationRequested = true
            manager.cancelPeripheralConnection(band)
        }
    }

    // Foreground entry or a queued callback can run before the suspended timer.
    private func stopIfExpired(at time: ContinuousClock.Instant = .now) -> Bool {
        if let setupLimit, time >= setupLimit.deadline {
            stop(setupLimit.reason)
        } else if subscription.disconnectExpired(at: time) {
            stop(Self.disconnectFailure)
        } else {
            return false
        }
        return true
    }

    private func clearBattery() {
        batteryService = nil
        batterySource.clear()
    }

    private var firmwareChannel: (CBPeripheral, CBCharacteristic)? {
        guard manager?.state == .poweredOn, let band, band.state == .connected, band.delegate === self,
              let service = firmwareService, let services = band.services?.filter({ $0.uuid == info }),
              services.count == 1, services.first === service,
              let item = firmwareItem, item.service === service, item.properties.contains(.read),
              !item.isNotifying, let items = service.characteristics?.filter({ $0.uuid == revision }),
              items.count == 1, items.first === item else { return nil }
        return (band, item)
    }

    private func clearFirmware(_ message: String? = nil) {
        sensors.disconnected()
        firmwareRead?.timeout.cancel()
        firmwareRead = nil
        firmwareItem = nil
        firmwareService = nil
        firmware = nil
        firmwareError = message
    }

    func refreshFirmware() {
        guard UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable, canRefreshFirmware else { return }
        readFirmware()
    }

    private func readFirmware() {
        guard !firmwarePending else { return }
        guard let (device, item) = firmwareChannel else {
            return clearFirmware("Firmware information unavailable on this connection.")
        }
        firmwareError = nil
        let deadline = ContinuousClock.now + .seconds(10)
        let timer = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            if !Task.isCancelled { self?.expireFirmware(at: .now) }
        }
        firmwareRead = (deadline, timer)
        device.readValue(for: item)
    }

    private func expireFirmware(at time: ContinuousClock.Instant) {
        guard let firmwareRead, time >= firmwareRead.deadline else { return }
        // Core Bluetooth supplies no read ID. Never reuse a timed-out channel.
        clearFirmware("Version read timed out. Try again after reconnecting.")
    }

    // Reuse live delivery instead of waking the phone on a separate timer.
    private func refreshBatteryIfNeeded(at time: ContinuousClock.Instant) {
        guard let item = batterySource.refreshCandidate(at: time),
              UIApplication.shared.applicationState == .active, UIApplication.shared.isProtectedDataAvailable,
              let band, band.state == .connected, let service = batteryService,
              item.service === service, band.services?.contains(where: { $0 === service }) == true,
              service.characteristics?.contains(where: { $0 === item }) == true,
              item.properties.contains(.read), batterySource.beginRefresh(item, at: time) else { return }
        band.readValue(for: item)
    }

    private func stop(_ reason: String = "Session ended", waitForRadio: Bool = false) {
        sensors.disconnected()
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        observation?.abort()
        #endif
        relaying = false
        heartService = nil
        run?.endHeartRate()
        routeTracker?.stop()
        routeTracker = nil
        recorder.finish()
        timeout?.cancel()
        setupLimit = nil
        if manager?.state == .poweredOn {
            manager?.stopScan()
            if case let .waiting(devices) = restoration {
                for device in devices where device.state == .connected || device.state == .connecting {
                    manager?.cancelPeripheralConnection(device)
                }
            }
            if let band, !cancellationRequested, band.state != .disconnected {
                manager?.cancelPeripheralConnection(band)
            }
        }
        cancellationRequested = false
        restoration = nil
        restorationRegistered = false
        subscription.clear()
        band?.delegate = nil
        band = nil
        waitingForBand = false
        waitingForRadio = waitForRadio
        if !waitForRadio {
            manager?.delegate = nil
            manager = nil
        }
        nearby.removeAll()
        session = LiveSession()
        clearBattery()
        clearFirmware()
        backgroundEnabled = false
        status = reason
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        switch central.state {
        case .poweredOn:
            guard !stopIfExpired() else { return }
            if waitingForRadio {
                // Retire the old central before re-reading the protected selection.
                stop("Bluetooth restored")
                if UIApplication.shared.applicationState == .active { enteredForeground() }
                return
            }
            if case let .waiting(devices) = restoration {
                return resumeRestoredConnection(central, devices: devices)
            }
            guard band == nil else { return }
            status = "Looking for your MG…"
            central.scanForPeripherals(withServices: [heart])
        case .unknown where band == nil && nearby.isEmpty: break
        case .poweredOff, .resetting, .unknown:
            let resume = automaticallyRecords && !blocked && UIApplication.shared.applicationState != .background
            let message = central.state == .poweredOff ? "Bluetooth is off." : "Bluetooth is restarting."
            stop(message + (resume ? " Waiting to reconnect." : " Scan again when available."), waitForRadio: resume)
        case .unauthorized: stop("Allow Bluetooth for Froop in Settings.")
        case .unsupported: stop("Bluetooth is unsupported on this device.")
        @unknown default: stop("Bluetooth is unavailable.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager, restoration == nil, !waitingForRadio, central.state == .poweredOn, band == nil,
              let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String,
              LiveSession.matches(name, ownerDigest: ownerDigest), !stopIfExpired() else { return }
        if let savedBand, savedBand.key != AutomaticRecording.key(for: peripheral.identifier) {
            status = "Waiting for the previously selected MG…"
            return
        }
        nearby[peripheral.identifier] = name
        if automaticallyRecords { select(peripheral.identifier) }
        else { status = "Select your band" }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, central.state == .poweredOn, peripheral === band,
              subscription.disconnectDeadline == nil, peripheral.delegate !== self, !stopIfExpired() else { return }
        guard peripheral.state == .connected else {
            // A short-lived return can end before the queued success callback runs.
            if waitingForBand && peripheral.state != .connecting {
                stop("Lost contact while reconnecting. Scan again.")
            }
            return
        }
        if waitingForBand {
            guard !blocked, recorder.recording,
                  savedBand?.key == AutomaticRecording.key(for: peripheral.identifier) else {
                return stop("Automatic recording interrupted. Check your MG and recording settings.")
            }
            waitingForBand = false
            limitReconnectSetup()
        }
        if restoration != nil && (!matchesRestoredBand(peripheral) || !recorder.recording) {
            return stop("Couldn’t verify the restored MG. Scan again.")
        }
        peripheral.delegate = self
        status = "Checking services…"
        var services = [heart, charge, info]
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        if observation == nil, ProcessInfo.processInfo.environment["PULSE_OBSERVE"] == "envelopes",
           savedBand?.key == AutomaticRecording.key(for: peripheral.identifier) {
            observation = PhoneObservation()
            services.append(PhoneObservation.service)
        }
        #endif
        peripheral.discoverServices(services)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard central === manager, peripheral === band else { return }
        guard central.state == .poweredOn else { return centralManagerDidUpdateState(central) }
        // Once didConnect has installed the delegate, a setup failure belongs to an older attempt.
        guard peripheral.delegate !== self, subscription.disconnectDeadline == nil, !stopIfExpired() else { return }
        stop("Connection failed. Try again.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard central === manager, peripheral === band else { return }
        guard central.state == .poweredOn else { return centralManagerDidUpdateState(central) }
        guard peripheral.state == .disconnected, peripheral.delegate === self || subscription.disconnectDeadline != nil,
              !stopIfExpired() else { return }
        // The silence timer may run after the link dropped but before this callback.
        pauseRouteOnLoss()
        let streamLost = !cancellationRequested && (subscription.deadline != nil || subscription.disconnectDeadline != nil)
        cancellationRequested = false
        peripheral.delegate = nil
        heartService = nil
        subscription.clear()
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        observation?.abort(.disconnect)
        #endif
        if let savedBand, savedBand.key != AutomaticRecording.key(for: peripheral.identifier) {
            return stop("MG identity changed. Check the selected band.")
        }
        let automatic = automaticallyRecords && recorder.recording && !blocked
        guard session.prepareReconnect(automatic: automatic) else {
            return stop("Band disconnected. Scan to reconnect.")
        }
        clearBattery()
        clearFirmware()
        // Only an unexpected loss of an established stream gets one pending system request.
        waitingForBand = automatic && streamLost
        if waitingForBand {
            timeout?.cancel()
            timeout = nil
            status = "Waiting for your MG to reconnect."
        } else {
            status = "Reconnecting · Try \(session.attemptsSinceRecovery) of \(LiveSession.maximumReconnects)"
            limitReconnectSetup()
        }
        central.connect(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard manager?.state == .poweredOn, peripheral === band, !stopIfExpired() else { return }
        if invalidatedServices.contains(where: { sensors.handles($0) }) { sensors.end() }
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        observation?.invalidated(invalidatedServices)
        #endif
        if invalidatedServices.contains(where: { $0 === batteryService }) { clearBattery() }
        if invalidatedServices.contains(where: { $0 === firmwareService }) {
            clearFirmware("Firmware service changed. Try again after reconnecting.")
        }
        guard let heartService, invalidatedServices.contains(where: { $0 === heartService }) else { return }
        stop("Heart rate service changed. Scan again.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard manager?.state == .poweredOn, peripheral === band, peripheral.delegate === self,
              peripheral.state == .connected, !stopIfExpired() else { return }
        if sensors.running { return sensors.discovered(error) }
        guard heartService == nil else { return }
        guard error == nil, let services = peripheral.services,
              let hrs = services.first(where: { $0.uuid == heart }) else {
            return stop("Heart Rate Service unavailable.")
        }
        heartService = hrs
        peripheral.discoverCharacteristics([measurement], for: hrs)
        let batteries = services.filter { $0.uuid == charge }
        if batteries.count == 1, let bas = batteries.first {
            batteryService = bas
            peripheral.discoverCharacteristics([level], for: bas)
        }
        let informationServices = services.filter { $0.uuid == info }
        if informationServices.count == 1, let dis = informationServices.first {
            firmwareService = dis
            peripheral.discoverCharacteristics([revision], for: dis)
        } else {
            clearFirmware("Firmware information unavailable on this connection.")
        }
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        let candidates = services.filter { $0.uuid == PhoneObservation.service }
        if candidates.count == 1, let vendor = candidates.first {
            observation?.begin(peripheral, service: vendor)
        } else { observation?.abort(.service) }
        #endif
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard manager?.state == .poweredOn, peripheral === band, peripheral.delegate === self, peripheral.state == .connected,
              peripheral.services?.contains(where: { $0 === service }) == true, !stopIfExpired() else { return }
        if sensors.handles(service) { return sensors.discovered(service, error: error) }
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        if service.uuid == PhoneObservation.service {
            observation?.discovered(service, error: error)
            return
        }
        #endif
        if service === batteryService {
            guard error == nil, !batterySource.configured,
                  let levels = service.characteristics?.filter({ $0.uuid == level }),
                  levels.count == 1, let item = levels.first else { return }
            let read = item.properties.contains(.read)
            let notify = item.properties.contains(.notify)
            batterySource.request(item, read: read, notify: notify)
            if read { peripheral.readValue(for: item) }
            if notify { peripheral.setNotifyValue(true, for: item) }
            return
        }
        if service === firmwareService {
            guard firmwareItem == nil else { return }
            guard error == nil, let item = service.characteristics?.first(where: { $0.uuid == revision }) else {
                return clearFirmware("Firmware information unavailable on this connection.")
            }
            firmwareItem = item
            readFirmware()
            return
        }
        guard service === heartService, !subscription.configured else { return }
        guard error == nil, let item = service.characteristics?.first(where: { $0.uuid == measurement }),
              item.properties.contains(.notify) else { return stop("Notifications unavailable.") }
        status = "Waiting for heart rate…"
        subscription.request(item)
        if restoration != nil && item.isNotifying {
            // Keep an existing subscription, never consume the restored characteristic's cached value.
            subscription.confirm(item)
        } else {
            peripheral.setNotifyValue(true, for: item)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard manager?.state == .poweredOn, peripheral === band, !stopIfExpired() else { return }
        if sensors.handles(characteristic.service) { return sensors.changed(characteristic, error: error) }
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        if characteristic.service?.uuid == PhoneObservation.service {
            observation?.changed(characteristic, error: error)
            return
        }
        #endif
        guard peripheral.state == .connected else { return }
        if characteristic.uuid == level {
            guard let service = characteristic.service, service === batteryService,
                  peripheral.services?.contains(where: { $0 === service }) == true else { return }
            batterySource.changed(characteristic, notifying: error == nil && characteristic.isNotifying)
            return
        }
        guard subscription.matches(characteristic) else { return }
        guard error == nil, characteristic.isNotifying else { return stop("Broadcast unavailable.") }
        subscription.confirm(characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard manager?.state == .poweredOn, peripheral === band, peripheral.delegate === self,
              peripheral.state == .connected, sensors.running, !stopIfExpired() else { return }
        sensors.wrote(characteristic, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        let received = ContinuousClock.now
        guard manager?.state == .poweredOn, peripheral === band, peripheral.delegate === self,
              peripheral.state == .connected, let service = characteristic.service,
              peripheral.services?.contains(where: { $0 === service }) == true,
              !stopIfExpired(at: received) else { return }
        if sensors.handles(service) { return sensors.receive(characteristic, error: error, at: received) }
        if characteristic.uuid == revision {
            guard characteristic === firmwareItem, service === firmwareService else { return }
            expireFirmware(at: received)
            guard let read = firmwareRead, firmwareChannel != nil else { return }
            read.timeout.cancel()
            firmwareRead = nil
            firmware = error == nil ? characteristic.value.flatMap(LiveSession.version) : nil
            firmwareError = firmware == nil ? "Couldn’t read the firmware version. Try again." : nil
            return
        }
        if characteristic.uuid == level {
            guard service === batteryService else { return }
            batterySource.receive(characteristic, data: error == nil ? characteristic.value : nil, at: .now)
            return
        }
        #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
        if characteristic.service?.uuid == PhoneObservation.service {
            observation?.receive(characteristic, error: error)
            return
        }
        #endif
        guard service === heartService, subscription.accepts(characteristic) else { return }
        if restoration != nil && (!recorder.recording || !matchesRestoredBand(peripheral) || !characteristic.isNotifying) {
            return stop("Restored recording interrupted. Check your MG and recording settings.")
        }
        if let deadline = subscription.deadline, received >= deadline {
            return checkForSilence(at: received)
        }
        guard error == nil, let bytes = characteristic.value else { return stop("Signal error. Scan again.") }
        receiveHR(bytes, from: characteristic, at: received)
    }

    private func receiveHR(_ bytes: Data, from characteristic: CBCharacteristic? = nil,
                           at received: ContinuousClock.Instant = .now) {
        let previous = session.count
        let automaticReading = characteristic != nil && automaticallyRecords && !blocked && recorder.recording
        session.receive(bytes, at: received, automatic: automaticReading)
        if characteristic != nil { sensors.heart(valid: session.count > previous, at: received) }
        if let characteristic, subscription.note(characteristic, at: received, accepted: session.count > previous) {
            monitorDelivery()
        }
        if session.count > previous, let sample = session.current(at: received) {
            restoration = nil
            #if DEBUG && PULSE_OBSERVE && !targetEnvironment(simulator)
            observation?.acceptedHeartRate()
            #endif
            if !relaying {
                let interrupted = session.trend.last?.startsSegment == true
                let archive = recorder.receive(sample, at: received, startsSegment: interrupted)
                run?.receive(bpm: Int(sample.bpm), at: received, startsSegment: interrupted, archive: archive)
                refreshBatteryIfNeeded(at: received)
            }
            status = relaying ? "Simulator via Mac" : nil
        }
    }

    #if targetEnvironment(simulator) && DEBUG && PULSE_SIM_BRIDGE
    func relayIfRequested() async {
        guard let name = ProcessInfo.processInfo.environment["PULSE_LINK"],
              name.wholeMatch(of: #/PulseLink\.[A-Za-z0-9]+/#) != nil, !active else { return }
        let directory = FileManager.default.temporaryDirectory.appending(path: name)
        let pipe = directory.appending(path: "feed")
        let fd = open(pipe.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return stop("Simulator link unavailable") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { return stop("Invalid link") }
        relaying = true
        status = "Waiting for Mac relay…"
        let deadline = ContinuousClock.now + .seconds(140)
        let result = directory.appending(path: "counts")
        var buffer = [UInt8](repeating: 0, count: 2048)
        var pending = Data()
        var current = 0
        var origin: ContinuousClock.Instant?
        var coverage = RunEffort(zones: nil)
        do {
            try Data("ready".utf8).write(to: result, options: .atomic)
            while relaying, .now < deadline {
                let count = read(fd, &buffer, buffer.count)
                if count > 0 {
                    pending.append(contentsOf: buffer.prefix(count))
                    while let end = pending.firstIndex(of: 10) {
                        guard let bytes = Data(base64Encoded: pending[..<end]) else { return stop("Invalid test input") }
                        pending.removeSubrange(...end)
                        receiveHR(bytes)
                        if session.current(at: .now) != nil, let point = session.trend.last {
                            current += 1
                            let start = origin ?? point.time
                            origin = start
                            coverage.receive(bpm: Int(point.bpm), elapsed: (point.time - start) / .seconds(1),
                                             startsSegment: point.startsSegment)
                        }
                    }
                    if pending.count > 2048 { return stop("Oversized test input") }
                } else if count == 0, session.hasNotifications {
                    guard pending.isEmpty else { return stop("Incomplete test input") }
                    guard coverage.count == current, let origin, let end = session.lastReceipt,
                          coverage.valid(active: (end - origin) / .seconds(1)) else {
                        return stop("Receipt summary mismatch")
                    }
                    let summary = "\(session.count) \(session.intervalPackets) \(session.rejected) \(current) \(session.trend.count) \(Int(coverage.tracked * 1000))"
                    try Data(summary.utf8).write(to: result, options: .atomic)
                    return stop("Simulator test complete")
                } else if count < 0 && errno != EAGAIN && errno != EINTR {
                    return stop("Simulator link failed")
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            if relaying { stop("Simulator link expired") }
        } catch { stop("Simulator relay ended") }
    }
    #endif
}
