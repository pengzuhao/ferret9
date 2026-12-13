import Darwin
import Foundation
import Security

public struct PeerIdentity: Equatable, Sendable {
    public var uid: uid_t
    public var gid: gid_t
    public var pid: pid_t
    public var executablePath: String?

    public init(uid: uid_t, gid: gid_t, pid: pid_t, executablePath: String? = nil) {
        self.uid = uid
        self.gid = gid
        self.pid = pid
        self.executablePath = executablePath
    }

    public static func inspect(fd: Int32) -> PeerIdentity? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }

        var pid: pid_t = 0
        var pidLen = socklen_t(MemoryLayout<pid_t>.size)
        _ = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &pidLen)

        let path = pid > 0 ? executablePath(for: pid) : nil
        return PeerIdentity(uid: uid, gid: gid, pid: pid, executablePath: path)
    }

    /// Returns whether this peer is a verified `Ferret9.app` GUI process.
    /// - Signed builds (with an Apple Developer Team ID) cryptographically verify the peer's
    ///   code signature matches the daemon's Team ID and bundle identifier `com.ferret9.app`.
    /// - Unsigned / ad-hoc developer builds restrict trust to canonical `/Applications/Ferret9.app`
    ///   or `~/Applications/Ferret9.app` bundles that are not world-writable.
    public func isTrustedGUIApp(
        home: String = NSHomeDirectory(),
        daemonTeamID: String? = PeerIdentity.currentProcessTeamID(),
        verifyFileOnDisk: Bool = true
    ) -> Bool {
        if let expectedTeam = daemonTeamID, !expectedTeam.isEmpty {
            guard pid > 0 else { return false }
            return Self.verifySignedPeer(pid: pid, expectedTeamID: expectedTeam, expectedBundleID: "com.ferret9.app")
        }

        guard let rawPath = executablePath, !rawPath.isEmpty else { return false }
        let normalized = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let normHome = URL(fileURLWithPath: home).standardizedFileURL.path
        let allowedPaths: Set<String> = [
            "/Applications/Ferret9.app/Contents/MacOS/Ferret9",
            "\(normHome)/Applications/Ferret9.app/Contents/MacOS/Ferret9",
        ]
        guard allowedPaths.contains(normalized) else { return false }

        if verifyFileOnDisk {
            var st = stat()
            guard stat(normalized, &st) == 0 else { return false }
            // Refuse world-writable app binaries.
            if (st.st_mode & 0o002) != 0 { return false }
        }
        return true
    }

    public static func currentProcessTeamID() -> String? {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let selfCode else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty else {
            return nil
        }
        return team
    }

    private static func verifySignedPeer(pid: pid_t, expectedTeamID: String, expectedBundleID: String) -> Bool {
        let attrs: [String: Any] = [kSecGuestAttributePid as String: NSNumber(value: pid)]
        var guest: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs as CFDictionary, SecCSFlags(), &guest) == errSecSuccess,
              let guest else {
            return false
        }
        guard SecCodeCheckValidity(guest, SecCSFlags(), nil) == errSecSuccess else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(guest, SecCSFlags(), &staticCode) == errSecSuccess,
              let staticCode else {
            return false
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return false
        }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let ident = info[kSecCodeInfoIdentifier as String] as? String
        return team == expectedTeamID && ident == expectedBundleID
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
}

public enum PeerTrustPolicy: Sendable {
    /// Privileged mutations (approving executions, deleting/replacing credentials,
    /// weakening approval policies) require a verified `Ferret9.app` GUI peer.
    case strictGUIOnly
    /// Custom peer evaluator for unit tests.
    case custom(@Sendable (PeerIdentity?) -> Bool)

    public func isTrustedGUI(_ peer: PeerIdentity?) -> Bool {
        switch self {
        case .strictGUIOnly:
            return peer?.isTrustedGUIApp() ?? false
        case .custom(let fn):
            return fn(peer)
        }
    }
}
