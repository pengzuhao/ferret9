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
}
