import Foundation

// MARK: - Shared Formatting Helpers

enum ProviderHelpers {
    static func jsonText(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    static func curlQuoted(_ value: String) -> String? {
        guard !value.contains("\n"), !value.contains("\r") else { return nil }
        return value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func bearerHeader(_ token: String) -> String? {
        guard let quoted = curlQuoted(token) else { return nil }
        return "header = \"Authorization: Bearer \(quoted)\"\n"
    }

    static func iniCredential(profile: String, id: String, secret: String) -> String? {
        guard [profile, id, secret].allSatisfy({ !$0.contains("\n") && !$0.contains("\r") }),
              !profile.contains("["), !profile.contains("]") else { return nil }
        return "[\(profile)]\naws_access_key_id=\(id)\naws_secret_access_key=\(secret)\n"
    }

    static func forbiddenCurlFlag(in args: [String]) -> String? {
        let exact: Set<String> = [
            "-v", "--verbose", "--trace", "--trace-ascii", "--trace-config",
            "-K", "--config", "--next", "-D", "--dump-header", "--write-out", "-w",
        ]
        for arg in args {
            if exact.contains(arg) { return arg }
            if arg.hasPrefix("--trace=") || arg.hasPrefix("--trace-ascii=") || arg.hasPrefix("--config=") {
                return arg
            }
            if arg.hasPrefix("-"), !arg.hasPrefix("--"), arg.count > 2,
               arg.dropFirst().contains(where: { $0 == "v" || $0 == "K" || $0 == "D" }) {
                return arg
            }
        }
        return nil
    }

    static func extractCurlHost(from args: [String]) -> String? {
        for arg in args where arg.hasPrefix("https://") || arg.hasPrefix("http://") {
            if let url = URL(string: arg), let host = url.host?.lowercased(), !host.isEmpty {
                return host
            }
        }
        return nil
    }

    static func isCurlWrite(_ rest: [String]) -> Bool {
        let lower = rest.map { $0.lowercased() }
        if let i = lower.firstIndex(where: { $0 == "-x" || $0 == "--request" }), i + 1 < lower.count {
            let method = lower[i + 1]
            return method != "get" && method != "head"
        }
        return lower.contains {
            $0 == "-d" || $0 == "--data" || $0 == "--data-raw" || $0 == "--data-binary"
                || $0 == "-f" || $0 == "--form" || $0 == "-t" || $0 == "--upload-file"
        }
    }
}

// MARK: - 1. Kubeconfig Provider

public struct KubeconfigProvider: CredentialProvider {
    public let kind = "kubeconfig"
    public let detectorLabel = "kubeconfig"
    public let supportedBinaries = ["kubectl", "helm"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- kubectl get ns" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard text.contains("apiVersion:") && (text.contains("clusters:") || text.contains("kind: Config")) else {
            return []
        }
        let current = TextParser.lines(text).compactMap { line -> String? in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("current-context:") else { return nil }
            let name = TextParser.cleanValue(String(t.dropFirst("current-context:".count)))
            return name.isEmpty ? nil : name
        }.first ?? "default"

        var secrets: [String] = []
        for line in TextParser.lines(text) {
            let t = line.trimmingCharacters(in: .whitespaces)
            for key in ["token:", "password:", "client-key-data:"] where t.hasPrefix(key) {
                let value = TextParser.cleanValue(String(t.dropFirst(key.count)))
                if value.count >= 8 { secrets.append(value) }
            }
        }

        let conf: ImportConfidence = text.contains("contexts:") ? .high : .medium
        let shown = current.count > 24 ? String(current.suffix(12)) : current
        return [PreparedCredential(
            name: baseName,
            kind: kind,
            detail: "context \(shown)",
            fingerprint: Fingerprint.make("kube\n\(current)\n\(text)"),
            fields: ["format": "kubeconfig", "context": current, "document": text],
            secrets: secrets,
            confidence: conf
        )]
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "kubectl" else { return nil }
        let rest = Array(command.dropFirst())
        if rest.contains("config") && rest.contains("view") && rest.contains("--raw") {
            return "禁止通过 kubectl config view --raw 导出原始凭据"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let rest = command.dropFirst().map { $0.lowercased() }
        if command.first == "helm" {
            let readSubs: Set<String> = ["list", "ls", "status", "get", "history", "show", "search", "template", "version"]
            return !(rest.first.map { readSubs.contains($0) } ?? true)
        }
        let mutating: Set<String> = [
            "apply", "create", "delete", "patch", "replace", "edit", "scale",
            "autoscale", "rollout", "cordon", "uncordon", "drain", "taint",
            "label", "annotate", "set", "exec", "cp", "expose",
        ]
        return rest.contains { mutating.contains($0) }
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let doc = item.fields["document"] else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary(bin),
            needsTempFile: true,
            arguments: { path in ["--kubeconfig", path] + rest },
            env: { _ in [:] },
            tempFileBody: doc
        )
    }

    public func probe(item: StoredCredential) -> String {
        ProbeEngine.probeKube(item)
    }
}

// MARK: - 2. Aliyun Provider

public struct AliyunProvider: CredentialProvider {
    public let kind = "aliyun"
    public let detectorLabel = "aliyun-json"
    public let supportedBinaries = ["aliyun"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- aliyun ecs DescribeRegions" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let docs: [[String: Any]]
        if let one = parsed as? [String: Any] {
            docs = [one]
        } else if let many = parsed as? [[String: Any]] {
            let wrapped = many.contains { ($0["profiles"] as? [[String: Any]])?.isEmpty == false }
            let bare = many.contains { TextParser.field($0, ["access_key_id"]) != nil }
            docs = wrapped ? many : (bare ? [["profiles": many]] : [])
        } else {
            return []
        }

        var found: [PreparedCredential] = []
        for (index, obj) in docs.enumerated() {
            guard let profiles = obj["profiles"] as? [[String: Any]], !profiles.isEmpty else { continue }
            let current = TextParser.field(obj, ["current"]) ?? ""
            let prefix = docs.count == 1 ? baseName : "\(baseName)-\(index + 1)"

            var active: [PreparedCredential] = []
            var others: [PreparedCredential] = []
            for p in profiles {
                guard let key = TextParser.field(p, ["access_key_id"]),
                      let secret = TextParser.field(p, ["access_key_secret"]) else { continue }
                let pn = TextParser.field(p, ["name"]) ?? "default"
                let region = TextParser.field(p, ["region_id"]) ?? ""
                let item = PreparedCredential(
                    name: "\(prefix)-\(pn)",
                    kind: kind,
                    detail: region.isEmpty ? pn : "\(pn) \(region)",
                    fingerprint: Fingerprint.make(key + ":" + secret),
                    fields: [
                        "format": "aliyun",
                        "profile": pn,
                        "region": region,
                        "access_key_id": key,
                        "access_key_secret": secret,
                    ],
                    secrets: [key, secret]
                )
                if !current.isEmpty && pn == current { active.append(item) } else { others.append(item) }
            }
            found += active + others
        }
        return found
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let action = command.dropFirst(2).first?.lowercased() ?? ""
        let readPrefixes = ["describe", "list", "get", "query", "check", "search"]
        return !action.isEmpty && !readPrefixes.contains { action.hasPrefix($0) }
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "aliyun",
              let id = item.fields["access_key_id"], let secret = item.fields["access_key_secret"] else { return nil }
        let region = item.fields["region"].flatMap { $0.isEmpty ? nil : $0 } ?? "cn-hangzhou"
        let profile = item.fields["profile"].flatMap { $0.isEmpty ? nil : $0 } ?? "default"
        guard let body = ProviderHelpers.jsonText([
            "current": profile,
            "profiles": [[
                "name": profile, "mode": "AK", "access_key_id": id, "access_key_secret": secret,
                "region_id": region, "output_format": "json", "language": "zh",
            ]],
        ]) else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("aliyun"),
            needsTempFile: true,
            arguments: { path in ["--config-path", path] + rest },
            env: { _ in [:] },
            tempFileBody: body,
            extraSecrets: [id, secret]
        )
    }

    public func probe(item: StoredCredential) -> String {
        ProbeEngine.probeAliyun(item)
    }
}

// MARK: - 3. AWS Provider

public struct AWSProvider: CredentialProvider {
    public let kind = "aws"
    public let detectorLabel = "aws-ini"
    public let supportedBinaries = ["aws"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- aws sts get-caller-identity" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        TextParser.sections(data).sorted { $0.key < $1.key }.compactMap { sec, v in
            guard let k = TextParser.lookupCaseInsensitive(v, "aws_access_key_id"),
                  let s = TextParser.lookupCaseInsensitive(v, "aws_secret_access_key") else { return nil }
            return PreparedCredential(
                name: "\(baseName)-\(sec)",
                kind: kind,
                detail: "profile \(sec)",
                fingerprint: Fingerprint.make(k + ":" + s),
                fields: ["format": "aws", "profile": sec, "access_key_id": k, "access_key_secret": s],
                secrets: [k, s]
            )
        }
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let action = command.dropFirst(2).first?.lowercased() ?? ""
        let readPrefixes = ["get-", "list-", "describe-", "head-", "check-", "lookup-"]
        return !action.isEmpty && !readPrefixes.contains { action.hasPrefix($0) }
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "aws",
              let id = item.fields["access_key_id"], let secret = item.fields["access_key_secret"] else { return nil }
        let profile = item.fields["profile"].flatMap { $0.isEmpty ? nil : $0 } ?? "default"
        guard let body = ProviderHelpers.iniCredential(profile: profile, id: id, secret: secret) else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("aws"),
            needsTempFile: true,
            arguments: { _ in rest },
            env: { path in
                [
                    "AWS_SHARED_CREDENTIALS_FILE": path,
                    "AWS_CONFIG_FILE": "/dev/null",
                    "AWS_PROFILE": profile,
                ]
            },
            tempFileBody: body,
            extraSecrets: [id, secret]
        )
    }
}

// MARK: - 4. TCloud Provider

public struct TCloudProvider: CredentialProvider {
    public let kind = "tcloud"
    public let detectorLabel = "tcloud-json"
    public let supportedBinaries = ["tccli"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- tccli tke DescribeClusters --region ap-guangzhou" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard let obj = TextParser.jsonObject(data),
              let id = TextParser.field(obj, ["SecretId", "secret_id"]),
              let key = TextParser.field(obj, ["SecretKey", "secret_key"]),
              key.count >= 8 else { return [] }
        return [PreparedCredential(
            name: "\(baseName)-tcloud",
            kind: kind,
            detail: "tcloud",
            fingerprint: Fingerprint.make(id + ":" + key),
            fields: ["format": "tcloud", "secret_id": id, "secret_key": key],
            secrets: [id, key]
        )]
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let action = command.dropFirst(2).first?.lowercased() ?? ""
        let readPrefixes = ["describe", "list", "get", "query", "check", "search"]
        return !action.isEmpty && !readPrefixes.contains { action.hasPrefix($0) }
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "tccli",
              let id = item.fields["secret_id"], let key = item.fields["secret_key"],
              !id.isEmpty, !key.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("tccli"),
            needsTempFile: false,
            arguments: { _ in rest },
            env: { _ in ["TENCENTCLOUD_SECRET_ID": id, "TENCENTCLOUD_SECRET_KEY": key] },
            extraSecrets: [id, key]
        )
    }
}

// MARK: - 5. Cloudflare Provider

public struct CloudflareProvider: CredentialProvider {
    public let kind = "cloudflare"
    public let detectorLabel = "cloudflare-yaml"
    public let supportedBinaries = ["curl"]
    public let exampleCommand: @Sendable (String) -> String = {
        "ferret9 run \($0) -- curl -sS https://api.cloudflare.com/client/v4/user/tokens/verify"
    }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard text.contains("api-token") else { return [] }
        return TextParser.yamlListRecords(text, under: "accounts").compactMap { r in
            guard let token = r["api-token"], token.count >= 8 else { return nil }
            let acct = (r["name"] ?? "default").replacingOccurrences(of: "@", with: "-at-")
            let label = r["api-token-name"] ?? ""
            return PreparedCredential(
                name: "\(baseName)-\(acct)",
                kind: kind,
                detail: label.isEmpty ? "Cloudflare \(acct)" : "\(acct) · \(label)",
                fingerprint: Fingerprint.make(token),
                fields: ["format": "cloudflare", "account": acct, "api_token": token, "api_token_name": label],
                secrets: [token]
            )
        }
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "curl" else { return nil }
        let rest = Array(command.dropFirst())
        if let bad = ProviderHelpers.forbiddenCurlFlag(in: rest) {
            return "安全策略拒绝 curl 参数 \(bad)（可能泄露凭据头或覆盖配置）"
        }
        guard let host = ProviderHelpers.extractCurlHost(from: rest) else {
            return "curl 命令必须包含明确的 https:// 目标地址"
        }
        guard host == "api.cloudflare.com" || host.hasSuffix(".cloudflare.com") else {
            return "Cloudflare 凭据只允许发往 *.cloudflare.com，已拒绝 \(host)"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        ProviderHelpers.isCurlWrite(Array(command.dropFirst()))
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "curl", let token = item.fields["api_token"], !token.isEmpty,
              let header = ProviderHelpers.bearerHeader(token) else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("curl"),
            needsTempFile: true,
            arguments: { path in ["--config", path] + rest },
            env: { _ in [:] },
            tempFileBody: header,
            extraSecrets: [token]
        )
    }

    public func probe(item: StoredCredential) -> String {
        let acct = item.fields["account"] ?? "default"
        return "已保存 Cloudflare \(acct)"
    }
}

// MARK: - 6. Feishu Provider

public struct FeishuProvider: CredentialProvider {
    public let kind = "feishu"
    public let detectorLabel = "feishu-json"
    public let supportedBinaries = ["curl"]
    public let exampleCommand: @Sendable (String) -> String = {
        "ferret9 run \($0) -- curl -sS https://open.feishu.cn/open-apis/bot/v3/info"
    }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard let obj = TextParser.jsonObject(data),
              let secret = TextParser.field(obj, ["app_secret"]),
              secret.count >= 8 else { return [] }
        let app = TextParser.field(obj, ["app_id"]) ?? ""
        return [PreparedCredential(
            name: baseName,
            kind: kind,
            detail: app.isEmpty ? "飞书应用" : "飞书 \(app)",
            fingerprint: Fingerprint.make(secret),
            fields: ["format": "feishu", "app_id": app, "app_secret": secret],
            secrets: [secret]
        )]
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "curl" else { return nil }
        let rest = Array(command.dropFirst())
        if let bad = ProviderHelpers.forbiddenCurlFlag(in: rest) {
            return "安全策略拒绝 curl 参数 \(bad)（可能泄露凭据头或覆盖配置）"
        }
        guard let host = ProviderHelpers.extractCurlHost(from: rest) else {
            return "curl 命令必须包含明确的 https:// 目标地址"
        }
        let allowed = host == "open.feishu.cn" || host.hasSuffix(".feishu.cn")
            || host == "open.larksuite.com" || host.hasSuffix(".larksuite.com")
        guard allowed else {
            return "飞书凭据只允许发往飞书/Lark 官方域名，已拒绝 \(host)"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        ProviderHelpers.isCurlWrite(Array(command.dropFirst()))
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "curl",
              let app = item.fields["app_id"], let secret = item.fields["app_secret"],
              !app.isEmpty, !secret.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("curl"),
            needsTempFile: true,
            arguments: { path in ["--config", path] + rest },
            env: { _ in [:] },
            extraSecrets: [secret],
            mint: {
                let ticket = try ProbeEngine.mintFeishuTicket(app: app, secret: secret)
                guard let header = ProviderHelpers.bearerHeader(ticket) else {
                    throw Ferret9Error.unavailable("飞书票无法编码")
                }
                return (body: header, secrets: [ticket])
            }
        )
    }

    public func probe(item: StoredCredential) -> String { "已保存飞书应用凭据" }
}

// MARK: - 7. Private Key (SSH) Provider

public struct PrivateKeyProvider: CredentialProvider {
    public let kind = "private-key"
    public let detectorLabel = "pem"
    public let supportedBinaries = ["ssh", "ssh-keygen"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- ssh -o BatchMode=yes user@host" }

    private static let pemRegex = try? NSRegularExpression(
        pattern: "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"
    )

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard text.contains("-----BEGIN "), text.contains("PRIVATE KEY"), let regex = Self.pemRegex else {
            return []
        }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return [] }
        return matches.enumerated().compactMap { idx, match in
            guard let r = Range(match.range, in: text) else { return nil }
            let block = String(text[r]) + "\n"
            let bodySecrets = TextParser.lines(block)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("-----") && $0.count >= 16 }
                .prefix(4)
            let name = matches.count == 1 ? baseName : "\(baseName)-\(idx + 1)"
            return PreparedCredential(
                name: name,
                kind: kind,
                detail: "pem",
                fingerprint: Fingerprint.make(block),
                fields: ["format": "pem", "document": block],
                secrets: Array(bodySecrets)
            )
        }
    }

    public func isWriteOperation(command: [String]) -> Bool {
        command.first == "ssh"
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard var doc = item.fields["document"], !doc.isEmpty, let bin = command.first else { return nil }
        if !doc.hasSuffix("\n") { doc += "\n" }
        let rest = Array(command.dropFirst())
        switch bin {
        case "ssh":
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary("ssh"),
                needsTempFile: true,
                arguments: { path in ["-i", path, "-o", "IdentitiesOnly=yes"] + rest },
                env: { _ in [:] },
                tempFileBody: doc
            )
        case "ssh-keygen":
            var adjusted = rest
            if let i = adjusted.firstIndex(where: { $0 == "-lf" || $0 == "-fl" }) { adjusted[i] = "-l" }
            let captured = adjusted
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary("ssh-keygen"),
                needsTempFile: true,
                arguments: { path in captured + ["-f", path] },
                env: { _ in [:] },
                tempFileBody: doc
            )
        default:
            return nil
        }
    }

    public func probe(item: StoredCredential) -> String { "已保存私钥，不提供远程探测" }
}

// MARK: - 8. GitHub Provider

public struct GitHubProvider: CredentialProvider {
    public let kind = "github"
    public let detectorLabel = "github"
    public let supportedBinaries = ["gh"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- gh auth status" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] { [] }

    public func isWriteOperation(command: [String]) -> Bool {
        let rest = command.dropFirst().map { $0.lowercased() }
        let sub = rest.first ?? ""
        if sub == "api" {
            return rest.contains("-x") || rest.contains("--method") || rest.contains("-f") || rest.contains("--field")
        }
        if ["status", "auth", "search", "browse"].contains(sub) { return false }
        let verb = rest.dropFirst().first ?? ""
        return !["list", "view", "status", "diff", "checks", "ls"].contains(verb)
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "gh", let token = item.fields["token"], !token.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("gh"),
            needsTempFile: false,
            arguments: { _ in rest },
            env: { _ in ["GH_TOKEN": token, "GH_PROMPT_DISABLED": "1"] },
            extraSecrets: [token]
        )
    }
}

// MARK: - 9. Ossutil Provider

public struct OssutilProvider: CredentialProvider {
    public let kind = "ossutil"
    public let detectorLabel = "ossutil-ini"
    public let supportedBinaries: [String] = []
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 test \($0)" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        TextParser.sections(data).sorted { $0.key < $1.key }.compactMap { sec, v in
            guard let k = TextParser.lookupCaseInsensitive(v, "accessKeyID") ?? TextParser.lookupCaseInsensitive(v, "access_key_id"),
                  let s = TextParser.lookupCaseInsensitive(v, "accessKeySecret") ?? TextParser.lookupCaseInsensitive(v, "access_key_secret") else {
                return nil
            }
            let isOss = TextParser.lookupCaseInsensitive(v, "endpoint") != nil
                || sec.lowercased().contains("oss")
                || baseName.lowercased().contains("oss")
            let resolvedKind = isOss ? "ossutil" : "aliyun"
            let detail = TextParser.lookupCaseInsensitive(v, "endpoint") ?? sec
            return PreparedCredential(
                name: "\(baseName)-\(sec)",
                kind: resolvedKind,
                detail: detail,
                fingerprint: Fingerprint.make(k + ":" + s),
                fields: [
                    "format": resolvedKind,
                    "section": sec,
                    "profile": sec,
                    "region": TextParser.lookupCaseInsensitive(v, "region") ?? "",
                    "access_key_id": k,
                    "access_key_secret": s,
                ],
                secrets: [k, s]
            )
        }
    }

    public func probe(item: StoredCredential) -> String { "已保存 ossutil，暂未启用代发" }
}

// MARK: - 10. Redis Provider

public struct RedisProvider: CredentialProvider {
    public let kind = "redis"
    public let detectorLabel = "redis-yaml"
    public let supportedBinaries: [String] = []
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 test \($0)" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard text.contains("password:") else { return [] }
        return TextParser.yamlMapRecords(text, under: "instances").compactMap { name, fields in
            guard let password = fields["password"], password.count >= 6 else { return nil }
            let host = fields["host"] ?? ""
            let region = fields["region"] ?? ""
            let detail = [name, region, host].filter { !$0.isEmpty }.joined(separator: " ")
            return PreparedCredential(
                name: "\(baseName)-\(name)",
                kind: kind,
                detail: detail,
                fingerprint: Fingerprint.make(name + ":" + password),
                fields: [
                    "format": "redis",
                    "instance": name,
                    "host": host,
                    "region": region,
                    "user": fields["user"] ?? "",
                    "password": password,
                ],
                secrets: [password]
            )
        }
    }

    public func probe(item: StoredCredential) -> String {
        "已保存 Redis \(item.fields["instance"] ?? item.name)，暂未启用代发"
    }
}

// MARK: - 11. Declarative Custom YAML Provider (`~/.config/ferret9/providers/*.yaml`)

/// Lets open-source users define custom CLI/API providers declaratively without recompiling.
/// Example YAML:
/// ```yaml
/// kind: stripe
/// binary: curl
/// allowed_hosts: api.stripe.com
/// secret_field: api_key
/// header_template: "Authorization: Bearer {{secret}}"
/// env_var: STRIPE_API_KEY
/// ```
public struct CustomYAMLProvider: CredentialProvider {
    public let kind: String
    public let detectorLabel: String
    public let supportedBinaries: [String]
    public let exampleCommand: @Sendable (String) -> String

    public let secretField: String
    public let envVar: String?
    public let headerTemplate: String?
    public let allowedHosts: [String]

    public init(
        kind: String,
        binary: String,
        secretField: String,
        envVar: String?,
        headerTemplate: String?,
        allowedHosts: [String]
    ) {
        self.kind = kind
        self.detectorLabel = "custom-\(kind)"
        self.supportedBinaries = [binary]
        self.secretField = secretField
        self.envVar = envVar
        self.headerTemplate = headerTemplate
        self.allowedHosts = allowedHosts
        self.exampleCommand = { name in "ferret9 run \(name) -- \(binary) ..." }
    }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard let obj = TextParser.jsonObject(data),
              let secret = TextParser.field(obj, [secretField]),
              secret.count >= 8 else { return [] }
        var fields: [String: String] = ["format": kind, secretField: secret]
        for (k, v) in obj {
            if let s = v as? String, !s.isEmpty { fields[k] = s }
        }
        return [PreparedCredential(
            name: "\(baseName)-\(kind)",
            kind: kind,
            detail: "custom \(kind)",
            fingerprint: Fingerprint.make(kind + ":" + secret),
            fields: fields,
            secrets: [secret],
            confidence: .medium
        )]
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "curl", !allowedHosts.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        if let bad = ProviderHelpers.forbiddenCurlFlag(in: rest) {
            return "安全策略拒绝 curl 参数 \(bad)"
        }
        guard let host = ProviderHelpers.extractCurlHost(from: rest) else {
            return "curl 命令必须包含明确的 https:// 目标地址"
        }
        let ok = allowedHosts.contains { allowed in
            host == allowed || (allowed.hasPrefix("*.") && host.hasSuffix(String(allowed.dropFirst())))
        }
        return ok ? nil : "\(kind) 仅允许访问 \(allowedHosts.joined(separator: ", "))，已拒绝 \(host)"
    }

    public func isWriteOperation(command: [String]) -> Bool {
        command.first == "curl" ? ProviderHelpers.isCurlWrite(Array(command.dropFirst())) : false
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let secret = item.fields[secretField], !secret.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        if let headerTemplate, bin == "curl" {
            let rendered = headerTemplate.replacingOccurrences(of: "{{secret}}", with: secret)
            guard let quoted = ProviderHelpers.curlQuoted(rendered) else { return nil }
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary(bin),
                needsTempFile: true,
                arguments: { path in ["--config", path] + rest },
                env: { _ in [:] },
                tempFileBody: "header = \"\(quoted)\"\n",
                extraSecrets: [secret]
            )
        }
        if let envVar, !envVar.isEmpty {
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary(bin),
                needsTempFile: false,
                arguments: { _ in rest },
                env: { _ in [envVar: secret] },
                extraSecrets: [secret]
            )
        }
        return nil
    }

    public static func loadAll(from directory: URL) -> [CustomYAMLProvider] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return files
            .filter { $0.pathExtension == "yaml" || $0.pathExtension == "yml" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { parse(file: $0) }
    }

    public static func parse(file: URL) -> CustomYAMLProvider? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let kv = TextParser.assignments(text: text)
        guard let kind = kv["kind"], !kind.isEmpty,
              let binary = kv["binary"], !binary.isEmpty,
              let secretField = kv["secret_field"], !secretField.isEmpty else {
            return nil
        }
        let hosts = (kv["allowed_hosts"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        return CustomYAMLProvider(
            kind: kind,
            binary: binary,
            secretField: secretField,
            envVar: kv["env_var"],
            headerTemplate: kv["header_template"],
            allowedHosts: hosts
        )
    }
}
