import Foundation

public enum DaemonMode: String, Codable, Equatable, Sendable {
    case user
    case system
}

public enum Ferret9Paths {
    public static let version = "2.0.0"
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

    /// Resolves the active socket path: `FERRET9_SOCKET` env -> user socket -> system socket.
    public static func defaultSocketPath() -> String {
        if let env = ProcessInfo.processInfo.environment["FERRET9_SOCKET"], !env.isEmpty {
            return env
        }
        if FileManager.default.fileExists(atPath: userSocket) {
            return userSocket
        }
        if FileManager.default.fileExists(atPath: systemSocket) {
            return systemSocket
        }
        return userSocket
    }

    public static func vaultFile(in root: URL) -> URL {
        root.appendingPathComponent("vault.f9v")
    }

    public static func auditDirectory(in root: URL) -> URL {
        root.appendingPathComponent("audit", isDirectory: true)
    }
}
