import Foundation

public enum BLEDeviceSource: String, Codable, Sendable {
    case pairedClassic = "paired"
    case classicBluetooth = "classic"
    case bleAdvertisement = "ble"
}

public struct BLEObservedDevice: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var source: BLEDeviceSource
    public var address: String?
    public var peripheralUUID: String?
    public var rssi: Int?
    public var connected: Bool
    public var reachable: Bool?
    public var lastSeenAt: String
    public var bound: Bool

    public init(
        id: String,
        name: String,
        source: BLEDeviceSource,
        address: String? = nil,
        peripheralUUID: String? = nil,
        rssi: Int? = nil,
        connected: Bool = false,
        reachable: Bool? = nil,
        lastSeenAt: String,
        bound: Bool = false
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.address = address
        self.peripheralUUID = peripheralUUID
        self.rssi = rssi
        self.connected = connected
        self.reachable = reachable
        self.lastSeenAt = lastSeenAt
        self.bound = bound
    }
}

public struct BLEBoundDevice: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var source: BLEDeviceSource
    public var address: String?
    public var peripheralUUID: String?
    public var addedAt: String
    public var lastSeenAt: String?
    public var lastRSSI: Int?
    public var connected: Bool
    public var reachable: Bool?

    public init(
        id: String,
        name: String,
        source: BLEDeviceSource,
        address: String? = nil,
        peripheralUUID: String? = nil,
        addedAt: String,
        lastSeenAt: String? = nil,
        lastRSSI: Int? = nil,
        connected: Bool = false,
        reachable: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.address = address
        self.peripheralUUID = peripheralUUID
        self.addedAt = addedAt
        self.lastSeenAt = lastSeenAt
        self.lastRSSI = lastRSSI
        self.connected = connected
        self.reachable = reachable
    }
}

public struct BLEProximityConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var lockTimeoutSeconds: Int
    public var rssiThreshold: Int

    public init(enabled: Bool = false, lockTimeoutSeconds: Int = 45, rssiThreshold: Int = -75) {
        self.enabled = enabled
        self.lockTimeoutSeconds = lockTimeoutSeconds
        self.rssiThreshold = rssiThreshold
    }
}

public struct BLEProximityStatus: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var bluetoothState: String
    public var lockTimeoutSeconds: Int
    public var rssiThreshold: Int
    public var isLocked: Bool
    public var lockReason: String?
    public var scanning: Bool
    public var devices: [BLEBoundDevice]
    public var discoveredDevices: [BLEObservedDevice]

    public init(
        enabled: Bool,
        bluetoothState: String,
        lockTimeoutSeconds: Int,
        rssiThreshold: Int,
        isLocked: Bool,
        lockReason: String? = nil,
        scanning: Bool = false,
        devices: [BLEBoundDevice] = [],
        discoveredDevices: [BLEObservedDevice] = []
    ) {
        self.enabled = enabled
        self.bluetoothState = bluetoothState
        self.lockTimeoutSeconds = lockTimeoutSeconds
        self.rssiThreshold = rssiThreshold
        self.isLocked = isLocked
        self.lockReason = lockReason
        self.scanning = scanning
        self.devices = devices
        self.discoveredDevices = discoveredDevices
    }
}
