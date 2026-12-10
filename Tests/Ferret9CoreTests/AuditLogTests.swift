import Ferret9Core
import Foundation
import Testing

@Suite("AuditLog & Redaction Tests")
struct AuditLogTests {
    @Test("AuditLog records JSONL with strict 0700/0600 permissions and redacts secrets")
    func auditPermissionsAndRedaction() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-audit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        AuditLog.record(
            AuditLog.Entry(
                time: "2026-01-01T00:00:00Z",
                session: "s1",
                name: "demo",
                kind: "kubeconfig",
                command: "kubectl get ns",
                reviewed: false,
                writeOperation: false,
                status: 0,
                output: "default"
            ),
            root: root
        )

        let file = root.appendingPathComponent(AuditLog.dayStamp()).appendingPathExtension("jsonl")
        let line = try String(contentsOf: file, encoding: .utf8)
        let saved = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        #expect(saved?["session"] as? String == "s1")
        #expect(saved?["reviewed"] as? Bool == false)
        #expect(saved?["writeOperation"] as? Bool == false)

        let dirMode = try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int
        let fileMode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(dirMode == 0o700)
        #expect(fileMode == 0o600)
    }

    @Test("Redacts Aliyun, AWS, Tencent, GitHub PAT, OpenAI, Bearer, PEM, and home path")
    func redactionPatterns() {
        let samples = [
            "LTAIexample0001abcd",
            "AKIDexample0001",
            "AKIAIOSFODNN7EXAMPLE",
            "ghp_exampleTokenValue0001",
            "github_pat_11ABCDEF0123456789_xyz",
            "sk-exampleOpenAIKey0001",
            "Authorization: Bearer super_secret_bearer_token_1234",
            "client-key-data: LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQ==",
        ]
        for s in samples {
            let redacted = AuditLog.redact("leak: \(s)")
            #expect(!redacted.contains(s), "Failed to redact \(s)")
            #expect(redacted.contains("[已脱敏]"))
        }

        let withHome = AuditLog.redact("file at \(NSHomeDirectory())/test")
        #expect(!withHome.contains(NSHomeDirectory()))
        #expect(withHome.contains("~/test"))

        let custom = AuditLog.redact("seen plain-secret-0001", secrets: ["plain-secret-0001"])
        #expect(!custom.contains("plain-secret-0001"))
    }
}
