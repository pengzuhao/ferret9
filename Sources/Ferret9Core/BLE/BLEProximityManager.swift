import Foundation

private struct PersistedBLEProximityState: Codable {
    var config: BLEProximityConfig
    var devices: [BLEBoundDevice]
}

/// Thread-safe passive Bluetooth walk-away auto-lock state manager.
/// - Zero phone app, zero QR pairing, zero mobile approvals.
/// - Enabling, scanning, binding, and tightening thresholds require NO macOS admin auth.
/// - Disabling, loosening thresholds, unbinding while active, or emergency unlock require Admin auth.
public final class BLEProximityManager: @unchecked Sendable {
    private let lock = NSLock()
    private let stateURL: URL
    private var state: PersistedBLEProximityState
    private var discoveredCache: [String: (device: BLEObservedDevice, observedAt: Date)] = [:]
    private var manualOverrideAt: Date?
    private var lastSavedAt: Date?

    private var bluetoothStateProvider: (@Sendable () -> String)?
    private var scanningStateProvider: (@Sendable () -> Bool)?
    private var onConfigChanged: (@Sendable (BLEProximityConfig) -> Void)?

    public init(root: URL = Ferret9Paths.userRoot) {
        self.stateURL = root.appendingPathComponent("ble-proximity.json")
        if let data = try? Data(contentsOf: stateURL),
           let loaded = try? JSONDecoder().decode(PersistedBLEProximityState.self, from: data) {
            self.state = loaded
        } else {
            self.state = PersistedBLEProximityState(config: BLEProximityConfig(), devices: [])
        }
    }

    public func setBluetoothStateProvider(_ provider: (@Sendable () -> String)?) {
        lock.lock()
        bluetoothStateProvider = provider
        lock.unlock()
    }

    public func setScanningStateProvider(_ provider: (@Sendable () -> Bool)?) {
        lock.lock()
        scanningStateProvider = provider
        lock.unlock()
    }

    public func setOnConfigChanged(_ handler: (@Sendable (BLEProximityConfig) -> Void)?) {
        lock.lock()
        onConfigChanged = handler
        lock.unlock()
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.config.enabled
    }

    public func hasBoundPeripheral(uuid: String) -> Bool {
        let lower = uuid.lowercased()
        lock.lock()
        defer { lock.unlock() }
        return state.devices.contains { $0.peripheralUUID?.lowercased() == lower }
    }

    public func boundClassicAddresses() -> [(id: String, name: String, address: String)] {
        lock.lock()
        defer { lock.unlock() }
        return state.devices.compactMap { dev in
            guard let addr = dev.address, !addr.isEmpty else { return nil }
            return (dev.id, dev.name, addr)
        }
    }

    /// Returns true when the requested configuration change disables auto-lock or weakens enforcement
    /// while auto-lock is currently enabled.
    public func requiresAdminAuth(
        forEnabled enabled: Bool?,
        lockTimeoutSeconds: Int?,
        rssiThreshold: Int?
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state.config.enabled else { return false }
        if enabled == false { return true }
        if let timeout = lockTimeoutSeconds, timeout > state.config.lockTimeoutSeconds {
            return true
        }
        if let rssi = rssiThreshold, rssi < state.config.rssiThreshold {
            return true
        }
        return false
    }

    public func requiresAdminAuthForUnbind(deviceId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state.devices.contains(where: { $0.id == deviceId }) else { return false }
        return state.config.enabled
    }

    public func status(now: Date = Date()) -> BLEProximityStatus {
        lock.lock()
        let btProvider = bluetoothStateProvider
        let scanProvider = scanningStateProvider
        let cfg = state.config
        let formatter = ISO8601DateFormatter()
        let devices: [BLEBoundDevice] = state.devices.map { dev in
            var copy = dev
            if let seenStr = dev.lastSeenAt, let seenDate = formatter.date(from: seenStr) {
                let inRange = now.timeIntervalSince(seenDate) <= Double(cfg.lockTimeoutSeconds)
                copy.reachable = inRange
                if !inRange {
                    copy.connected = false
                }
            } else {
                copy.reachable = false
                copy.connected = false
            }
            return copy
        }
        let lockInfo = computeLockLocked(now: now)
        pruneDiscoveredLocked(now: now)
        let boundIDs = Set(devices.map(\.id))
        let discovered = discoveredCache.values
            .map { entry -> BLEObservedDevice in
                var item = entry.device
                if let matched = devices.first(where: { $0.id == item.id || Self.matches(bound: $0, observed: item) }) {
                    item.bound = true
                    item.reachable = matched.reachable
                    item.connected = matched.connected
                    if let r = matched.lastRSSI { item.rssi = r }
                } else {
                    item.bound = boundIDs.contains(item.id)
                    if now.timeIntervalSince(entry.observedAt) > Double(cfg.lockTimeoutSeconds) {
                        item.reachable = false
                    }
                }
                return item
            }
            .sorted { lhs, rhs in
                if lhs.bound != rhs.bound { return lhs.bound && !rhs.bound }
                let lRank = Self.sourceSortRank(lhs.source)
                let rRank = Self.sourceSortRank(rhs.source)
                if lRank != rRank { return lRank < rRank }
                let lOnline = lhs.connected || (lhs.reachable == true)
                let rOnline = rhs.connected || (rhs.reachable == true)
                if lOnline != rOnline { return lOnline && !rOnline }
                if (lhs.rssi ?? -999) != (rhs.rssi ?? -999) { return (lhs.rssi ?? -999) > (rhs.rssi ?? -999) }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        lock.unlock()

        let btState = btProvider?() ?? (cfg.enabled ? "unknown" : "disabled")
        let scanning = scanProvider?() ?? false
        return BLEProximityStatus(
            enabled: cfg.enabled,
            bluetoothState: btState,
            lockTimeoutSeconds: cfg.lockTimeoutSeconds,
            rssiThreshold: cfg.rssiThreshold,
            isLocked: lockInfo.locked,
            lockReason: lockInfo.reason,
            scanning: scanning,
            devices: devices,
            discoveredDevices: discovered
        )
    }

    @discardableResult
    public func configure(
        enabled: Bool? = nil,
        lockTimeoutSeconds: Int? = nil,
        rssiThreshold: Int? = nil,
        now: Date = Date()
    ) throws -> BLEProximityStatus {
        lock.lock()
        let wasEnabled = state.config.enabled
        if let timeout = lockTimeoutSeconds {
            guard timeout >= 15, timeout <= 3600 else {
                lock.unlock()
                throw Ferret9Error.invalid("蓝牙自动锁超时时间需在 15～3600 秒之间")
            }
            state.config.lockTimeoutSeconds = timeout
        }
        if let rssi = rssiThreshold {
            guard rssi >= -95, rssi <= -40 else {
                lock.unlock()
                throw Ferret9Error.invalid("RSSI 信号阈值需在 -95～-40 dBm 之间")
            }
            state.config.rssiThreshold = rssi
        }
        if let enabled {
            state.config.enabled = enabled
        }
        if !wasEnabled && state.config.enabled {
            let stamp = Fingerprint.stamp(now)
            for idx in state.devices.indices {
                if state.devices[idx].lastSeenAt == nil {
                    state.devices[idx].lastSeenAt = stamp
                }
            }
            manualOverrideAt = nil
        }
        if !state.config.enabled {
            manualOverrideAt = nil
        }
        try saveStateLocked(now: now)
        let newCfg = state.config
        let handler = onConfigChanged
        lock.unlock()

        handler?(newCfg)
        return status(now: now)
    }

    @discardableResult
    public func bindDevice(_ device: BLEObservedDevice, now: Date = Date()) throws -> BLEProximityStatus {
        let trimmedName = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !device.id.isEmpty, !trimmedName.isEmpty else {
            throw Ferret9Error.invalid("蓝牙设备标识或名称不能为空")
        }
        let stamp = Fingerprint.stamp(now)

        lock.lock()
        if let idx = state.devices.firstIndex(where: { $0.id == device.id || Self.matches(bound: $0, observed: device) }) {
            state.devices[idx].name = trimmedName
            state.devices[idx].source = device.source
            if let addr = device.address, !addr.isEmpty { state.devices[idx].address = addr }
            if let uuid = device.peripheralUUID, !uuid.isEmpty { state.devices[idx].peripheralUUID = uuid }
            if let rssi = device.rssi { state.devices[idx].lastRSSI = rssi }
            state.devices[idx].connected = device.connected
            state.devices[idx].reachable = device.reachable ?? device.connected
            state.devices[idx].lastSeenAt = stamp
        } else {
            state.devices.append(BLEBoundDevice(
                id: device.id,
                name: trimmedName,
                source: device.source,
                address: device.address,
                peripheralUUID: device.peripheralUUID,
                addedAt: stamp,
                lastSeenAt: stamp,
                lastRSSI: device.rssi,
                connected: device.connected,
                reachable: device.reachable ?? device.connected
            ))
        }
        if var cached = discoveredCache[device.id] {
            cached.device.bound = true
            discoveredCache[device.id] = cached
        }
        try saveStateLocked(now: now)
        let cfg = state.config
        let handler = onConfigChanged
        lock.unlock()

        handler?(cfg)
        return status(now: now)
    }

    @discardableResult
    public func unbindDevice(deviceId: String, now: Date = Date()) throws -> BLEProximityStatus {
        lock.lock()
        let before = state.devices.count
        state.devices.removeAll { $0.id == deviceId }
        guard state.devices.count != before else {
            lock.unlock()
            throw Ferret9Error.notFound("已绑定蓝牙设备 \(deviceId)")
        }
        if state.devices.isEmpty {
            manualOverrideAt = nil
        }
        try saveStateLocked(now: now)
        let cfg = state.config
        let handler = onConfigChanged
        lock.unlock()

        handler?(cfg)
        return status(now: now)
    }

    @discardableResult
    public func manualUnlock(now: Date = Date()) -> BLEProximityStatus {
        lock.lock()
        manualOverrideAt = now
        lock.unlock()
        return status(now: now)
    }

    /// Merges passive scan sightings into `discoveredCache` and updates proximity timestamps for bound devices.
    public func recordScanSightings(_ sightings: [BLEObservedDevice], now: Date = Date()) {
        guard !sightings.isEmpty else { return }
        let stamp = Fingerprint.stamp(now)

        lock.lock()
        pruneDiscoveredLocked(now: now)
        var changedBound = false

        for obs in sightings {
            var item = obs
            item.lastSeenAt = stamp
            item.bound = state.devices.contains(where: { $0.id == item.id || Self.matches(bound: $0, observed: item) })
            discoveredCache[item.id] = (item, now)

            for idx in state.devices.indices where Self.matches(bound: state.devices[idx], observed: item) {
                state.devices[idx].connected = item.connected
                if let reachable = item.reachable {
                    state.devices[idx].reachable = reachable
                } else if item.connected {
                    state.devices[idx].reachable = true
                }
                if let rssi = item.rssi, rssi != 127 {
                    state.devices[idx].lastRSSI = rssi
                }
                if !item.name.isEmpty {
                    state.devices[idx].name = item.name
                }
                let isClassic = (item.source == .pairedClassic || item.source == .classicBluetooth)
                let hasValidRSSI = (item.rssi != nil && item.rssi != 127)
                let inRangeByRSSI = (hasValidRSSI && item.rssi! >= state.config.rssiThreshold)
                let inRangeByClassicConnection = (isClassic && item.connected && !hasValidRSSI)
                let inRangeByBasebandPing = (isClassic && item.reachable == true && (!hasValidRSSI || item.rssi! >= state.config.rssiThreshold))
                if inRangeByRSSI || inRangeByClassicConnection || inRangeByBasebandPing {
                    state.devices[idx].lastSeenAt = stamp
                    changedBound = true
                }
            }
        }

        if changedBound, lastSavedAt == nil || now.timeIntervalSince(lastSavedAt!) >= 10 {
            try? saveStateLocked(now: now)
        }
        lock.unlock()
    }

    public func isProximityLocked(now: Date = Date()) -> (locked: Bool, reason: String?) {
        lock.lock()
        defer { lock.unlock() }
        return computeLockLocked(now: now)
    }

    private func computeLockLocked(now: Date) -> (locked: Bool, reason: String?) {
        guard state.config.enabled, !state.devices.isEmpty else {
            return (false, nil)
        }

        let graceSeconds = max(Double(state.config.lockTimeoutSeconds), 300.0)
        if let override = manualOverrideAt, now.timeIntervalSince(override) <= graceSeconds {
            return (false, nil)
        }

        let formatter = ISO8601DateFormatter()
        let newestSeen: Date? = state.devices
            .compactMap { $0.lastSeenAt.flatMap { formatter.date(from: $0) } }
            .max()

        guard let newestSeen else {
            return (true, "未检测到已绑定蓝牙设备在近场范围（\(state.config.rssiThreshold) dBm），请将设备靠近 Mac 或在 Ferret9.app 通过管理员权限临时解锁")
        }

        let elapsed = now.timeIntervalSince(newestSeen)
        if elapsed > Double(state.config.lockTimeoutSeconds) {
            return (true, "已绑定蓝牙设备离开近场超过 \(state.config.lockTimeoutSeconds)s（阈值 \(state.config.rssiThreshold) dBm），凭据执行已自动锁定")
        }
        return (false, nil)
    }

    private func pruneDiscoveredLocked(now: Date) {
        discoveredCache = discoveredCache.filter { _, value in
            switch value.device.source {
            case .pairedClassic, .classicBluetooth:
                return now.timeIntervalSince(value.observedAt) <= 180
            case .bleAdvertisement:
                return now.timeIntervalSince(value.observedAt) <= 30
            }
        }
    }

    private static func sourceSortRank(_ source: BLEDeviceSource) -> Int {
        switch source {
        case .classicBluetooth: return 0
        case .pairedClassic: return 1
        case .bleAdvertisement: return 2
        }
    }

    private static func matches(bound: BLEBoundDevice, observed: BLEObservedDevice) -> Bool {
        if bound.id == observed.id { return true }
        if let bUUID = bound.peripheralUUID?.lowercased(),
           let oUUID = observed.peripheralUUID?.lowercased(),
           !bUUID.isEmpty, bUUID == oUUID {
            return true
        }
        if let bAddr = bound.address?.lowercased(),
           let oAddr = observed.address?.lowercased(),
           !bAddr.isEmpty, bAddr == oAddr {
            return true
        }
        let bClassic = (bound.source == .pairedClassic || bound.source == .classicBluetooth)
        let oClassic = (observed.source == .pairedClassic || observed.source == .classicBluetooth)
        if bClassic && oClassic &&
           !bound.name.isEmpty && bound.name.caseInsensitiveCompare(observed.name) == .orderedSame {
            return true
        }
        return false
    }

    private func saveStateLocked(now: Date) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(state)
        try SecureFile.writePrivateAtomic(data, to: stateURL)
        lastSavedAt = now
    }
}
