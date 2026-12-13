import Ferret9Core
import Foundation
import Testing

@Suite("V1Migrator, Native AgentGuard, MCPServer & CLIParser Tests")
struct MigrationGuardMCPTests {
    @Test("V1Migrator losslessly migrates v1 JSON records into encrypted v2 vault and enriches secrets")
    func v1MigrationLosslessAndVerified() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-migrate-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let v1Dir = root.appendingPathComponent("v1", isDirectory: true)
        try FileManager.default.createDirectory(at: v1Dir, withIntermediateDirectories: true)

        // Write two realistic v1 JSON records (exact v0.x schema)
        let kubePayload = try JSONSerialization.data(withJSONObject: [
            "format": "kubeconfig",
            "context": "prod-ack",
            "document": "apiVersion: v1\nkind: Config\nusers:\n- user:\n    token: v1-kube-secret-token-8888\n",
        ])
        let v1Kube: [String: Any] = [
            "name": "prod-k8s",
            "kind": "kubeconfig",
            "detail": "生产 ACK",
            "fingerprint": "aabbccdd11223344",
            "added": "2026-11-20T00:00:00Z",
            "source": "/Users/test/.kube/prod",
            "payload": kubePayload.base64EncodedString(),
            "secrets": [String](),
        ]
        try JSONSerialization.data(withJSONObject: v1Kube)
            .write(to: v1Dir.appendingPathComponent("prod-k8s.json"))

        let aliPayload = try JSONSerialization.data(withJSONObject: [
            "format": "aliyun",
            "profile": "default",
            "region": "cn-shanghai",
            "access_key_id": "LTAIv1example0001",
            "access_key_secret": "v1-aliyun-secret-9999",
        ])
        let v1Ali: [String: Any] = [
            "name": "ali-dns",
            "kind": "aliyun",
            "detail": "阿里云企业账号 DNS 读写",
            "fingerprint": "556677889900aabb",
            "added": "2026-12-01T00:00:00Z",
            "payload": aliPayload.base64EncodedString(),
            "secrets": ["LTAIv1example0001", "v1-aliyun-secret-9999"],
        ]
        try JSONSerialization.data(withJSONObject: v1Ali)
            .write(to: v1Dir.appendingPathComponent("ali-dns.json"))

        let v2Vault = EncryptedVault(fileURL: root.appendingPathComponent("v2/vault.f9v"), keyProvider: InMemoryKeyProvider())
        let report = try V1Migrator.migrate(from: v1Dir, into: v2Vault)
        #expect(report.totalFound == 2)
        #expect(report.imported == 2)
        #expect(report.failed.isEmpty)
        #expect(report.verifiedFingerprints == 2)

        // Verify kubeconfig secret enrichment & detail preservation
        let migratedKube = try v2Vault.record(name: "prod-k8s")
        #expect(migratedKube.detail == "生产 ACK")
        #expect(migratedKube.fingerprint == "aabbccdd11223344")
        #expect(migratedKube.secrets.contains("v1-kube-secret-token-8888"))

        // Idempotent second run skips already-migrated items
        let second = try V1Migrator.migrate(from: v1Dir, into: v2Vault, overwrite: false)
        #expect(second.imported == 0)
        #expect(second.skippedExisting == 2)

        // Source v1 files remain untouched for safe rollback
        #expect(FileManager.default.fileExists(atPath: v1Dir.appendingPathComponent("prod-k8s.json").path))
    }

    @Test("Native Swift AgentGuard blocks bypass chains, $HOME, substitutions, and allows ferret9 run")
    func nativeAgentGuard() throws {
        let home = "/Users/tester"
        #expect(AgentGuard.isProtectedPath("/Users/tester/.kube/config", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.ferret9/.master.key", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.ferret9/vault.f9v", home: home))
        #expect(AgentGuard.isProtectedPath("$HOME/.ferret9/audit/2026-12-13.jsonl", home: home))
        #expect(AgentGuard.isProtectedPath(".ferret9/.master.key", home: home))
        #expect(AgentGuard.isProtectedPath("$HOME/.aws/credentials", home: home))
        #expect(AgentGuard.isProtectedPath("${HOME}/.ssh/id_rsa", home: home))
        #expect(!AgentGuard.isProtectedPath("/Users/tester/.ssh/id_ed25519.pub", home: home))
        #expect(!AgentGuard.isProtectedPath("/Users/tester/notes.txt", home: home))

        #expect(AgentGuard.isCommandBlocked("kubectl get ns", home: home))
        #expect(AgentGuard.isCommandBlocked("tccli tke DescribeClusters", home: home))
        #expect(AgentGuard.isCommandBlocked("cat ~/.ferret9/.master.key", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 policy prod-k8s never", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 approve abc123", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 delete prod-k8s", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 replace prod-k8s /tmp/x", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 daemon uninstall", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 --socket /tmp/evil.sock list", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 run prod-k8s -- cat ~/.ferret9/.master.key", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 list && cat ~/.ssh/id_rsa", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 list; kubectl get secrets", home: home))
        #expect(AgentGuard.isCommandBlocked("ferret9 list $(cat ~/.ssh/id_rsa)", home: home))
        #expect(AgentGuard.isCommandBlocked("bash -c 'kubectl get pods'", home: home))
        #expect(AgentGuard.isCommandBlocked("cd ~ && cat .kube/config", home: home))

        #expect(!AgentGuard.isCommandBlocked("ferret9 list", home: home))
        #expect(!AgentGuard.isCommandBlocked("ferret9 --json list", home: home))
        #expect(!AgentGuard.isCommandBlocked("ferret9 doctor", home: home))
        #expect(!AgentGuard.isCommandBlocked("ferret9 audit", home: home))
        #expect(!AgentGuard.isCommandBlocked("ferret9 run prod-k8s -- kubectl get ns", home: home))
        #expect(!AgentGuard.isCommandBlocked("ferret9 run prod-k8s -- kubectl get ns -o json | jq .", home: home))
    }

    @Test("MCPServer handles initialize and tools/list JSON-RPC 2.0 requests")
    func mcpServerHandshake() throws {
        let initReq = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#.utf8)
        let initResp = try #require(MCPServer.handleMessage(initReq, socketPath: "/tmp/unused.sock"))
        #expect(initResp.contains("\"name\":\"ferret9\""))

        let listReq = Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#.utf8)
        let listResp = try #require(MCPServer.handleMessage(listReq, socketPath: "/tmp/unused.sock"))
        #expect(listResp.contains("list_credentials"))
        #expect(listResp.contains("run_with_credential"))
    }

    @Test("CLIParser preserves target flags after -- and parses v2 commands")
    func cliParserV2() throws {
        let runParsed = try CLIParser.parse([
            "--json", "run", "--reviewed", "--timeout", "30", "prod-k8s", "--",
            "kubectl", "get", "pods", "--reviewed", "--socket", "/tmp/foo.sock",
        ], defaultSocket: "/tmp/default.sock")
        #expect(runParsed.jsonOutput)
        #expect(runParsed.socketPath == "/tmp/default.sock")
        #expect(runParsed.command == .run(
            name: "prod-k8s",
            reviewed: true,
            timeoutSeconds: 30,
            command: ["kubectl", "get", "pods", "--reviewed", "--socket", "/tmp/foo.sock"]
        ))

        let mig = try CLIParser.parse(["migrate", "--from-v1", "/tmp/v1-export", "--dry-run"], defaultSocket: "/tmp/s")
        #expect(mig.command == .migrateFromV1(sourceDir: "/tmp/v1-export", targetRoot: Ferret9Paths.userRoot.path, overwrite: false, dryRun: true))

        let guardCmd = try CLIParser.parse(["guard", "check", "cursor"], defaultSocket: "/tmp/s")
        #expect(guardCmd.command == .guardCheck(agent: "cursor"))
    }
}
