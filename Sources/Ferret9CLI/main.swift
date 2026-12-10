import Darwin
import Ferret9Core
import Foundation

// Ensure temporary credential files are wiped even on Ctrl+C / SIGTERM.
Darwin.signal(SIGPIPE, SIG_IGN)
Darwin.signal(SIGINT) { _ in
    SecureFile.cleanupAllTempFiles()
    Darwin._exit(130)
}
Darwin.signal(SIGTERM) { _ in
    SecureFile.cleanupAllTempFiles()
    Darwin._exit(143)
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

func printResponse(_ res: Response) {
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
}

func runDoctor(socketPath: String) -> Int32 {
    var ok = true
    print("Ferret9 CLI 版本：\(Ferret9Paths.version)")
    print("Socket 路径：\(socketPath)")

    if FileManager.default.fileExists(atPath: socketPath) {
        print("[OK] Socket 文件存在")
    } else {
        print("[FAIL] Socket 文件不存在（请确认 com.ferret9.service 已启动）")
        ok = false
    }

    do {
        let ping = try Client.call(.ping, socketPath: socketPath, timeoutSeconds: 5)
        if ping.ok {
            print("[OK] 服务在线（版本：\(ping.version ?? "unknown")）")
        } else {
            print("[FAIL] 服务返回错误：\(ping.message)")
            ok = false
        }
    } catch {
        print("[FAIL] 无法连接服务：\(error.localizedDescription)")
        ok = false
    }

    let selfPath = PeerGate.canonicalPath(CommandLine.arguments[0])
    let trusted = Set(Ferret9Paths.trustedExecutables.map(PeerGate.canonicalPath))
    if trusted.contains(selfPath) {
        print("[OK] 当前二进制路径受信任：\(selfPath)")
    } else {
        print("[WARN] 当前二进制路径不在默认信任列表：\(selfPath)（.material 可能被拒绝）")
    }

    let auditDir = AuditLog.directory
    print("客户端审计目录：\(auditDir.path)")
    return ok ? 0 : 1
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

    case .list:
        let res = try Client.call(.list, socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .inspectFile(let path):
        // Read file in CLI process (user privilege) and send inline to daemon.
        let file = try readFileData(path)
        let res = try Client.call(.inspectText(label: file.label, contentBase64: file.data.base64EncodedString()), socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .inspectStdin(let label):
        let data = try readStdinData()
        let res = try Client.call(.inspectText(label: label, contentBase64: data.base64EncodedString()), socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .test(let name):
        let res = try Client.call(.test(name: name), socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .addFile(let name, let path):
        let file = try readFileData(path)
        let auth = try Grant.issue(uses: 1)
        let req = Request.addInline(
            name: name,
            label: file.label,
            contentBase64: file.data.base64EncodedString(),
            origin: file.resolvedPath,
            overrideName: nil,
            overrideKind: nil,
            overrideDetail: nil,
            authorization: auth
        )
        let res = try Client.call(req, socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .addStdin(let name, let label):
        let data = try readStdinData()
        let auth = try Grant.issue(uses: 1)
        let req = Request.addInline(
            name: name,
            label: label,
            contentBase64: data.base64EncodedString(),
            origin: nil,
            overrideName: nil,
            overrideKind: nil,
            overrideDetail: nil,
            authorization: auth
        )
        let res = try Client.call(req, socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .addBatch:
        let raw = String(data: try readStdinData(), encoding: .utf8) ?? ""
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: true)
        guard !lines.isEmpty else { throw Ferret9Error.invalid("批量输入为空") }
        let auth = try Grant.issue(uses: lines.count)
        var okCount = 0
        var failCount = 0
        for line in lines {
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3 else {
                fputs("FAIL\t格式错误\n", stderr)
                failCount += 1
                continue
            }
            let req = Request.addInline(
                name: parts[0],
                label: parts[1],
                contentBase64: parts[2],
                origin: nil,
                overrideName: nil,
                overrideKind: nil,
                overrideDetail: nil,
                authorization: auth
            )
            do {
                let res = try Client.call(req, socketPath: socket)
                if res.ok {
                    okCount += 1
                    print("OK\t\(parts[0])")
                } else {
                    failCount += 1
                    fputs("FAIL\t\(parts[0])\t\(res.message)\n", stderr)
                }
            } catch {
                failCount += 1
                fputs("FAIL\t\(parts[0])\t\(error.localizedDescription)\n", stderr)
            }
        }
        print("added \(okCount) failed \(failCount)")
        exit(failCount == 0 ? 0 : 1)

    case .rename(let name, let detail):
        let auth = try Grant.issue(uses: 1)
        let req = Request.update(
            name: name,
            detail: detail,
            clearDetail: detail.isEmpty,
            kind: nil,
            rename: nil,
            authorization: auth
        )
        let res = try Client.call(req, socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .replaceFile(let name, let path, let candidate):
        let file = try readFileData(path)
        let auth = try Grant.issue(uses: 1)
        let req = Request.updateInline(
            name: name,
            candidateName: candidate,
            label: file.label,
            contentBase64: file.data.base64EncodedString(),
            origin: file.resolvedPath,
            authorization: auth
        )
        let res = try Client.call(req, socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .replaceStdin(let name, let label, let candidate):
        let data = try readStdinData()
        let auth = try Grant.issue(uses: 1)
        let req = Request.updateInline(
            name: name,
            candidateName: candidate,
            label: label,
            contentBase64: data.base64EncodedString(),
            origin: nil,
            authorization: auth
        )
        let res = try Client.call(req, socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .delete(let name):
        let auth = try Grant.issue(uses: 1)
        let res = try Client.call(.delete(name: name, authorization: auth), socketPath: socket)
        printResponse(res)
        exit(res.ok ? 0 : 1)

    case .run(let name, let reviewed, let timeoutSeconds, let command):
        let res = try Client.call(.material(name: name), socketPath: socket)
        guard res.ok, let got = res.material else {
            throw Ferret9Error.unavailable(res.message.isEmpty ? "没有这条凭据" : res.message)
        }
        let item = StoredCredential(name: got.name, kind: got.kind, fields: got.fields, secrets: got.secrets)
        let requireReview = ProcessInfo.processInfo.environment["FERRET9_REQUIRE_REVIEW"] == "1"
        let outcome = Runner.run(
            item: item,
            command: command,
            reviewed: reviewed,
            secrets: item.secrets,
            timeoutSeconds: timeoutSeconds,
            requireReviewForWrites: requireReview
        )
        AuditLog.record(
            AuditLog.Entry(
                time: Fingerprint.stamp(),
                session: sessionID(),
                name: name,
                kind: item.kind,
                command: command.joined(separator: " "),
                reviewed: reviewed,
                writeOperation: outcome.writeOperation,
                status: outcome.status,
                output: outcome.output
            ),
            secrets: item.secrets
        )
        // Preserve stdout/stderr separation so pipes (`| jq`) stay clean!
        if !outcome.stdout.isEmpty {
            print(outcome.stdout)
        }
        if !outcome.stderr.isEmpty {
            fputs(outcome.stderr + "\n", stderr)
        }
        exit(outcome.status)
    }
} catch let err as Ferret9Error {
    fputs((err.errorDescription ?? err.localizedDescription) + "\n", stderr)
    exit(2)
} catch {
    fputs(error.localizedDescription + "\n", stderr)
    exit(2)
}
