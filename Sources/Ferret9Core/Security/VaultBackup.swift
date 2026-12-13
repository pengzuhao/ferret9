import CommonCrypto
import CryptoKit
import Foundation
import Security

public struct BackupImportReport: Codable, Equatable, Sendable {
    public var totalInBackup: Int
    public var imported: Int
    public var overwritten: Int
    public var skippedExisting: Int

    public init(totalInBackup: Int, imported: Int, overwritten: Int, skippedExisting: Int) {
        self.totalInBackup = totalInBackup
        self.imported = imported
        self.overwritten = overwritten
        self.skippedExisting = skippedExisting
    }
}

/// Passphrase-protected portable vault backup (`.f9b`) for safe Mac-to-Mac migration.
/// Uses PBKDF2-HMAC-SHA256 (600,000 iterations by default, OWASP 2023+ recommendation)
/// + AES-256-GCM authenticated encryption with KDF parameters bound via AAD.
public enum VaultBackup {
    public static let formatName = "ferret9-backup-v1"
    public static let defaultIterations: UInt32 = 600_000
    public static let minimumPassphraseLength = 8

    private struct Envelope: Codable {
        var format: String
        var kdf: String
        var iterations: UInt32
        var saltBase64: String
        var sealedBase64: String
        var credentialCount: Int
        var exportedAt: String
    }

    private struct Payload: Codable {
        var schemaVersion: Int
        var credentials: [StoredCredential]
    }

    public static func export(
        vault: EncryptedVault,
        passphrase: String,
        iterations: UInt32 = defaultIterations
    ) throws -> Data {
        guard passphrase.count >= minimumPassphraseLength else {
            throw Ferret9Error.invalid("备份口令至少需要 \(minimumPassphraseLength) 位字符")
        }
        guard iterations >= 10_000 else {
            throw Ferret9Error.invalid("PBKDF2 迭代次数过低")
        }

        let records = try vault.allRecords()
        var salt = Data(count: 32)
        let rc = salt.withUnsafeMutableBytes { buf in
            SecRandomCopyBytes(kSecRandomDefault, 32, buf.baseAddress!)
        }
        guard rc == errSecSuccess else {
            throw Ferret9Error.crypto("无法生成随机盐值（\(rc)）")
        }

        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: iterations)
        let payload = Payload(schemaVersion: 2, credentials: records)
        let plain = try JSONEncoder().encode(payload)
        let aad = makeAAD(format: formatName, iterations: iterations, salt: salt)

        let sealed: AES.GCM.SealedBox
        do {
            sealed = try AES.GCM.seal(plain, using: key, authenticating: aad)
        } catch {
            throw Ferret9Error.crypto("备份加密失败：\(error.localizedDescription)")
        }
        guard let combined = sealed.combined else {
            throw Ferret9Error.crypto("无法组装加密备份体")
        }

        let env = Envelope(
            format: formatName,
            kdf: "pbkdf2-hmac-sha256",
            iterations: iterations,
            saltBase64: salt.base64EncodedString(),
            sealedBase64: combined.base64EncodedString(),
            credentialCount: records.count,
            exportedAt: ISO8601DateFormatter().string(from: Date())
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(env)
    }

    public static func restore(
        data: Data,
        passphrase: String,
        into vault: EncryptedVault,
        overwrite: Bool = false
    ) throws -> BackupImportReport {
        guard !passphrase.isEmpty else {
            throw Ferret9Error.invalid("请输入备份口令")
        }
        let env: Envelope
        do {
            env = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw Ferret9Error.invalid("不是有效的 Ferret9 加密备份文件（.f9b）")
        }
        guard env.format == formatName, env.kdf == "pbkdf2-hmac-sha256" else {
            throw Ferret9Error.invalid("不支持的备份格式：\(env.format)")
        }
        guard env.iterations >= 10_000,
              let salt = Data(base64Encoded: env.saltBase64), salt.count >= 16,
              let combined = Data(base64Encoded: env.sealedBase64) else {
            throw Ferret9Error.invalid("备份文件头已损坏")
        }

        let key = try deriveKey(passphrase: passphrase, salt: salt, iterations: env.iterations)
        let aad = makeAAD(format: env.format, iterations: env.iterations, salt: salt)

        let plain: Data
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            plain = try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw Ferret9Error.crypto("备份口令错误或备份文件已被篡改")
        }

        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: plain)
        } catch {
            throw Ferret9Error.crypto("备份数据解包失败：\(error.localizedDescription)")
        }

        let existingNames = Set((try vault.list()).map(\.name))
        var imported = 0
        var overwritten = 0
        var skipped = 0

        for item in payload.credentials {
            if existingNames.contains(item.name) {
                if overwrite {
                    try vault.upsert(item)
                    overwritten += 1
                } else {
                    skipped += 1
                }
            } else {
                try vault.add(item)
                imported += 1
            }
        }

        return BackupImportReport(
            totalInBackup: payload.credentials.count,
            imported: imported,
            overwritten: overwritten,
            skippedExisting: skipped
        )
    }

    private static func makeAAD(format: String, iterations: UInt32, salt: Data) -> Data {
        var out = Data("\(format):pbkdf2-hmac-sha256:\(iterations):".utf8)
        out.append(salt)
        return out
    }

    private static func deriveKey(passphrase: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let passData = Data(passphrase.utf8)
        var derived = Data(count: 32)
        let status: Int32 = derived.withUnsafeMutableBytes { outBuf in
            salt.withUnsafeBytes { saltBuf in
                passData.withUnsafeBytes { passBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passBuf.bindMemory(to: Int8.self).baseAddress,
                        passData.count,
                        saltBuf.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        outBuf.bindMemory(to: UInt8.self).baseAddress,
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw Ferret9Error.crypto("PBKDF2 密钥派生失败（\(status)）")
        }
        return SymmetricKey(data: derived)
    }
}
