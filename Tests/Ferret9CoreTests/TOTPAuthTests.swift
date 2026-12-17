import Darwin
import Ferret9Core
import Foundation
import Testing

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) { self.current = date }
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(by seconds: TimeInterval) { lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock() }
    func set(_ date: Date) { lock.lock(); current = date; lock.unlock() }
}

private final class MutableBootSession: @unchecked Sendable {
    private let lock = NSLock()
    private var uuid: String
    init(_ uuid: String) { self.uuid = uuid }
    func current() -> String { lock.lock(); defer { lock.unlock() }; return uuid }
    func reboot(to next: String) { lock.lock(); uuid = next; lock.unlock() }
}

@Suite("TOTP 2FA, Boot-Session Lease & Global Lock Tests")
struct TOTPAuthTests {
    @Test("RFC 6238 SHA-1 test vectors and Base32 round-trip")
    func rfc6238VectorsAndBase32() {
        let secret = Data("12345678901234567890".utf8)
        let encoded = TOTPCrypto.encodeBase32(secret)
        #expect(encoded == "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        #expect(TOTPCrypto.decodeBase32(encoded) == secret)

        // Official RFC 6238 Appendix B SHA-1 test vectors (6-digit truncation of 8-digit vectors: 94287082 -> 287082, 07081804 -> 081804)
        #expect(TOTPCrypto.generateCode(secret: secret, at: Date(timeIntervalSince1970: 59), period: 30, digits: 6) == "287082")
        #expect(TOTPCrypto.generateCode(secret: secret, at: Date(timeIntervalSince1970: 1_111_111_109), period: 30, digits: 6) == "081804")
        #expect(TOTPCrypto.verifyCode("287082", secret: secret, at: Date(timeIntervalSince1970: 59)) != nil)
        #expect(TOTPCrypto.verifyCode("000000", secret: secret, at: Date(timeIntervalSince1970: 59)) == nil)
    }

    @Test("Boot-session lease survives logout/restart, locks on reboot/expiry/rollback, and encrypts state at rest")
    func bootSessionLeaseLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-totp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let key = InMemoryKeyProvider()
        let clock = MutableClock(Date(timeIntervalSince1970: 1_800_000_000))
        let boot = MutableBootSession("BOOT-SESSION-AAA-1111")

        let mgr = TOTPManager(root: dir, keyProvider: key, bootSessionProvider: { boot.current() }, clockProvider: { clock.now() })
        #expect(!mgr.isEnabled)
        #expect(!mgr.isLocked())

        // 1. Begin setup does NOT lock yet
        let setup = try mgr.beginSetup(account: "dev@mac", leaseDurationSeconds: nil)
        #expect(setup.leaseDurationSeconds == 7 * 86_400)
        #expect(setup.recoveryCodes.count == 8)
        #expect(setup.otpauthURI.hasPrefix("otpauth://totp/Ferret9:"))
        #expect(!mgr.isEnabled)

        // Wrong code fails confirmation
        #expect(throws: Ferret9Error.self) {
            _ = try mgr.confirmSetup(code: "000000")
        }

        // Valid code enables 2FA and grants immediate 7-day lease
        let secretData = try #require(TOTPCrypto.decodeBase32(setup.secretBase32))
        let code1 = TOTPCrypto.generateCode(secret: secretData, at: clock.now())
        let enabledStatus = try mgr.confirmSetup(code: code1)
        #expect(enabledStatus.enabled)
        #expect(!enabledStatus.locked)
        #expect(enabledStatus.leaseDurationSeconds == 7 * 86_400)
        #expect(enabledStatus.recoveryCodesRemaining == 8)

        // Verify persisted file is AES-256-GCM encrypted (no plaintext secret or recovery code on disk)
        let onDisk = try Data(contentsOf: dir.appendingPathComponent("totp-auth.f9t"))
        #expect(onDisk.prefix(4) == TOTPManager.magic)
        let diskText = String(decoding: onDisk, as: UTF8.self)
        #expect(!diskText.contains(setup.secretBase32))
        #expect(!diskText.contains(setup.recoveryCodes[0]))

        // 2. Simulate macOS Logout -> Login (new daemon instance, SAME kern.bootsessionuuid, 2 days later)
        clock.advance(by: 2 * 86_400)
        let afterLogout = TOTPManager(root: dir, keyProvider: key, bootSessionProvider: { boot.current() }, clockProvider: { clock.now() })
        #expect(afterLogout.isEnabled)
        #expect(!afterLogout.isLocked()) // Logout does NOT force re-auth within lease!

        // 3. Simulate macOS Reboot (NEW kern.bootsessionuuid)
        boot.reboot(to: "BOOT-SESSION-BBB-2222")
        let afterReboot = TOTPManager(root: dir, keyProvider: key, bootSessionProvider: { boot.current() }, clockProvider: { clock.now() })
        let rebootStatus = afterReboot.status()
        #expect(rebootStatus.locked)
        #expect(rebootStatus.lockReason == .rebootRequired)

        // Unlock after reboot with fresh TOTP code
        let code2 = TOTPCrypto.generateCode(secret: secretData, at: clock.now())
        let unlockedAfterReboot = try afterReboot.unlock(code: code2)
        #expect(!unlockedAfterReboot.locked)

        // Replay of the exact same 30s code is rejected
        #expect(throws: Ferret9Error.self) {
            _ = try afterReboot.unlock(code: code2)
        }

        // 4. Clock rollback > 2 min forces lock
        clock.advance(by: -300)
        #expect(afterReboot.status().locked)
        #expect(afterReboot.status().lockReason == .clockRollback)

        // Advance past 7-day lease -> expired
        clock.advance(by: 300 + 7 * 86_400 + 10)
        #expect(afterReboot.status().locked)
        #expect(afterReboot.status().lockReason == .leaseExpired)
    }

    @Test("Brute-force lockout, recovery code consumption, lease policy rules, and verified disable")
    func lockoutRecoveryAndVerifiedDisable() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-totp-sec-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let clock = MutableClock(Date(timeIntervalSince1970: 1_800_100_000))
        let mgr = TOTPManager(root: dir, keyProvider: InMemoryKeyProvider(), bootSessionProvider: { "BOOT-1" }, clockProvider: { clock.now() })
        let setup = try mgr.beginSetup(leaseDurationSeconds: 7 * 86_400)
        let secret = try #require(TOTPCrypto.decodeBase32(setup.secretBase32))
        _ = try mgr.confirmSetup(code: TOTPCrypto.generateCode(secret: secret, at: clock.now()))

        // Shortening lease (7d -> 1d) needs NO code and clamps remaining time
        let shortened = try mgr.updateLeaseDuration(seconds: 86_400, code: nil)
        #expect(shortened.leaseDurationSeconds == 86_400)
        #expect(shortened.remainingSeconds <= 86_400)

        // Lengthening lease (1d -> 14d) WITHOUT code is rejected
        #expect(throws: Ferret9Error.self) {
            _ = try mgr.updateLeaseDuration(seconds: 14 * 86_400, code: nil)
        }

        // Lengthening WITH fresh code succeeds
        clock.advance(by: 60)
        let lengthened = try mgr.updateLeaseDuration(seconds: 14 * 86_400, code: TOTPCrypto.generateCode(secret: secret, at: clock.now()))
        #expect(lengthened.leaseDurationSeconds == 14 * 86_400)

        // Lock manually, trigger 5 failed attempts -> 5-minute lockout
        _ = try mgr.lockNow()
        #expect(mgr.status().locked)
        for _ in 0..<5 {
            #expect(throws: Ferret9Error.self) {
                _ = try mgr.unlock(code: "999999")
            }
        }
        #expect(mgr.status().lockoutRemainingSeconds > 0)

        // Even valid code is rejected during active lockout
        clock.advance(by: 60)
        #expect(throws: Ferret9Error.self) {
            _ = try mgr.unlock(code: TOTPCrypto.generateCode(secret: secret, at: clock.now()))
        }

        // After 5 minutes lockout expires, one-time recovery code unlocks and is consumed
        clock.advance(by: 250)
        let recovery0 = setup.recoveryCodes[0]
        let recovered = try mgr.unlock(code: recovery0)
        #expect(!recovered.locked)
        #expect(recovered.recoveryCodesRemaining == 7)

        // Disabling with wrong code or already-used recovery code fails
        #expect(throws: Ferret9Error.self) {
            _ = try mgr.disable(code: recovery0)
        }

        // Disabling with valid live TOTP code succeeds
        clock.advance(by: 60)
        let disabled = try mgr.disable(code: TOTPCrypto.generateCode(secret: secret, at: clock.now()))
        #expect(!disabled.enabled)
        #expect(!disabled.locked)
    }

    @Test("BrokerRouter blocks ALL ferret9 operations (list, run, audit, export, etc.) while TOTP is locked")
    func routerGlobalLockEnforcement() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-totp-router-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let key = InMemoryKeyProvider()
        let clock = MutableClock(Date(timeIntervalSince1970: 1_800_200_000))
        let boot = MutableBootSession("BOOT-X")
        let vault = EncryptedVault(fileURL: dir.appendingPathComponent("vault.f9v"), keyProvider: key)
        let audit = AuditStore(directory: dir.appendingPathComponent("audit", isDirectory: true))
        let totp = TOTPManager(root: dir, keyProvider: key, bootSessionProvider: { boot.current() }, clockProvider: { clock.now() })

        let trustedApp = PeerIdentity(uid: getuid(), gid: getgid(), pid: 100, executablePath: "/Applications/Ferret9.app/Contents/MacOS/Ferret9")
        let cliPeer = PeerIdentity(uid: getuid(), gid: getgid(), pid: 200, executablePath: "/usr/local/bin/ferret9")

        let router = BrokerRouter(
            vault: vault,
            audit: audit,
            approvalGate: ApprovalGate(),
            registry: ProviderRegistry(customDirectory: nil),
            peerTrust: .custom { $0?.isTrustedGUIApp(daemonTeamID: nil, verifyFileOnDisk: false) ?? false },
            totpManager: totp
        )

        // Seed 1 credential before enabling 2FA
        let cf = "accounts:\n  - name: lab\n    api-token: placeholder-token-0001\n"
        #expect(router.handleUnary(.addInline(
            name: "config-lab", label: "config.yaml", contentBase64: Data(cf.utf8).base64EncodedString(),
            origin: nil, overrideName: "prod-cf", overrideKind: nil, overrideDetail: "CF", approval: .never, tags: nil
        ), peer: trustedApp).ok)

        // CLI cannot call totpBeginSetup (GUI-only)
        #expect(!router.handleUnary(.totpBeginSetup(account: nil, leaseDurationSeconds: nil), peer: cliPeer).ok)

        // Setup & confirm via trusted App
        let setupRes = router.handleUnary(.totpBeginSetup(account: "ops@mac", leaseDurationSeconds: 7 * 86_400), peer: trustedApp)
        #expect(setupRes.ok)
        let secret = try #require(setupRes.totpSetup.flatMap { TOTPCrypto.decodeBase32($0.secretBase32) })
        let confirmRes = router.handleUnary(.totpConfirmSetup(code: TOTPCrypto.generateCode(secret: secret, at: clock.now())), peer: trustedApp)
        #expect(confirmRes.ok)

        // Simulate reboot -> EVERYTHING must be blocked!
        boot.reboot(to: "BOOT-Y")
        clock.advance(by: 60)

        let statusLocked = router.handleUnary(.status, peer: cliPeer)
        #expect(statusLocked.ok)
        #expect(statusLocked.totpStatus?.locked == true)
        #expect(statusLocked.status?.credentialCount == 0) // does not leak count while locked

        #expect(!router.handleUnary(.list, peer: cliPeer).ok)
        #expect(!router.handleUnary(.auditList(limit: 10, credential: nil, session: nil, onlyWrites: false), peer: cliPeer).ok)
        #expect(!router.handleUnary(.pendingApprovals, peer: cliPeer).ok)
        #expect(!router.handleUnary(.probePlan(name: "prod-cf"), peer: cliPeer).ok)
        #expect(!router.handleUnary(.exportBackup(passphrase: "strong-pass-1234"), peer: trustedApp).ok)

        // Streaming exec (`ferret9 run`) must also be blocked!
        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func set() { lock.lock(); value = true; lock.unlock() }
            func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let sawBlockedExit = FlagBox()
        router.dispatch(.exec(ExecRequest(name: "prod-cf", command: ["curl", "-sS", "https://api.cloudflare.com/client/v4/zones"])), peer: cliPeer) { frame in
            if case .exit(let code, let blocked, _) = frame, code == 2, blocked {
                sawBlockedExit.set()
            }
        }
        #expect(sawBlockedExit.get())

        // CLI cannot disable 2FA even with valid code (GUI-only)
        let freshCode = TOTPCrypto.generateCode(secret: secret, at: clock.now())
        #expect(!router.handleUnary(.totpDisable(code: freshCode), peer: cliPeer).ok)

        // Unlock with valid code -> operations immediately resume
        let unlockRes = router.handleUnary(.totpUnlock(code: freshCode), peer: cliPeer)
        #expect(unlockRes.ok)
        #expect(unlockRes.totpStatus?.locked == false)

        let listAfter = router.handleUnary(.list, peer: cliPeer)
        #expect(listAfter.ok)
        #expect(listAfter.credentials.count == 1)
    }
}
