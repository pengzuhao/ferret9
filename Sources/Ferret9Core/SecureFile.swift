import Darwin
import Foundation
import Security

/// Atomic, race-free private file creation (mode 0600 from creation, never 0644 -> chmod)
/// and signal-safe temporary file cleanup registry.
public enum SecureFile {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var activeTempPaths: Set<String> = []

    /// Writes `data` atomically to `destination` with `0o600` permissions from creation.
    public static func writePrivateAtomic(_ data: Data, to destination: URL) throws {
        let dir = destination.deletingLastPathComponent()
        try ensurePrivateDirectory(dir, mode: 0o700)

        let tmpName = ".tmp-\(randomHex(bytes: 8))-\(destination.lastPathComponent)"
        let tmpURL = dir.appendingPathComponent(tmpName)

        try writeNewPrivateFile(data, at: tmpURL.path)
        do {
            if Darwin.rename(tmpURL.path, destination.path) != 0 {
                let reason = String(cString: strerror(errno))
                _ = Darwin.unlink(tmpURL.path)
                throw Ferret9Error.unavailable("写入文件失败：\(reason)")
            }
        } catch {
            _ = Darwin.unlink(tmpURL.path)
            throw error
        }
    }

    /// Creates a brand new private temporary file with `0o600` mode and registers it
    /// for signal-safe cleanup.
    public static func createTempFile(
        prefix: String = "ferret9",
        extension ext: String = "",
        data: Data,
        in directory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    ) throws -> URL {
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        let name = "\(prefix)-\(randomHex(bytes: 12))\(suffix)"
        let url = directory.appendingPathComponent(name)
        try writeNewPrivateFile(data, at: url.path)
        registerTemp(url.path)
        return url
    }

    public static func removeTempFile(_ url: URL) {
        let path = url.path
        unregisterTemp(path)
        // Best-effort overwrite before unlink for small secret files
        overwriteAndUnlink(path)
    }

    public static func cleanupAllTempFiles() {
        lock.lock()
        let paths = activeTempPaths
        activeTempPaths.removeAll()
        lock.unlock()
        for path in paths {
            overwriteAndUnlink(path)
        }
    }

    public static func ensurePrivateDirectory(_ dir: URL, mode: mode_t = 0o700) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = Darwin.chmod(dir.path, mode)
    }

    public static func randomHex(bytes count: Int) -> String {
        var buf = [UInt8](repeating: 0, count: count)
        let st = SecRandomCopyBytes(kSecRandomDefault, count, &buf)
        if st != errSecSuccess {
            for i in 0..<count {
                buf[i] = UInt8.random(in: 0...255)
            }
        }
        return buf.map { String(format: "%02x", $0) }.joined()
    }

    private static func writeNewPrivateFile(_ data: Data, at path: String) throws {
        let fd = Darwin.open(path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            let reason = String(cString: strerror(errno))
            throw Ferret9Error.unavailable("创建私有文件失败：\(reason)")
        }
        defer { _ = Darwin.close(fd) }
        _ = Darwin.fchmod(fd, 0o600)

        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    let reason = String(cString: strerror(errno))
                    _ = Darwin.unlink(path)
                    throw Ferret9Error.unavailable("写入私有文件失败：\(reason)")
                }
                written += n
            }
        }
        _ = Darwin.fsync(fd)
    }

    private static func overwriteAndUnlink(_ path: String) {
        let fd = Darwin.open(path, O_WRONLY | O_NOFOLLOW)
        if fd >= 0 {
            var st = stat()
            if fstat(fd, &st) == 0, st.st_size > 0, st.st_size <= 262_144 {
                let zeros = [UInt8](repeating: 0, count: Int(st.st_size))
                _ = zeros.withUnsafeBytes { raw in
                    Darwin.write(fd, raw.baseAddress, raw.count)
                }
            }
            _ = Darwin.close(fd)
        }
        _ = Darwin.unlink(path)
    }

    private static func registerTemp(_ path: String) {
        lock.lock()
        activeTempPaths.insert(path)
        lock.unlock()
    }

    private static func unregisterTemp(_ path: String) {
        lock.lock()
        activeTempPaths.remove(path)
        lock.unlock()
    }
}
