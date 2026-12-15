import Darwin
import Ferret9Core
import Foundation
import OSLog

private let logger = Logger(subsystem: "com.ferret9.daemon", category: "broker")

struct DaemonOptions {
    var mode: DaemonMode = .user
    var root: URL = Ferret9Paths.userRoot
    var socketPath: String = Ferret9Paths.userSocket
    var customProvidersDir: URL = Ferret9Paths.customProvidersDir

    static func parse(_ args: [String]) -> DaemonOptions {
        var opts = DaemonOptions()
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--system":
                opts.mode = .system
                opts.root = Ferret9Paths.systemRoot
                opts.socketPath = Ferret9Paths.systemSocket
                i += 1
            case "--root" where i + 1 < args.count:
                opts.root = URL(fileURLWithPath: args[i + 1], isDirectory: true)
                i += 2
            case "--socket" where i + 1 < args.count:
                opts.socketPath = args[i + 1]
                i += 2
            case "--providers" where i + 1 < args.count:
                opts.customProvidersDir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
                i += 2
            default:
                i += 1
            }
        }
        return opts
    }
}

@_silgen_name("launch_activate_socket")
func launchActivateSocket(
    _ name: UnsafePointer<CChar>,
    _ fds: UnsafeMutablePointer<UnsafeMutablePointer<Int32>?>,
    _ count: UnsafeMutablePointer<UInt>
) -> Int32

func openListener(_ path: String, mode: DaemonMode) throws -> Int32 {
    var fds: UnsafeMutablePointer<Int32>?
    var count: UInt = 0
    let status = "Listener".withCString { launchActivateSocket($0, &fds, &count) }
    if status == 0, let fds, count > 0 {
        let fd = fds[0]
        free(fds)
        return fd
    }
    let sockMode: mode_t = (mode == .user) ? 0o600 : 0o666
    return try LocalSocket.listen(path, mode: sockMode)
}

Darwin.signal(SIGPIPE, SIG_IGN)
Darwin.signal(SIGINT) { _ in
    SecureFile.cleanupAllTempFiles()
    Darwin._exit(0)
}
Darwin.signal(SIGTERM) { _ in
    SecureFile.cleanupAllTempFiles()
    Darwin._exit(0)
}

let processHardening = ProcessHardening.hardenDaemonProcess()

let opts = DaemonOptions.parse(Array(CommandLine.arguments.dropFirst()))

do {
    try SecureFile.ensurePrivateDirectory(opts.root, mode: 0o700)
    let auditDir = Ferret9Paths.auditDirectory(in: opts.root)
    try SecureFile.ensurePrivateDirectory(auditDir, mode: 0o700)

    let vaultFile = Ferret9Paths.vaultFile(in: opts.root)
    let keyProvider = KeychainMasterKeyProvider(
        service: opts.mode == .system ? "com.ferret9.vault.system-key" : "com.ferret9.vault.master-key",
        account: opts.mode.rawValue,
        fallbackKeyFile: opts.root.appendingPathComponent(".master.key")
    )
    let vault = EncryptedVault(fileURL: vaultFile, keyProvider: keyProvider)
    // Eagerly unlock / initialize vault on startup so key errors surface immediately.
    _ = try vault.count()

    let approvalGate = ApprovalGate()
    let bleManager = BLEProximityManager(root: opts.root)
    let bleScanner = BLEProximityScanner(manager: bleManager)
    bleScanner.start()

    let auditStore = AuditStore(directory: auditDir)
    let registry = ProviderRegistry(customDirectory: opts.customProvidersDir)
    let router = BrokerRouter(
        vault: vault,
        audit: auditStore,
        approvalGate: approvalGate,
        registry: registry,
        mode: opts.mode,
        socketPath: opts.socketPath,
        bleManager: bleManager,
        bleScanTrigger: { bleScanner.triggerDiscoveryScan(durationSeconds: $0) }
    )

    let listener = try openListener(opts.socketPath, mode: opts.mode)
    let workerLimit = DispatchSemaphore(value: 32)

    logger.notice("ferret9d v\(Ferret9Paths.version, privacy: .public) mode=\(opts.mode.rawValue, privacy: .public) socket=\(opts.socketPath, privacy: .public) coreDumpsDisabled=\(processHardening.coreDumpsDisabled) antiAttach=\(processHardening.antiAttachEnabled) hardenedRuntime=\(ProcessHardening.hasHardenedRuntime())")
    fputs("ferret9d listening \(opts.socketPath) (mode=\(opts.mode.rawValue))\n", stderr)

    let daemonMode = opts.mode
    let acceptQueue = DispatchQueue(label: "com.ferret9.daemon.accept", qos: .userInitiated)
    acceptQueue.async {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                usleep(10_000)
                continue
            }

            workerLimit.wait()
            DispatchQueue.global(qos: .userInitiated).async {
                defer {
                    Darwin.close(client)
                    workerLimit.signal()
                }
                LocalSocket.configure(client, timeoutSeconds: 300)
                let peer = PeerIdentity.inspect(fd: client)

                // In user mode, enforce strict same-UID check on top of 0600 socket permissions.
                if daemonMode == .user, let peer, peer.uid != getuid() {
                    let err = StreamFrame.response(Response(ok: false, message: "拒绝跨用户访问"))
                    if let payload = try? Wire.encode(err) { try? LocalSocket.send(client, payload) }
                    return
                }

                guard let raw = try? LocalSocket.receive(client),
                      let req = try? Wire.decode(Request.self, from: raw) else {
                    let err = StreamFrame.response(Response(ok: false, message: "请求无法识别"))
                    if let payload = try? Wire.encode(err) { try? LocalSocket.send(client, payload) }
                    return
                }

                let sendLock = NSLock()
                router.dispatch(req, peer: peer) { frame in
                    sendLock.lock()
                    defer { sendLock.unlock() }
                    if let payload = try? Wire.encode(frame) {
                        try? LocalSocket.send(client, payload)
                    }
                }
            }
        }
    }

    // Keep RunLoop.main alive so IOBluetoothDeviceInquiry & remoteNameRequest delegates fire reliably.
    withExtendedLifetime((bleScanner, router)) {
        RunLoop.main.add(NSMachPort(), forMode: .default)
        RunLoop.main.run()
    }
} catch {
    logger.fault("ferret9d fatal: \(error.localizedDescription, privacy: .public)")
    fputs("ferret9d fatal: \(error.localizedDescription)\n", stderr)
    exit(1)
}
