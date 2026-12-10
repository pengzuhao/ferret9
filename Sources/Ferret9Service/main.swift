import Darwin
import Ferret9Core
import Foundation
import OSLog

private let logger = Logger(subsystem: "com.ferret9.service", category: "daemon")

struct ServiceConfig {
    var root: URL = URL(fileURLWithPath: Ferret9Paths.root, isDirectory: true)
    var socketPath: String = Ferret9Paths.socket
    var extraTrustedExecutables: [String] = []
    var allowHeadlessUser: Bool = false

    static func parse(_ args: [String]) -> ServiceConfig {
        var cfg = ServiceConfig()
        var positional: [String] = []
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--trust-executable", i + 1 < args.count {
                cfg.extraTrustedExecutables.append(args[i + 1])
                i += 2
            } else if arg == "--allow-headless" {
                cfg.allowHeadlessUser = true
                i += 1
            } else {
                positional.append(arg)
                i += 1
            }
        }
        if let first = positional.first {
            cfg.root = URL(fileURLWithPath: first, isDirectory: true)
        }
        if positional.count >= 2 {
            cfg.socketPath = positional[1]
        }
        return cfg
    }
}

@_silgen_name("launch_activate_socket")
func launchActivateSocket(
    _ name: UnsafePointer<CChar>,
    _ fds: UnsafeMutablePointer<UnsafeMutablePointer<Int32>?>,
    _ count: UnsafeMutablePointer<UInt>
) -> Int32

func openListener(_ path: String) throws -> Int32 {
    var fds: UnsafeMutablePointer<Int32>?
    var count: UInt = 0
    let status = "Listener".withCString { launchActivateSocket($0, &fds, &count) }
    if status == 0, let fds, count > 0 {
        let fd = fds[0]
        free(fds)
        return fd
    }
    return try LocalSocket.listen(path)
}

// Never terminate daemon if a client disconnects mid-write.
Darwin.signal(SIGPIPE, SIG_IGN)

let config = ServiceConfig.parse(Array(CommandLine.arguments.dropFirst()))

do {
    try SecureFile.ensurePrivateDirectory(config.root, mode: 0o700)
    try SecureFile.ensurePrivateDirectory(config.root.appendingPathComponent("grants", isDirectory: true), mode: 0o700)
    let auditDir = config.root.appendingPathComponent("audit", isDirectory: true)
    try SecureFile.ensurePrivateDirectory(auditDir, mode: 0o700)

    let verifier = GrantVerifier(root: config.root)
    var policy = PeerPolicy.production(extraTrustedPaths: config.extraTrustedExecutables)
    policy.allowHeadlessUser = config.allowHeadlessUser

    let broker = Broker(
        store: Store(directory: config.root),
        authorize: { token, peer in
            verifier.consume(token: token, peerUID: peer?.uid)
        },
        auditEvent: { event in
            AuditLog.recordServiceEvent(event, root: auditDir)
        }
    )

    let listener = try openListener(config.socketPath)
    let semaphore = DispatchSemaphore(value: 32) // Bound concurrent client workers

    logger.notice("ferret9-service listening on \(config.socketPath, privacy: .public), root=\(config.root.path, privacy: .public)")
    fputs("ferret9-service listening \(config.socketPath)\n", stderr)

    let activePolicy = policy
    while true {
        let client = accept(listener, nil, nil)
        if client < 0 {
            if errno == EINTR { continue }
            // Avoid tight spin loop if accept fails persistently (e.g. EMFILE).
            usleep(10_000)
            continue
        }

        semaphore.wait()
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                Darwin.close(client)
                semaphore.signal()
            }
            LocalSocket.configure(client, timeoutSeconds: 30)
            let peer = PeerGate.inspect(fd: client)
            let response: Response

            if let data = try? LocalSocket.receive(client),
               let req = try? Wire.decode(Request.self, from: data) {
                if case .material(let credName) = req {
                    if let peer {
                        let decision = PeerGate.evaluate(peer: peer, consoleUID: PeerGate.consoleUID(), policy: activePolicy)
                        if decision.allowed {
                            response = broker.handle(req, peer: peer)
                        } else {
                            logger.warning("Denied .material for \(credName, privacy: .public): \(decision.reason, privacy: .public)")
                            AuditLog.recordServiceEvent(
                                AuditLog.ServiceEvent(
                                    action: "material",
                                    credential: credName,
                                    peerUID: UInt32(peer.uid),
                                    peerPID: Int32(peer.pid),
                                    peerPath: peer.executablePath,
                                    allowed: false,
                                    reason: decision.reason
                                ),
                                root: auditDir
                            )
                            response = Response(ok: false, message: "拒绝读取凭据：\(decision.reason)")
                        }
                    } else {
                        AuditLog.recordServiceEvent(
                            AuditLog.ServiceEvent(
                                action: "material",
                                credential: credName,
                                allowed: false,
                                reason: "peer-inspection-failed"
                            ),
                            root: auditDir
                        )
                        response = Response(ok: false, message: "无法确认调用方身份")
                    }
                } else {
                    response = broker.handle(req, peer: peer)
                }
            } else {
                response = Response(ok: false, message: "请求无法识别")
            }

            try? LocalSocket.send(client, Wire.encode(response))
        }
    }
} catch {
    logger.fault("ferret9-service fatal: \(error.localizedDescription, privacy: .public)")
    fputs("ferret9-service fatal: \(error.localizedDescription)\n", stderr)
    exit(1)
}
