import Darwin
import Foundation

public struct GrantPayload: Codable, Equatable, Sendable {
    public var expiry: TimeInterval
    public var uses: Int
    public var uid: UInt32

    public init(expiry: TimeInterval, uses: Int, uid: UInt32) {
        self.expiry = expiry
        self.uses = uses
        self.uid = uid
    }
}

/// Issues short-lived, UID-bound, use-counted authorization grants via a single macOS
/// administrator prompt. Grants live inside a 0700 `_ferret9`-owned directory so
/// unprivileged processes cannot list or steal active tokens.
public enum Grant {
    public static func issue(
        uses: Int = 1,
        ttlSeconds: TimeInterval = 300,
        root: String = Ferret9Paths.root,
        serviceUser: String = Ferret9Paths.serviceUser
    ) throws -> String {
        guard uses >= 1, uses <= 500 else {
            throw Ferret9Error.invalid("授权次数超出范围")
        }
        guard isSafeShellIdentifier(serviceUser), isSafeShellPath(root) else {
            throw Ferret9Error.invalid("授权配置路径不合法")
        }

        let token = SecureFile.randomHex(bytes: 16) // 32 lowercase hex chars
        let expiry = Int64(Date().addingTimeInterval(ttlSeconds).timeIntervalSince1970)
        let uid = getuid()
        let grantsDir = root + "/grants"
        let tmpPath = grantsDir + "/.tmp-" + token
        let finalPath = grantsDir + "/" + token
        // Pure digits/JSON — zero untrusted interpolation.
        let jsonBody = #"{"expiry":\#(expiry),"uses":\#(uses),"uid":\#(uid)}"#

        let shellCmd = [
            "umask 077",
            "install -d -o \(serviceUser) -g \(serviceUser) -m 700 '\(grantsDir)'",
            "printf '%s' '\(jsonBody)' > '\(tmpPath)'",
            "chown \(serviceUser):\(serviceUser) '\(tmpPath)'",
            "chmod 600 '\(tmpPath)'",
            "mv -f '\(tmpPath)' '\(finalPath)'",
        ].joined(separator: " && ")

        let escapedForAppleScript = shellCmd
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", appleScript]
        let errPipe = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = errPipe
        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if errText.contains("-128") || errText.localizedCaseInsensitiveContains("cancel") {
                throw Ferret9Error.refused("授权取消")
            }
            throw Ferret9Error.refused("授权失败")
        }
        return token
    }

    private static func isSafeShellIdentifier(_ s: String) -> Bool {
        s.range(of: "^[A-Za-z_][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil
    }

    private static func isSafeShellPath(_ s: String) -> Bool {
        s.hasPrefix("/") && s.range(of: "^/[A-Za-z0-9._/-]+$", options: .regularExpression) != nil && !s.contains("..")
    }
}

/// Thread-safe server-side grant verifier that respects the configured store root,
/// enforces caller UID binding, decrements remaining uses, deletes exhausted grants,
/// and opportunistically cleans up expired grant files.
public final class GrantVerifier: @unchecked Sendable {
    private let grantsDirectory: URL
    private let queue = DispatchQueue(label: "com.ferret9.grants")
    private let now: @Sendable () -> Date

    public init(root: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.grantsDirectory = root.appendingPathComponent("grants", isDirectory: true)
        self.now = now
    }

    public func consume(token: String?, peerUID: uid_t?) -> Bool {
        queue.sync {
            let currentTime = now().timeIntervalSince1970
            sweepExpiredLocked(now: currentTime)

            guard let token, token.count == 32, token.allSatisfy({ $0.isHexDigit }) else {
                return false
            }
            let file = grantsDirectory.appendingPathComponent(token)
            guard let data = try? Data(contentsOf: file) else {
                return false
            }

            // Support new JSON grant format as well as legacy plain-timestamp format during upgrade.
            if let payload = try? JSONDecoder().decode(GrantPayload.self, from: data) {
                guard payload.expiry > currentTime, payload.uses > 0 else {
                    _ = Darwin.unlink(file.path)
                    return false
                }
                if let peerUID, payload.uid != 0, payload.uid != UInt32(peerUID) {
                    return false
                }
                let remaining = payload.uses - 1
                if remaining <= 0 {
                    _ = Darwin.unlink(file.path)
                } else {
                    let updated = GrantPayload(expiry: payload.expiry, uses: remaining, uid: payload.uid)
                    if let encoded = try? JSONEncoder().encode(updated) {
                        try? SecureFile.writePrivateAtomic(encoded, to: file)
                    }
                }
                return true
            }

            // Legacy fallback (single-use consumption)
            if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let expiry = TimeInterval(text), expiry > currentTime {
                _ = Darwin.unlink(file.path)
                return true
            }

            _ = Darwin.unlink(file.path)
            return false
        }
    }

    private func sweepExpiredLocked(now currentTime: TimeInterval) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: grantsDirectory,
            includingPropertiesForKeys: nil
        ) else { return }

        for url in entries where !url.lastPathComponent.hasPrefix(".") {
            guard let data = try? Data(contentsOf: url) else { continue }
            if let payload = try? JSONDecoder().decode(GrantPayload.self, from: data) {
                if payload.expiry <= currentTime || payload.uses <= 0 {
                    _ = Darwin.unlink(url.path)
                }
            } else if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let expiry = TimeInterval(text), expiry <= currentTime {
                _ = Darwin.unlink(url.path)
            }
        }
    }
}
