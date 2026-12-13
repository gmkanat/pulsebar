import AppKit
import CoreBluetooth
import Combine
import Foundation

/// Ultra-lightweight observable slice used by MenuBarLabel and OverlayPillView.
/// Only publishes when the displayed BPM or Zone actually changes — zero wakeups when steady.
final class LiveDisplayState: ObservableObject {
    @Published private(set) var bpm: Int?
    @Published private(set) var zone: HeartRateZone?

    fileprivate func update(bpm newBPM: Int?, zone newZone: HeartRateZone?) {
        if bpm != newBPM { bpm = newBPM }
        if zone != newZone { zone = newZone }
    }
}

/// Encapsulates rolling heart-rate history and O(1) running Min / Avg / Max stats.
private struct SessionHistory {
    private(set) var samples: [HeartRateSample] = []
    private(set) var minBPM: Int?
    private(set) var maxBPM: Int?
    private(set) var avgBPM: Int?

    private var sum = 0
    private let capacity: Int

    init(capacity: Int = 300) {
        self.capacity = capacity
        samples.reserveCapacity(capacity)
    }

    mutating func append(bpm: Int) {
        samples.append(HeartRateSample(timestamp: Date(), bpm: bpm))
        sum += bpm

        if samples.count > capacity {
            let evicted = samples.removeFirst()
            sum -= evicted.bpm
            if evicted.bpm == minBPM || evicted.bpm == maxBPM {
                recomputeExtremes()
            }
        }

        minBPM = minBPM.map { min($0, bpm) } ?? bpm
        maxBPM = maxBPM.map { max($0, bpm) } ?? bpm
        avgBPM = Int(round(Double(sum) / Double(samples.count)))
    }

    mutating func clear() {
        samples.removeAll(keepingCapacity: true)
        sum = 0
        minBPM = nil
        maxBPM = nil
        avgBPM = nil
    }

    private mutating func recomputeExtremes() {
        var lo = Int.max
        var hi = Int.min
        for sample in samples {
            if sample.bpm < lo { lo = sample.bpm }
            if sample.bpm > hi { hi = sample.bpm }
        }
        minBPM = lo == Int.max ? nil : lo
        maxBPM = hi == Int.min ? nil : hi
    }
}

final class HeartRateManager: NSObject, ObservableObject {
    // Standard Bluetooth SIG Heart Rate Service & Measurement UUIDs
    static let heartRateServiceUUID = CBUUID(string: "180D")
    static let heartRateMeasurementUUID = CBUUID(string: "2A37")
    static let sessionDurationSeconds: TimeInterval = 3600 // 1 hour auto-disconnect

    private static let lastDeviceUUIDKey = "FitbitHR.lastDeviceUUID"
    private static let lastDeviceNameKey = "FitbitHR.lastDeviceName"
    private static let maxHRKey = "FitbitHR.maxHR"
    private static let scanTimeoutSeconds: TimeInterval = 20
    private static let connectTimeoutSeconds: TimeInterval = 20

    /// Observed by MenuBarLabel & OverlayPillView for minimal redraws
    let liveDisplay = LiveDisplayState()

    /// Observed by PopoverView
    @Published private(set) var connectionState: ConnectionState = .disconnected
    @Published private(set) var samples: [HeartRateSample] = []
    @Published private(set) var discoveredDevices: [DiscoveredDevice] = []
    @Published private(set) var sensorContactDetected: Bool?
    @Published private(set) var minBPM: Int?
    @Published private(set) var maxBPM: Int?
    @Published private(set) var avgBPM: Int?
    @Published private(set) var sessionEndDate: Date?
    @Published private(set) var lastDeviceName: String?
    @Published private(set) var hasScanned = false

    @Published var maxHR: Int {
        didSet {
            let clamped = min(max(maxHR, 120), 230)
            if maxHR != clamped {
                maxHR = clamped
                return
            }
            UserDefaults.standard.set(maxHR, forKey: Self.maxHRKey)
            if let bpm = liveDisplay.bpm {
                liveDisplay.update(bpm: bpm, zone: HeartRateZone.forBPM(bpm, maxHR: maxHR))
            }
        }
    }

    @Published var showAllBLEDevices = false {
        didSet {
            let includeAll = showAllBLEDevices
            bleQueue.async { [weak self] in
                guard let self else { return }
                self.includeAllBLEDevices = includeAll
                if self.isScanning {
                    self.stopScanningOnBLEQueue()
                    self.startScanningOnBLEQueue()
                }
            }
        }
    }

    private var isPopoverOpen = false
    private var history = SessionHistory(capacity: 300)

    // CoreBluetooth state — strictly accessed on `bleQueue`
    private let bleQueue = DispatchQueue(label: "com.local.FitbitHR.ble", qos: .utility)
    private var centralManager: CBCentralManager!
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var isScanning = false
    private var includeAllBLEDevices = false
    private var shouldAutoReconnect = false
    private var sessionDeadline: Date?
    private var scanTimeoutWorkItem: DispatchWorkItem?
    private var connectTimeoutWorkItem: DispatchWorkItem?
    private var sessionTimeoutWorkItem: DispatchWorkItem?

    private var sleepObservers: [NSObjectProtocol] = []

    override init() {
        let savedMaxHR = UserDefaults.standard.integer(forKey: Self.maxHRKey)
        self.maxHR = savedMaxHR > 0 ? min(max(savedMaxHR, 120), 230) : 190
        if UserDefaults.standard.string(forKey: Self.lastDeviceUUIDKey) != nil {
            self.lastDeviceName = UserDefaults.standard.string(forKey: Self.lastDeviceNameKey) ?? "Fitbit Air"
        }
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: bleQueue)
        observeSystemSleep()
    }

    deinit {
        for observer in sleepObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        scanTimeoutWorkItem?.cancel()
        connectTimeoutWorkItem?.cancel()
        sessionTimeoutWorkItem?.cancel()
    }

    // MARK: - Popover Lifecycle (Lazy Chart Updates)

    func setPopoverOpen(_ open: Bool) {
        isPopoverOpen = open
        if open {
            samples = history.samples
        }
    }

    // MARK: - Public Controls

    func startScanning() {
        bleQueue.async { [weak self] in
            self?.startScanningOnBLEQueue()
        }
    }

    func stopScanning() {
        bleQueue.async { [weak self] in
            self?.stopScanningOnBLEQueue()
        }
    }

    func connect(to device: DiscoveredDevice) {
        UserDefaults.standard.set(device.id.uuidString, forKey: Self.lastDeviceUUIDKey)
        UserDefaults.standard.set(device.name, forKey: Self.lastDeviceNameKey)
        lastDeviceName = device.name

        bleQueue.async { [weak self] in
            guard let self, let peripheral = self.peripheralsByID[device.id] else { return }
            self.beginManualConnection(to: peripheral, displayName: device.name)
        }
    }

    func connectToLastDevice() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            guard self.centralManager.state == .poweredOn else {
                self.updateStateForCentral(self.centralManager.state)
                return
            }
            guard let savedIDString = UserDefaults.standard.string(forKey: Self.lastDeviceUUIDKey),
                  let savedUUID = UUID(uuidString: savedIDString),
                  let peripheral = self.centralManager.retrievePeripherals(withIdentifiers: [savedUUID]).first else {
                self.startScanningOnBLEQueue()
                return
            }
            self.peripheralsByID[peripheral.identifier] = peripheral
            let name = peripheral.name ?? UserDefaults.standard.string(forKey: Self.lastDeviceNameKey) ?? "Fitbit Air"
            self.beginManualConnection(to: peripheral, displayName: name)
        }
    }

    func disconnect() {
        bleQueue.async { [weak self] in
            self?.disconnectOnBLEQueue()
        }
    }

    /// Resets the auto-disconnect timer to a fresh 1 hour from now.
    func extendSession() {
        bleQueue.async { [weak self] in
            guard let self, self.connectedPeripheral != nil else { return }
            self.startSessionTimer()
        }
    }

    func clearHistory() {
        history.clear()
        samples.removeAll(keepingCapacity: true)
        minBPM = nil
        maxBPM = nil
        avgBPM = nil
    }

    // MARK: - System Sleep

    private func observeSystemSleep() {
        let nc = NSWorkspace.shared.notificationCenter

        // Disconnect synchronously before macOS sleeps so BLE never triggers bluetooth-pcie wake loops
        let willSleepObs = nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.bleQueue.sync {
                self.disconnectOnBLEQueue()
            }
        }

        // Stop active scanning if the display sleeps
        let screenSleepObs = nc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopScanning()
        }

        sleepObservers = [willSleepObs, screenSleepObs]
    }

    // MARK: - BLE Queue Operations

    private func startScanningOnBLEQueue() {
        guard centralManager.state == .poweredOn else {
            updateStateForCentral(centralManager.state)
            return
        }

        isScanning = true
        let includeAll = includeAllBLEDevices

        DispatchQueue.main.async {
            self.hasScanned = true
            self.discoveredDevices.removeAll()
            if !self.connectionState.isConnected {
                self.connectionState = .scanning
            }
        }

        let systemConnected = centralManager.retrieveConnectedPeripherals(withServices: [Self.heartRateServiceUUID])
        for peripheral in systemConnected {
            registerDiscovered(peripheral: peripheral, rssi: -50, advertisesHR: true, includeAll: includeAll)
        }

        let services: [CBUUID]? = includeAll ? nil : [Self.heartRateServiceUUID]
        centralManager.scanForPeripherals(
            withServices: services,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        scanTimeoutWorkItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            self?.stopScanningOnBLEQueue()
        }
        scanTimeoutWorkItem = timeout
        bleQueue.asyncAfter(deadline: .now() + Self.scanTimeoutSeconds, execute: timeout)
    }

    private func stopScanningOnBLEQueue() {
        scanTimeoutWorkItem?.cancel()
        scanTimeoutWorkItem = nil
        guard isScanning else { return }

        isScanning = false
        if centralManager.state == .poweredOn {
            centralManager.stopScan()
        }
        DispatchQueue.main.async {
            if case .scanning = self.connectionState {
                self.connectionState = .disconnected
            }
        }
    }

    private func beginManualConnection(to peripheral: CBPeripheral, displayName: String) {
        shouldAutoReconnect = true
        stopScanningOnBLEQueue()

        if let existing = connectedPeripheral, existing.identifier != peripheral.identifier {
            centralManager.cancelPeripheralConnection(existing)
        }

        connectedPeripheral = peripheral
        peripheral.delegate = self

        startSessionTimer()
        scheduleConnectTimeout(for: peripheral)

        DispatchQueue.main.async {
            // Clear stale session chart data if the previous reading was more than 5 minutes ago
            if let lastTimestamp = self.history.samples.last?.timestamp,
               Date().timeIntervalSince(lastTimestamp) > 300 {
                self.clearHistory()
            }
            self.connectionState = .connecting(displayName)
        }
        centralManager.connect(peripheral, options: nil)
    }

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

    private func scheduleConnectTimeout(for peripheral: CBPeripheral) {
        connectTimeoutWorkItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.connectedPeripheral?.identifier == peripheral.identifier,
               peripheral.state != .connected {
                self.disconnectOnBLEQueue()
            }
        }
        connectTimeoutWorkItem = timeout
        bleQueue.asyncAfter(deadline: .now() + Self.connectTimeoutSeconds, execute: timeout)
    }

    private func disconnectOnBLEQueue() {
        shouldAutoReconnect = false
        sessionDeadline = nil

        sessionTimeoutWorkItem?.cancel()
        sessionTimeoutWorkItem = nil
        connectTimeoutWorkItem?.cancel()
        connectTimeoutWorkItem = nil
        stopScanningOnBLEQueue()

        if let peripheral = connectedPeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        connectedPeripheral = nil

        let isPoweredOn = centralManager.state == .poweredOn
        DispatchQueue.main.async {
            self.liveDisplay.update(bpm: nil, zone: nil)
            self.sensorContactDetected = nil
            self.sessionEndDate = nil
            if isPoweredOn {
                self.connectionState = .disconnected
            }
        }
    }

    private func registerDiscovered(peripheral: CBPeripheral, rssi: Int, advertisesHR: Bool, includeAll: Bool) {
        let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if includeAll && !advertisesHR && name.isEmpty { return }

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
    private func recordBPMOnMain(_ bpm: Int, contactDetected: Bool?) {
        guard (1..<250).contains(bpm) else { return }

        if let contact = contactDetected, sensorContactDetected != contact {
            sensorContactDetected = contact
        }

        liveDisplay.update(bpm: bpm, zone: HeartRateZone.forBPM(bpm, maxHR: maxHR))

        history.append(bpm: bpm)
        if minBPM != history.minBPM { minBPM = history.minBPM }
        if maxBPM != history.maxBPM { maxBPM = history.maxBPM }
        if avgBPM != history.avgBPM { avgBPM = history.avgBPM }

        if isPopoverOpen {
            samples = history.samples
        }
    }

    private func updateStateForCentral(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            // Stay idle until the user explicitly clicks Connect or Scan
            DispatchQueue.main.async {
                if !self.connectionState.isConnected {
                    self.connectionState = .disconnected
                }
            }
        case .poweredOff:
            disconnectOnBLEQueue()
            DispatchQueue.main.async {
                self.connectionState = .bluetoothOff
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
        let flags = data[data.startIndex]

        let is16Bit = (flags & 0x01) != 0
        let contactDetected: Bool? = switch (flags >> 1) & 0x03 {
        case 2: false
        case 3: true
        default: nil
        }

        let bpm: Int
        if is16Bit {
            guard data.count >= 3 else { return nil }
            let lo = UInt16(data[data.startIndex + 1])
            let hi = UInt16(data[data.startIndex + 2])
            bpm = Int(lo | (hi << 8))
        } else {
            bpm = Int(data[data.startIndex + 1])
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
        registerDiscovered(peripheral: peripheral, rssi: rssiVal, advertisesHR: advertisesHR, includeAll: includeAllBLEDevices)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == connectedPeripheral?.identifier else {
            central.cancelPeripheralConnection(peripheral)
            return
        }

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
        peripheral.discoverServices([Self.heartRateServiceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }
        disconnectOnBLEQueue()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == connectedPeripheral?.identifier else { return }

        let withinSession = sessionDeadline.map { Date() < $0 } ?? false
        if shouldAutoReconnect && withinSession && central.state == .poweredOn {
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
        for service in services where service.uuid == Self.heartRateServiceUUID {
            peripheral.discoverCharacteristics([Self.heartRateMeasurementUUID], for: service)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard let characteristics = service.characteristics else { return }
        for characteristic in characteristics where characteristic.uuid == Self.heartRateMeasurementUUID {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic.uuid == Self.heartRateMeasurementUUID,
              let data = characteristic.value,
              let parsed = Self.parseHeartRateMeasurement(data) else { return }

        DispatchQueue.main.async {
            self.recordBPMOnMain(parsed.bpm, contactDetected: parsed.contactDetected)
        }
    }
}
