import Darwin
import Ferret9Core
import Foundation

Darwin.signal(SIGPIPE, SIG_IGN)
Darwin.signal(SIGINT) { _ in
    SecureFile.cleanupAllTempFiles()
    Darwin._exit(130)
}
Darwin.signal(SIGTERM) { _ in
    SecureFile.cleanupAllTempFiles()
    Darwin._exit(143)
}

func writeAllIgnoringEPIPE(fd: Int32, data: Data) {
    guard !data.isEmpty else { return }
    data.withUnsafeBytes { rawBuf in
        guard let base = rawBuf.baseAddress else { return }
        var offset = 0
        while offset < data.count {
            let n = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
            if n > 0 {
                offset += n
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                // Downstream pipe closed (EPIPE) or unrecoverable fd error; stop cleanly without crashing.
                return
            }
        }
    }
}

func readFileData(_ path: String) throws -> (data: Data, resolvedPath: String, label: String) {
    let expanded = (path as NSString).expandingTildeInPath
    let url = URL(fileURLWithPath: expanded).standardizedFileURL
    let data = try Data(contentsOf: url)
    guard !data.isEmpty else { throw Ferret9Error.invalid("文件为空：\(path)") }
    return (data, url.path, url.lastPathComponent)
}

func readStdinData() throws -> Data {
    let d = FileHandle.standardInput.readDataToEndOfFile()
    guard !d.isEmpty else { throw Ferret9Error.invalid("stdin 为空") }
    return d
}

func sessionID() -> String {
    let env = ProcessInfo.processInfo.environment
    return env["FERRET9_SESSION"] ?? env["CURSOR_CONVERSATION_ID"] ?? ""
}

func passthroughEnv() -> [String: String] {
    let env = ProcessInfo.processInfo.environment
    var out: [String: String] = [:]
    for key in BrokerExecutor.allowedPassthroughEnvKeys {
        if let v = env[key] { out[key] = v }
    }
    return out
}

func printResponse(_ res: Response, json: Bool) {
    if json {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(res), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
        return
    }
    if !res.message.isEmpty { print(res.message) }
    if let r = res.inspect {
        print("编码\t\(r.encoding)")
        print("分段\t\(r.segmentCount)")
        if !r.attempts.isEmpty { print("检测\t\(r.attempts.joined(separator: ", "))") }
        if !r.warnings.isEmpty { print("警告\t\(r.warnings.joined(separator: "; "))") }
    }
    for c in res.credentials {
        print("\(c.name)\t\(c.kind)\t\(c.detail)\t\(c.fingerprint)")
    }
    for c in res.candidates {
        print("\(c.name)\t\(c.kind)\t\(c.detail)\t\(c.fingerprint)\t\(c.confidence.rawValue)")
    }
    for a in res.audits {
        let tag = a.writeOperation ? (a.approvedByHuman ? "WRITE/APPROVED" : "WRITE") : "READ"
        print("\(a.time)\t\(a.action)\t\(tag)\t\(a.credential)\tstatus=\(a.status)\t\(a.command)")
    }
    for p in res.approvals {
        print("\(p.id)\t\(p.credential)\t\(p.kind)\t\(p.command)\t(expires \(p.expiresAt))")
    }
    if let pr = res.probeResult {
        print("命令\t\(pr.commandDisplay)")
        print("耗时\t\(pr.durationMs)ms")
        if !pr.output.isEmpty {
            print(pr.output)
        }
    }
}

func runDoctor(socketPath: String) -> Int32 {
    var ok = true
    print("Ferret9 CLI 版本：\(Ferret9Paths.version)")
    print("目标 Socket：\(socketPath)")

    if FileManager.default.fileExists(atPath: socketPath) {
        print("[OK] Socket 文件存在")
    } else {
        print("[FAIL] Socket 不存在（可运行 ferret9 daemon install 启动用户态服务）")
        ok = false
    }

    do {
        let res = try BrokerClient.call(.status, socketPath: socketPath, timeoutSeconds: 5)
        if res.ok, let st = res.status {
            print("[OK] 服务在线：v\(st.version)（模式：\(st.mode.rawValue)）")
            print("[OK] 加密 Vault：\(st.vaultPath)（已纳管 \(st.credentialCount) 条，自定义 Provider \(st.customProviderCount) 个）")
            if let sp = st.securityPosture {
                print("[\(sp.zeroResidentMemory ? "OK" : "INFO")] 内存保护：\(sp.zeroResidentMemory ? "按需解密 + memset_s 用完即擦（零常驻明文）" : "未启用")")
                print("[\(sp.coreDumpsDisabled && sp.antiAttachEnabled ? "OK" : "INFO")] 进程防劫持：RLIMIT_CORE=0=\(sp.coreDumpsDisabled ? "开启" : "关闭"), PT_DENY_ATTACH=\(sp.antiAttachEnabled ? "开启" : "关闭")")
                print("[\(sp.hardenedRuntime ? "OK" : "INFO")] Hardened Runtime（防 DYLD 注入）：\(sp.hardenedRuntime ? "已开启" : "未签名本地构建（正式发布版开启）")")
                print("[OK] 主密钥封装后端：\(sp.keySealBackend)")
            }
            if st.pendingApprovalCount > 0 {
                print("[INFO] 当前有 \(st.pendingApprovalCount) 条待审批操作")
            }
            if let ts = res.totpStatus {
                if !ts.enabled {
                    print("[INFO] 动态码二次认证：未开启（可在 Ferret9.app 设置页 ⌘, 中启用）")
                } else if ts.locked {
                    print("[WARN] 动态码二次认证：已锁定（\(ts.lockReason.displayNameZH)），未验证前禁止执行任何 ferret9 操作；请打开 Ferret9.app 或运行 ferret9 unlock 解锁")
                } else {
                    let hours = max(1, ts.remainingSeconds / 3600)
                    print("[OK] 动态码二次认证：已开启且已解锁（剩余约 \(hours) 小时，开机会话 \(ts.bootSessionShort)，剩余恢复码 \(ts.recoveryCodesRemaining) 组）")
                }
            }
        } else {
            print("[FAIL] 服务返回错误：\(res.message)")
            ok = false
        }
    } catch {
        print("[FAIL] 无法连接服务：\(error.localizedDescription)")
        ok = false
    }

    // Warn if shadow ferret9 binaries exist in PATH
    if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
        var found: [String] = []
        for dir in pathEnv.split(separator: ":").map(String.init) where !dir.isEmpty {
            let p = dir + "/ferret9"
            if FileManager.default.isExecutableFile(atPath: p) && !found.contains(p) {
                found.append(p)
            }
        }
        if found.count > 1 {
            print("[WARN] PATH 中存在多个 ferret9 可执行文件：\(found.joined(separator: ", "))")
        }
    }
    return ok ? 0 : 1
}

func installUserLaunchAgent() throws {
    let daemonPath = BrokerExecutor.resolveBinary("ferret9d")
    guard FileManager.default.isExecutableFile(atPath: daemonPath) else {
        throw Ferret9Error.notFound("未找到 ferret9d 可执行文件，请先安装或编译")
    }
    let agentsDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    try FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)
    let plistURL = agentsDir.appendingPathComponent("\(Ferret9Paths.agentLabel).plist")
    let logDir = Ferret9Paths.userRoot.appendingPathComponent("logs", isDirectory: true)
    try SecureFile.ensurePrivateDirectory(logDir, mode: 0o700)

    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>Label</key>
        <string>\(Ferret9Paths.agentLabel)</string>
        <key>ProgramArguments</key>
        <array>
            <string>\(daemonPath)</string>
        </array>
        <key>RunAtLoad</key>
        <true/>
        <key>KeepAlive</key>
        <true/>
        <key>StandardOutPath</key>
        <string>\(logDir.appendingPathComponent("ferret9d.out.log").path)</string>
        <key>StandardErrorPath</key>
        <string>\(logDir.appendingPathComponent("ferret9d.err.log").path)</string>
    </dict>
    </plist>
    """
    try Data(plist.utf8).write(to: plistURL, options: [.atomic])
    let uid = getuid()
    _ = try? BrokerExecutor.runProcess(binary: "/bin/launchctl", arguments: ["bootout", "gui/\(uid)/\(Ferret9Paths.agentLabel)"], cwd: nil, env: [:], timeoutSeconds: 10)
    _ = Darwin.unlink(Ferret9Paths.userSocket)
    let boot = try BrokerExecutor.runProcess(binary: "/bin/launchctl", arguments: ["bootstrap", "gui/\(uid)", plistURL.path], cwd: nil, env: [:], timeoutSeconds: 10)
    if boot.status != 0 {
        throw Ferret9Error.unavailable("launchctl bootstrap 失败：\(boot.combinedOutput)")
    }

    // Wait up to 5s for launchd-spawned ferret9d to bind the socket and answer `.ping`.
    var ready = false
    for _ in 0..<50 {
        if let pong = try? BrokerClient.call(.ping, socketPath: Ferret9Paths.userSocket, timeoutSeconds: 1), pong.ok {
            ready = true
            break
        }
        usleep(100_000)
    }
    if !ready {
        let errLog = logDir.appendingPathComponent("ferret9d.err.log")
        let tail = (try? String(contentsOf: errLog, encoding: .utf8))?.split(separator: "\n").suffix(8).joined(separator: "\n") ?? ""
        let hint = tail.isEmpty ? "" : "\n最近错误日志：\n\(tail)"
        throw Ferret9Error.unavailable("ferret9d 未能在 5 秒内就绪（Socket：\(Ferret9Paths.userSocket)）\(hint)")
    }
    print("已安装并启动用户态服务 \(Ferret9Paths.agentLabel)（零 sudo，Socket：\(Ferret9Paths.userSocket)）")
}

func uninstallUserLaunchAgent() throws {
    let uid = getuid()
    let plistURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(Ferret9Paths.agentLabel).plist")
    _ = try? BrokerExecutor.runProcess(binary: "/bin/launchctl", arguments: ["bootout", "gui/\(uid)/\(Ferret9Paths.agentLabel)"], cwd: nil, env: [:], timeoutSeconds: 10)
    try? FileManager.default.removeItem(at: plistURL)
    print("已停止并移除用户态服务 \(Ferret9Paths.agentLabel)")
}

do {
    let parsed = try CLIParser.parse(Array(CommandLine.arguments.dropFirst()))
    let socket = parsed.socketPath

    switch parsed.command {
    case .help:
        print(CLIParser.usageText)
        exit(0)

    case .version:
        print(Ferret9Paths.version)
        exit(0)

    case .doctor:
        exit(runDoctor(socketPath: socket))

    case .mcp:
        MCPServer.runStdio(socketPath: socket)
        exit(0)

    case .guardCheck(let agent):
        let input = FileHandle.standardInput.readDataToEndOfFile()
        do {
            let block = try AgentGuard.decide(payloadJSON: input)
            let formatted = AgentGuard.formatResponse(agent: agent, block: block)
            if !formatted.stdout.isEmpty { print(formatted.stdout, terminator: "") }
            if !formatted.stderr.isEmpty { fputs(formatted.stderr, stderr) }
            exit(formatted.exitCode)
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(1)
        }

    case .guardStatus:
        let statuses = AgentGuardInstaller.inspectAll()
        if parsed.jsonOutput {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(statuses), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else {
            for s in statuses {
                let det = s.detected ? "已检测到" : "未安装"
                print("\(s.id)\t\(s.displayName)\t\(det)\t\(s.state.displayName)\t\(s.configPath)")
            }
        }
        exit(0)

    case .guardInstall(let agent):
        if agent == "all" {
            let results = try AgentGuardInstaller.installDetected()
            if results.isEmpty {
                print("未检测到已安装的 AI Agent 配置目录。可指定名称手动安装，例如：ferret9 guard install cursor")
            } else {
                for r in results {
                    print("[OK] \(r.displayName)（\(r.id)）→ \(r.state.displayName)（\(r.configPath)）")
                }
            }
        } else {
            let r = try AgentGuardInstaller.install(agent: agent)
            print("[OK] \(r.displayName)（\(r.id)）→ \(r.state.displayName)（\(r.configPath)）")
        }
        exit(0)

    case .guardUninstall(let agent):
        let targets = (agent == "all") ? AgentGuardInstaller.supportedAgentIDs : [agent]
        for t in targets {
            let r = try AgentGuardInstaller.uninstall(agent: t)
            if r.detected || agent != "all" {
                print("[OK] 已卸载 \(r.displayName)（\(r.id)）Hook")
            }
        }
        exit(0)

    case .daemonInstall:
        try installUserLaunchAgent()
        exit(0)

    case .daemonUninstall:
        try uninstallUserLaunchAgent()
        exit(0)

    case .unlock:
        guard isatty(STDIN_FILENO) != 0 else {
            fputs("安全限制：ferret9 unlock 必须在交互式终端中运行，禁止非交互管道/AI Agent 传入动态码。\n", stderr)
            exit(2)
        }
        guard let cPtr = getpass("请输入 6 位动态码或应急恢复码: ") else {
            fputs("已取消输入\n", stderr)
            exit(1)
        }
        let code = String(cString: cPtr).trimmingCharacters(in: .whitespacesAndNewlines)
        let res = try BrokerClient.call(.totpUnlock(code: code), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .lock:
        let res = try BrokerClient.call(.totpLock, socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .migrateFromV1(let sourceDir, let targetRoot, let overwrite, let dryRun):
        // Prefer routing migration through the running `ferret9d` so only `ferret9d` owns the Keychain master key
        // and updates its live in-memory encrypted vault immediately.
        let defaultRoot = Ferret9Paths.userRoot.path
        if targetRoot == defaultRoot,
           let res = try? BrokerClient.call(
               .migrateFromV1(sourceDir: sourceDir, overwrite: overwrite, dryRun: dryRun),
               socketPath: socket,
               timeoutSeconds: 60
           ),
           let report = res.migration {
            if parsed.jsonOutput {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let data = try? enc.encode(report), let txt = String(data: data, encoding: .utf8) { print(txt) }
            } else {
                let mode = dryRun ? "[DRY-RUN] " : ""
                print("\(mode)迁移完成（经由 ferret9d）：源目录 \(report.sourceDirectory)")
                print("  发现：\(report.totalFound) 条 | 导入：\(report.imported) 条 | 跳过已存在：\(report.skippedExisting) 条 | 指纹核验通过：\(report.verifiedFingerprints) 条")
                for f in report.failed { fputs("  失败：\(f)\n", stderr) }
            }
            exit(report.failed.isEmpty ? 0 : 1)
        }

        // Offline fallback when targeting a custom `--target` directory or when daemon is not running.
        let rootURL = URL(fileURLWithPath: (targetRoot as NSString).expandingTildeInPath, isDirectory: true)
        try SecureFile.ensurePrivateDirectory(rootURL, mode: 0o700)
        let vaultFile = Ferret9Paths.vaultFile(in: rootURL)
        let keyProvider = KeychainMasterKeyProvider(
            service: "com.ferret9.vault.master-key",
            account: DaemonMode.user.rawValue,
            fallbackKeyFile: rootURL.appendingPathComponent(".master.key")
        )
        let vault = EncryptedVault(fileURL: vaultFile, keyProvider: keyProvider)
        let report = try V1Migrator.migrate(
            from: URL(fileURLWithPath: (sourceDir as NSString).expandingTildeInPath, isDirectory: true),
            into: vault,
            overwrite: overwrite,
            dryRun: dryRun
        )
        if parsed.jsonOutput {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(report), let txt = String(data: data, encoding: .utf8) { print(txt) }
        } else {
            let mode = dryRun ? "[DRY-RUN] " : ""
            print("\(mode)迁移完成：源目录 \(report.sourceDirectory)")
            print("  发现：\(report.totalFound) 条 | 导入：\(report.imported) 条 | 跳过已存在：\(report.skippedExisting) 条 | 指纹核验通过：\(report.verifiedFingerprints) 条")
            for f in report.failed { fputs("  失败：\(f)\n", stderr) }
        }
        exit(report.failed.isEmpty ? 0 : 1)

    case .list:
        let res = try BrokerClient.call(.list, socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .inspectFile(let path):
        let file = try readFileData(path)
        let res = try BrokerClient.call(.inspectText(label: file.label, contentBase64: file.data.base64EncodedString()), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .inspectStdin(let label):
        let data = try readStdinData()
        let res = try BrokerClient.call(.inspectText(label: label, contentBase64: data.base64EncodedString()), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .test(let name):
        let res = try BrokerClient.call(.test(name: name), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .addFile(let name, let path, let approval):
        let file = try readFileData(path)
        let res = try BrokerClient.call(.addInline(
            name: name, label: file.label, contentBase64: file.data.base64EncodedString(),
            origin: file.resolvedPath, overrideName: nil, overrideKind: nil, overrideDetail: nil,
            approval: approval, tags: nil
        ), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .addStdin(let name, let label, let approval):
        let data = try readStdinData()
        let res = try BrokerClient.call(.addInline(
            name: name, label: label, contentBase64: data.base64EncodedString(),
            origin: nil, overrideName: nil, overrideKind: nil, overrideDetail: nil,
            approval: approval, tags: nil
        ), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .addBatch:
        let raw = String(data: try readStdinData(), encoding: .utf8) ?? ""
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: true)
        var okCount = 0
        var failCount = 0
        for line in lines {
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { fputs("FAIL\t格式错误\n", stderr); failCount += 1; continue }
            do {
                let res = try BrokerClient.call(.addInline(
                    name: parts[0], label: parts[1], contentBase64: parts[2],
                    origin: nil, overrideName: nil, overrideKind: nil, overrideDetail: nil,
                    approval: nil, tags: nil
                ), socketPath: socket)
                if res.ok { okCount += 1; print("OK\t\(parts[0])") }
                else { failCount += 1; fputs("FAIL\t\(parts[0])\t\(res.message)\n", stderr) }
            } catch {
                failCount += 1; fputs("FAIL\t\(parts[0])\t\(error.localizedDescription)\n", stderr)
            }
        }
        print("added \(okCount) failed \(failCount)")
        exit(failCount == 0 ? 0 : 1)

    case .rename(let name, let detail):
        let res = try BrokerClient.call(.update(
            name: name, detail: detail, clearDetail: detail.isEmpty, kind: nil, rename: nil, approval: nil, tags: nil
        ), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .setApproval(let name, let policy):
        let res = try BrokerClient.call(.update(
            name: name, detail: nil, clearDetail: nil, kind: nil, rename: nil, approval: policy, tags: nil
        ), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .replaceFile(let name, let path, let cand):
        let file = try readFileData(path)
        let res = try BrokerClient.call(.replaceInline(
            name: name, candidateName: cand, label: file.label,
            contentBase64: file.data.base64EncodedString(), origin: file.resolvedPath
        ), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .replaceStdin(let name, let label, let cand):
        let data = try readStdinData()
        let res = try BrokerClient.call(.replaceInline(
            name: name, candidateName: cand, label: label,
            contentBase64: data.base64EncodedString(), origin: nil
        ), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .delete(let name):
        let res = try BrokerClient.call(.delete(name: name), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .audit(let limit, let cred, let sess, let onlyWrites):
        let res = try BrokerClient.call(.auditList(limit: limit, credential: cred, session: sess, onlyWrites: onlyWrites), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .approvalsList:
        let res = try BrokerClient.call(.pendingApprovals, socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .approve(let id):
        let res = try BrokerClient.call(.resolveApproval(id: id, approve: true, reason: "CLI 手动批准"), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .deny(let id, let reason):
        let res = try BrokerClient.call(.resolveApproval(id: id, approve: false, reason: reason), socketPath: socket)
        printResponse(res, json: parsed.jsonOutput)
        exit(res.ok ? 0 : 1)

    case .run(let name, let reviewed, let timeoutSeconds, let command):
        let requireReview = ProcessInfo.processInfo.environment["FERRET9_REQUIRE_REVIEW"] == "1"
        let execReq = ExecRequest(
            name: name,
            command: command,
            cwd: FileManager.default.currentDirectoryPath,
            reviewed: reviewed,
            session: sessionID(),
            timeoutSeconds: timeoutSeconds,
            requireReviewForWrites: requireReview,
            passthroughEnv: passthroughEnv()
        )
        let exitInfo = try BrokerClient.exec(
            execReq,
            socketPath: socket,
            onStdout: { writeAllIgnoringEPIPE(fd: STDOUT_FILENO, data: $0) },
            onStderr: { writeAllIgnoringEPIPE(fd: STDERR_FILENO, data: $0) },
            onNotice: { fputs("[ferret9] \($0)\n", stderr) }
        )
        exit(exitInfo.status)
    }
} catch let err as Ferret9Error {
    fputs((err.errorDescription ?? err.localizedDescription) + "\n", stderr)
    exit(2)
} catch {
    fputs(error.localizedDescription + "\n", stderr)
    exit(2)
}
