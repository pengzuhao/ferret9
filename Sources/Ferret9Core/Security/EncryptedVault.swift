import CryptoKit
import Darwin
import Foundation

/// AES-256-GCM authenticated encrypted vault stored as a single atomic 0600 file (`vault.f9v`).
/// Format: 4-byte magic `"F9V2"` + CryptoKit AES.GCM.SealedBox.combined (12B nonce + ciphertext + 16B tag).
/// Thread-safe via a dedicated serial queue. Zero plaintext secrets ever touch disk!
public final class EncryptedVault: @unchecked Sendable {
    public static let magic = Data("F9V2".utf8)

    public let fileURL: URL
    private let keyProvider: any MasterKeyProvider
    private let queue = DispatchQueue(label: "com.ferret9.vault")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var cachedKey: SymmetricKey?
    private var records: [String: StoredCredential] = [:]
    private var loaded = false
    private var loadedFileSignature: (mtime: TimeInterval, size: UInt64, inode: UInt64)?

    private struct VaultEnvelope: Codable {
        var schemaVersion: Int
        var updatedAt: String
        var credentials: [StoredCredential]
    }

    public init(fileURL: URL, keyProvider: any MasterKeyProvider) {
        self.fileURL = fileURL
        self.keyProvider = keyProvider
    }

    public func list() throws -> [CredentialSummary] {
        try queue.sync {
            try ensureLoadedLocked()
            return records.values.map(\.summary).sorted { $0.name < $1.name }
        }
    }

    public func count() throws -> Int {
        try queue.sync {
            try ensureLoadedLocked()
            return records.count
        }
    }

    public func record(name: String) throws -> StoredCredential {
        try queue.sync {
            try ensureLoadedLocked()
            try Self.validateName(name)
            guard let item = records[name] else { throw Ferret9Error.notFound(name) }
            return item
        }
    }

    public func allSecrets() throws -> [String] {
        try queue.sync {
            try ensureLoadedLocked()
            return records.values.flatMap(\.secrets)
        }
    }

    /// Returns all stored records for encrypted backup export inside `ferret9d`.
    public func allRecords() throws -> [StoredCredential] {
        try queue.sync {
            try ensureLoadedLocked()
            return records.values.sorted { $0.name < $1.name }
        }
    }

    public func add(_ item: StoredCredential) throws {
        try queue.sync {
            try ensureLoadedLocked()
            try Self.validateName(item.name)
            try Self.validateKind(item.kind)
            guard records[item.name] == nil else {
                throw Ferret9Error.exists(item.name)
            }
            records[item.name] = item
            try saveLocked()
        }
    }

    /// Upserts a record (used by v1 migration when `--overwrite` is enabled).
    public func upsert(_ item: StoredCredential) throws {
        try queue.sync {
            try ensureLoadedLocked()
            try Self.validateName(item.name)
            try Self.validateKind(item.kind)
            records[item.name] = item
            try saveLocked()
        }
    }

    public func update(
        name: String,
        detail: String?,
        clearDetail: Bool = false,
        kind: String?,
        rename: String?,
        approval: ApprovalPolicy? = nil,
        tags: [String]? = nil
    ) throws {
        try queue.sync {
            try ensureLoadedLocked()
            try Self.validateName(name)
            guard var rec = records[name] else { throw Ferret9Error.notFound(name) }

            if clearDetail {
                rec.detail = ""
            } else if let detail {
                rec.detail = detail
            }
            if let kind, !kind.isEmpty {
                try Self.validateKind(kind)
                rec.kind = kind
            }
            if let approval {
                rec.approval = approval
            }
            if let tags {
                rec.tags = tags
            }

            if let rename, !rename.isEmpty, rename != name {
                try Self.validateName(rename)
                guard records[rename] == nil else { throw Ferret9Error.exists(rename) }
                rec.name = rename
                records.removeValue(forKey: name)
                records[rename] = rec
            } else {
                records[name] = rec
            }
            try saveLocked()
        }
    }

    public func replace(name: String, with replacement: PreparedCredential, origin: String? = nil) throws {
        try queue.sync {
            try ensureLoadedLocked()
            try Self.validateName(name)
            guard var rec = records[name] else { throw Ferret9Error.notFound(name) }

            rec.kind = replacement.kind
            rec.fingerprint = replacement.fingerprint
            rec.fields = replacement.fields
            rec.secrets = replacement.secrets
            if rec.detail.isEmpty {
                rec.detail = replacement.detail
            }
            if let origin, !origin.isEmpty {
                rec.source = origin
            }
            records[name] = rec
            try saveLocked()
        }
    }

    public func delete(name: String) throws {
        try queue.sync {
            try ensureLoadedLocked()
            try Self.validateName(name)
            guard records.removeValue(forKey: name) != nil else {
                throw Ferret9Error.notFound(name)
            }
            try saveLocked()
        }
    }

    public static func accepts(_ value: String, max: Int) -> Bool {
        guard !value.isEmpty, value.count <= max, !value.contains("..") else { return false }
        return value.range(of: "^[\\p{L}\\p{N}][\\p{L}\\p{N}._-]*$", options: .regularExpression) != nil
    }

    public static func validateName(_ name: String) throws {
        guard accepts(name, max: 80) else {
            throw Ferret9Error.invalid("名称只能用字母、数字、. _ -，且不能包含 ..")
        }
    }

    public static func validateKind(_ kind: String) throws {
        guard accepts(kind, max: 40) else {
            throw Ferret9Error.invalid("类型只能用字母、数字、. _ -")
        }
    }

    // MARK: - Private Encrypted Persistence

    private func masterKeyLocked() throws -> SymmetricKey {
        if let cachedKey { return cachedKey }
        let key = try keyProvider.loadOrCreateKey()
        cachedKey = key
        return key
    }

    private func currentFileSignature() -> (mtime: TimeInterval, size: UInt64, inode: UInt64)? {
        var st = stat()
        guard stat(fileURL.path, &st) == 0 else { return nil }
        let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        return (mtime, UInt64(st.st_size), UInt64(st.st_ino))
    }

    private func ensureLoadedLocked() throws {
        let diskSig = currentFileSignature()
        if loaded {
            let same = (diskSig?.mtime == loadedFileSignature?.mtime)
                && (diskSig?.size == loadedFileSignature?.size)
                && (diskSig?.inode == loadedFileSignature?.inode)
            if same { return }
        }
        guard diskSig != nil else {
            records = [:]
            loadedFileSignature = nil
            loaded = true
            return
        }
        let raw = try Data(contentsOf: fileURL)
        guard raw.count > Self.magic.count, raw.prefix(Self.magic.count) == Self.magic else {
            throw Ferret9Error.crypto("Vault 文件格式无效或已损坏")
        }
        let key = try masterKeyLocked()
        do {
            let sealed = try AES.GCM.SealedBox(combined: raw.dropFirst(Self.magic.count))
            let plaintext = try AES.GCM.open(sealed, using: key)
            let envelope = try decoder.decode(VaultEnvelope.self, from: plaintext)
            records = Dictionary(uniqueKeysWithValues: envelope.credentials.map { ($0.name, $0) })
            loadedFileSignature = currentFileSignature()
            loaded = true
        } catch {
            throw Ferret9Error.crypto("Vault 解密失败：\(error.localizedDescription)")
        }
    }

    private func saveLocked() throws {
        let key = try masterKeyLocked()
        let envelope = VaultEnvelope(
            schemaVersion: 2,
            updatedAt: Fingerprint.stamp(),
            credentials: records.values.sorted { $0.name < $1.name }
        )
        let plaintext = try encoder.encode(envelope)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw Ferret9Error.crypto("AES-GCM 封装失败")
        }
        var out = Self.magic
        out.append(combined)
        try SecureFile.writePrivateAtomic(out, to: fileURL)
        loadedFileSignature = currentFileSignature()
    }
}
