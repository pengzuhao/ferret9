import Ferret9Core
import Foundation
import Testing

@Suite("EncryptedVault (AES-256-GCM) Tests")
struct VaultCryptoTests {
    private func tempVaultURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-v2-vault-\(UUID().uuidString)")
            .appendingPathComponent("vault.f9v")
    }

    @Test("Secrets are AES-256-GCM encrypted at rest and never appear in plaintext on disk")
    func encryptedAtRest() throws {
        let url = tempVaultURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let key = InMemoryKeyProvider()
        let vault = EncryptedVault(fileURL: url, keyProvider: key)
        try vault.add(StoredCredential(
            name: "prod-cf",
            kind: "cloudflare",
            detail: "生产 DNS",
            fingerprint: Fingerprint.make("super-secret-cf-token-9999"),
            approval: .writes,
            fields: ["api_token": "super-secret-cf-token-9999"],
            secrets: ["super-secret-cf-token-9999"]
        ))

        let rawOnDisk = try Data(contentsOf: url)
        #expect(rawOnDisk.prefix(4) == EncryptedVault.magic)
        let rawString = String(decoding: rawOnDisk, as: UTF8.self)
        #expect(!rawString.contains("super-secret-cf-token-9999"))
        #expect(!rawString.contains("prod-cf"))

        // Re-open with same key succeeds
        let reopened = EncryptedVault(fileURL: url, keyProvider: key)
        let rec = try reopened.record(name: "prod-cf")
        #expect(rec.fields["api_token"] == "super-secret-cf-token-9999")
        #expect(rec.approval == .writes)

        // Re-open with wrong key fails with crypto error
        let wrongVault = EncryptedVault(fileURL: url, keyProvider: InMemoryKeyProvider())
        #expect(throws: Ferret9Error.self) {
            _ = try wrongVault.list()
        }
    }

    @Test("Vault CRUD, detail clearing, rename, policy update, and concurrency")
    func vaultLifecycleAndConcurrency() async throws {
        let url = tempVaultURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let vault = EncryptedVault(fileURL: url, keyProvider: InMemoryKeyProvider())
        try vault.add(StoredCredential(
            name: "alpha",
            kind: "github",
            detail: "初始说明",
            fingerprint: "11223344",
            fields: ["token": "ghp_secret1234567890123456"],
            secrets: ["ghp_secret1234567890123456"]
        ))

        try vault.update(name: "alpha", detail: nil, clearDetail: true, kind: nil, rename: "beta", approval: .always)
        let summaries = try vault.list()
        #expect(summaries.count == 1)
        #expect(summaries[0].name == "beta")
        #expect(summaries[0].detail == "")
        #expect(summaries[0].approval == .always)

        await withTaskGroup(of: Void.self) { group in
            for i in 0..<20 {
                group.addTask {
                    try? vault.add(StoredCredential(
                        name: "item-\(i)",
                        kind: "github",
                        fingerprint: "fp-\(i)",
                        fields: ["token": "tok-\(i)-secret"],
                        secrets: ["tok-\(i)-secret"]
                    ))
                }
            }
        }
        #expect(try vault.count() == 21)
    }

    @Test("VaultBackup exports PBKDF2+AES-256-GCM .f9b archive, rejects wrong/tampered input, and restores cleanly")
    func encryptedBackupRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcVault = EncryptedVault(fileURL: dir.appendingPathComponent("src.f9v"), keyProvider: InMemoryKeyProvider())
        try srcVault.add(StoredCredential(
            name: "prod-k8s",
            kind: "kubeconfig",
            detail: "生产集群",
            fingerprint: "deadbeef12345678",
            approval: .always,
            fields: ["document": "apiVersion: v1\ntoken: backup-secret-token-7777\n"],
            secrets: ["backup-secret-token-7777"]
        ))

        // Rejects short passphrase
        #expect(throws: Ferret9Error.self) {
            _ = try VaultBackup.export(vault: srcVault, passphrase: "short", iterations: 20_000)
        }

        let archive = try VaultBackup.export(vault: srcVault, passphrase: "correct-horse-battery", iterations: 20_000)
        let archiveText = String(decoding: archive, as: UTF8.self)
        #expect(archiveText.contains(VaultBackup.formatName))
        #expect(!archiveText.contains("backup-secret-token-7777"))
        #expect(!archiveText.contains("prod-k8s"))

        let dstVault = EncryptedVault(fileURL: dir.appendingPathComponent("dst.f9v"), keyProvider: InMemoryKeyProvider())

        // Wrong passphrase fails
        #expect(throws: Ferret9Error.self) {
            _ = try VaultBackup.restore(data: archive, passphrase: "wrong-passphrase-123", into: dstVault)
        }

        // Tampered JSON iterations fails AAD check
        let tampered = Data(archiveText.replacingOccurrences(of: "20000", with: "20001").utf8)
        #expect(throws: Ferret9Error.self) {
            _ = try VaultBackup.restore(data: tampered, passphrase: "correct-horse-battery", into: dstVault)
        }

        // Valid restore succeeds
        let report1 = try VaultBackup.restore(data: archive, passphrase: "correct-horse-battery", into: dstVault, overwrite: false)
        #expect(report1.totalInBackup == 1)
        #expect(report1.imported == 1)
        #expect(report1.skippedExisting == 0)
        let restored = try dstVault.record(name: "prod-k8s")
        #expect(restored.detail == "生产集群")
        #expect(restored.approval == .always)
        #expect(restored.secrets.contains("backup-secret-token-7777"))

        // Second restore skips existing when overwrite=false, overwrites when overwrite=true
        let report2 = try VaultBackup.restore(data: archive, passphrase: "correct-horse-battery", into: dstVault, overwrite: false)
        #expect(report2.skippedExisting == 1)
        #expect(report2.imported == 0)

        let report3 = try VaultBackup.restore(data: archive, passphrase: "correct-horse-battery", into: dstVault, overwrite: true)
        #expect(report3.overwritten == 1)
    }

    @Test("SecureMemory zeroizes sensitive buffers and ProcessHardening disables core dumps")
    func memoryAndProcessHardening() throws {
        var sensitive = Data("top-secret-token-buffer-123456".utf8)
        #expect(!sensitive.isEmpty)
        SecureMemory.zeroize(&sensitive)
        #expect(sensitive.isEmpty)

        var out: String = ""
        var transient = Data("ephemeral-key-material".utf8)
        out = SecureMemory.withZeroized(&transient) { buf in
            String(decoding: buf, as: UTF8.self)
        }
        #expect(out == "ephemeral-key-material")
        #expect(transient.isEmpty)

        #expect(ProcessHardening.disableCoreDumps())
        #expect(ProcessHardening.isCoreDumpDisabled())

        let url = tempVaultURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let vault = EncryptedVault(fileURL: url, keyProvider: InMemoryKeyProvider())
        #expect(vault.isZeroResident)
        #expect(vault.keySealBackend == "in-memory")
    }
}
