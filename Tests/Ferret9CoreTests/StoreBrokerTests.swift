import Ferret9Core
import Foundation
import Testing

@Suite("Store, Broker & GrantVerifier Tests")
struct StoreBrokerTests {
    private func makeTempDir(_ prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Broker CRUD, detail clearing, rename, and replace after rename")
    func brokerLifecycleAndReplaceAfterRename() throws {
        let root = makeTempDir("ferret9-broker")
        defer { try? FileManager.default.removeItem(at: root) }

        let store = Store(directory: root)
        let broker = Broker(store: store, authorize: { _, _ in true })

        let cf1 = "accounts:\n  - name: lab\n    api-token: placeholder-token-0001\n"
        let added = broker.handle(.addInline(
            name: "config-lab",
            label: "config.yaml",
            contentBase64: Data(cf1.utf8).base64EncodedString(),
            origin: nil,
            overrideName: nil,
            overrideKind: nil,
            overrideDetail: "初始说明",
            authorization: "ok"
        ))
        #expect(added.ok)
        #expect(added.credentials.count == 1)
        #expect(added.credentials[0].detail == "初始说明")

        // List must not leak secrets
        let listedRaw = try JSONEncoder().encode(broker.handle(.list))
        #expect(!String(decoding: listedRaw, as: UTF8.self).contains("placeholder-token"))

        // Clear detail explicitly
        let cleared = broker.handle(.update(
            name: "config-lab",
            detail: nil,
            clearDetail: true,
            kind: nil,
            rename: nil,
            authorization: "ok"
        ))
        #expect(cleared.ok)
        #expect(cleared.credentials.first?.detail == "")

        // Rename to a custom name
        let renamed = broker.handle(.update(
            name: "config-lab",
            detail: "生产 Cloudflare",
            clearDetail: false,
            kind: nil,
            rename: "prod-cf",
            authorization: "ok"
        ))
        #expect(renamed.ok)
        #expect(renamed.credentials.contains { $0.name == "prod-cf" && $0.detail == "生产 Cloudflare" })

        // Replace using a DIFFERENT filename (must succeed without requiring candidate name == "prod-cf"!)
        let cf2 = "accounts:\n  - name: rotated\n    api-token: placeholder-token-0002\n"
        let replaced = broker.handle(.updateInline(
            name: "prod-cf",
            candidateName: nil,
            label: "new-cf-token.yaml",
            contentBase64: Data(cf2.utf8).base64EncodedString(),
            origin: nil,
            authorization: "ok"
        ))
        #expect(replaced.ok)
        let mat = broker.handle(.material(name: "prod-cf"))
        #expect(mat.ok)
        #expect(mat.material?.fields["api_token"] == "placeholder-token-0002")
        // Preserves user's curated detail when replacing secret
        #expect(broker.handle(.list).credentials.first?.detail == "生产 Cloudflare")
    }

    @Test("Store rejects path traversal and survives corrupted json files")
    func storeResilienceAndValidation() throws {
        let root = makeTempDir("ferret9-resilient")
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(!Store.accepts("a..b", max: 80))
        #expect(!Store.accepts("../escape", max: 80))
        #expect(!Store.accepts("a/b", max: 80))
        #expect(Store.accepts("实验室-prod_01", max: 80))

        let store = Store(directory: root)
        let broker = Broker(store: store, authorize: { _, _ in true })
        let cf = "accounts:\n  - name: lab\n    api-token: placeholder-token-0001\n"
        _ = broker.handle(.addInline(
            name: "config-lab",
            label: "config.yaml",
            contentBase64: Data(cf.utf8).base64EncodedString(),
            origin: nil,
            overrideName: nil,
            overrideKind: nil,
            overrideDetail: nil,
            authorization: "ok"
        ))

        // Drop a corrupted JSON file in the store directory
        let corrupt = root.appendingPathComponent("broken.json")
        try Data("{not valid json".utf8).write(to: corrupt)

        let listRes = broker.handle(.list)
        #expect(listRes.ok)
        #expect(listRes.credentials.count == 1)
        #expect(listRes.credentials[0].name == "config-lab")
    }

    @Test("Store handles concurrent writes safely without corruption")
    func storeConcurrentWrites() async throws {
        let root = makeTempDir("ferret9-concurrent")
        defer { try? FileManager.default.removeItem(at: root) }

        let store = Store(directory: root)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<20 {
                group.addTask {
                    let payload = try! JSONSerialization.data(withJSONObject: ["token": "tok-\(i)-secret"])
                    let item = PreparedCredential(
                        name: "cred-\(i)",
                        kind: "github",
                        detail: "detail-\(i)",
                        fingerprint: Fingerprint.make("tok-\(i)"),
                        payload: payload,
                        secrets: ["tok-\(i)-secret"]
                    )
                    try? store.add(item)
                }
            }
        }
        let items = try store.list()
        #expect(items.count == 20)
    }

    @Test("GrantVerifier respects custom root, binds UID, enforces single-use and sweeps expired grants")
    func grantVerifierSecurity() throws {
        let root = makeTempDir("ferret9-grants")
        defer { try? FileManager.default.removeItem(at: root) }
        let grantsDir = root.appendingPathComponent("grants", isDirectory: true)
        try FileManager.default.createDirectory(at: grantsDir, withIntermediateDirectories: true)

        let validToken = String(repeating: "a", count: 32)
        let expiredToken = String(repeating: "b", count: 32)
        let multiToken = String(repeating: "c", count: 32)

        let now = Date()
        try JSONEncoder().encode(GrantPayload(expiry: now.addingTimeInterval(300).timeIntervalSince1970, uses: 1, uid: 501))
            .write(to: grantsDir.appendingPathComponent(validToken))
        try JSONEncoder().encode(GrantPayload(expiry: now.addingTimeInterval(-10).timeIntervalSince1970, uses: 1, uid: 501))
            .write(to: grantsDir.appendingPathComponent(expiredToken))
        try JSONEncoder().encode(GrantPayload(expiry: now.addingTimeInterval(300).timeIntervalSince1970, uses: 2, uid: 501))
            .write(to: grantsDir.appendingPathComponent(multiToken))

        let verifier = GrantVerifier(root: root, now: { now })

        // Wrong UID must fail without consuming token
        #expect(!verifier.consume(token: validToken, peerUID: 502))
        // Correct UID succeeds once, then token is deleted (no replay!)
        #expect(verifier.consume(token: validToken, peerUID: 501))
        #expect(!verifier.consume(token: validToken, peerUID: 501))

        // Expired token must have been swept automatically
        #expect(!FileManager.default.fileExists(atPath: grantsDir.appendingPathComponent(expiredToken).path))

        // Multi-use token works exactly 2 times
        #expect(verifier.consume(token: multiToken, peerUID: 501))
        #expect(verifier.consume(token: multiToken, peerUID: 501))
        #expect(!verifier.consume(token: multiToken, peerUID: 501))
    }
}
