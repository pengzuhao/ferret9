import Darwin
import Ferret9Core
import Foundation
import Testing

@Suite("BrokerRouter, ApprovalGate & AuditStore Tests")
struct BrokerAndApprovalTests {
    private func makeRouter(peerTrust: PeerTrustPolicy? = nil) -> (BrokerRouter, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-v2-broker-\(UUID().uuidString)", isDirectory: true)
        let vault = EncryptedVault(fileURL: dir.appendingPathComponent("vault.f9v"), keyProvider: InMemoryKeyProvider())
        let audit = AuditStore(directory: dir.appendingPathComponent("audit", isDirectory: true))
        let trust = peerTrust ?? .custom { peer in
            peer?.isTrustedGUIApp(daemonTeamID: nil, verifyFileOnDisk: false) ?? false
        }
        let router = BrokerRouter(
            vault: vault,
            audit: audit,
            approvalGate: ApprovalGate(),
            registry: ProviderRegistry(customDirectory: nil),
            peerTrust: trust
        )
        return (router, dir)
    }

    private var trustedAppPeer: PeerIdentity {
        PeerIdentity(uid: getuid(), gid: getgid(), pid: 1001, executablePath: "/Applications/Ferret9.app/Contents/MacOS/Ferret9")
    }

    private var cliPeer: PeerIdentity {
        PeerIdentity(uid: getuid(), gid: getgid(), pid: 2002, executablePath: "/usr/local/bin/ferret9")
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

        // Replace with different filename works seamlessly after rename (via trusted Ferret9.app)
        let cf2 = "accounts:\n  - name: rotated\n    api-token: placeholder-token-0002\n"
        let replaced = router.handleUnary(.replaceInline(
            name: "prod-cf",
            candidateName: nil,
            label: "rotated-token.yaml",
            contentBase64: Data(cf2.utf8).base64EncodedString(),
            origin: nil
        ), peer: trustedAppPeer)
        #expect(replaced.ok)
        #expect(router.handleUnary(.list, peer: cliPeer).credentials.first?.detail == "测试 Cloudflare")

        let auditRes = router.handleUnary(.auditList(limit: 10, credential: "prod-cf", session: nil, onlyWrites: false), peer: cliPeer)
        #expect(auditRes.ok)
        #expect(auditRes.audits.count >= 2)
    }

    @Test("Daemon peer authorization blocks CLI self-approval, deletion, replacement, and policy downgrade")
    func peerAuthorizationBoundaries() throws {
        let (router, dir) = makeRouter()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cf1 = "accounts:\n  - name: prod\n    api-token: placeholder-token-0001\n"
        let added = router.handleUnary(.addInline(
            name: "config-prod",
            label: "config.yaml",
            contentBase64: Data(cf1.utf8).base64EncodedString(),
            origin: nil,
            overrideName: "prod-cf",
            overrideKind: nil,
            overrideDetail: "生产 CF",
            approval: .writes,
            tags: ["prod"]
        ), peer: trustedAppPeer)
        #expect(added.ok)

        // 1. Untrusted CLI peer cannot weaken approval policy (.writes -> .never)
        let downgradeCLI = router.handleUnary(.update(
            name: "prod-cf", detail: nil, clearDetail: false, kind: nil, rename: nil, approval: .never, tags: nil
        ), peer: cliPeer)
        #expect(!downgradeCLI.ok)
        #expect(downgradeCLI.message.contains("Ferret9.app"))

        // 2. Untrusted CLI peer CAN strengthen approval policy (.writes -> .always)
        let upgradeCLI = router.handleUnary(.update(
            name: "prod-cf", detail: nil, clearDetail: false, kind: nil, rename: nil, approval: .always, tags: nil
        ), peer: cliPeer)
        #expect(upgradeCLI.ok)

        // 3. Untrusted CLI peer cannot replace or delete credentials
        let replaceCLI = router.handleUnary(.replaceInline(
            name: "prod-cf", candidateName: nil, label: "x.yaml",
            contentBase64: Data(cf1.utf8).base64EncodedString(), origin: nil
        ), peer: cliPeer)
        #expect(!replaceCLI.ok)

        let deleteCLI = router.handleUnary(.delete(name: "prod-cf"), peer: cliPeer)
        #expect(!deleteCLI.ok)

        // 4. Untrusted CLI peer cannot self-approve a pending request, but CAN deny (fail-closed)
        let approveCLI = router.handleUnary(.resolveApproval(id: "fake-id", approve: true, reason: "self"), peer: cliPeer)
        #expect(!approveCLI.ok)
        #expect(approveCLI.message.contains("Ferret9.app"))

        let denyCLI = router.handleUnary(.resolveApproval(id: "fake-id", approve: false, reason: "cancel"), peer: cliPeer)
        #expect(!denyCLI.message.contains("Ferret9.app")) // reaches gate lookup instead of auth rejection

        // 5. Untrusted CLI peer cannot export or import encrypted backups
        let exportCLI = router.handleUnary(.exportBackup(passphrase: "strong-pass-1234"), peer: cliPeer)
        #expect(!exportCLI.ok)
        #expect(exportCLI.message.contains("Ferret9.app"))

        let importCLI = router.handleUnary(.importBackup(backupBase64: "e30=", passphrase: "strong-pass-1234", overwrite: false), peer: cliPeer)
        #expect(!importCLI.ok)
        #expect(importCLI.message.contains("Ferret9.app"))

        // 6. Spoofed /tmp/Ferret9.app binary is rejected
        let spoofedPeer = PeerIdentity(uid: getuid(), gid: getgid(), pid: 3003, executablePath: "/tmp/Ferret9.app/Contents/MacOS/Ferret9")
        #expect(!spoofedPeer.isTrustedGUIApp(daemonTeamID: nil, verifyFileOnDisk: false))
        let deleteSpoof = router.handleUnary(.delete(name: "prod-cf"), peer: spoofedPeer)
        #expect(!deleteSpoof.ok)

        // 7. Trusted Ferret9.app can downgrade policy and delete
        let downgradeApp = router.handleUnary(.update(
            name: "prod-cf", detail: nil, clearDetail: false, kind: nil, rename: nil, approval: .never, tags: nil
        ), peer: trustedAppPeer)
        #expect(downgradeApp.ok)

        let deleteApp = router.handleUnary(.delete(name: "prod-cf"), peer: trustedAppPeer)
        #expect(deleteApp.ok)

        // 7. Denied attempts were recorded in audit log
        let audits = router.handleUnary(.auditList(limit: 20, credential: nil, session: nil, onlyWrites: false), peer: cliPeer).audits
        #expect(audits.contains { $0.action == "auth-denied" && $0.blocked })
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
