import Darwin
import Ferret9Core
import Foundation
import Testing

@Suite("BrokerRouter, ApprovalGate & AuditStore Tests")
struct BrokerAndApprovalTests {
    private func makeRouter() -> (BrokerRouter, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-v2-broker-\(UUID().uuidString)", isDirectory: true)
        let vault = EncryptedVault(fileURL: dir.appendingPathComponent("vault.f9v"), keyProvider: InMemoryKeyProvider())
        let audit = AuditStore(directory: dir.appendingPathComponent("audit", isDirectory: true))
        let router = BrokerRouter(vault: vault, audit: audit, approvalGate: ApprovalGate(), registry: ProviderRegistry(customDirectory: nil))
        return (router, dir)
    }

    @Test("Broker CRUD, replace after rename, and audit query")
    func brokerLifecycle() throws {
        let (router, dir) = makeRouter()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cf1 = "accounts:\n  - name: lab\n    api-token: placeholder-token-0001\n"
        let added = router.handleUnary(.addInline(
            name: "config-lab",
            label: "config.yaml",
            contentBase64: Data(cf1.utf8).base64EncodedString(),
            origin: nil,
            overrideName: nil,
            overrideKind: nil,
            overrideDetail: "测试 Cloudflare",
            approval: .writes,
            tags: ["prod"]
        ))
        #expect(added.ok)
        #expect(added.credentials.count == 1)
        #expect(added.credentials[0].approval == .writes)
        #expect(added.credentials[0].detail == "测试 Cloudflare")

        let renamed = router.handleUnary(.update(
            name: "config-lab",
            detail: nil,
            clearDetail: false,
            kind: nil,
            rename: "prod-cf",
            approval: nil,
            tags: nil
        ))
        #expect(renamed.ok)

        // Replace with different filename works seamlessly after rename
        let cf2 = "accounts:\n  - name: rotated\n    api-token: placeholder-token-0002\n"
        let replaced = router.handleUnary(.replaceInline(
            name: "prod-cf",
            candidateName: nil,
            label: "rotated-token.yaml",
            contentBase64: Data(cf2.utf8).base64EncodedString(),
            origin: nil
        ))
        #expect(replaced.ok)
        #expect(router.handleUnary(.list).credentials.first?.detail == "测试 Cloudflare")

        let auditRes = router.handleUnary(.auditList(limit: 10, credential: "prod-cf", session: nil, onlyWrites: false))
        #expect(auditRes.ok)
        #expect(auditRes.audits.count >= 2)
    }

    @Test("ApprovalGate blocks until approved or denied, and handles timeout")
    func approvalGateFlow() async throws {
        let gate = ApprovalGate()

        // 1. Approve flow
        let approvedOutcome = await withCheckedContinuation { (cont: CheckedContinuation<ApprovalOutcome, Never>) in
            DispatchQueue.global().async {
                let outcome = gate.requestApproval(
                    credential: "prod-k8s",
                    kind: "kubeconfig",
                    command: "kubectl delete pod web-1",
                    cwd: "/tmp",
                    session: "s1",
                    writeOperation: true,
                    peerPID: 123,
                    peerPath: "/usr/local/bin/ferret9",
                    timeoutSeconds: 5
                ) { info in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                        gate.resolve(id: info.id, approve: true, reason: "Touch ID ok")
                    }
                }
                cont.resume(returning: outcome)
            }
        }
        #expect(approvedOutcome.approved)

        // 2. Timeout flow
        let timedOut = gate.requestApproval(
            credential: "prod-k8s",
            kind: "kubeconfig",
            command: "kubectl delete ns prod",
            cwd: "/tmp",
            session: "s1",
            writeOperation: true,
            peerPID: 123,
            peerPath: nil,
            timeoutSeconds: 0.15
        )
        #expect(!timedOut.approved)
    }

    @Test("Socketpair streaming IPC round-trip with StreamFrame")
    func socketStreamingRoundTrip() throws {
        var fds: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        let sFD = fds[0]
        let cFD = fds[1]
        defer { Darwin.close(sFD); Darwin.close(cFD) }

        let (router, dir) = makeRouter()
        defer { try? FileManager.default.removeItem(at: dir) }

        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { done.signal() }
            if let raw = try? LocalSocket.receive(sFD),
               let req = try? Wire.decode(Request.self, from: raw) {
                router.dispatch(req, peer: PeerIdentity.inspect(fd: sFD)) { frame in
                    if let payload = try? Wire.encode(frame) {
                        try? LocalSocket.send(sFD, payload)
                    }
                }
            }
        }

        try LocalSocket.send(cFD, Wire.encode(Request.status))
        let frame = try Wire.decode(StreamFrame.self, from: LocalSocket.receive(cFD))
        guard case .response(let res) = frame else {
            Issue.record("Expected response frame")
            return
        }
        #expect(res.ok)
        #expect(res.status?.version == Ferret9Paths.version)
        _ = done.wait(timeout: .now() + 2)
    }
}
