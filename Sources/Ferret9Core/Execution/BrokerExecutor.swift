import Darwin
import Foundation

public struct ExecOutcome: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var blocked: Bool
    public var timedOut: Bool
    public var writeOperation: Bool
    public var approvedByHuman: Bool
    public var durationMs: Int

    public var combinedOutput: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Broker-side command execution engine.
/// Plaintext credentials never leave the broker: secrets are injected into 0600 temp files
/// or isolated child env, stdout/stderr are drained concurrently and redacted before streaming
/// back to the caller, and every run is recorded in the daemon's immutable audit log.
public enum BrokerExecutor {
    public static let defaultTimeoutSeconds: TimeInterval = 120

    private static let strippedSecretEnvKeys: [String] = [
        "KUBECONFIG",
        "ALIBABA_CLOUD_ACCESS_KEY_ID", "ALIBABA_CLOUD_ACCESS_KEY_SECRET", "ALIBABA_CLOUD_SECURITY_TOKEN",
        "ALIBABACLOUD_ACCESS_KEY_ID", "ALIBABACLOUD_ACCESS_KEY_SECRET",
        "ALICLOUD_ACCESS_KEY_ID", "ALICLOUD_ACCESS_KEY_SECRET",
        "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN",
        "AWS_PROFILE", "AWS_SHARED_CREDENTIALS_FILE", "AWS_CONFIG_FILE",
        "GH_TOKEN", "GITHUB_TOKEN",
        "OSS_ACCESS_KEY_ID", "OSS_ACCESS_KEY_SECRET", "OSS_SESSION_TOKEN",
        "REDISCLI_AUTH",
        "PGPASSWORD", "MYSQL_PWD", "MONGODB_URI", "FERRET9_MONGO_URI",
        "GITLAB_TOKEN", "DOCKER_CONFIG",
        "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "HF_TOKEN",
        "STRIPE_API_KEY", "SLACK_BOT_TOKEN", "NOTION_TOKEN", "NPM_TOKEN",
        "TENCENTCLOUD_SECRET_ID", "TENCENTCLOUD_SECRET_KEY", "TENCENTCLOUD_TOKEN",
    ]

    public static let allowedPassthroughEnvKeys: Set<String> = [
        "LANG", "LC_ALL", "LC_CTYPE", "TERM", "COLORTERM", "NO_COLOR",
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy",
        "TZ", "COLUMNS", "LINES",
    ]

    public static func execute(
        item: StoredCredential,
        request: ExecRequest,
        allVaultSecrets: [String],
        peer: PeerIdentity?,
        registry: ProviderRegistry = .shared,
        approvalGate: ApprovalGate? = nil,
        emit: @escaping @Sendable (StreamFrame) -> Void
    ) -> ExecOutcome {
        let startTime = Date()
        func elapsedMs() -> Int { Int(Date().timeIntervalSince(startTime) * 1000) }

        guard !request.command.isEmpty else {
            let msg = "命令为空"
            emit(.stderr(Data((msg + "\n").utf8)))
            emit(.exit(status: 2, blocked: false, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: false, timedOut: false, writeOperation: false, approvedByHuman: false, durationMs: elapsedMs())
        }
        guard let bin = request.command.first, !bin.contains("/") else {
            let msg = "只接受命令名，不接受绝对/相对路径"
            emit(.stderr(Data((msg + "\n").utf8)))
            emit(.exit(status: 2, blocked: false, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: false, timedOut: false, writeOperation: false, approvedByHuman: false, durationMs: elapsedMs())
        }
        guard let provider = registry.provider(for: item.kind) else {
            let msg = "类型 \(item.kind) 没有注册代发适配器"
            emit(.stderr(Data((msg + "\n").utf8)))
            emit(.exit(status: 2, blocked: false, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: false, timedOut: false, writeOperation: false, approvedByHuman: false, durationMs: elapsedMs())
        }

        if let violation = provider.validatePolicy(command: request.command) {
            emit(.stderr(Data((violation + "\n").utf8)))
            emit(.exit(status: 2, blocked: true, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: violation, blocked: true, timedOut: false, writeOperation: false, approvedByHuman: false, durationMs: elapsedMs())
        }

        let isWrite = provider.isWriteOperation(command: request.command)
        if request.requireReviewForWrites && isWrite && !request.reviewed {
            let msg = "写操作必须显式加 --reviewed"
            emit(.stderr(Data((msg + "\n").utf8)))
            emit(.exit(status: 2, blocked: true, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: true, timedOut: false, writeOperation: true, approvedByHuman: false, durationMs: elapsedMs())
        }

        guard var plan = provider.prepareExec(item: item, command: request.command) else {
            let msg = "类型 \(item.kind) 不支持代发命令 \(bin)"
            emit(.stderr(Data((msg + "\n").utf8)))
            emit(.exit(status: 2, blocked: false, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: false, timedOut: false, writeOperation: isWrite, approvedByHuman: false, durationMs: elapsedMs())
        }

        // Human-in-the-Loop approval firewall when configured on the credential!
        var humanApproved = false
        let needsApproval = item.approval == .always || (item.approval == .writes && isWrite)
        if needsApproval {
            guard let approvalGate else {
                let msg = "凭据 \(item.name) 需要人工审批，但当前服务未启用审批通道"
                emit(.stderr(Data((msg + "\n").utf8)))
                emit(.exit(status: 2, blocked: true, timedOut: false))
                return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: true, timedOut: false, writeOperation: isWrite, approvedByHuman: false, durationMs: elapsedMs())
            }
            let outcome = approvalGate.requestApproval(
                credential: item.name,
                kind: item.kind,
                command: request.command.joined(separator: " "),
                cwd: request.cwd,
                session: request.session,
                writeOperation: isWrite,
                peerPID: peer?.pid,
                peerPath: peer?.executablePath
            ) { info in
                emit(.notice("等待人工审批（ID: \(info.id)），请在 Ferret9 窗口或菜单栏确认…"))
            }
            guard outcome.approved else {
                let msg = "审批未通过：\(outcome.reason)"
                emit(.stderr(Data((msg + "\n").utf8)))
                emit(.exit(status: 2, blocked: true, timedOut: false))
                return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: true, timedOut: false, writeOperation: isWrite, approvedByHuman: false, durationMs: elapsedMs())
            }
            humanApproved = true
        }

        var tempURL: URL?
        var tempDirURL: URL?
        defer {
            if let tempURL { SecureFile.removeTempFile(tempURL) }
            if let tempDirURL { try? FileManager.default.removeItem(at: tempDirURL) }
        }

        do {
            if let mint = plan.mint {
                let minted = try mint()
                plan.tempFileBody = minted.body
                plan.extraSecrets += minted.secrets
            }
            let tempPath: String
            if plan.needsTempFile && plan.tempConfigDir {
                let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                    .appendingPathComponent("ferret9-cfg-\(SecureFile.randomHex(bytes: 8))", isDirectory: true)
                try SecureFile.ensurePrivateDirectory(dir, mode: 0o700)
                tempDirURL = dir
                let cfgURL = dir.appendingPathComponent("config.json")
                var cfgData = Data(plan.tempFileBody.utf8)
                defer { SecureMemory.zeroize(&cfgData) }
                try SecureFile.writePrivateAtomic(cfgData, to: cfgURL)
                tempURL = cfgURL
                tempPath = dir.path
            } else if plan.needsTempFile {
                var tmpData = Data(plan.tempFileBody.utf8)
                defer { SecureMemory.zeroize(&tmpData) }
                let created = try SecureFile.createTempFile(prefix: "ferret9-exec", data: tmpData)
                tempURL = created
                tempPath = created.path
            } else {
                tempPath = ""
            }

            var env = request.passthroughEnv.filter { allowedPassthroughEnvKeys.contains($0.key) }
            for (k, v) in plan.env(tempPath) {
                env[k] = v
            }

            let checkSecrets = Array(Set(allVaultSecrets + item.secrets + plan.extraSecrets))
            let timeout = request.timeoutSeconds > 0 ? request.timeoutSeconds : defaultTimeoutSeconds

            let ran = try runProcess(
                binary: plan.binary,
                arguments: plan.arguments(tempPath),
                cwd: request.cwd,
                env: env,
                timeoutSeconds: timeout
            )

            // Final secret leak inspection before releasing output to caller
            if Redactor.containsSecret(ran.stdout, secrets: checkSecrets)
                || Redactor.containsSecret(ran.stderr, secrets: checkSecrets) {
                let msg = "输出已拦截（检测到敏感凭据泄漏）"
                emit(.stderr(Data((msg + "\n").utf8)))
                emit(.exit(status: ran.status, blocked: true, timedOut: ran.timedOut))
                return ExecOutcome(
                    status: ran.status,
                    stdout: "",
                    stderr: msg,
                    blocked: true,
                    timedOut: ran.timedOut,
                    writeOperation: isWrite,
                    approvedByHuman: humanApproved,
                    durationMs: elapsedMs()
                )
            }

            if !ran.stdout.isEmpty {
                emit(.stdout(Data(ran.stdout.utf8)))
            }
            if !ran.stderr.isEmpty {
                emit(.stderr(Data(ran.stderr.utf8)))
            }
            emit(.exit(status: ran.status, blocked: false, timedOut: ran.timedOut))
            return ExecOutcome(
                status: ran.status,
                stdout: ran.stdout,
                stderr: ran.stderr,
                blocked: false,
                timedOut: ran.timedOut,
                writeOperation: isWrite,
                approvedByHuman: humanApproved,
                durationMs: elapsedMs()
            )
        } catch {
            let msg = "代发失败：\(error.localizedDescription)"
            emit(.stderr(Data((msg + "\n").utf8)))
            emit(.exit(status: 2, blocked: false, timedOut: false))
            return ExecOutcome(status: 2, stdout: "", stderr: msg, blocked: false, timedOut: false, writeOperation: isWrite, approvedByHuman: humanApproved, durationMs: elapsedMs())
        }
    }

    public struct ProcessResult: Equatable, Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
        public var timedOut: Bool

        public var combinedOutput: String {
            [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    /// Concurrently drains stdout and stderr BEFORE waiting for exit (zero pipe deadlock),
    /// separates streams cleanly, and enforces execution timeout.
    public static func runProcess(
        binary: String,
        arguments: [String],
        cwd: String?,
        env: [String: String],
        timeoutSeconds: TimeInterval = defaultTimeoutSeconds
    ) throws -> ProcessResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = arguments

        if let cwd, !cwd.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue {
                p.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
            }
        }

        var merged = ProcessInfo.processInfo.environment
        for key in strippedSecretEnvKeys {
            merged.removeValue(forKey: key)
        }
        env.forEach { merged[$0.key] = $0.value }
        p.environment = merged

        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        try p.run()

        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()
        let readGroup = DispatchGroup()

        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        let exitGroup = DispatchGroup()
        exitGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            p.waitUntilExit()
            exitGroup.leave()
        }

        var timedOut = false
        if timeoutSeconds > 0 {
            if exitGroup.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                timedOut = true
                p.terminate()
                if exitGroup.wait(timeout: .now() + 2) == .timedOut {
                    _ = Darwin.kill(p.processIdentifier, SIGKILL)
                    exitGroup.wait()
                }
            }
        } else {
            exitGroup.wait()
        }

        _ = readGroup.wait(timeout: .now() + 5)

        let stdoutText = String(data: outBox.data, encoding: .utf8) ?? ""
        var stderrText = String(data: errBox.data, encoding: .utf8) ?? ""
        if timedOut {
            let note = "命令执行超时（>\(Int(timeoutSeconds))s），已终止\n"
            stderrText = stderrText.isEmpty ? note : stderrText + "\n" + note
        }
        let status: Int32 = timedOut ? 124 : p.terminationStatus
        return ProcessResult(status: status, stdout: stdoutText, stderr: stderrText, timedOut: timedOut)
    }

    public static func resolveBinary(_ name: String) -> String {
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", local]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for d in pathEnv.split(separator: ":").map(String.init) where !d.isEmpty && !dirs.contains(d) {
                dirs.append(d)
            }
        }
        for dir in dirs {
            let candidate = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return "/usr/bin/" + name
    }
}
