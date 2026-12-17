import CryptoKit
import Darwin
import Foundation

// MARK: - Public TOTP Models

public enum TOTPLockReason: String, Codable, Equatable, Sendable {
    case unlocked
    case disabled
    case rebootRequired
    case leaseExpired
    case clockRollback
    case manualLock

    public var displayNameZH: String {
        switch self {
        case .unlocked: return "已解锁"
        case .disabled: return "未开启"
        case .rebootRequired: return "关机重启后需重新验证"
        case .leaseExpired: return "动态认证已过期"
        case .clockRollback: return "检测到系统时钟回拨，需重新验证"
        case .manualLock: return "已手动锁定"
        }
    }

    public var displayNameEN: String {
        switch self {
        case .unlocked: return "Unlocked"
        case .disabled: return "Disabled"
        case .rebootRequired: return "System rebooted — 2FA required"
        case .leaseExpired: return "2FA session expired"
        case .clockRollback: return "Clock rollback detected — 2FA required"
        case .manualLock: return "Manually locked"
        }
    }
}

public struct TOTPStatus: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var locked: Bool
    public var lockReason: TOTPLockReason
    public var leaseDurationSeconds: Int
    public var unlockedUntil: String?
    public var remainingSeconds: Int
    public var recoveryCodesRemaining: Int
    public var lockoutRemainingSeconds: Int
    public var bootSessionShort: String
    public var hasPendingSetup: Bool

    public init(
        enabled: Bool,
        locked: Bool,
        lockReason: TOTPLockReason,
        leaseDurationSeconds: Int,
        unlockedUntil: String?,
        remainingSeconds: Int,
        recoveryCodesRemaining: Int,
        lockoutRemainingSeconds: Int,
        bootSessionShort: String,
        hasPendingSetup: Bool
    ) {
        self.enabled = enabled
        self.locked = locked
        self.lockReason = lockReason
        self.leaseDurationSeconds = leaseDurationSeconds
        self.unlockedUntil = unlockedUntil
        self.remainingSeconds = remainingSeconds
        self.recoveryCodesRemaining = recoveryCodesRemaining
        self.lockoutRemainingSeconds = lockoutRemainingSeconds
        self.bootSessionShort = bootSessionShort
        self.hasPendingSetup = hasPendingSetup
    }
}

public struct TOTPSetupChallenge: Codable, Equatable, Sendable {
    public var secretBase32: String
    public var otpauthURI: String
    public var issuer: String
    public var account: String
    public var digits: Int
    public var period: Int
    public var leaseDurationSeconds: Int
    public var recoveryCodes: [String]

    public init(
        secretBase32: String,
        otpauthURI: String,
        issuer: String = "Ferret9",
        account: String,
        digits: Int = 6,
        period: Int = 30,
        leaseDurationSeconds: Int,
        recoveryCodes: [String]
    ) {
        self.secretBase32 = secretBase32
        self.otpauthURI = otpauthURI
        self.issuer = issuer
        self.account = account
        self.digits = digits
        self.period = period
        self.leaseDurationSeconds = leaseDurationSeconds
        self.recoveryCodes = recoveryCodes
    }
}

// MARK: - RFC 4648 Base32 & RFC 6238 TOTP Crypto

public enum TOTPCrypto {
    private static let base32Alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    private static let recoveryAlphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789") // omits 0/O/1/I/L

    public static func encodeBase32(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }
        var output = ""
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                let idx = Int((buffer >> UInt32(bitsLeft - 5)) & 0x1F)
                output.append(base32Alphabet[idx])
                bitsLeft -= 5
            }
        }
        if bitsLeft > 0 {
            let idx = Int((buffer << UInt32(5 - bitsLeft)) & 0x1F)
            output.append(base32Alphabet[idx])
        }
        return output
    }

    public static func decodeBase32(_ raw: String) -> Data? {
        let cleaned = raw
            .uppercased()
            .filter { $0 != " " && $0 != "-" && $0 != "=" && $0 != "\n" && $0 != "\r" }
        guard !cleaned.isEmpty else { return nil }

        var lookup: [Character: UInt32] = [:]
        for (i, ch) in base32Alphabet.enumerated() { lookup[ch] = UInt32(i) }

        var out = Data()
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for ch in cleaned {
            guard let val = lookup[ch] else { return nil }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                let byte = UInt8((buffer >> UInt32(bitsLeft - 8)) & 0xFF)
                out.append(byte)
                bitsLeft -= 8
            }
        }
        return out
    }

    /// Generates an RFC 6238 TOTP code (HMAC-SHA1, 6 digits, 30-second step by default).
    public static func generateCode(
        secret: Data,
        at date: Date = Date(),
        period: Int = 30,
        digits: Int = 6
    ) -> String {
        let step = timeStep(for: date, period: period)
        return generateCode(secret: secret, counter: UInt64(max(0, step)), digits: digits)
    }

    public static func generateCode(secret: Data, counter: UInt64, digits: Int = 6) -> String {
        var bigEndianCounter = counter.bigEndian
        let counterData = Data(bytes: &bigEndianCounter, count: MemoryLayout<UInt64>.size)
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: SymmetricKey(data: secret))
        let bytes = Array(mac)
        let offset = Int(bytes[bytes.count - 1] & 0x0F)
        let truncated =
            (UInt32(bytes[offset] & 0x7F) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])

        var mod: UInt32 = 1
        for _ in 0..<digits { mod *= 10 }
        let value = truncated % mod
        return String(format: "%0\(digits)u", value)
    }

    public static func timeStep(for date: Date, period: Int = 30) -> Int64 {
        Int64(floor(date.timeIntervalSince1970 / Double(max(1, period))))
    }

    /// Constant-time string comparison for fixed-length OTP / hash strings.
    public static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    /// Verifies a 6-digit TOTP code across `[-skew, +skew]` steps, returning the matched time step.
    public static func verifyCode(
        _ input: String,
        secret: Data,
        at date: Date = Date(),
        period: Int = 30,
        digits: Int = 6,
        skew: Int = 1
    ) -> Int64? {
        let normalized = input.filter(\.isNumber)
        guard normalized.count == digits else { return nil }
        let baseStep = timeStep(for: date, period: period)
        for delta in (-skew)...skew {
            let candidateStep = baseStep + Int64(delta)
            guard candidateStep >= 0 else { continue }
            let expected = generateCode(secret: secret, counter: UInt64(candidateStep), digits: digits)
            if constantTimeEqual(normalized, expected) {
                return candidateStep
            }
        }
        return nil
    }

    /// Generates `count` one-time recovery codes formatted as `XXXX-XXXX-XXXX` (60 bits of entropy each).
    public static func generateRecoveryCodes(count: Int = 8) -> [String] {
        var result: [String] = []
        for _ in 0..<count {
            let bytes = SecureFile.randomBytes(count: 12)
            var chars: [Character] = []
            chars.reserveCapacity(12)
            for b in bytes {
                chars.append(recoveryAlphabet[Int(b) % recoveryAlphabet.count])
            }
            let code = "\(String(chars[0..<4]))-\(String(chars[4..<8]))-\(String(chars[8..<12]))"
            result.append(code)
        }
        return result
    }

    public static func normalizeRecoveryCode(_ raw: String) -> String {
        raw.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    public static func hashRecoveryCode(_ code: String, salt: Data) -> String {
        var material = Data(salt)
        material.append(Data(":".utf8))
        material.append(Data(normalizeRecoveryCode(code).utf8))
        let digest = SHA256.hash(data: material)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func buildOTPAuthURI(
        issuer: String = "Ferret9",
        account: String,
        secretBase32: String,
        digits: Int = 6,
        period: Int = 30
    ) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/:?#[]@!$&'()*+,;="))
        let escIssuer = issuer.addingPercentEncoding(withAllowedCharacters: allowed) ?? issuer
        let escAccount = account.addingPercentEncoding(withAllowedCharacters: allowed) ?? account
        return "otpauth://totp/\(escIssuer):\(escAccount)?secret=\(secretBase32)&issuer=\(escIssuer)&algorithm=SHA1&digits=\(digits)&period=\(period)"
    }
}

// MARK: - macOS Boot Session Identifier

public enum SystemBootSession {
    /// Returns macOS `kern.bootsessionuuid`, which stays constant across screen lock and user logout/login,
    /// and is guaranteed by the XNU kernel to change on every shutdown/reboot.
    public static func currentUUID() -> String {
        var size = 0
        if sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 {
            var buf = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.bootsessionuuid", &buf, &size, nil, 0) == 0 {
                let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                let str = String(decoding: bytes, as: UTF8.self)
                if !str.isEmpty { return str }
            }
        }
        var boottime = timeval()
        var btSize = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boottime, &btSize, nil, 0) == 0 {
            return "boot-\(boottime.tv_sec)-\(boottime.tv_usec)"
        }
        return "boot-unknown"
    }
}

// MARK: - TOTP Manager (Encrypted State + Boot-Session Lease)

/// Thread-safe TOTP two-factor authentication gate for `ferret9d`.
/// - Persists TOTP secret, hashed recovery codes, and boot-session lease encrypted with AES-256-GCM (`totp-auth.f9t`).
/// - Survives sleep and user logout/login within the configured lease duration (default 7 days).
/// - Automatically locks on every OS reboot (`kern.bootsessionuuid` change), lease expiry, or clock rollback.
/// - Disabling or lengthening the lease duration requires a live TOTP code (or recovery code).
public final class TOTPManager: @unchecked Sendable {
    public static let magic = Data("F9T1".utf8)
    public static let defaultLeaseSeconds = 7 * 86_400       // 7 days
    public static let minLeaseSeconds = 3_600                // 1 hour
    public static let maxLeaseSeconds = 90 * 86_400          // 90 days
    public static let maxFailedAttempts = 5
    public static let lockoutDurationSeconds: TimeInterval = 300 // 5 minutes
    private static let clockRollbackToleranceSeconds: TimeInterval = 120

    private struct PersistedState: Codable {
        var schemaVersion: Int = 1
        var enabled: Bool = false
        var secretBase32: String = ""
        var account: String = ""
        var leaseDurationSeconds: Int = TOTPManager.defaultLeaseSeconds
        var unlockedBootSessionUUID: String?
        var unlockedUntil: Date?
        var lastVerifiedWallClock: Date?
        var lastUsedTimeStep: Int64?
        var recoverySaltBase64: String = ""
        var recoveryCodeHashes: [String] = []
        var failedAttempts: Int = 0
        var lockoutUntil: Date?
    }

    private struct PendingSetup {
        var secretData: Data
        var secretBase32: String
        var account: String
        var leaseDurationSeconds: Int
        var recoverySalt: Data
        var recoveryCodeHashes: [String]
        var createdAt: Date
    }

    private let lock = NSLock()
    private let fileURL: URL
    private let keyProvider: any MasterKeyProvider
    private let bootSessionProvider: @Sendable () -> String
    private let clockProvider: @Sendable () -> Date
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var cachedKey: SymmetricKey?
    private var state: PersistedState
    private var pendingSetup: PendingSetup?

    public init(
        root: URL = Ferret9Paths.userRoot,
        keyProvider: any MasterKeyProvider,
        bootSessionProvider: @escaping @Sendable () -> String = { SystemBootSession.currentUUID() },
        clockProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileURL = root.appendingPathComponent("totp-auth.f9t")
        self.keyProvider = keyProvider
        self.bootSessionProvider = bootSessionProvider
        self.clockProvider = clockProvider
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder.dateDecodingStrategy = .iso8601
        self.state = PersistedState()
        loadIfPresent()
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.enabled
    }

    public func isLocked() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return evaluateLockReasonLocked(now: clockProvider()) != .unlocked
            && evaluateLockReasonLocked(now: clockProvider()) != .disabled
    }

    public func status() -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }
        return buildStatusLocked(now: clockProvider())
    }

    /// Starts two-factor setup in memory without enabling enforcement until `confirmSetup(code:)` succeeds.
    public func beginSetup(account: String? = nil, leaseDurationSeconds: Int? = nil) throws -> TOTPSetupChallenge {
        lock.lock()
        defer { lock.unlock() }

        let lease = try validatedLeaseSeconds(leaseDurationSeconds ?? state.leaseDurationSeconds)
        let resolvedAccount: String = {
            if let a = account?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { return a }
            let user = NSUserName()
            let host = ProcessInfo.processInfo.hostName.replacingOccurrences(of: ".local", with: "")
            return user.isEmpty ? "mac" : "\(user)@\(host)"
        }()

        let secretData = SecureFile.randomBytes(count: 20)
        let secretBase32 = TOTPCrypto.encodeBase32(secretData)
        let recoveryCodes = TOTPCrypto.generateRecoveryCodes(count: 8)
        let recoverySalt = SecureFile.randomBytes(count: 16)
        let recoveryHashes = recoveryCodes.map { TOTPCrypto.hashRecoveryCode($0, salt: recoverySalt) }

        pendingSetup = PendingSetup(
            secretData: secretData,
            secretBase32: secretBase32,
            account: resolvedAccount,
            leaseDurationSeconds: lease,
            recoverySalt: recoverySalt,
            recoveryCodeHashes: recoveryHashes,
            createdAt: clockProvider()
        )

        let uri = TOTPCrypto.buildOTPAuthURI(
            issuer: "Ferret9",
            account: resolvedAccount,
            secretBase32: secretBase32
        )
        return TOTPSetupChallenge(
            secretBase32: secretBase32,
            otpauthURI: uri,
            issuer: "Ferret9",
            account: resolvedAccount,
            digits: 6,
            period: 30,
            leaseDurationSeconds: lease,
            recoveryCodes: recoveryCodes
        )
    }

    public func cancelSetup() -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }
        if var pending = pendingSetup {
            SecureMemory.zeroize(&pending.secretData)
        }
        pendingSetup = nil
        return buildStatusLocked(now: clockProvider())
    }

    /// Confirms setup by verifying a live 6-digit TOTP code against the pending secret.
    /// Upon success, persists the encrypted config and grants an active boot-session lease immediately.
    public func confirmSetup(code: String) throws -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }

        guard var pending = pendingSetup else {
            throw Ferret9Error.invalid("当前没有待确认的二次认证绑定流程，请先生成二维码")
        }
        let now = clockProvider()
        if now.timeIntervalSince(pending.createdAt) > 900 {
            SecureMemory.zeroize(&pending.secretData)
            pendingSetup = nil
            throw Ferret9Error.timeout("绑定二维码已超时（15 分钟），请重新生成")
        }
        guard let step = TOTPCrypto.verifyCode(code, secret: pending.secretData, at: now) else {
            throw Ferret9Error.refused("动态码验证失败，请确认手机验证器时间同步并输入当前 6 位数字")
        }

        state.enabled = true
        state.secretBase32 = pending.secretBase32
        state.account = pending.account
        state.leaseDurationSeconds = pending.leaseDurationSeconds
        state.recoverySaltBase64 = pending.recoverySalt.base64EncodedString()
        state.recoveryCodeHashes = pending.recoveryCodeHashes
        state.unlockedBootSessionUUID = bootSessionProvider()
        state.unlockedUntil = now.addingTimeInterval(TimeInterval(pending.leaseDurationSeconds))
        state.lastVerifiedWallClock = now
        state.lastUsedTimeStep = step
        state.failedAttempts = 0
        state.lockoutUntil = nil

        SecureMemory.zeroize(&pending.secretData)
        pendingSetup = nil
        try saveLocked()
        return buildStatusLocked(now: now)
    }

    /// Verifies a live 6-digit TOTP code (or one-time recovery code) and grants a boot-session lease.
    public func unlock(code: String) throws -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }

        let now = clockProvider()
        guard state.enabled else {
            return buildStatusLocked(now: now)
        }
        try verifyActiveCodeLocked(code: code, now: now)

        state.unlockedBootSessionUUID = bootSessionProvider()
        state.unlockedUntil = now.addingTimeInterval(TimeInterval(state.leaseDurationSeconds))
        state.lastVerifiedWallClock = now
        try saveLocked()
        return buildStatusLocked(now: now)
    }

    /// Immediately invalidates the current lease until a fresh TOTP code is verified.
    public func lockNow() throws -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }

        let now = clockProvider()
        guard state.enabled else { return buildStatusLocked(now: now) }
        state.unlockedBootSessionUUID = nil
        state.unlockedUntil = nil
        try saveLocked()
        return buildStatusLocked(now: now)
    }

    /// Updates the custom validity lease duration.
    /// - Shortening the lease is allowed without re-entering a code (and clamps the active lease immediately).
    /// - Lengthening the lease requires a valid TOTP code (or recovery code).
    public func updateLeaseDuration(seconds: Int, code: String?) throws -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }

        let validated = try validatedLeaseSeconds(seconds)
        let now = clockProvider()

        if state.enabled {
            let isWeakening = validated > state.leaseDurationSeconds
            if isWeakening {
                guard let code, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw Ferret9Error.refused("延长二次认证有效期需要输入当前 6 位动态码")
                }
                try verifyActiveCodeLocked(code: code, now: now)
            }
            state.leaseDurationSeconds = validated
            // If currently unlocked, clamp or extend relative to now appropriately.
            if evaluateLockReasonLocked(now: now) == .unlocked {
                let cap = now.addingTimeInterval(TimeInterval(validated))
                if let currentUntil = state.unlockedUntil {
                    state.unlockedUntil = isWeakening ? cap : min(currentUntil, cap)
                } else {
                    state.unlockedUntil = cap
                }
            }
            try saveLocked()
        } else {
            state.leaseDurationSeconds = validated
            try saveLocked()
        }
        return buildStatusLocked(now: now)
    }

    /// Disables TOTP two-factor authentication. Always requires a valid live TOTP code (or recovery code).
    public func disable(code: String) throws -> TOTPStatus {
        lock.lock()
        defer { lock.unlock() }

        let now = clockProvider()
        guard state.enabled else { return buildStatusLocked(now: now) }
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Ferret9Error.refused("关闭二次认证前必须输入当前 6 位动态码或应急恢复码")
        }
        try verifyActiveCodeLocked(code: code, now: now)

        state = PersistedState(leaseDurationSeconds: state.leaseDurationSeconds)
        try saveLocked()
        return buildStatusLocked(now: now)
    }

    // MARK: - Internal Verification & Lockout

    private func validatedLeaseSeconds(_ seconds: Int) throws -> Int {
        guard seconds >= Self.minLeaseSeconds && seconds <= Self.maxLeaseSeconds else {
            throw Ferret9Error.invalid("认证有效期必须在 1 小时至 90 天之间")
        }
        return seconds
    }

    private func verifyActiveCodeLocked(code: String, now: Date) throws {
        if let until = state.lockoutUntil, now < until {
            let wait = max(1, Int(ceil(until.timeIntervalSince(now))))
            throw Ferret9Error.refused("动态码错误次数过多，请等待 \(wait) 秒后重试")
        }
        if let until = state.lockoutUntil, now >= until {
            state.lockoutUntil = nil
            state.failedAttempts = 0
        }

        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw Ferret9Error.invalid("请输入 6 位动态码或应急恢复码")
        }

        // 1. Try 6-digit TOTP verification first.
        if let secret = TOTPCrypto.decodeBase32(state.secretBase32),
           let matchedStep = TOTPCrypto.verifyCode(trimmed, secret: secret, at: now) {
            if let lastStep = state.lastUsedTimeStep, matchedStep <= lastStep {
                throw Ferret9Error.refused("该动态码已使用过，请等待下一组 6 位动态码（最多 30 秒）")
            }
            state.lastUsedTimeStep = matchedStep
            state.failedAttempts = 0
            state.lockoutUntil = nil
            return
        }

        // 2. Try one-time recovery code (12 alphanumeric chars, e.g. XXXX-XXXX-XXXX).
        let normRecovery = TOTPCrypto.normalizeRecoveryCode(trimmed)
        if normRecovery.count >= 10,
           let salt = Data(base64Encoded: state.recoverySaltBase64), !salt.isEmpty {
            let candidateHash = TOTPCrypto.hashRecoveryCode(normRecovery, salt: salt)
            if let idx = state.recoveryCodeHashes.firstIndex(where: { TOTPCrypto.constantTimeEqual($0, candidateHash) }) {
                state.recoveryCodeHashes.remove(at: idx)
                state.failedAttempts = 0
                state.lockoutUntil = nil
                return
            }
        }

        // 3. Verification failed — update brute-force counter and persist lockout.
        state.failedAttempts += 1
        if state.failedAttempts >= Self.maxFailedAttempts {
            state.lockoutUntil = now.addingTimeInterval(Self.lockoutDurationSeconds)
            try? saveLocked()
            throw Ferret9Error.refused("连续 \(Self.maxFailedAttempts) 次验证失败，已锁定 5 分钟")
        }
        try? saveLocked()
        let left = Self.maxFailedAttempts - state.failedAttempts
        throw Ferret9Error.refused("动态码或恢复码不正确（剩余 \(left) 次尝试机会）")
    }

    private func evaluateLockReasonLocked(now: Date) -> TOTPLockReason {
        guard state.enabled else { return .disabled }
        guard let boot = state.unlockedBootSessionUUID, let until = state.unlockedUntil else {
            return .manualLock
        }
        if boot != bootSessionProvider() {
            return .rebootRequired
        }
        if let lastWall = state.lastVerifiedWallClock,
           now.timeIntervalSince(lastWall) < -Self.clockRollbackToleranceSeconds {
            return .clockRollback
        }
        if now >= until {
            return .leaseExpired
        }
        return .unlocked
    }

    private func buildStatusLocked(now: Date) -> TOTPStatus {
        let reason = evaluateLockReasonLocked(now: now)
        let locked = (reason != .unlocked && reason != .disabled)
        let remaining: Int = {
            guard !locked, state.enabled, let until = state.unlockedUntil else { return 0 }
            return max(0, Int(until.timeIntervalSince(now)))
        }()
        let lockoutRem: Int = {
            guard let lUntil = state.lockoutUntil, now < lUntil else { return 0 }
            return max(1, Int(ceil(lUntil.timeIntervalSince(now))))
        }()
        let bootUUID = bootSessionProvider()
        let bootShort = String(bootUUID.prefix(8))
        let untilISO: String? = (!locked && state.enabled) ? state.unlockedUntil.map { ISO8601DateFormatter().string(from: $0) } : nil

        return TOTPStatus(
            enabled: state.enabled,
            locked: locked,
            lockReason: reason,
            leaseDurationSeconds: state.leaseDurationSeconds,
            unlockedUntil: untilISO,
            remainingSeconds: remaining,
            recoveryCodesRemaining: state.recoveryCodeHashes.count,
            lockoutRemainingSeconds: lockoutRem,
            bootSessionShort: bootShort,
            hasPendingSetup: pendingSetup != nil
        )
    }

    // MARK: - AES-256-GCM Encrypted Persistence

    private func masterKeyLocked() throws -> SymmetricKey {
        if let cachedKey { return cachedKey }
        let key = try keyProvider.loadOrCreateKey()
        cachedKey = key
        return key
    }

    private func loadIfPresent() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let raw = try Data(contentsOf: fileURL)
            guard raw.count > Self.magic.count, raw.prefix(Self.magic.count) == Self.magic else {
                // Fail-closed: tampered/corrupt file forces locked state if unreadable.
                state.enabled = true
                state.unlockedBootSessionUUID = nil
                state.unlockedUntil = nil
                return
            }
            let key = try masterKeyLocked()
            let box = try AES.GCM.SealedBox(combined: raw.dropFirst(Self.magic.count))
            let plain = try AES.GCM.open(box, using: key)
            state = try decoder.decode(PersistedState.self, from: plain)
        } catch {
            // Fail-closed if an existing TOTP state file cannot be decrypted/verified.
            state.enabled = true
            state.unlockedBootSessionUUID = nil
            state.unlockedUntil = nil
        }
    }

    private func saveLocked() throws {
        let dir = fileURL.deletingLastPathComponent()
        try SecureFile.ensurePrivateDirectory(dir, mode: 0o700)
        let key = try masterKeyLocked()
        let plain = try encoder.encode(state)
        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else {
            throw Ferret9Error.crypto("无法组装二次认证加密数据")
        }
        var out = Self.magic
        out.append(combined)
        try SecureFile.writePrivateAtomic(out, to: fileURL)
    }
}
