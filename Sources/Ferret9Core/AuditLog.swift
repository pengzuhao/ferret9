import Darwin
import Foundation

/// Structured JSONL audit logger with precompiled secret-redaction patterns.
/// Used both by CLI (`~/.ferret9/audit/<day>.jsonl`) and by the daemon
/// (`/var/db/ferret9/audit/<day>.jsonl`) for tamper-resistant material/mutation trails.
public enum AuditLog {
    public struct Entry: Codable, Equatable, Sendable {
        public var time: String
        public var session: String
        public var name: String
        public var kind: String
        public var command: String
        public var reviewed: Bool
        public var writeOperation: Bool?
        public var status: Int32
        public var output: String

        public init(
            time: String,
            session: String,
            name: String,
            kind: String,
            command: String,
            reviewed: Bool,
            writeOperation: Bool? = nil,
            status: Int32,
            output: String
        ) {
            self.time = time
            self.session = session
            self.name = name
            self.kind = kind
            self.command = command
            self.reviewed = reviewed
            self.writeOperation = writeOperation
            self.status = status
            self.output = output
        }
    }

    public struct ServiceEvent: Codable, Equatable, Sendable {
        public var time: String
        public var action: String
        public var credential: String
        public var peerUID: UInt32?
        public var peerPID: Int32?
        public var peerPath: String?
        public var allowed: Bool
        public var reason: String

        public init(
            time: String = Fingerprint.stamp(),
            action: String,
            credential: String,
            peerUID: UInt32? = nil,
            peerPID: Int32? = nil,
            peerPath: String? = nil,
            allowed: Bool,
            reason: String
        ) {
            self.time = time
            self.action = action
            self.credential = credential
            self.peerUID = peerUID
            self.peerPID = peerPID
            self.peerPath = peerPath
            self.allowed = allowed
            self.reason = reason
        }
    }

    private static let writeLock = NSLock()

    private static let sensitiveRegexes: [NSRegularExpression] = [
        "LTAI[A-Za-z0-9]{8,}",
        "AKID[A-Za-z0-9]{8,}",
        "AKIA[A-Z0-9]{16}",
        "ASIA[A-Z0-9]{16}",
        "gh[pousr]_[A-Za-z0-9]{16,}",
        "github_pat_[A-Za-z0-9_]{20,}",
        "sk-[A-Za-z0-9_-]{16,}",
        "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
        "client-key-data:\\s*[A-Za-z0-9+/=]{24,}",
        "Authorization:\\s*Bearer\\s+[A-Za-z0-9._-]{12,}",
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ferret9", isDirectory: true)
            .appendingPathComponent("audit", isDirectory: true)
    }

    public static func containsSensitivePattern(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return sensitiveRegexes.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    public static func redact(_ text: String, secrets: [String] = [], maxLength: Int = 2000) -> String {
        var s = text
        for secret in secrets where secret.count >= 6 {
            s = s.replacingOccurrences(of: secret, with: "[已脱敏]")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if home.count > 1 {
            s = s.replacingOccurrences(of: home, with: "~")
        }
        for regex in sensitiveRegexes {
            let range = NSRange(s.startIndex..., in: s)
            s = regex.stringByReplacingMatches(in: s, range: range, withTemplate: "[已脱敏]")
        }
        if s.count > maxLength {
            s = String(s.prefix(maxLength)) + "…(已截断)"
        }
        return s
    }

    public static func record(_ entry: Entry, root: URL = directory, secrets: [String] = []) {
        var sanitized = entry
        sanitized.command = redact(entry.command, secrets: secrets)
        sanitized.output = redact(entry.output, secrets: secrets)
        appendJSONLine(sanitized, in: root)
    }

    public static func recordServiceEvent(_ event: ServiceEvent, root: URL) {
        appendJSONLine(event, in: root)
    }

    public static func dayStamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private static func appendJSONLine<T: Encodable>(_ value: T, in root: URL) {
        guard var line = try? JSONEncoder().encode(value) else { return }
        line.append(UInt8(ascii: "\n"))

        writeLock.lock()
        defer { writeLock.unlock() }

        do {
            try SecureFile.ensurePrivateDirectory(root, mode: 0o700)
            let file = root.appendingPathComponent(dayStamp()).appendingPathExtension("jsonl")
            let fd = Darwin.open(file.path, O_CREAT | O_WRONLY | O_APPEND | O_NOFOLLOW, 0o600)
            guard fd >= 0 else {
                throw Ferret9Error.unavailable(String(cString: strerror(errno)))
            }
            defer { _ = Darwin.close(fd) }
            _ = Darwin.fchmod(fd, 0o600)

            try line.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < raw.count {
                    let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw Ferret9Error.unavailable(String(cString: strerror(errno)))
                    }
                    written += n
                }
            }
        } catch {
            fputs("审计写入失败：\(error.localizedDescription)\n", stderr)
        }
    }
}
