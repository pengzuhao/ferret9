import Darwin
import Ferret9Core
import Foundation
import Testing

@Suite("Zero-App Bluetooth Proximity Auto-Lock & Admin Auth Tests")
struct BLEProximityTests {
    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-ble-prox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var trustedAppPeer: PeerIdentity {
        PeerIdentity(uid: getuid(), gid: getgid(), pid: 1001, executablePath: "/Applications/Ferret9.app/Contents/MacOS/Ferret9")
    }

    private var cliPeer: PeerIdentity {
        PeerIdentity(uid: getuid(), gid: getgid(), pid: 2002, executablePath: "/usr/local/bin/ferret9")
    }

    @Test("Admin auth privilege is asymmetric: open to enable/tighten, strict admin check to disable/weaken/unbind/unlock")
    func asymmetricAdminPrivilegeRules() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let manager = BLEProximityManager(root: dir)
        #expect(!manager.isEnabled)
        #expect(!manager.isProximityLocked().locked)

        // Enabling or adjusting while disabled needs no admin privilege
        #expect(!manager.requiresAdminAuth(forEnabled: true, lockTimeoutSeconds: nil, rssiThreshold: nil))
        #expect(!manager.requiresAdminAuth(forEnabled: nil, lockTimeoutSeconds: 120, rssiThreshold: -85))

        let phone = BLEObservedDevice(
            id: "paired:aa-bb-cc-dd-ee-ff",
            name: "User iPhone",
            source: .pairedClassic,
            address: "aa-bb-cc-dd-ee-ff",
            rssi: -58,
            connected: true,
            lastSeenAt: Fingerprint.stamp()
        )
        _ = try manager.bindDevice(phone)
        #expect(!manager.requiresAdminAuthForUnbind(deviceId: phone.id))

        _ = try manager.configure(enabled: true, lockTimeoutSeconds: 45, rssiThreshold: -75)
        #expect(manager.isEnabled)

        // Tightening (shorter timeout, stricter RSSI) needs NO admin privilege
        #expect(!manager.requiresAdminAuth(forEnabled: nil, lockTimeoutSeconds: 30, rssiThreshold: nil))
        #expect(!manager.requiresAdminAuth(forEnabled: nil, lockTimeoutSeconds: nil, rssiThreshold: -65))

        // Disabling, lengthening timeout, raising sensitivity radius (lower dBm), or unbinding MUST require admin auth
        #expect(manager.requiresAdminAuth(forEnabled: false, lockTimeoutSeconds: nil, rssiThreshold: nil))
        #expect(manager.requiresAdminAuth(forEnabled: nil, lockTimeoutSeconds: 60, rssiThreshold: nil))
        #expect(manager.requiresAdminAuth(forEnabled: nil, lockTimeoutSeconds: nil, rssiThreshold: -85))
        #expect(manager.requiresAdminAuthForUnbind(deviceId: phone.id))
    }

    @Test("Proximity sightings track RSSI threshold, walk-away timeout lock, auto-recover on return, and admin manual unlock")
    func proximityTrackingAndAutoLockLifecycle() throws {
        let disabledDir = tempDir()
        defer { try? FileManager.default.removeItem(at: disabledDir) }
        let disabledMgr = BLEProximityManager(root: disabledDir)
        let scanner = BLEProximityScanner(manager: disabledMgr)
        _ = scanner
        #expect(disabledMgr.status(now: Date()).bluetoothState == "disabled")

        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = BLEProximityManager(root: dir)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let dev = BLEObservedDevice(
            id: "ble:11111111-2222-3333-4444-555555555555",
            name: "iPhone 17 Pro",
            source: .bleAdvertisement,
            peripheralUUID: "11111111-2222-3333-4444-555555555555",
            rssi: -60,
            connected: false,
            lastSeenAt: Fingerprint.stamp(t0)
        )
        _ = try manager.bindDevice(dev, now: t0)
        _ = try manager.configure(enabled: true, lockTimeoutSeconds: 30, rssiThreshold: -75, now: t0)
        #expect(!manager.isProximityLocked(now: t0).locked)

        // Weak RSSI (-88 < -75) must NOT refresh lastSeenAt
        var weakObs = dev
        weakObs.rssi = -88
        manager.recordScanSightings([weakObs], now: t0.addingTimeInterval(25))
        #expect(!manager.isProximityLocked(now: t0.addingTimeInterval(25)).locked)
        #expect(manager.isProximityLocked(now: t0.addingTimeInterval(35)).locked)

        // Connected classic paired device with nil RSSI refreshes proximity
        let paired = BLEObservedDevice(
            id: "paired:11-22-33-44-55-66",
            name: "Work Phone",
            source: .pairedClassic,
            address: "11-22-33-44-55-66",
            rssi: nil,
            connected: true,
            lastSeenAt: Fingerprint.stamp(t0.addingTimeInterval(40))
        )
        _ = try manager.bindDevice(paired, now: t0.addingTimeInterval(40))
        #expect(!manager.isProximityLocked(now: t0.addingTimeInterval(40)).locked)

        // Disconnecting and losing BLE signal triggers lock again after timeout
        var disconnectedPaired = paired
        disconnectedPaired.connected = false
        manager.recordScanSightings([disconnectedPaired], now: t0.addingTimeInterval(60))
        #expect(manager.isProximityLocked(now: t0.addingTimeInterval(80)).locked)

        // Strong BLE sighting automatically unlocks without needing manual override
        var nearBLE = dev
        nearBLE.rssi = -62
        manager.recordScanSightings([nearBLE], now: t0.addingTimeInterval(82))
        #expect(!manager.isProximityLocked(now: t0.addingTimeInterval(85)).locked)

        // Lock again at +120s, then manual unlock grants >= 300s grace period
        #expect(manager.isProximityLocked(now: t0.addingTimeInterval(120)).locked)
        _ = manager.manualUnlock(now: t0.addingTimeInterval(120))
        #expect(!manager.isProximityLocked(now: t0.addingTimeInterval(350)).locked)
        #expect(manager.isProximityLocked(now: t0.addingTimeInterval(430)).locked)

        // Classic Bluetooth (unpaired Android phone) baseband reachable ping lifecycle
        let classicDir = tempDir()
        defer { try? FileManager.default.removeItem(at: classicDir) }
        let classicMgr = BLEProximityManager(root: classicDir)
        let androidPhone = BLEObservedDevice(
            id: "classic:aa-22-33-44-55-66",
            name: "iQOO Neo10 Pro",
            source: .classicBluetooth,
            address: "aa-22-33-44-55-66",
            rssi: nil,
            connected: false,
            reachable: true,
            lastSeenAt: Fingerprint.stamp(t0)
        )
        _ = try classicMgr.bindDevice(androidPhone, now: t0)
        _ = try classicMgr.configure(enabled: true, lockTimeoutSeconds: 30, rssiThreshold: -75, now: t0)
        #expect(classicMgr.boundClassicAddresses().count == 1)

        // Baseband ping failure (reachable = false) must NOT refresh lastSeenAt
        var awayPhone = androidPhone
        awayPhone.reachable = false
        classicMgr.recordScanSightings([awayPhone], now: t0.addingTimeInterval(25))
        #expect(classicMgr.isProximityLocked(now: t0.addingTimeInterval(35)).locked)

        // Baseband ping success (reachable = true) automatically recovers without pairing or ACL connection
        var backPhone = androidPhone
        backPhone.reachable = true
        classicMgr.recordScanSightings([backPhone], now: t0.addingTimeInterval(40))
        #expect(!classicMgr.isProximityLocked(now: t0.addingTimeInterval(45)).locked)
    }

    @Test("BrokerRouter enforces macOS admin authorization token verification and blocks exec when locked")
    func brokerRouterAdminAuthAndExecLock() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = EncryptedVault(fileURL: dir.appendingPathComponent("vault.f9v"), keyProvider: InMemoryKeyProvider())
        let audit = AuditStore(directory: dir.appendingPathComponent("audit", isDirectory: true))
        let ble = BLEProximityManager(root: dir)
        let router = BrokerRouter(
            vault: vault,
            audit: audit,
            peerTrust: .custom { peer in
                peer?.isTrustedGUIApp(daemonTeamID: nil, verifyFileOnDisk: false) ?? false
            },
            bleManager: ble,
            adminAuthorizer: { token in
                guard token == "valid-admin-token" else {
                    throw Ferret9Error.refused("测试拦截：需要管理员权限")
                }
            }
        )

        // Empty token fails AdminAuthorization.verifyExternalForm sanity check as well
        #expect(throws: Ferret9Error.self) {
            try AdminAuthorization.verifyExternalForm(base64: nil)
        }
        #expect(throws: Ferret9Error.self) {
            try AdminAuthorization.verifyExternalForm(base64: Data(repeating: 0, count: 4).base64EncodedString())
        }

        // Seed a dummy credential so handleExec reaches the proximity lock gate after CLI/GUI setup
        let credYaml = "accounts:\n  - name: lab\n    api-token: dummy-token-0001\n"
        let added = router.handleUnary(.addInline(
            name: "config-lab",
            label: "config.yaml",
            contentBase64: Data(credYaml.utf8).base64EncodedString(),
            origin: nil,
            overrideName: nil,
            overrideKind: nil,
            overrideDetail: nil,
            approval: .never,
            tags: nil
        ), peer: trustedAppPeer)
        #expect(added.ok)

        // CLI cannot touch BLE config
        let cliAttempt = router.handleUnary(.bleConfigure(enabled: true, lockTimeoutSeconds: nil, rssiThreshold: nil, adminAuthExternalFormBase64: nil), peer: cliPeer)
        #expect(!cliAttempt.ok)

        // Trusted GUI can bind & enable WITHOUT admin token
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let obs = BLEObservedDevice(
            id: "paired:aa-11-22-33-44-55",
            name: "Admin iPhone",
            source: .pairedClassic,
            address: "aa-11-22-33-44-55",
            rssi: -90,
            connected: false,
            lastSeenAt: Fingerprint.stamp(t0)
        )
        #expect(router.handleUnary(.bleBindDevice(device: obs), peer: trustedAppPeer).ok)
        let enabledRes = router.handleUnary(
            .bleConfigure(enabled: true, lockTimeoutSeconds: 30, rssiThreshold: -75, adminAuthExternalFormBase64: nil),
            peer: trustedAppPeer
        )
        #expect(enabledRes.ok)

        // Disabling or loosening without valid admin token MUST fail
        let disableWithoutAdmin = router.handleUnary(
            .bleConfigure(enabled: false, lockTimeoutSeconds: nil, rssiThreshold: nil, adminAuthExternalFormBase64: nil),
            peer: trustedAppPeer
        )
        #expect(!disableWithoutAdmin.ok)

        let loosenTimeoutWithoutAdmin = router.handleUnary(
            .bleConfigure(enabled: nil, lockTimeoutSeconds: 120, rssiThreshold: nil, adminAuthExternalFormBase64: "wrong"),
            peer: trustedAppPeer
        )
        #expect(!loosenTimeoutWithoutAdmin.ok)

        let unbindWithoutAdmin = router.handleUnary(
            .bleUnbindDevice(deviceId: obs.id, adminAuthExternalFormBase64: nil),
            peer: trustedAppPeer
        )
        #expect(!unbindWithoutAdmin.ok)

        let unlockWithoutAdmin = router.handleUnary(
            .bleManualUnlock(adminAuthExternalFormBase64: nil),
            peer: trustedAppPeer
        )
        #expect(!unlockWithoutAdmin.ok)

        // Force expiration past 30s and confirm exec blocks with ble-locked audit log
        try ble.bindDevice(obs, now: Date().addingTimeInterval(-120))
        #expect(ble.isProximityLocked().locked)

        final class FrameCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var storage: [StreamFrame] = []
            func append(_ frame: StreamFrame) {
                lock.lock()
                storage.append(frame)
                lock.unlock()
            }
            var frames: [StreamFrame] {
                lock.lock()
                defer { lock.unlock() }
                return storage
            }
        }
        let collector = FrameCollector()
        router.dispatch(.exec(ExecRequest(name: "config-lab", command: ["echo", "hi"])), peer: cliPeer) { frame in
            collector.append(frame)
        }
        let exitedBlocked = collector.frames.contains { frame in
            if case .exit(_, let blocked, _) = frame { return blocked }
            return false
        }
        #expect(exitedBlocked)
        #expect(audit.query(limit: 10).contains { $0.action == "ble-locked" })

        // Valid admin token unlocks, unbinds, and disables cleanly
        #expect(router.handleUnary(.bleManualUnlock(adminAuthExternalFormBase64: "valid-admin-token"), peer: trustedAppPeer).ok)
        #expect(!ble.isProximityLocked().locked)
        #expect(router.handleUnary(.bleUnbindDevice(deviceId: obs.id, adminAuthExternalFormBase64: "valid-admin-token"), peer: trustedAppPeer).ok)
        #expect(router.handleUnary(.bleConfigure(enabled: false, lockTimeoutSeconds: nil, rssiThreshold: nil, adminAuthExternalFormBase64: "valid-admin-token"), peer: trustedAppPeer).ok)
        #expect(!ble.isEnabled)
    }
}
