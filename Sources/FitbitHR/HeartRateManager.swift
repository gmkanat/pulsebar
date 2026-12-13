import AppKit
import CoreBluetooth
import Foundation
import Combine

/// Ultra-lightweight observable slice used by MenuBarLabel and OverlayPillView.
/// Only publishes when the displayed BPM or Zone actually changes — zero wakeups when steady.
final class LiveDisplayState: ObservableObject {
    @Published fileprivate(set) var bpm: Int?
    @Published fileprivate(set) var zone: HeartRateZone?

    fileprivate func update(bpm newBPM: Int?, zone newZone: HeartRateZone?) {
        if bpm != newBPM {
            bpm = newBPM
        }
        if zone != newZone {
            zone = newZone
        }
    }
}

final class HeartRateManager: NSObject, ObservableObject {
    // Standard Bluetooth SIG UUIDs
    static let heartRateServiceUUID = CBUUID(string: "180D")
    static let heartRateMeasurementUUID = CBUUID(string: "2A37")
    static let batteryServiceUUID = CBUUID(string: "180F")
    static let batteryLevelUUID = CBUUID(string: "2A19")

    private static let lastDeviceUUIDKey = "FitbitHR.lastDeviceUUID"
    private static let lastDeviceNameKey = "FitbitHR.lastDeviceName"
    private static let maxHRKey = "FitbitHR.maxHR"
    private static let scanTimeoutSeconds: TimeInterval = 20
    private static let connectTimeoutSeconds: TimeInterval = 20
    static let sessionDurationSeconds: TimeInterval = 3600 // 1 hour auto-disconnect

    /// Observed by MenuBarLabel & OverlayPillView for minimal redraws
    let liveDisplay = LiveDisplayState()

    /// Observed by PopoverView
    @Published var connectionState: ConnectionState = .disconnected
    @Published var samples: [HeartRateSample] = []
    @Published var discoveredDevices: [DiscoveredDevice] = []
    @Published var batteryLevel: Int?
    @Published var batteryServiceAvailable: Bool?
    @Published var sensorContactDetected: Bool?
    @Published var minBPM: Int?
    @Published var maxBPM: Int?
    @Published var avgBPM: Int?
    @Published var showAllBLEDevices: Bool = false {
        didSet {
            if isScanning {
                stopScanning()
                startScanning()
            }
        }
    }
    @Published var isDemoMode: Bool = false
    @Published var sessionEndDate: Date?
    @Published var lastDeviceName: String?
    @Published var maxHR: Int {
        didSet {
            UserDefaults.standard.set(maxHR, forKey: Self.maxHRKey)
            if let bpm = liveDisplay.bpm {
                liveDisplay.update(bpm: bpm, zone: HeartRateZone.forBPM(bpm, maxHR: maxHR))
            }
        }
    }

    /// True only while the menu bar popover is actually open on screen.
    /// When false, chart samples are buffered in memory without triggering SwiftUI diffs.
    private var isPopoverOpen = false
    private var bufferedSamples: [HeartRateSample] = []
    private var sampleSum: Int = 0
    private var sampleCount: Int = 0
    private let maxSamples = 300

    private let bleQueue = DispatchQueue(label: "com.local.FitbitHR.ble", qos: .utility)
    private var centralManager: CBCentralManager!
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var batteryCharacteristic: CBCharacteristic?
    private var isScanning = false
    private var shouldAutoReconnect = false
    private var scanTimeoutWorkItem: DispatchWorkItem?
    private var connectTimeoutWorkItem: DispatchWorkItem?
    private var sessionTimeoutWorkItem: DispatchWorkItem?
    private var sessionDeadline: Date?
    private var demoTimer: Timer?
    private var demoBPM: Double = 72.0
    private var sleepObservers: [NSObjectProtocol] = []

    override init() {
        let savedMaxHR = UserDefaults.standard.integer(forKey: Self.maxHRKey)
        self.maxHR = savedMaxHR > 0 ? savedMaxHR : 190
        if UserDefaults.standard.string(forKey: Self.lastDeviceUUIDKey) != nil {
            self.lastDeviceName = UserDefaults.standard.string(forKey: Self.lastDeviceNameKey) ?? "Fitbit Air"
        }
        super.init()
        bufferedSamples.reserveCapacity(maxSamples)
        centralManager = CBCentralManager(delegate: self, queue: bleQueue)
        observeSystemSleep()
    }

    deinit {
        for observer in sleepObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    // MARK: - Popover Lifecycle (Lazy Chart Updates)

    func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
        if open {
            // Sync buffered history to SwiftUI chart once when opened
            samples = bufferedSamples
            refreshBatteryLevel()
        }
    }

    func refreshBatteryLevel() {
        guard !isDemoMode else { return }
        bleQueue.async { [weak self] in
            guard let self = self,
                  let peripheral = self.connectedPeripheral,
                  peripheral.state == .connected,
                  let batteryChar = self.batteryCharacteristic else { return }
            peripheral.readValue(for: batteryChar)
        }
    }

    // MARK: - Public Controls

    func startScanning() {
        guard !isDemoMode else { return }
        let includeAll = showAllBLEDevices

        bleQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.centralManager.state == .poweredOn else {
                self.updateStateForCentral(self.centralManager.state)
                return
            }

            self.isScanning = true
            DispatchQueue.main.async {
                self.discoveredDevices.removeAll()
                if !self.connectionState.isConnected {
                    self.connectionState = .scanning
                }
            }

            let systemConnected = self.centralManager.retrieveConnectedPeripherals(withServices: [Self.heartRateServiceUUID])
            for peripheral in systemConnected {
                self.registerDiscovered(peripheral: peripheral, rssi: -50, advertisesHR: true, includeAll: includeAll)
            }

            let services: [CBUUID]? = includeAll ? nil : [Self.heartRateServiceUUID]
            self.centralManager.scanForPeripherals(
                withServices: services,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )

            // Auto-stop scanning after 20s to save Mac Bluetooth radio battery
            self.scanTimeoutWorkItem?.cancel()
            let timeout = DispatchWorkItem { [weak self] in
                self?.stopScanning()
            }
            self.scanTimeoutWorkItem = timeout
            self.bleQueue.asyncAfter(deadline: .now() + Self.scanTimeoutSeconds, execute: timeout)
        }
    }

    func stopScanning() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.scanTimeoutWorkItem?.cancel()
            self.scanTimeoutWorkItem = nil
            self.isScanning = false
            if self.centralManager.state == .poweredOn {
                self.centralManager.stopScan()
            }
            DispatchQueue.main.async {
                if case .scanning = self.connectionState {
                    self.connectionState = .disconnected
                }
            }
        }
    }

    func connect(to device: DiscoveredDevice) {
        stopDemoMode()
        UserDefaults.standard.set(device.id.uuidString, forKey: Self.lastDeviceUUIDKey)
        UserDefaults.standard.set(device.name, forKey: Self.lastDeviceNameKey)
        lastDeviceName = device.name

        bleQueue.async { [weak self] in
            guard let self = self, let peripheral = self.peripheralsByID[device.id] else { return }
            self.beginManualConnection(to: peripheral, displayName: device.name)
        }
    }

    func connectToLastDevice() {
        stopDemoMode()
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.centralManager.state == .poweredOn else {
                self.updateStateForCentral(self.centralManager.state)
                return
            }
            guard let savedIDString = UserDefaults.standard.string(forKey: Self.lastDeviceUUIDKey),
                  let savedUUID = UUID(uuidString: savedIDString),
                  let peripheral = self.centralManager.retrievePeripherals(withIdentifiers: [savedUUID]).first else {
                self.startScanning()
                return
            }
            self.peripheralsByID[peripheral.identifier] = peripheral
            let name = peripheral.name ?? UserDefaults.standard.string(forKey: Self.lastDeviceNameKey) ?? "Fitbit Air"
            self.beginManualConnection(to: peripheral, displayName: name)
        }
    }

    /// Must be called on `bleQueue`. Starts a 1-hour session and connects to `peripheral`.
    private func beginManualConnection(to peripheral: CBPeripheral, displayName: String) {
        shouldAutoReconnect = true
        scanTimeoutWorkItem?.cancel()
        scanTimeoutWorkItem = nil
        isScanning = false
        if centralManager.state == .poweredOn {
            centralManager.stopScan()
        }

        // Cancel any previous peripheral before connecting
        if let existing = connectedPeripheral, existing.identifier != peripheral.identifier {
            centralManager.cancelPeripheralConnection(existing)
        }

        connectedPeripheral = peripheral
        peripheral.delegate = self

        startSessionTimer()
        scheduleConnectTimeout(for: peripheral)

        DispatchQueue.main.async {
            self.connectionState = .connecting(displayName)
        }
        centralManager.connect(peripheral, options: nil)
    }

    /// Must be called on `bleQueue`. Automatically disconnects after 1 hour.
    private func startSessionTimer() {
        sessionTimeoutWorkItem?.cancel()
        let deadline = Date().addingTimeInterval(Self.sessionDurationSeconds)
        sessionDeadline = deadline

        let timeout = DispatchWorkItem { [weak self] in
            self?.disconnectOnBLEQueue()
        }
        sessionTimeoutWorkItem = timeout
        bleQueue.asyncAfter(deadline: .now() + Self.sessionDurationSeconds, execute: timeout)

        DispatchQueue.main.async {
            self.sessionEndDate = deadline
        }
    }

    /// Must be called on `bleQueue`. Prevents CoreBluetooth `connect()` from hanging indefinitely.
    private func scheduleConnectTimeout(for peripheral: CBPeripheral) {
        connectTimeoutWorkItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.connectedPeripheral?.identifier == peripheral.identifier,
               peripheral.state != .connected {
                self.disconnectOnBLEQueue()
            }
        }
        connectTimeoutWorkItem = timeout
        bleQueue.asyncAfter(deadline: .now() + Self.connectTimeoutSeconds, execute: timeout)
    }

    func disconnect() {
        stopDemoMode()
        bleQueue.async { [weak self] in
            self?.disconnectOnBLEQueue()
        }
    }

    /// Must be called on `bleQueue`. Stops all BLE activity and timers cleanly.
    private func disconnectOnBLEQueue() {
        shouldAutoReconnect = false
        sessionDeadline = nil

        sessionTimeoutWorkItem?.cancel()
        sessionTimeoutWorkItem = nil
        connectTimeoutWorkItem?.cancel()
        connectTimeoutWorkItem = nil
        scanTimeoutWorkItem?.cancel()
        scanTimeoutWorkItem = nil

        if isScanning {
            isScanning = false
            if centralManager.state == .poweredOn {
                centralManager.stopScan()
            }
        }

        if let peripheral = connectedPeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        connectedPeripheral = nil
        batteryCharacteristic = nil

        DispatchQueue.main.async {
            self.liveDisplay.update(bpm: nil, zone: nil)
            self.batteryLevel = nil
            self.batteryServiceAvailable = nil
            self.sensorContactDetected = nil
            self.sessionEndDate = nil
            if self.centralManager.state == .poweredOn {
                self.connectionState = .disconnected
            }
        }
    }

    func clearHistory() {
        bufferedSamples.removeAll(keepingCapacity: true)
        sampleSum = 0
        sampleCount = 0
        samples.removeAll(keepingCapacity: true)
        minBPM = nil
        maxBPM = nil
        avgBPM = nil
    }

    // MARK: - Demo Mode

    func toggleDemoMode() {
        if isDemoMode {
            stopDemoMode()
        } else {
            startDemoMode()
        }
    }

    private func startDemoMode() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.shouldAutoReconnect = false
            if let peripheral = self.connectedPeripheral {
                self.centralManager.cancelPeripheralConnection(peripheral)
                self.connectedPeripheral = nil
            }
            self.scanTimeoutWorkItem?.cancel()
            self.isScanning = false
            if self.centralManager.state == .poweredOn {
                self.centralManager.stopScan()
            }
        }

        isDemoMode = true
        connectionState = .connected("Fitbit Air (Demo)")
        batteryLevel = 84
        batteryServiceAvailable = true
        sensorContactDetected = true
        demoBPM = 72.0
        clearHistory()
        recordBPMOnMain(Int(demoBPM))

        demoTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let delta = Double.random(in: -2.2...2.5)
            self.demoBPM = min(max(self.demoBPM + delta, 58), 155)
            self.recordBPMOnMain(Int(round(self.demoBPM)))
        }
        timer.tolerance = 0.2 // Allow macOS timer coalescing
        demoTimer = timer
    }

    private func stopDemoMode() {
        guard isDemoMode else { return }
        demoTimer?.invalidate()
        demoTimer = nil
        isDemoMode = false
        liveDisplay.update(bpm: nil, zone: nil)
        batteryLevel = nil
        batteryServiceAvailable = nil
        sensorContactDetected = nil
        clearHistory()
        connectionState = .disconnected
    }

    // MARK: - System Sleep Power Saving

    private func observeSystemSleep() {
        let nc = NSWorkspace.shared.notificationCenter

        // Disconnect completely before macOS sleeps so BLE never wakes bluetooth-pcie in a loop
        let willSleepObs = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.disconnect()
        }

        let screenSleepObs = nc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            // Stop active scanning and pause demo timer when display sleeps
            if self.isScanning {
                self.stopScanning()
            }
            if self.isDemoMode {
                self.demoTimer?.invalidate()
                self.demoTimer = nil
            }
        }

        let wakeObs = nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if self.isDemoMode && self.demoTimer == nil {
                let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    guard let self = self else { return }
                    let delta = Double.random(in: -2.2...2.5)
                    self.demoBPM = min(max(self.demoBPM + delta, 58), 155)
                    self.recordBPMOnMain(Int(round(self.demoBPM)))
                }
                timer.tolerance = 0.2
                self.demoTimer = timer
            }
        }

        sleepObservers = [willSleepObs, screenSleepObs, wakeObs]
    }

    // MARK: - Helpers

    private func registerDiscovered(peripheral: CBPeripheral, rssi: Int, advertisesHR: Bool, includeAll: Bool) {
        let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if includeAll && !advertisesHR && name.isEmpty {
            return
        }

        let displayName = name.isEmpty ? "Unknown HR Sensor" : name
        peripheralsByID[peripheral.identifier] = peripheral

        let device = DiscoveredDevice(
            id: peripheral.identifier,
            name: displayName,
            rssi: rssi,
            advertisesHRService: advertisesHR
        )

        DispatchQueue.main.async {
            if let idx = self.discoveredDevices.firstIndex(where: { $0.id == device.id }) {
                self.discoveredDevices[idx] = device
            } else {
                self.discoveredDevices.append(device)
            }

            self.discoveredDevices.sort { lhs, rhs in
                let lhsFitbit = lhs.name.localizedCaseInsensitiveContains("fitbit")
                let rhsFitbit = rhs.name.localizedCaseInsensitiveContains("fitbit")
                if lhsFitbit != rhsFitbit { return lhsFitbit }
                if lhs.advertisesHRService != rhs.advertisesHRService { return lhs.advertisesHRService }
                return lhs.rssi > rhs.rssi
            }
        }
    }

    /// Runs on main thread. Updates O(1) stats, liveDisplay (only on change), and chart (only when popover is open).
    private func recordBPMOnMain(_ bpm: Int, contactDetected: Bool? = nil) {
        guard bpm > 0 && bpm < 250 else { return }

        if let contact = contactDetected, sensorContactDetected != contact {
            sensorContactDetected = contact
        }

        // 1. Update liveDisplay ONLY if bpm or zone changed -> zero SwiftUI work when steady
        let newZone = HeartRateZone.forBPM(bpm, maxHR: maxHR)
        liveDisplay.update(bpm: bpm, zone: newZone)

        // 2. Append to history buffer & update O(1) stats
        let sample = HeartRateSample(timestamp: Date(), bpm: bpm)
        bufferedSamples.append(sample)
        sampleSum += bpm
        sampleCount += 1

        if bufferedSamples.count > maxSamples {
            let removed = bufferedSamples.removeFirst()
            sampleSum -= removed.bpm
            sampleCount -= 1
            // Only recompute min/max if the evicted sample was the current extreme
            if removed.bpm == minBPM || removed.bpm == maxBPM {
                var lo = Int.max
                var hi = Int.min
                for s in bufferedSamples {
                    if s.bpm < lo { lo = s.bpm }
                    if s.bpm > hi { hi = s.bpm }
                }
                minBPM = lo == Int.max ? nil : lo
                maxBPM = hi == Int.min ? nil : hi
            }
        }

        if let curMin = minBPM {
            if bpm < curMin { minBPM = bpm }
        } else {
            minBPM = bpm
        }

        if let curMax = maxBPM {
            if bpm > curMax { maxBPM = bpm }
        } else {
            maxBPM = bpm
        }

        let newAvg = sampleCount > 0 ? Int(round(Double(sampleSum) / Double(sampleCount))) : nil
        if avgBPM != newAvg {
            avgBPM = newAvg
        }

        // 3. Only trigger SwiftUI Chart diffing when the popover is actually visible!
        if isPopoverOpen {
            samples = bufferedSamples
        }
    }

    private func updateStateForCentral(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            // Stay idle until the user explicitly clicks Connect or Scan
            DispatchQueue.main.async {
                if !self.isDemoMode && !self.connectionState.isConnected {
                    self.connectionState = .disconnected
                }
            }
        case .poweredOff:
            disconnectOnBLEQueue()
            DispatchQueue.main.async {
                self.connectionState = .bluetoothOff
                self.liveDisplay.update(bpm: nil, zone: nil)
            }
        case .unauthorized:
            DispatchQueue.main.async {
                self.connectionState = .unauthorized
                self.liveDisplay.update(bpm: nil, zone: nil)
            }
        case .unsupported:
            DispatchQueue.main.async {
                self.connectionState = .unsupported
                self.liveDisplay.update(bpm: nil, zone: nil)
            }
        default:
            break
        }
    }

    /// Parses the Bluetooth SIG Heart Rate Measurement characteristic (0x2A37).
    static func parseHeartRateMeasurement(_ data: Data) -> (bpm: Int, contactDetected: Bool?)? {
        guard data.count >= 2 else { return nil }
        let bytes = [UInt8](data)
        let flags = bytes[0]

        let is16Bit = (flags & 0x01) != 0
        let contactBits = (flags >> 1) & 0x03
        let contactDetected: Bool?
        switch contactBits {
        case 2: contactDetected = false
        case 3: contactDetected = true
        default: contactDetected = nil
        }

        let bpm: Int
        if is16Bit {
            guard bytes.count >= 3 else { return nil }
            bpm = Int(UInt16(bytes[1]) | (UInt16(bytes[2]) << 8))
        } else {
            bpm = Int(bytes[1])
        }

        return (bpm, contactDetected)
    }
}

// MARK: - CBCentralManagerDelegate (runs on bleQueue)

extension HeartRateManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        updateStateForCentral(central.state)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advertisedServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let advertisesHR = advertisedServices.contains(Self.heartRateServiceUUID)
        let rssiVal = RSSI.intValue == 127 ? -90 : RSSI.intValue
        registerDiscovered(peripheral: peripheral, rssi: rssiVal, advertisesHR: advertisesHR, includeAll: showAllBLEDevices)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectTimeoutWorkItem?.cancel()
        connectTimeoutWorkItem = nil

        if let deadline = sessionDeadline, Date() >= deadline {
            disconnectOnBLEQueue()
            return
        }

        let name = peripheral.name ?? "Heart Rate Monitor"
        DispatchQueue.main.async {
            self.connectionState = .connected(name)
        }
        peripheral.delegate = self
        peripheral.discoverServices([Self.heartRateServiceUUID, Self.batteryServiceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnectOnBLEQueue()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let withinSession = sessionDeadline.map { Date() < $0 } ?? false
        if shouldAutoReconnect && withinSession && !isDemoMode && central.state == .poweredOn {
            let name = peripheral.name ?? "Fitbit Air"
            scheduleConnectTimeout(for: peripheral)
            DispatchQueue.main.async {
                self.liveDisplay.update(bpm: nil, zone: nil)
                self.sensorContactDetected = nil
                self.connectionState = .connecting(name)
            }
            central.connect(peripheral, options: nil)
        } else {
            disconnectOnBLEQueue()
        }
    }
}

// MARK: - CBPeripheralDelegate (runs on bleQueue)

extension HeartRateManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        var foundBatteryService = false
        for service in services {
            if service.uuid == Self.heartRateServiceUUID {
                peripheral.discoverCharacteristics([Self.heartRateMeasurementUUID], for: service)
            } else if service.uuid == Self.batteryServiceUUID {
                foundBatteryService = true
                peripheral.discoverCharacteristics([Self.batteryLevelUUID], for: service)
            }
        }
        DispatchQueue.main.async {
            self.batteryServiceAvailable = foundBatteryService
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard let characteristics = service.characteristics else { return }
        for characteristic in characteristics {
            if characteristic.uuid == Self.heartRateMeasurementUUID {
                peripheral.setNotifyValue(true, for: characteristic)
            } else if characteristic.uuid == Self.batteryLevelUUID {
                self.batteryCharacteristic = characteristic
                peripheral.readValue(for: characteristic)
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            }
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let data = characteristic.value else { return }

        if characteristic.uuid == Self.heartRateMeasurementUUID {
            // Parse on background utility queue
            if let parsed = Self.parseHeartRateMeasurement(data) {
                DispatchQueue.main.async {
                    self.recordBPMOnMain(parsed.bpm, contactDetected: parsed.contactDetected)
                }
            }
        } else if characteristic.uuid == Self.batteryLevelUUID, let firstByte = data.first {
            let level = Int(firstByte)
            DispatchQueue.main.async {
                if self.batteryLevel != level {
                    self.batteryLevel = level
                }
            }
        }
    }
}
