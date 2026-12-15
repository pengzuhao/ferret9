import Foundation

/// Transparent, read-only connectivity probe engine.
/// Splits every probe into two explicit steps:
/// 1. `describe(_:)` — returns the exact read-only command & remote target (ZERO execution).
/// 2. `execute(_:allSecrets:)` — executes the read-only probe, scrubs secrets, and returns structured output.
public enum ProbeEngine {
    public static func describe(_ item: StoredCredential) -> ProbePlan {
        switch item.kind {
        case "kubeconfig":
            let server = extractKubeServer(from: item.fields["document"] ?? "") ?? "kubeconfig 中的 APIServer"
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: server,
                commandDisplay: "kubectl get --raw /version --request-timeout=8s",
                summary: "向集群 APIServer 发送只读 /version 请求，验证证书与网络连通性。"
            )

        case "aliyun":
            let region = item.fields["region"].flatMap { $0.isEmpty ? nil : $0 } ?? "cn-hangzhou"
            let endpoint = "ecs.\(region).aliyuncs.com"
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: endpoint,
                commandDisplay: "GET https://\(endpoint)/?Action=DescribeRegions&Version=2014-05-26",
                summary: "调用阿里云只读 DescribeRegions 接口校验 AccessKey 有效性。"
            )

        case "aws":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: "sts.amazonaws.com",
                commandDisplay: "aws sts get-caller-identity --output json",
                summary: "调用 AWS STS 只读 GetCallerIdentity 验证账号与身份 ARN。"
            )

        case "cloudflare":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: "api.cloudflare.com",
                commandDisplay: "curl -sS --max-time 12 https://api.cloudflare.com/client/v4/user/tokens/verify",
                summary: "调用 Cloudflare 官方只读 Token 校验接口确认状态与有效期。"
            )

        case "feishu":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: "open.feishu.cn",
                commandDisplay: "POST /open-apis/auth/v3/tenant_access_token/internal → GET /open-apis/bot/v3/info",
                summary: "使用 AppID/AppSecret 换取临时 tenant_access_token 并只读查询机器人信息。"
            )

        case "github":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: "api.github.com",
                commandDisplay: "gh api user --jq '{login, id, type}'",
                summary: "调用 GitHub API 只读查询当前 Token 对应的账号身份。"
            )

        case "tcloud":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .remoteReadOnly,
                target: "sts.tencentcloudapi.com",
                commandDisplay: "tccli sts GetCallerIdentity",
                summary: "调用腾讯云 STS 只读 GetCallerIdentity 验证 SecretId/SecretKey。"
            )

        case "private-key":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .localOnly,
                target: "本机（不发起网络连接）",
                commandDisplay: "ssh-keygen -lf <临时私钥文件>",
                summary: "仅在本机使用 ssh-keygen 校验私钥格式并计算公钥指纹，不连接任何远程主机。"
            )

        case "ossutil":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .fieldCheckOnly,
                target: item.fields["endpoint"].flatMap { $0.isEmpty ? nil : $0 } ?? "本机（不发起网络连接）",
                commandDisplay: "校验 access_key_id / access_key_secret 字段完整性",
                summary: "本地校验加密字段完整性（不连线上 OSS），代发请用 ferret9 run。",
                supported: true
            )

        case "redis":
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .fieldCheckOnly,
                target: item.fields["host"].flatMap { $0.isEmpty ? nil : $0 } ?? "本机（不发起网络连接）",
                commandDisplay: "校验 host / password 字段完整性（不连线上 Redis）",
                summary: "本地校验加密字段完整性（不连线上 Redis），代发请用 ferret9 run。",
                supported: true
            )

        default:
            return ProbePlan(
                credential: item.name,
                kind: item.kind,
                mode: .fieldCheckOnly,
                target: "本机（不发起网络连接）",
                commandDisplay: "校验字段完整性",
                summary: "类型 \(item.kind) 未内置远端探测逻辑，仅校验库内记录可读。",
                supported: true
            )
        }
    }

    public static func execute(_ item: StoredCredential, allSecrets: [String] = []) -> ProbeResult {
        let plan = describe(item)
        let start = Date()
        func elapsed() -> Int { max(1, Int(Date().timeIntervalSince(start) * 1000)) }
        let checkSecrets = Array(Set(allSecrets + item.secrets))

        func finalize(ok: Bool, summary: String, rawOutput: String, exitCode: Int32, extraSecrets: [String] = []) -> ProbeResult {
            let secrets = Array(Set(checkSecrets + extraSecrets))
            if Redactor.containsSecret(rawOutput, secrets: secrets) {
                return ProbeResult(
                    ok: false,
                    mode: plan.mode,
                    commandDisplay: plan.commandDisplay,
                    summary: "输出已拦截（检测到敏感凭据）",
                    output: "输出包含敏感凭据片段，已被 Ferret9 安全拦截。",
                    exitCode: exitCode,
                    durationMs: elapsed(),
                    blocked: true
                )
            }
            let safeOut = Redactor.redact(rawOutput, secrets: secrets, maxLength: 4000)
            return ProbeResult(
                ok: ok,
                mode: plan.mode,
                commandDisplay: plan.commandDisplay,
                summary: summary,
                output: safeOut,
                exitCode: exitCode,
                durationMs: elapsed(),
                blocked: false
            )
        }

        switch item.kind {
        case "kubeconfig":
            guard let doc = item.fields["document"], !doc.isEmpty else {
                return finalize(ok: false, summary: "kubeconfig 内容缺失", rawOutput: "", exitCode: 2)
            }
            do {
                let file = try SecureFile.createTempFile(prefix: "ferret9-probe", extension: "yaml", data: Data(doc.utf8))
                defer { SecureFile.removeTempFile(file) }
                var args = ["--kubeconfig", file.path]
                if let ctx = item.fields["context"], !ctx.isEmpty {
                    args += ["--context", ctx]
                }
                args += ["get", "--raw", "/version", "--request-timeout=8s"]
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("kubectl"),
                    arguments: args,
                    cwd: nil,
                    env: [:],
                    timeoutSeconds: 12
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if ran.status == 0 {
                    var versionNote = "集群连通正常"
                    if let data = ran.stdout.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let gitVer = obj["gitVersion"] as? String {
                        versionNote = "集群连通正常（\(gitVer)）"
                    }
                    return finalize(ok: true, summary: versionNote, rawOutput: out, exitCode: 0)
                }
                return finalize(ok: false, summary: "集群探测失败（exit \(ran.status)）", rawOutput: out, exitCode: ran.status)
            } catch {
                return finalize(ok: false, summary: "探测执行异常", rawOutput: error.localizedDescription, exitCode: 2)
            }

        case "aliyun":
            guard let k = item.fields["access_key_id"], let s = item.fields["access_key_secret"] else {
                return finalize(ok: false, summary: "AccessKey 字段缺失", rawOutput: "", exitCode: 2)
            }
            let region = item.fields["region"].flatMap { $0.isEmpty ? nil : $0 } ?? "cn-hangzhou"
            do {
                let url = try AliyunSignature.url(
                    endpoint: "ecs.\(region).aliyuncs.com",
                    parameters: [
                        "Action": "DescribeRegions",
                        "Version": "2014-05-26",
                        "AccessKeyId": k,
                        "RegionId": region,
                    ],
                    secret: s
                )
                let data = try httpGet(url, timeoutSeconds: 12)
                let text = String(decoding: data, as: UTF8.self)
                let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                if let code = obj?["Code"] as? String {
                    let msg = (obj?["Message"] as? String) ?? code
                    return finalize(ok: false, summary: "阿里云拒绝：\(code)", rawOutput: msg, exitCode: 1, extraSecrets: [k, s])
                }
                let regions = ((obj?["Regions"] as? [String: Any])?["Region"] as? [[String: Any]])?.count
                let summary = regions.map { "阿里云鉴权通过（可见 \($0) 个 Region）" } ?? "阿里云只读探测成功"
                return finalize(ok: true, summary: summary, rawOutput: text, exitCode: 0, extraSecrets: [k, s])
            } catch {
                return finalize(ok: false, summary: "阿里云请求失败", rawOutput: error.localizedDescription, exitCode: 2, extraSecrets: [k, s])
            }

        case "aws":
            guard let id = item.fields["access_key_id"], let secret = item.fields["access_key_secret"] else {
                return finalize(ok: false, summary: "AWS 字段缺失", rawOutput: "", exitCode: 2)
            }
            let profile = item.fields["profile"].flatMap { $0.isEmpty ? nil : $0 } ?? "default"
            guard let body = ProviderHelpers.iniCredential(profile: profile, id: id, secret: secret) else {
                return finalize(ok: false, summary: "AWS 凭据无法编码", rawOutput: "", exitCode: 2)
            }
            do {
                let file = try SecureFile.createTempFile(prefix: "ferret9-probe-aws", data: Data(body.utf8))
                defer { SecureFile.removeTempFile(file) }
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("aws"),
                    arguments: ["sts", "get-caller-identity", "--output", "json"],
                    cwd: nil,
                    env: ["AWS_SHARED_CREDENTIALS_FILE": file.path, "AWS_CONFIG_FILE": "/dev/null", "AWS_PROFILE": profile],
                    timeoutSeconds: 15
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return finalize(
                    ok: ran.status == 0,
                    summary: ran.status == 0 ? "AWS STS 身份验证通过" : "AWS 探测失败（exit \(ran.status)）",
                    rawOutput: out,
                    exitCode: ran.status,
                    extraSecrets: [id, secret]
                )
            } catch {
                return finalize(ok: false, summary: "aws CLI 执行失败", rawOutput: error.localizedDescription, exitCode: 2, extraSecrets: [id, secret])
            }

        case "cloudflare":
            guard let token = item.fields["api_token"], !token.isEmpty,
                  let header = ProviderHelpers.bearerHeader(token) else {
                return finalize(ok: false, summary: "Cloudflare api_token 缺失", rawOutput: "", exitCode: 2)
            }
            do {
                let file = try SecureFile.createTempFile(prefix: "ferret9-probe-cf", data: Data(header.utf8))
                defer { SecureFile.removeTempFile(file) }
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("curl"),
                    arguments: ["--config", file.path, "-sS", "--max-time", "12", "https://api.cloudflare.com/client/v4/user/tokens/verify"],
                    cwd: nil,
                    env: [:],
                    timeoutSeconds: 15
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed = (try? JSONSerialization.jsonObject(with: Data(ran.stdout.utf8))) as? [String: Any]
                let success = (parsed?["success"] as? Bool) == true
                let statusStr = ((parsed?["result"] as? [String: Any])?["status"] as? String) ?? ""
                let ok = ran.status == 0 && success
                return finalize(
                    ok: ok,
                    summary: ok ? "Cloudflare Token 有效\(statusStr.isEmpty ? "" : "（\(statusStr)）")" : "Cloudflare Token 校验失败",
                    rawOutput: out,
                    exitCode: ok ? 0 : max(1, ran.status),
                    extraSecrets: [token]
                )
            } catch {
                return finalize(ok: false, summary: "Cloudflare 请求失败", rawOutput: error.localizedDescription, exitCode: 2, extraSecrets: [token])
            }

        case "feishu":
            guard let app = item.fields["app_id"], let secret = item.fields["app_secret"], !app.isEmpty, !secret.isEmpty else {
                return finalize(ok: false, summary: "飞书 app_id/app_secret 缺失", rawOutput: "", exitCode: 2)
            }
            do {
                let ticket = try mintFeishuTicket(app: app, secret: secret)
                guard let header = ProviderHelpers.bearerHeader(ticket) else {
                    return finalize(ok: false, summary: "飞书临时票编码失败", rawOutput: "", exitCode: 2, extraSecrets: [secret, ticket])
                }
                let file = try SecureFile.createTempFile(prefix: "ferret9-probe-fs", data: Data(header.utf8))
                defer { SecureFile.removeTempFile(file) }
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("curl"),
                    arguments: ["--config", file.path, "-sS", "--max-time", "12", "https://open.feishu.cn/open-apis/bot/v3/info"],
                    cwd: nil,
                    env: [:],
                    timeoutSeconds: 15
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed = (try? JSONSerialization.jsonObject(with: Data(ran.stdout.utf8))) as? [String: Any]
                let code = (parsed?["code"] as? NSNumber)?.intValue
                let ok = ran.status == 0 && (code == 0 || code == nil)
                let botName = ((parsed?["bot"] as? [String: Any])?["app_name"] as? String) ?? ""
                return finalize(
                    ok: ok,
                    summary: ok ? "飞书换票与只读探测通过\(botName.isEmpty ? "" : "（\(botName)）")" : "飞书接口返回错误（code=\(code ?? -1)）",
                    rawOutput: out,
                    exitCode: ok ? 0 : 1,
                    extraSecrets: [secret, ticket]
                )
            } catch {
                return finalize(ok: false, summary: "飞书换票失败", rawOutput: error.localizedDescription, exitCode: 2, extraSecrets: [secret])
            }

        case "github":
            guard let token = item.fields["token"], !token.isEmpty else {
                return finalize(ok: false, summary: "GitHub token 缺失", rawOutput: "", exitCode: 2)
            }
            do {
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("gh"),
                    arguments: ["api", "user", "--jq", "{login, id, type}"],
                    cwd: nil,
                    env: ["GH_TOKEN": token, "GH_PROMPT_DISABLED": "1"],
                    timeoutSeconds: 15
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return finalize(
                    ok: ran.status == 0,
                    summary: ran.status == 0 ? "GitHub Token 鉴权通过" : "GitHub 探测失败（exit \(ran.status)）",
                    rawOutput: out,
                    exitCode: ran.status,
                    extraSecrets: [token]
                )
            } catch {
                return finalize(ok: false, summary: "gh CLI 执行失败", rawOutput: error.localizedDescription, exitCode: 2, extraSecrets: [token])
            }

        case "tcloud":
            guard let id = item.fields["secret_id"], let key = item.fields["secret_key"], !id.isEmpty, !key.isEmpty else {
                return finalize(ok: false, summary: "腾讯云 SecretId/SecretKey 缺失", rawOutput: "", exitCode: 2)
            }
            do {
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("tccli"),
                    arguments: ["sts", "GetCallerIdentity"],
                    cwd: nil,
                    env: ["TENCENTCLOUD_SECRET_ID": id, "TENCENTCLOUD_SECRET_KEY": key],
                    timeoutSeconds: 15
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return finalize(
                    ok: ran.status == 0,
                    summary: ran.status == 0 ? "腾讯云 STS 身份验证通过" : "腾讯云探测失败（exit \(ran.status)）",
                    rawOutput: out,
                    exitCode: ran.status,
                    extraSecrets: [id, key]
                )
            } catch {
                return finalize(ok: false, summary: "tccli 执行失败", rawOutput: error.localizedDescription, exitCode: 2, extraSecrets: [id, key])
            }

        case "private-key":
            guard var doc = item.fields["document"], !doc.isEmpty else {
                return finalize(ok: false, summary: "私钥内容缺失", rawOutput: "", exitCode: 2)
            }
            if !doc.hasSuffix("\n") { doc += "\n" }
            do {
                let file = try SecureFile.createTempFile(prefix: "ferret9-probe-key", data: Data(doc.utf8))
                defer { SecureFile.removeTempFile(file) }
                let ran = try BrokerExecutor.runProcess(
                    binary: BrokerExecutor.resolveBinary("ssh-keygen"),
                    arguments: ["-l", "-f", file.path],
                    cwd: nil,
                    env: [:],
                    timeoutSeconds: 10
                )
                let out = ran.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return finalize(
                    ok: ran.status == 0,
                    summary: ran.status == 0 ? "私钥格式与指纹本地校验通过" : "私钥格式无效（exit \(ran.status)）",
                    rawOutput: out,
                    exitCode: ran.status
                )
            } catch {
                return finalize(ok: false, summary: "ssh-keygen 执行失败", rawOutput: error.localizedDescription, exitCode: 2)
            }

        case "ossutil":
            let ok = !(item.fields["access_key_id"] ?? "").isEmpty && !(item.fields["access_key_secret"] ?? "").isEmpty
            let msg = ok ? "字段完整（access_key_id / access_key_secret 已加密保存；未发网络请求）" : "缺少 access_key_id 或 access_key_secret"
            return finalize(ok: ok, summary: ok ? "本地字段校验通过" : "字段缺失", rawOutput: msg, exitCode: ok ? 0 : 2)

        case "redis":
            let host = item.fields["host"] ?? ""
            let ok = !(item.fields["password"] ?? "").isEmpty
            let msg = ok ? "字段完整（实例：\(item.fields["instance"] ?? item.name)，主机：\(host.isEmpty ? "未填写" : host)；未连线上 Redis）" : "缺少 password 字段"
            return finalize(ok: ok, summary: ok ? "本地字段校验通过" : "字段缺失", rawOutput: msg, exitCode: ok ? 0 : 2)

        default:
            return finalize(ok: true, summary: "加密记录可读（类型 \(item.kind)）", rawOutput: "字段数量：\(item.fields.count)", exitCode: 0)
        }
    }

    /// Compatibility helper used by Provider protocol default.
    public static func run(_ item: StoredCredential, registry: ProviderRegistry = .shared) -> String {
        execute(item).summary
    }

    public static func probeKube(_ item: StoredCredential) -> String {
        execute(item).summary
    }

    public static func probeAliyun(_ item: StoredCredential) -> String {
        execute(item).summary
    }

    public static func mintFeishuTicket(app: String, secret: String) throws -> String {
        guard let body = ProviderHelpers.jsonText(["app_id": app, "app_secret": secret]) else {
            throw Ferret9Error.unavailable("飞书凭据无法编码")
        }
        let file = try SecureFile.createTempFile(prefix: "ferret9-feishu", data: Data(body.utf8))
        defer { SecureFile.removeTempFile(file) }
        let ran = try BrokerExecutor.runProcess(
            binary: BrokerExecutor.resolveBinary("curl"),
            arguments: [
                "-sS", "--max-time", "20", "-X", "POST", "-H", "Content-Type: application/json",
                "--data-binary", "@\(file.path)",
                "https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal",
            ],
            cwd: nil,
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

    private static func extractKubeServer(from doc: String) -> String? {
        for line in TextParser.lines(doc) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("server:") {
                let value = TextParser.cleanValue(String(trimmed.dropFirst("server:".count)))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    static func httpGet(_ url: URL, timeoutSeconds: TimeInterval = 20) throws -> Data {
        final class Box: @unchecked Sendable {
            var data: Data?
            var statusCode: Int?
            var err: Error?
        }
        let box = Box()
        let group = DispatchGroup()
        var request = URLRequest(url: url)
        request.timeoutInterval = timeoutSeconds

        group.enter()
        let task = URLSession.shared.dataTask(with: request) { d, resp, e in
            box.data = d
            box.statusCode = (resp as? HTTPURLResponse)?.statusCode
            box.err = e
            group.leave()
        }
        task.resume()

        if group.wait(timeout: .now() + timeoutSeconds + 2) == .timedOut {
            task.cancel()
            throw Ferret9Error.timeout("HTTP 请求超时")
        }
        if let err = box.err { throw err }
        guard let data = box.data, !data.isEmpty else {
            throw Ferret9Error.unavailable("服务端返回空响应（HTTP \(box.statusCode ?? 0)）")
        }
        return data
    }
}
