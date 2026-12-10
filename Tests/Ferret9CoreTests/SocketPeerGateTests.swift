import Darwin
import Ferret9Core
import Foundation
import Testing

@Suite("Socket IPC & PeerGate Tests")
struct SocketPeerGateTests {
    @Test("PeerGate blocks mismatched UID, untrusted binaries, and enforces TeamID when configured")
    func peerGateDecisions() {
        let trustedPath = "/usr/local/bin/ferret9"
        let basePolicy = PeerPolicy(
            trustedExecutablePaths: [trustedPath],
            requiredTeamIdentifier: nil,
            allowedSigningPrefix: "com.ferret9.",
            requireRootOwnedBinary: true,
            allowHeadlessUser: false
        )

        // 1. Mismatched UID -> deny
        let wrongUID = PeerIdentity(uid: 502, gid: 20, pid: 100, executablePath: trustedPath)
        #expect(!PeerGate.evaluate(peer: wrongUID, consoleUID: 501, policy: basePolicy, fileOwnerCheck: { _ in true }).allowed)

        // 2. Same UID, but untrusted script/python process -> deny! (Fixes P0 vulnerability)
        let roguePython = PeerIdentity(uid: 501, gid: 20, pid: 101, executablePath: "/usr/bin/python3")
        #expect(!PeerGate.evaluate(peer: roguePython, consoleUID: 501, policy: basePolicy, fileOwnerCheck: { _ in true }).allowed)

        // 3. Same UID + trusted executable path + root-owned binary -> allow
        let validCLI = PeerIdentity(uid: 501, gid: 20, pid: 102, executablePath: trustedPath)
        #expect(PeerGate.evaluate(peer: validCLI, consoleUID: 501, policy: basePolicy, fileOwnerCheck: { _ in true }).allowed)

        // 4. Same UID + trusted path, but binary writable/not root-owned -> deny
        #expect(!PeerGate.evaluate(peer: validCLI, consoleUID: 501, policy: basePolicy, fileOwnerCheck: { _ in false }).allowed)

        // 5. Headless session (consoleUID == 0) rejected by default, allowed when policy opts in
        #expect(!PeerGate.evaluate(peer: validCLI, consoleUID: 0, policy: basePolicy, fileOwnerCheck: { _ in true }).allowed)
        var headlessPolicy = basePolicy
        headlessPolicy.allowHeadlessUser = true
        #expect(PeerGate.evaluate(peer: validCLI, consoleUID: 0, policy: headlessPolicy, fileOwnerCheck: { _ in true }).allowed)

        // 6. Signed build enforces TeamID + signing identifier prefix
        var signedPolicy = basePolicy
        signedPolicy.requiredTeamIdentifier = "TEAM123456"
        let signedValid = PeerIdentity(uid: 501, gid: 20, pid: 103, executablePath: "/tmp/any", signingIdentifier: "com.ferret9.cli", teamIdentifier: "TEAM123456")
        let signedWrongTeam = PeerIdentity(uid: 501, gid: 20, pid: 104, executablePath: trustedPath, signingIdentifier: "com.ferret9.cli", teamIdentifier: "OTHERTEAM")
        #expect(PeerGate.evaluate(peer: signedValid, consoleUID: 501, policy: signedPolicy).allowed)
        #expect(!PeerGate.evaluate(peer: signedWrongTeam, consoleUID: 501, policy: signedPolicy).allowed)
    }

    @Test("End-to-end Unix socket framing and PeerGate inspection")
    func socketRoundTrip() throws {
        var fds: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        let serverFD = fds[0]
        let clientFD = fds[1]
        defer {
            Darwin.close(serverFD)
            Darwin.close(clientFD)
        }
        LocalSocket.configure(serverFD, timeoutSeconds: 5)
        LocalSocket.configure(clientFD, timeoutSeconds: 5)

        let serverDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { serverDone.signal() }
            guard let peer = PeerGate.inspect(fd: serverFD), peer.uid == getuid() else { return }
            if let data = try? LocalSocket.receive(serverFD),
               let req = try? Wire.decode(Request.self, from: data),
               req == .ping {
                let res = Response(ok: true, message: "pong", version: Ferret9Paths.version)
                try? LocalSocket.send(serverFD, Wire.encode(res))
            }
        }

        try LocalSocket.send(clientFD, Wire.encode(Request.ping))
        let res = try Wire.decode(Response.self, from: LocalSocket.receive(clientFD))
        #expect(res.ok)
        #expect(res.message == "pong")
        #expect(res.version == Ferret9Paths.version)
        _ = serverDone.wait(timeout: .now() + 2)
    }
}
