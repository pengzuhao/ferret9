import CoreBluetooth
import Foundation
import IOBluetooth

/// Lazy Mac-side passive Bluetooth scanner combining:
/// 1. macOS system-paired devices (`IOBluetoothDevice.pairedDevices()`, zero phone app needed)
/// 2. Classic Bluetooth BR/EDR inquiry (`IOBluetoothDeviceInquiry`) so nearby unpaired Android/iPhone devices appear
/// 3. Silent HCI baseband ping (`IOBluetoothDevice.remoteNameRequest`) for bound Classic devices while locked/disconnected
/// 4. Passive BLE advertisement RSSI scanning (`CBCentralManager`)
///
/// Never initializes `CBCentralManager` or the IOBluetooth RunLoop unless auto-lock is enabled
/// or an explicit discovery scan is triggered, keeping headless CI tests completely untouched.
public final class BLEProximityScanner: NSObject, CBCentralManagerDelegate, IOBluetoothDeviceInquiryDelegate, @unchecked Sendable {
    private let manager: BLEProximityManager
    private let queue = DispatchQueue(label: "com.ferret9.ble-proximity-scanner")
    private let classicProbeQueue = DispatchQueue(label: "com.ferret9.classic-acl-probe")
    private let lock = NSLock()

    private var central: CBCentralManager?
    private var cachedBTState: String = "disabled"
    private var isScanningBLE: Bool = false
    private var discoveryUntil: Date?
    private var pollTimer: DispatchSourceTimer?
    private var pollTickCount: Int = 0

    private var activeInquiry: IOBluetoothDeviceInquiry?
    private var pairedAddressesCache: Set<String> = []
    private var inFlightPings: [String: Date] = [:]

    public init(manager: BLEProximityManager) {
        self.manager = manager
        super.init()
        manager.setBluetoothStateProvider { [weak self] in
            self?.currentBluetoothStateDescription() ?? "disabled"
        }
        manager.setScanningStateProvider { [weak self] in
            self?.currentScanningState() ?? false
        }
        manager.setOnConfigChanged { [weak self] config in
            self?.handleConfigChange(config)
        }
    }

    public func start() {
        if manager.isEnabled {
            queue.async { [weak self] in
                guard let self else { return }
                self.pollPairedDevices()
                self.ensureActive()
                if self.manager.boundClassicAddresses().isEmpty {
                    self.startClassicInquiry(durationSeconds: 10)
                } else {
                    self.pingBoundClassicDevices()
                }
            }
        }
    }

    /// Triggers an on-demand discovery scan (default 15s) even while auto-lock is disabled:
    /// - Reads system-paired Bluetooth devices (`IOBluetoothDevice.pairedDevices()`)
    /// - Runs Classic Bluetooth BR/EDR inquiry (`IOBluetoothDeviceInquiry`) to find nearby Android/iPhone phones
    /// - Runs passive BLE advertisement scan (`CBCentralManager`)
    public func triggerDiscoveryScan(durationSeconds: Int = 15) {
        let duration = max(5, min(durationSeconds, 60))
        lock.lock()
        discoveryUntil = Date().addingTimeInterval(Double(duration))
        lock.unlock()

        queue.async { [weak self] in
            guard let self else { return }
            self.pollPairedDevices()
            self.ensureActive()
            self.startClassicInquiry(durationSeconds: min(duration, 15))
        }
    }

    public func currentBluetoothStateDescription() -> String {
        let enabled = manager.isEnabled
        lock.lock()
        let bt = cachedBTState
        let activeDiscovery = discoveryUntil.map { $0 > Date() } ?? false
        lock.unlock()
        if !enabled && !activeDiscovery {
            return "disabled"
        }
        return bt == "disabled" ? "initializing" : bt
    }

    public func currentScanningState() -> Bool {
        lock.lock()
        let activeDiscovery = discoveryUntil.map { $0 > Date() } ?? false
        let scanning = activeDiscovery || activeInquiry != nil
        lock.unlock()
        return scanning
    }

    private func handleConfigChange(_ config: BLEProximityConfig) {
        queue.async { [weak self] in
            guard let self else { return }
            if config.enabled {
                self.pollPairedDevices()
                self.ensureActive()
                self.pingBoundClassicDevices()
            } else {
                self.stopIfIdle()
            }
        }
    }

    private func ensureActive() {
        lock.lock()
        if central == nil {
            central = CBCentralManager(
                delegate: self,
                queue: queue,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
            cachedBTState = central.map { Self.stateName($0.state) } ?? "unknown"
        }
        let mgr = central
        if pollTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .seconds(5), repeating: .seconds(5))
            timer.setEventHandler { [weak self] in
                self?.onPollTick()
            }
            timer.resume()
            pollTimer = timer
        }
        lock.unlock()

        if let mgr, mgr.state == .poweredOn {
            startScanIfNeeded(central: mgr)
        }
    }

    private func runOnBluetoothRunLoop(_ block: @escaping @Sendable () -> Void) {
        // IOBluetoothDeviceInquiry & remoteNameRequest deliver callbacks onto RunLoop.main.
        DispatchQueue.main.async {
            block()
        }
    }

    private func startClassicInquiry(durationSeconds: Int) {
        let inquiryLen = UInt8(max(5, min(durationSeconds, 15)))
        runOnBluetoothRunLoop { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let existing = self.activeInquiry
            self.activeInquiry = nil
            self.lock.unlock()
            existing?.stop()

            guard let inquiry = IOBluetoothDeviceInquiry(delegate: self) else { return }
            inquiry.inquiryLength = inquiryLen
            inquiry.updateNewDeviceNames = true
            self.lock.lock()
            self.activeInquiry = inquiry
            self.lock.unlock()

            let status = inquiry.start()
            if status != kIOReturnSuccess {
                self.lock.lock()
                if self.activeInquiry === inquiry {
                    self.activeInquiry = nil
                }
                self.lock.unlock()
            }
        }
    }

    private func onPollTick() {
        let enabled = manager.isEnabled
        lock.lock()
        let activeDiscovery = discoveryUntil.map { $0 > Date() } ?? false
        if !activeDiscovery {
            discoveryUntil = nil
        }
        pollTickCount += 1
        let tick = pollTickCount
        let shouldRun = enabled || activeDiscovery
        lock.unlock()

        if shouldRun {
            pollPairedDevices()
            if enabled && tick % 3 == 0 {
                pingBoundClassicDevices()
            }
        } else {
            stopIfIdle()
        }
    }

    private func stopIfIdle() {
        let enabled = manager.isEnabled
        lock.lock()
        let activeDiscovery = discoveryUntil.map { $0 > Date() } ?? false
        guard !enabled && !activeDiscovery else {
            lock.unlock()
            return
        }
        let mgr = central
        let wasScanning = isScanningBLE
        isScanningBLE = false
        let timer = pollTimer
        pollTimer = nil
        let hasInquiry = (activeInquiry != nil)
        if central == nil {
            cachedBTState = "disabled"
        }
        lock.unlock()

        timer?.cancel()
        if wasScanning {
            mgr?.stopScan()
        }
        if hasInquiry {
            runOnBluetoothRunLoop { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let inq = self.activeInquiry
                self.activeInquiry = nil
                self.lock.unlock()
                inq?.stop()
            }
        }
    }

    private func startScanIfNeeded(central: CBCentralManager) {
        let enabled = manager.isEnabled
        lock.lock()
        let activeDiscovery = discoveryUntil.map { $0 > Date() } ?? false
        guard (enabled || activeDiscovery), !isScanningBLE else {
            lock.unlock()
            return
        }
        isScanningBLE = true
        lock.unlock()

        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    private func pollPairedDevices() {
        guard let rawList = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return
        }
        let nowStamp = Fingerprint.stamp()
        var pairedAddrs = Set<String>()
        var sightings: [BLEObservedDevice] = []
        for dev in rawList {
            let name = (dev.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let address = (dev.addressString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty || !address.isEmpty else { continue }
            if !address.isEmpty {
                pairedAddrs.insert(address.lowercased())
            }
            let connected = dev.isConnected()
            var rssi: Int?
            if connected {
                let raw = Int(dev.rawRSSI())
                if raw != 127 && raw < 0 {
                    rssi = raw
                }
            }
            let id = address.isEmpty
                ? "paired-name:\(name.lowercased())"
                : "paired:\(address.lowercased())"
            sightings.append(BLEObservedDevice(
                id: id,
                name: name.isEmpty ? address : name,
                source: .pairedClassic,
                address: address.isEmpty ? nil : address,
                peripheralUUID: nil,
                rssi: rssi,
                connected: connected,
                reachable: connected ? true : nil,
                lastSeenAt: nowStamp
            ))
        }
        lock.lock()
        pairedAddressesCache = pairedAddrs
        lock.unlock()
        manager.recordScanSightings(sightings)
    }

    /// Performs a zero-auth baseband ACL probe (`openConnection(..., authenticationRequired: false)`)
    /// on a dedicated background queue to measure real live RSSI for bound Classic/Paired phones
    /// even while locked & undiscoverable, then immediately closes the temporary ACL link.
    private func pingBoundClassicDevices() {
        let bound = manager.boundClassicAddresses()
        guard !bound.isEmpty else { return }

        let now = Date()
        lock.lock()
        inFlightPings = inFlightPings.filter { now.timeIntervalSince($0.value) < 30 }
        let btState = cachedBTState
        lock.unlock()

        guard btState == "poweredOn" || btState == "unknown" else { return }

        for entry in bound {
            let addrLower = entry.address.lowercased()
            lock.lock()
            if inFlightPings[addrLower] != nil {
                lock.unlock()
                continue
            }
            inFlightPings[addrLower] = now
            lock.unlock()

            let addr = entry.address
            classicProbeQueue.async { [weak self] in
                guard let self else { return }
                defer { self.clearInFlight(addrLower) }
                guard let dev = IOBluetoothDevice(addressString: addr) else { return }

                let wasConnected = dev.isConnected()
                if wasConnected {
                    let raw = Int(dev.rawRSSI())
                    let rssi: Int? = (raw != 127 && raw < 0) ? raw : nil
                    self.recordClassicDevice(dev, rssiOverride: rssi, reachable: true)
                    return
                }

                // Zero-auth baseband ACL probe: returns kIOReturnSuccess + live RSSI when phone is nearby,
                // returns timeout when out of range. Never prompts pairing or hijacks audio profiles.
                let rc = dev.openConnection(nil, withPageTimeout: 2500, authenticationRequired: false)
                if rc == kIOReturnSuccess || dev.isConnected() {
                    let raw = Int(dev.rawRSSI())
                    let rssi: Int? = (raw != 127 && raw < 0) ? raw : nil
                    self.recordClassicDevice(dev, rssiOverride: rssi, reachable: true)
                    _ = dev.closeConnection()
                } else {
                    self.recordClassicDevice(dev, rssiOverride: nil, reachable: false)
                }
            }
        }
    }

    private func clearInFlight(_ addrLower: String) {
        lock.lock()
        inFlightPings.removeValue(forKey: addrLower)
        lock.unlock()
    }

    private func recordClassicDevice(_ dev: IOBluetoothDevice, rssiOverride: Int? = nil, reachable: Bool?) {
        let address = (dev.addressString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (dev.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty || !name.isEmpty else { return }

        let lowerAddr = address.lowercased()
        lock.lock()
        let isPaired = !lowerAddr.isEmpty && pairedAddressesCache.contains(lowerAddr)
        lock.unlock()

        let raw = Int(dev.rawRSSI())
        let rssi: Int? = rssiOverride ?? ((raw != 127 && raw < 0) ? raw : nil)
        let source: BLEDeviceSource = isPaired ? .pairedClassic : .classicBluetooth
        let id: String
        if !lowerAddr.isEmpty {
            id = (isPaired ? "paired:" : "classic:") + lowerAddr
        } else {
            id = (isPaired ? "paired-name:" : "classic-name:") + name.lowercased()
        }

        let obs = BLEObservedDevice(
            id: id,
            name: name.isEmpty ? address : name,
            source: source,
            address: address.isEmpty ? nil : address,
            peripheralUUID: nil,
            rssi: rssi,
            connected: dev.isConnected(),
            reachable: reachable,
            lastSeenAt: Fingerprint.stamp()
        )
        manager.recordScanSightings([obs])
    }

    // MARK: - IOBluetoothDeviceInquiryDelegate

    public func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        guard let device else { return }
        recordClassicDevice(device, reachable: true)
    }

    public func deviceInquiryDeviceNameUpdated(
        _ sender: IOBluetoothDeviceInquiry!,
        device: IOBluetoothDevice!,
        devicesRemaining: UInt32
    ) {
        guard let device else { return }
        recordClassicDevice(device, reachable: true)
    }

    public func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        lock.lock()
        if activeInquiry === sender {
            activeInquiry = nil
        }
        lock.unlock()
    }

    // MARK: - CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let stateText = Self.stateName(central.state)
        lock.lock()
        cachedBTState = stateText
        lock.unlock()

        if central.state == .poweredOn {
            startScanIfNeeded(central: central)
            if manager.isEnabled {
                pingBoundClassicDevices()
            }
        } else {
            lock.lock()
            let wasScanning = isScanningBLE
            isScanningBLE = false
            lock.unlock()
            if wasScanning {
                central.stopScan()
            }
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiVal = RSSI.intValue
        guard rssiVal != 127 else { return }

        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let periName = (peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = !periName.isEmpty ? periName : advName
        let uuid = peripheral.identifier.uuidString.lowercased()

        // Keep named advertisements or already-bound peripheral UUIDs so the UI stays readable.
        let isBoundUUID = manager.hasBoundPeripheral(uuid: uuid)
        guard !displayName.isEmpty || isBoundUUID else { return }

        let obs = BLEObservedDevice(
            id: "ble:\(uuid)",
            name: displayName.isEmpty ? "BLE \(uuid.prefix(8))" : displayName,
            source: .bleAdvertisement,
            address: nil,
            peripheralUUID: uuid,
            rssi: rssiVal,
            connected: false,
            reachable: rssiVal >= -90,
            lastSeenAt: Fingerprint.stamp()
        )
        manager.recordScanSightings([obs])
    }

    private static func stateName(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "poweredOn"
        case .poweredOff: return "poweredOff"
        case .unauthorized: return "unauthorized"
        case .unsupported: return "unsupported"
        case .resetting: return "resetting"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }
}
