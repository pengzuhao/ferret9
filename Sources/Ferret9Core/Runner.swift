import Darwin
import Foundation

/// Policy checks for brokered CLI execution (write-op classification, exfiltration guards).
public enum CommandPolicy {
    /// Returns an error message if the command violates security policy for the credential kind.
    public static func validate(kind: String, command: [String]) -> String? {
        guard let bin = command.first else { return "命令为空" }
        let rest = Array(command.dropFirst())

        switch kind {
        case "kubeconfig":
            guard bin == "kubectl" else { return nil }
            // Block dumping raw embedded credentials/certificates from kubeconfig.
            if rest.contains("config") && rest.contains("view") && rest.contains("--raw") {
                return "禁止通过 kubectl config view --raw 导出原始凭据"
            }
            return nil

        case "cloudflare":
            guard bin == "curl" else { return nil }
            if let badFlag = forbiddenCurlFlag(in: rest) {
                return "安全策略拒绝 curl 参数 \(badFlag)（可能泄露凭据头或覆盖配置）"
            }
            guard let host = extractCurlHost(from: rest) else {
                return "curl 命令必须包含明确的 https:// 目标地址"
            }
            guard host == "api.cloudflare.com" || host.hasSuffix(".cloudflare.com") else {
                return "Cloudflare 凭据只允许发往 *.cloudflare.com，已拒绝 \(host)"
            }
            return nil

        case "feishu":
            guard bin == "curl" else { return nil }
            if let badFlag = forbiddenCurlFlag(in: rest) {
                return "安全策略拒绝 curl 参数 \(badFlag)（可能泄露凭据头或覆盖配置）"
            }
            guard let host = extractCurlHost(from: rest) else {
                return "curl 命令必须包含明确的 https:// 目标地址"
            }
            let allowed = host == "open.feishu.cn"
                || host.hasSuffix(".feishu.cn")
                || host == "open.larksuite.com"
                || host.hasSuffix(".larksuite.com")
            guard allowed else {
                return "飞书凭据只允许发往飞书/Lark 官方域名，已拒绝 \(host)"
            }
            return nil

        default:
            return nil
        }
    }

    /// Best-effort classification of whether a brokered command mutates remote state.
    public static func isWriteOperation(kind: String, command: [String]) -> Bool {
        let lower = command.map { $0.lowercased() }
        guard let bin = lower.first else { return false }
        let rest = Array(lower.dropFirst())

        switch bin {
        case "kubectl":
            let mutating: Set<String> = [
                "apply", "create", "delete", "patch", "replace", "edit", "scale",
                "autoscale", "rollout", "cordon", "uncordon", "drain", "taint",
                "label", "annotate", "set", "exec", "cp", "expose",
            ]
            return rest.contains { mutating.contains($0) }
        case "curl":
            if let i = rest.firstIndex(where: { $0 == "-x" || $0 == "--request" }), i + 1 < rest.count {
                let method = rest[i + 1]
                return method != "get" && method != "head"
            }
            return rest.contains {
                $0 == "-d" || $0 == "--data" || $0 == "--data-raw" || $0 == "--data-binary"
                    || $0 == "-f" || $0 == "--form" || $0 == "-t" || $0 == "--upload-file"
            }
        case "aws":
            let action = rest.dropFirst().first ?? ""
            let readPrefixes = ["get-", "list-", "describe-", "head-", "check-", "lookup-"]
            return !action.isEmpty && !readPrefixes.contains { action.hasPrefix($0) }
        case "aliyun", "tccli":
            let action = rest.dropFirst().first ?? ""
            let readPrefixes = ["describe", "list", "get", "query", "check", "search"]
            return !action.isEmpty && !readPrefixes.contains { action.hasPrefix($0) }
        case "gh":
            let sub = rest.first ?? ""
            if sub == "api" {
                return rest.contains("-x") || rest.contains("--method") || rest.contains("-f") || rest.contains("--field")
            }
            let readSubs: Set<String> = ["status", "auth", "search", "browse"]
            if readSubs.contains(sub) { return false }
            let verb = rest.dropFirst().first ?? ""
            return !["list", "view", "status", "diff", "checks", "ls"].contains(verb)
        case "ssh":
            return true
        case "ssh-keygen":
            return false
        default:
            return false
        }
    }

    private static func forbiddenCurlFlag(in args: [String]) -> String? {
        let exact: Set<String> = [
            "-v", "--verbose", "--trace", "--trace-ascii", "--trace-config",
            "-K", "--config", "--next", "-D", "--dump-header", "--write-out", "-w",
        ]
        for arg in args {
            if exact.contains(arg) { return arg }
            if arg.hasPrefix("--trace=") || arg.hasPrefix("--trace-ascii=") || arg.hasPrefix("--config=") {
                return arg
            }
            // Catch combined short flags like `-sv` or `-vS`
            if arg.hasPrefix("-"), !arg.hasPrefix("--"), arg.count > 2,
               arg.dropFirst().contains(where: { $0 == "v" || $0 == "K" || $0 == "D" }) {
                return arg
            }
        }
        return nil
    }

    private static func extractCurlHost(from args: [String]) -> String? {
        for arg in args where arg.hasPrefix("https://") || arg.hasPrefix("http://") {
            if let url = URL(string: arg), let host = url.host?.lowercased(), !host.isEmpty {
                return host
            }
        }
        return nil
    }
}

/// Runs an official CLI with a stored credential without putting the material
/// on the command line. Reads stdout/stderr concurrently (no pipe deadlock),
/// separates streams cleanly, enforces policy and timeout, and cleans temp files safely.
public enum Runner {
    public struct Outcome: Equatable, Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
        public var blocked: Bool
        public var timedOut: Bool
        public var writeOperation: Bool

        public var output: String {
            [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        }

        public init(
            status: Int32,
            stdout: String = "",
            stderr: String = "",
            blocked: Bool = false,
            timedOut: Bool = false,
            writeOperation: Bool = false
        ) {
            self.status = status
            self.stdout = stdout
            self.stderr = stderr
            self.blocked = blocked
            self.timedOut = timedOut
            self.writeOperation = writeOperation
        }
    }

    public static let reviewFlag = "--reviewed"
    public static let defaultTimeoutSeconds: TimeInterval = 120

    public static func run(
        item: StoredCredential,
        command: [String],
        reviewed: Bool,
        secrets: [String],
        timeoutSeconds: TimeInterval = defaultTimeoutSeconds,
        requireReviewForWrites: Bool = false
    ) -> Outcome {
        guard !command.isEmpty else {
            return Outcome(status: 2, stderr: "命令为空")
        }
        guard let bin = command.first, !bin.contains("/") else {
            return Outcome(status: 2, stderr: "只接受命令名，不接受路径")
        }
        if let violation = CommandPolicy.validate(kind: item.kind, command: command) {
            return Outcome(status: 2, stderr: violation, blocked: true)
        }
        let isWrite = CommandPolicy.isWriteOperation(kind: item.kind, command: command)
        if requireReviewForWrites && isWrite && !reviewed {
            return Outcome(status: 2, stderr: "写操作必须显式加 --reviewed", blocked: true, writeOperation: true)
        }
        guard var prepared = prepare(item, command: command) else {
            return Outcome(status: 2, stderr: "类型 \(item.kind) 不支持代发命令 \(bin)", writeOperation: isWrite)
        }

        var tempURL: URL?
        defer {
            if let tempURL { SecureFile.removeTempFile(tempURL) }
        }

        do {
            if let mint = prepared.mint {
                let minted = try mint()
                prepared.body = minted.body
                prepared.extraSecrets += minted.secrets
            }
            let tempPath: String
            if prepared.needsTempFile {
                let created = try SecureFile.createTempFile(prefix: "ferret9", data: Data(prepared.body.utf8))
                tempURL = created
                tempPath = created.path
            } else {
                tempPath = ""
            }

            let ran = try execute(
                prepared.binary,
                prepared.arguments(tempPath),
                env: prepared.env(tempPath),
                timeoutSeconds: timeoutSeconds
            )
            let allSecrets = secrets + prepared.extraSecrets
            if Fingerprint.containsSecret(ran.stdout, secrets: allSecrets)
                || Fingerprint.containsSecret(ran.stderr, secrets: allSecrets) {
                return Outcome(
                    status: ran.status,
                    stdout: "",
                    stderr: "输出已拦截（检测到敏感凭据）",
                    blocked: true,
                    timedOut: ran.timedOut,
                    writeOperation: isWrite
                )
            }
            return Outcome(
                status: ran.status,
                stdout: ran.stdout,
                stderr: ran.stderr,
                blocked: false,
                timedOut: ran.timedOut,
                writeOperation: isWrite
            )
        } catch {
            return Outcome(status: 2, stderr: "代发失败：\(error.localizedDescription)", writeOperation: isWrite)
        }
    }

    public struct Prepared {
        public var binary: String
        public var needsTempFile: Bool
        public var arguments: (String) -> [String]
        public var env: (String) -> [String: String]
        public var body: String
        public var extraSecrets: [String]
        public var mint: (() throws -> (body: String, secrets: [String]))?
    }

    public static func prepare(_ item: StoredCredential, command: [String]) -> Prepared? {
        guard !command.isEmpty else { return nil }
        switch item.kind {
        case "kubeconfig":
            guard command[0] == "kubectl", let doc = item.fields["document"] else { return nil }
            return Prepared(
                binary: binary("kubectl"),
                needsTempFile: true,
                arguments: { path in ["--kubeconfig", path] + Array(command.dropFirst()) },
                env: { _ in [:] },
                body: doc,
                extraSecrets: [],
                mint: nil
            )

        case "aliyun":
            guard command[0] == "aliyun",
                  let id = item.fields["access_key_id"], let secret = item.fields["access_key_secret"] else { return nil }
            let region = item.fields["region"].flatMap { $0.isEmpty ? nil : $0 } ?? "cn-hangzhou"
            let profile = item.fields["profile"].flatMap { $0.isEmpty ? nil : $0 } ?? "default"
            guard let body = jsonText([
                "current": profile,
                "profiles": [[
                    "name": profile,
                    "mode": "AK",
                    "access_key_id": id,
                    "access_key_secret": secret,
                    "region_id": region,
                    "output_format": "json",
                    "language": "zh",
                ]],
            ]) else { return nil }
            return Prepared(
                binary: binary("aliyun"),
                needsTempFile: true,
                arguments: { path in ["--config-path", path] + Array(command.dropFirst()) },
                env: { _ in [:] },
                body: body,
                extraSecrets: [id, secret],
                mint: nil
            )

        case "aws":
            guard command[0] == "aws",
                  let id = item.fields["access_key_id"], let secret = item.fields["access_key_secret"] else { return nil }
            let profile = item.fields["profile"].flatMap { $0.isEmpty ? nil : $0 } ?? "default"
            guard let body = iniCredential(profile: profile, id: id, secret: secret) else { return nil }
            return Prepared(
                binary: binary("aws"),
                needsTempFile: true,
                arguments: { _ in Array(command.dropFirst()) },
                env: { path in
                    [
                        "AWS_SHARED_CREDENTIALS_FILE": path,
                        "AWS_CONFIG_FILE": "/dev/null",
                        "AWS_PROFILE": profile,
                    ]
                },
                body: body,
                extraSecrets: [id, secret],
                mint: nil
            )

        case "cloudflare":
            guard command[0] == "curl", let token = item.fields["api_token"], !token.isEmpty,
                  let header = bearerHeader(token) else { return nil }
            return Prepared(
                binary: binary("curl"),
                needsTempFile: true,
                arguments: { path in ["--config", path] + Array(command.dropFirst()) },
                env: { _ in [:] },
                body: header,
                extraSecrets: [token],
                mint: nil
            )

        case "feishu":
            guard command[0] == "curl",
                  let app = item.fields["app_id"], let secret = item.fields["app_secret"],
                  !app.isEmpty, !secret.isEmpty else { return nil }
            return Prepared(
                binary: binary("curl"),
                needsTempFile: true,
                arguments: { path in ["--config", path] + Array(command.dropFirst()) },
                env: { _ in [:] },
                body: "",
                extraSecrets: [secret],
                mint: {
                    let ticket = try feishuTicket(app: app, secret: secret)
                    guard let header = bearerHeader(ticket) else {
                        throw Ferret9Error.unavailable("飞书票无法编码")
                    }
                    return (body: header, secrets: [ticket])
                }
            )

        case "private-key":
            guard var doc = item.fields["document"], !doc.isEmpty else { return nil }
            if !doc.hasSuffix("\n") { doc += "\n" }
            switch command[0] {
            case "ssh":
                return Prepared(
                    binary: binary("ssh"),
                    needsTempFile: true,
                    arguments: { path in ["-i", path, "-o", "IdentitiesOnly=yes"] + Array(command.dropFirst()) },
                    env: { _ in [:] },
                    body: doc,
                    extraSecrets: [],
                    mint: nil
                )
            case "ssh-keygen":
                var rest = Array(command.dropFirst())
                if let i = rest.firstIndex(where: { $0 == "-lf" || $0 == "-fl" }) { rest[i] = "-l" }
                return Prepared(
                    binary: binary("ssh-keygen"),
                    needsTempFile: true,
                    arguments: { path in rest + ["-f", path] },
                    env: { _ in [:] },
                    body: doc,
                    extraSecrets: [],
                    mint: nil
                )
            default:
                return nil
            }

        case "github":
            guard command[0] == "gh", let token = item.fields["token"], !token.isEmpty else { return nil }
            return Prepared(
                binary: binary("gh"),
                needsTempFile: false,
                arguments: { _ in Array(command.dropFirst()) },
                env: { _ in ["GH_TOKEN": token, "GH_PROMPT_DISABLED": "1"] },
                body: "",
                extraSecrets: [token],
                mint: nil
            )

        case "tcloud":
            guard command[0] == "tccli",
                  let id = item.fields["secret_id"], let key = item.fields["secret_key"],
                  !id.isEmpty, !key.isEmpty else { return nil }
            return Prepared(
                binary: binary("tccli"),
                needsTempFile: false,
                arguments: { _ in Array(command.dropFirst()) },
                env: { _ in ["TENCENTCLOUD_SECRET_ID": id, "TENCENTCLOUD_SECRET_KEY": key] },
                body: "",
                extraSecrets: [id, key],
                mint: nil
            )

        default:
            return nil
        }
    }

    static func feishuTicket(app: String, secret: String) throws -> String {
        guard let body = jsonText(["app_id": app, "app_secret": secret]) else {
            throw Ferret9Error.unavailable("飞书凭据无法编码")
        }
        let file = try SecureFile.createTempFile(prefix: "ferret9-feishu", data: Data(body.utf8))
        defer { SecureFile.removeTempFile(file) }
        let ran = try execute(
            binary("curl"),
            [
                "-sS", "--max-time", "20", "-X", "POST", "-H", "Content-Type: application/json",
                "--data-binary", "@\(file.path)",
                "https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal",
            ],
            env: [:],
            timeoutSeconds: 25
        )
        guard let data = ran.stdout.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["code"] as? NSNumber)?.intValue == 0,
              let ticket = obj["tenant_access_token"] as? String, !ticket.isEmpty else {
            throw Ferret9Error.unavailable("飞书换票失败")
        }
        return ticket
    }

    public static func jsonText(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    public static func curlQuoted(_ value: String) -> String? {
        guard !value.contains("\n"), !value.contains("\r") else { return nil }
        return value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    public static func bearerHeader(_ token: String) -> String? {
        guard let quoted = curlQuoted(token) else { return nil }
        return "header = \"Authorization: Bearer \(quoted)\"\n"
    }

    public static func iniCredential(profile: String, id: String, secret: String) -> String? {
        guard [profile, id, secret].allSatisfy({ !$0.contains("\n") && !$0.contains("\r") }),
              !profile.contains("["), !profile.contains("]") else { return nil }
        return "[\(profile)]\naws_access_key_id=\(id)\naws_secret_access_key=\(secret)\n"
    }

    public static func binary(_ name: String) -> String {
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path
        var searchDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", local]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":").map(String.init) where !dir.isEmpty {
                if !searchDirs.contains(dir) { searchDirs.append(dir) }
            }
        }
        for dir in searchDirs {
            let path = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/usr/bin/" + name
    }

    public struct Ran: Equatable, Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
        public var timedOut: Bool

        public var combinedOutput: String {
            [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    /// Executes a child process while draining stdout and stderr concurrently to avoid
    /// pipe-buffer deadlocks, with configurable timeout enforcement.
    public static func execute(
        _ path: String,
        _ args: [String],
        env: [String: String],
        timeoutSeconds: TimeInterval = defaultTimeoutSeconds
    ) throws -> Ran {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args

        var merged = ProcessInfo.processInfo.environment
        for key in [
            "KUBECONFIG",
            "ALIBABA_CLOUD_ACCESS_KEY_ID", "ALIBABA_CLOUD_ACCESS_KEY_SECRET", "ALIBABA_CLOUD_SECURITY_TOKEN",
            "ALIBABACLOUD_ACCESS_KEY_ID", "ALIBABACLOUD_ACCESS_KEY_SECRET",
            "ALICLOUD_ACCESS_KEY_ID", "ALICLOUD_ACCESS_KEY_SECRET",
            "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN",
            "AWS_PROFILE", "AWS_SHARED_CREDENTIALS_FILE", "AWS_CONFIG_FILE",
            "GH_TOKEN", "GITHUB_TOKEN",
            "TENCENTCLOUD_SECRET_ID", "TENCENTCLOUD_SECRET_KEY", "TENCENTCLOUD_TOKEN",
        ] {
            merged.removeValue(forKey: key)
        }
        env.forEach { merged[$0.key] = $0.value }
        p.environment = merged

        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        try p.run()

        // Drain stdout and stderr concurrently BEFORE waiting for exit — prevents pipe deadlock.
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

        let stdoutText = (String(data: outBox.data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var stderrText = (String(data: errBox.data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if timedOut {
            let note = "命令执行超时（>\(Int(timeoutSeconds))s），已终止"
            stderrText = stderrText.isEmpty ? note : "\(stderrText)\n\(note)"
        }
        let status: Int32 = timedOut ? 124 : p.terminationStatus
        return Ran(status: status, stdout: stdoutText, stderr: stderrText, timedOut: timedOut)
    }
}
