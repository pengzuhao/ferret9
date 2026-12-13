import Darwin
import Foundation

/// Structured JSONL audit store supporting both high-safety append (0700 dir / 0600 file)
/// and reverse-chronological filtered queries for CLI (`ferret9 audit`) and SwiftUI App.
public final class AuditStore: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(directory: URL) {
        self.directory = directory
    }

    public func append(_ entry: AuditEntry, secrets: [String] = []) {
        var clean = entry
        clean.command = Redactor.redact(entry.command, secrets: secrets, maxLength: 1000)
        clean.outputPreview = Redactor.redact(entry.outputPreview, secrets: secrets, maxLength: 2000)

        guard var line = try? encoder.encode(clean) else { return }
        line.append(UInt8(ascii: "\n"))

        lock.lock()
        defer { lock.unlock() }

        do {
            try SecureFile.ensurePrivateDirectory(directory, mode: 0o700)
            let file = directory.appendingPathComponent(Self.dayStamp()).appendingPathExtension("jsonl")
            let fd = Darwin.open(file.path, O_CREAT | O_WRONLY | O_APPEND | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return }
            defer { _ = Darwin.close(fd) }
            _ = Darwin.fchmod(fd, 0o600)

            line.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < raw.count {
                    let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                    if n < 0 {
                        if errno == EINTR { continue }
                        break
                    }
                    written += n
                }
            }
        } catch {
            fputs("审计写入失败：\(error.localizedDescription)\n", stderr)
        }
    }

    public func query(
        limit: Int = 100,
        credential: String? = nil,
        session: String? = nil,
        onlyWrites: Bool = false
    ) -> [AuditEntry] {
        lock.lock()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        lock.unlock()

        let jsonlFiles = files
            .filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent } // Newest day first

        var results: [AuditEntry] = []
        let cap = max(1, min(limit, 1000))

        for file in jsonlFiles {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true).reversed()
            for rawLine in lines {
                guard let data = rawLine.data(using: .utf8),
                      let entry = decodeEntry(data) else { continue }
                if let credential, !credential.isEmpty, entry.credential != credential { continue }
                if let session, !session.isEmpty, entry.session != session { continue }
                if onlyWrites && !entry.writeOperation { continue }
                results.append(entry)
                if results.count >= cap { return results }
            }
        }
        return results
    }

    /// Supports both v2 `AuditEntry` and legacy v1 audit lines seamlessly!
    private func decodeEntry(_ data: Data) -> AuditEntry? {
        if let v2 = try? decoder.decode(AuditEntry.self, from: data) {
            return v2
        }
        // Legacy v1 format fallback
        struct LegacyEntry: Decodable {
            var time, session, name, kind, command: String
            var reviewed: Bool
            var writeOperation: Bool?
            var status: Int32
            var output: String
        }
        if let old = try? decoder.decode(LegacyEntry.self, from: data) {
            return AuditEntry(
                id: "v1-\(old.time)-\(old.name)",
                time: old.time,
                action: "exec",
                session: old.session,
                credential: old.name,
                kind: old.kind,
                command: old.command,
                reviewed: old.reviewed,
                writeOperation: old.writeOperation ?? false,
                approvedByHuman: false,
                blocked: old.output.contains("输出已拦截"),
                status: old.status,
                durationMs: 0,
                outputPreview: old.output
            )
        }
        return nil
    }

    public static func dayStamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
