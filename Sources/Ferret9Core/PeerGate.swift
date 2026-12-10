import Darwin
import Foundation
import Security

public struct PeerIdentity: Equatable, Sendable {
    public var uid: uid_t
    public var gid: gid_t
    public var pid: pid_t
    public var executablePath: String?
    public var signingIdentifier: String?
    public var teamIdentifier: String?

    public init(
        uid: uid_t,
        gid: gid_t,
        pid: pid_t,
        executablePath: String? = nil,
        signingIdentifier: String? = nil,
        teamIdentifier: String? = nil
    ) {
        self.uid = uid
        self.gid = gid
        self.pid = pid
        self.executablePath = executablePath
        self.signingIdentifier = signingIdentifier
        self.teamIdentifier = teamIdentifier
    }
}

public struct PeerDecision: Equatable, Sendable {
    public var allowed: Bool
    public var reason: String

    public init(allowed: Bool, reason: String) {
        self.allowed = allowed
        self.reason = reason
    }
}

public struct PeerPolicy: Sendable {
    public var trustedExecutablePaths: [String]
    public var requiredTeamIdentifier: String?
    public var allowedSigningPrefix: String
    public var requireRootOwnedBinary: Bool
    public var allowHeadlessUser: Bool

    public init(
        trustedExecutablePaths: [String] = Ferret9Paths.trustedExecutables,
        requiredTeamIdentifier: String? = nil,
        allowedSigningPrefix: String = "com.ferret9.",
        requireRootOwnedBinary: Bool = true,
        allowHeadlessUser: Bool = false
    ) {
        self.trustedExecutablePaths = trustedExecutablePaths
        self.requiredTeamIdentifier = requiredTeamIdentifier
        self.allowedSigningPrefix = allowedSigningPrefix
        self.requireRootOwnedBinary = requireRootOwnedBinary
        self.allowHeadlessUser = allowHeadlessUser
    }

    public static func production(extraTrustedPaths: [String] = []) -> PeerPolicy {
        let selfTeam = PeerGate.currentProcessTeamIdentifier()
        return PeerPolicy(
            trustedExecutablePaths: Ferret9Paths.trustedExecutables + extraTrustedPaths,
            requiredTeamIdentifier: selfTeam,
            allowedSigningPrefix: "com.ferret9.",
            requireRootOwnedBinary: true,
            allowHeadlessUser: false
        )
    }
}

public enum PeerGate {
    /// Inspects the connected Unix socket peer using `getpeereid`, `LOCAL_PEERPID`,
    /// `LOCAL_PEERTOKEN`, `proc_pidpath`, and Security framework dynamic code signing info.
    public static func inspect(fd: Int32) -> PeerIdentity? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }

        var pid: pid_t = 0
        var pidLen = socklen_t(MemoryLayout<pid_t>.size)
        _ = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &pidLen)

        let execPath = pid > 0 ? executablePath(for: pid) : nil

        var token = audit_token_t()
        var tokenLen = socklen_t(MemoryLayout<audit_token_t>.size)
        var signingID: String?
        var teamID: String?
        if getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLen) == 0,
           tokenLen == socklen_t(MemoryLayout<audit_token_t>.size) {
            let info = signingInfo(for: token)
            signingID = info.identifier
            teamID = info.teamIdentifier
        }

        return PeerIdentity(
            uid: uid,
            gid: gid,
            pid: pid,
            executablePath: execPath,
            signingIdentifier: signingID,
            teamIdentifier: teamID
        )
    }

    public static func consoleUID() -> uid_t? {
        var info = stat()
        guard stat("/dev/console", &info) == 0 else { return nil }
        return info.st_uid
    }

    public static func evaluate(
        peer: PeerIdentity,
        consoleUID: uid_t?,
        policy: PeerPolicy = .production(),
        fileOwnerCheck: (String) -> Bool = Self.isTrustedInstalledBinary
    ) -> PeerDecision {
        // 1. Validate caller UID against active console session (or headless rule).
        if let console = consoleUID, console != 0 {
            guard peer.uid == console else {
                return PeerDecision(allowed: false, reason: "对端 UID(\(peer.uid)) 与控制台用户(\(console))不匹配")
            }
        } else if policy.allowHeadlessUser && peer.uid >= 500 {
            // Allowed in explicit headless mode for regular users.
        } else {
            return PeerDecision(allowed: false, reason: "无活动控制台登录会话")
        }

        // 2. If signed release build has a Team ID, enforce matching Team ID + bundle prefix.
        if let requiredTeam = policy.requiredTeamIdentifier, !requiredTeam.isEmpty {
            guard peer.teamIdentifier == requiredTeam else {
                return PeerDecision(allowed: false, reason: "对端代码签名 TeamID 不匹配")
            }
            guard let id = peer.signingIdentifier, id.hasPrefix(policy.allowedSigningPrefix) else {
                return PeerDecision(allowed: false, reason: "对端签名标识不被信任（\(peer.signingIdentifier ?? "none")）")
            }
            return PeerDecision(allowed: true, reason: "signature-verified")
        }

        // 3. Otherwise (ad-hoc / local install), require canonical path to match trusted Ferret9 executables.
        guard let rawPath = peer.executablePath, !rawPath.isEmpty else {
            return PeerDecision(allowed: false, reason: "无法确认对端可执行文件路径")
        }
        let canonicalPeer = canonicalPath(rawPath)
        let trustedCanonical = Set(policy.trustedExecutablePaths.map(canonicalPath))
        guard trustedCanonical.contains(canonicalPeer) else {
            return PeerDecision(allowed: false, reason: "拒绝未授权进程读取密钥：\(canonicalPeer)")
        }

        if policy.requireRootOwnedBinary && !fileOwnerCheck(canonicalPeer) {
            return PeerDecision(allowed: false, reason: "可执行文件权限不安全：\(canonicalPeer)")
        }
        return PeerDecision(allowed: true, reason: "executable-verified")
    }

    public static func allowsMaterial(peer: uid_t, console: uid_t) -> Bool {
        console != 0 && peer == console
    }

    public static func currentProcessTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else { return nil }
        return info[kSecCodeInfoTeamIdentifier as String] as? String
    }

    public static func canonicalPath(_ path: String) -> String {
        var resolved = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let ok = resolved.withUnsafeMutableBufferPointer { buf -> Bool in
            guard let base = buf.baseAddress else { return false }
            return base.withMemoryRebound(to: CChar.self, capacity: buf.count) { ptr in
                realpath(path, ptr) != nil
            }
        }
        if ok {
            let end = resolved.firstIndex(of: 0) ?? resolved.endIndex
            return String(decoding: resolved[..<end], as: UTF8.self)
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    public static func isTrustedInstalledBinary(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        // Must be regular file, owned by root (uid 0), and not group/world writable.
        let isRegular = (st.st_mode & S_IFMT) == S_IFREG
        let notWritableByOthers = (st.st_mode & (S_IWGRP | S_IWOTH)) == 0
        return isRegular && st.st_uid == 0 && notWritableByOthers
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = buffer.withUnsafeMutableBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_pidpath(pid, base, UInt32(buf.count))
        }
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    private static func signingInfo(for token: audit_token_t) -> (identifier: String?, teamIdentifier: String?) {
        var copy = token
        let tokenData = Data(bytes: &copy, count: MemoryLayout<audit_token_t>.size)
        let attrs: NSDictionary = [kSecGuestAttributeAudit: tokenData]
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code else {
            return (nil, nil)
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return (nil, nil)
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return (nil, nil)
        }
        return (
            info[kSecCodeInfoIdentifier as String] as? String,
            info[kSecCodeInfoTeamIdentifier as String] as? String
        )
    }
}
