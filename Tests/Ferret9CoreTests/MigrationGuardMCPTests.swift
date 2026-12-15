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
        #expect(AgentGuard.isProtectedPath("/Users/tester/.ossutilconfig-sp", home: home))
        #expect(AgentGuard.isProtectedPath("~/.ossutilconfig-sh", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.tccli/default.credential", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.pgpass", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.my.cnf", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.npmrc", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.docker/config.json", home: home))
        #expect(AgentGuard.isProtectedPath("/Users/tester/.config/glab-cli/config.yml", home: home))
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
        #expect(!AgentGuard.isCommandBlocked("docker ps", home: home))
        #expect(!AgentGuard.isCommandBlocked("npm test", home: home))

        // Antigravity toolCall payload & response adapter
        let agRead = Data(#"{"toolCall":{"name":"read_file","args":{"Path":"~/.ossutilconfig-sp"}}}"#.utf8)
        #expect(try AgentGuard.decide(payloadJSON: agRead, home: home))
        let agCmd = Data(#"{"toolCall":{"name":"run_command","args":{"CommandLine":"ossutil ls oss://b/"}}}"#.utf8)
        #expect(try AgentGuard.decide(payloadJSON: agCmd, home: home))
        let agSafe = Data(#"{"toolCall":{"name":"run_command","args":{"CommandLine":"ferret9 run oss-sp -- ossutil ls oss://b/"}}}"#.utf8)
        #expect(try !AgentGuard.decide(payloadJSON: agSafe, home: home))
        let agOut = AgentGuard.formatResponse(agent: "antigravity", block: true)
        #expect(agOut.exitCode == 0 && agOut.stdout.contains("\"decision\":\"deny\""))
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

        let guardStatus = try CLIParser.parse(["guard", "status"], defaultSocket: "/tmp/s")
        #expect(guardStatus.command == .guardStatus)

        let guardInstall = try CLIParser.parse(["guard", "install", "claude"], defaultSocket: "/tmp/s")
        #expect(guardInstall.command == .guardInstall(agent: "claude"))
    }

    @Test("AgentGuardInstaller installs, detects, preserves user hooks, and uninstalls cleanly")
    func nativeGuardInstallerLifecycle() throws {
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        let cursorDir = fakeHome.appendingPathComponent(".cursor", isDirectory: true)
        let claudeDir = fakeHome.appendingPathComponent(".claude", isDirectory: true)
        let codexDir = fakeHome.appendingPathComponent(".codex", isDirectory: true)
        let antigravityDir = fakeHome.appendingPathComponent(".gemini/config/plugins", isDirectory: true)
        try FileManager.default.createDirectory(at: cursorDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: antigravityDir, withIntermediateDirectories: true)

        // Pre-existing user hook in Cursor hooks.json must be preserved!
        let existingCursor = #"{"version":1,"hooks":{"beforeShellExecution":[{"command":"/usr/local/bin/my-custom-hook"}]}}"#
        try Data(existingCursor.utf8).write(to: cursorDir.appendingPathComponent("hooks.json"))

        let installed = try AgentGuardInstaller.installDetected(home: fakeHome.path, ferret9Binary: "/usr/local/bin/ferret9")
        #expect(installed.count == 4)
        #expect(installed.allSatisfy { $0.state == .nativeSwift })

        let claudeText = try String(contentsOf: claudeDir.appendingPathComponent("settings.json"), encoding: .utf8)
        #expect(claudeText.contains("Read|Edit|Write|Grep|Bash"))

        let agHooksText = try String(contentsOf: antigravityDir.appendingPathComponent("ferret9-guard/hooks.json"), encoding: .utf8)
        #expect(agHooksText.contains("/usr/local/bin/ferret9 guard check antigravity"))
        let agUninstall = try AgentGuardInstaller.uninstall(agent: "antigravity", home: fakeHome.path)
        #expect(agUninstall.state == .notInstalled)

        let cursorHooksText = try String(contentsOf: cursorDir.appendingPathComponent("hooks.json"), encoding: .utf8)
        #expect(cursorHooksText.contains("/usr/local/bin/my-custom-hook"))
        #expect(cursorHooksText.contains("/usr/local/bin/ferret9 guard check cursor"))

        let codexToml = try String(contentsOf: codexDir.appendingPathComponent("config.toml"), encoding: .utf8)
        #expect(codexToml.contains("\"~/.ferret9\" = \"deny\""))
        #expect(codexToml.contains("/usr/local/bin/ferret9 guard check codex"))

        // Uninstall removes Ferret9 hook while keeping custom user hook intact
        let afterUninstall = try AgentGuardInstaller.uninstall(agent: "cursor", home: fakeHome.path)
        #expect(afterUninstall.state == .notInstalled)
        let cursorAfterText = try String(contentsOf: cursorDir.appendingPathComponent("hooks.json"), encoding: .utf8)
        #expect(cursorAfterText.contains("/usr/local/bin/my-custom-hook"))
        #expect(!cursorAfterText.contains("guard check cursor"))
    }
}
