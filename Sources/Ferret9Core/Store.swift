import Darwin
import Foundation

public struct StoredCredential: Equatable, Sendable {
    public var name: String
    public var kind: String
    public var fields: [String: String]
    public var secrets: [String]

    public init(name: String, kind: String, fields: [String: String], secrets: [String]) {
        self.name = name
        self.kind = kind
        self.fields = fields
        self.secrets = secrets
    }
}

/// Thread-safe, crash-resilient, backward-compatible credential store.
/// All mutations and reads serialize through an internal queue and write files
/// atomically with `0600` permissions.
public final class Store: @unchecked Sendable {
    public let directory: URL
    private let queue = DispatchQueue(label: "com.ferret9.store")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(directory: URL) {
        self.directory = directory
    }

    public func list() throws -> [CredentialSummary] {
        try queue.sync {
            try loadRecordsLocked().map(\.summary).sorted { $0.name < $1.name }
        }
    }

    public func add(_ item: PreparedCredential, source: String? = nil) throws {
        try queue.sync {
            try validateName(item.name)
            try validateKind(item.kind)
            let file = recordURL(item.name)
            guard !FileManager.default.fileExists(atPath: file.path) else {
                throw Ferret9Error.exists(item.name)
            }
            var rec = Record(item: item, added: Fingerprint.stamp())
            rec.source = source
            try writeRecordLocked(rec, to: file)
        }
    }

    public func update(
        name: String,
        detail: String?,
        clearDetail: Bool = false,
        kind: String?,
        rename: String?,
        item: PreparedCredential?,
        source: String? = nil
    ) throws {
        try queue.sync {
            try validateName(name)
            var rec = try readRecordLocked(name)

            if clearDetail {
                rec.detail = ""
            } else if let detail {
                rec.detail = detail
            }

            if let item {
                rec.kind = item.kind
                rec.fingerprint = item.fingerprint
                rec.payload = item.payload
                rec.secrets = item.secrets
                if detail == nil && !clearDetail && rec.detail.isEmpty {
                    rec.detail = item.detail
                }
                if let source, !source.isEmpty {
                    rec.source = source
                }
            }

            // Explicit kind override takes precedence even when replacing item payload.
            if let kind {
                try validateKind(kind)
                rec.kind = kind
            }

            if let rename, rename != name {
                try validateName(rename)
                let target = recordURL(rename)
                guard !FileManager.default.fileExists(atPath: target.path) else {
                    throw Ferret9Error.exists(rename)
                }
                rec.name = rename
                try writeRecordLocked(rec, to: target)
                do {
                    try FileManager.default.removeItem(at: recordURL(name))
                } catch {
                    // Roll back new file if old file could not be removed.
                    try? FileManager.default.removeItem(at: target)
                    throw error
                }
                return
            }

            try writeRecordLocked(rec, to: recordURL(name))
        }
    }

    public func delete(name: String) throws {
        try queue.sync {
            try validateName(name)
            let file = recordURL(name)
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw Ferret9Error.notFound(name)
            }
            try FileManager.default.removeItem(at: file)
        }
    }

    public func record(name: String) throws -> StoredCredential {
        try queue.sync {
            try validateName(name)
            return try readRecordLocked(name).stored
        }
    }

    public func secrets() throws -> [String] {
        try queue.sync {
            try loadRecordsLocked().flatMap(\.secrets)
        }
    }

    public static func accepts(_ value: String, max: Int) -> Bool {
        guard !value.isEmpty, value.count <= max, !value.contains("..") else { return false }
        return value.range(of: "^[\\p{L}\\p{N}][\\p{L}\\p{N}._-]*$", options: .regularExpression) != nil
    }

    private func loadRecordsLocked() throws -> [Record] {
        try SecureFile.ensurePrivateDirectory(directory, mode: 0o700)
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }

        var result: [Record] = []
        result.reserveCapacity(files.count)
        for file in files {
            do {
                let data = try Data(contentsOf: file)
                let rec = try decoder.decode(Record.self, from: data)
                result.append(rec)
            } catch {
                // Do not let a single corrupted file take down the entire vault.
                fputs("ferret9: 跳过损坏的记录文件 \(file.lastPathComponent): \(error.localizedDescription)\n", stderr)
            }
        }
        return result
    }

    private func readRecordLocked(_ name: String) throws -> Record {
        let file = recordURL(name)
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw Ferret9Error.notFound(name)
        }
        let data = try Data(contentsOf: file)
        return try decoder.decode(Record.self, from: data)
    }

    private func writeRecordLocked(_ record: Record, to file: URL) throws {
        let data = try encoder.encode(record)
        try SecureFile.writePrivateAtomic(data, to: file)
    }

    private func recordURL(_ name: String) -> URL {
        directory.appendingPathComponent(name).appendingPathExtension("json")
    }

    private func validateName(_ name: String) throws {
        guard Self.accepts(name, max: 80) else {
            throw Ferret9Error.invalid("名称只能用字母、数字、. _ -，且不能包含 ..")
        }
    }

    private func validateKind(_ kind: String) throws {
        guard Self.accepts(kind, max: 40) else {
            throw Ferret9Error.invalid("类型只能用字母、数字、. _ -")
        }
    }
}

/// Backward-compatible on-disk format matching existing `/var/db/ferret9/*.json` files.
private struct Record: Codable {
    var name: String
    var kind: String
    var detail: String
    var fingerprint: String
    var added: String
    var source: String?
    var payload: Data
    var secrets: [String]

    init(item: PreparedCredential, added: String) {
        self.name = item.name
        self.kind = item.kind
        self.detail = item.detail
        self.fingerprint = item.fingerprint
        self.added = added
        self.payload = item.payload
        self.secrets = item.secrets
    }

    var summary: CredentialSummary {
        CredentialSummary(
            name: name,
            kind: kind,
            detail: detail,
            fingerprint: fingerprint,
            added: added,
            source: source
        )
    }

    var stored: StoredCredential {
        let fields = (try? JSONSerialization.jsonObject(with: payload)) as? [String: String] ?? [:]
        return StoredCredential(name: name, kind: kind, fields: fields, secrets: secrets)
    }
}
