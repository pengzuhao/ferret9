import Darwin
import Foundation

public enum DaemonMode: String, Codable, Equatable, Sendable {
    case user
    case system
}

public enum Ferret9Paths {
    public static let version = "2.1.0"
    public static let agentLabel = "com.ferret9.agent"
    public static let systemLabel = "com.ferret9.service"
    public static let serviceUser = "_ferret9"

    /// Default user-mode root (`~/.ferret9`), requiring zero sudo.
    public static var userRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ferret9", isDirectory: true)
    }

    public static var userSocket: String {
        userRoot.appendingPathComponent("ferret9d.sock").path
    }

    public static var userConfigDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ferret9", isDirectory: true)
    }

    public static var customProvidersDir: URL {
        userConfigDir.appendingPathComponent("providers", isDirectory: true)
    }

    /// Legacy v1 / optional system-mode root (`/var/db/ferret9`).
    public static let systemRoot = URL(fileURLWithPath: "/var/db/ferret9", isDirectory: true)
    public static let systemSocket = "/var/run/ferret9.sock"

    /// Resolves the active socket path: `FERRET9_SOCKET` env -> live user socket -> live system socket -> user socket.
    /// Probes connectability so a stale/dead `/var/run/ferret9.sock` left over from v1 never hijacks user mode.
    public static func defaultSocketPath() -> String {
        if let env = ProcessInfo.processInfo.environment["FERRET9_SOCKET"], !env.isEmpty {
            return env
        }
        if isSocketAccepting(userSocket) {
            return userSocket
        }
        if isSocketAccepting(systemSocket) {
            return systemSocket
        }
        if FileManager.default.fileExists(atPath: userSocket) {
            return userSocket
        }
        return userSocket
    }

    /// Lightweight check whether a Unix domain socket currently has a live listener.
    public static func isSocketAccepting(_ path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: 1, tv_usec: 0)
        _ = withUnsafePointer(to: &tv) {
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard bytes.count <= maxLen else { return false }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen + 1) { dst in
                for i in 0..<bytes.count { dst[i] = bytes[i] }
                dst[bytes.count] = 0
            }
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, len)
            }
        }
        return rc == 0
    }

    public static func vaultFile(in root: URL) -> URL {
        root.appendingPathComponent("vault.f9v")
    }

    public static func auditDirectory(in root: URL) -> URL {
        root.appendingPathComponent("audit", isDirectory: true)
    }
}
