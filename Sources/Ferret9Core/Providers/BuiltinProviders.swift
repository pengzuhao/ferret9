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
        if rest.contains("config") && rest.contains("view")
            && rest.contains(where: { $0 == "--raw" || $0.hasPrefix("--raw=") }) {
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
        if text.contains("api-token") {
            let yamlFound = TextParser.yamlListRecords(text, under: "accounts").compactMap { r -> PreparedCredential? in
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
            if !yamlFound.isEmpty { return yamlFound }
        }
        if let obj = TextParser.jsonObject(data),
           let token = TextParser.field(obj, ["api_token", "api-token", "cloudflare_api_token"]),
           token.count >= 8 {
            let acct = (TextParser.field(obj, ["account", "name"]) ?? "default").replacingOccurrences(of: "@", with: "-at-")
            let label = TextParser.field(obj, ["api_token_name", "api-token-name"]) ?? ""
            return [PreparedCredential(
                name: "\(baseName)-\(acct)",
                kind: kind,
                detail: label.isEmpty ? "Cloudflare \(acct)" : "\(acct) · \(label)",
                fingerprint: Fingerprint.make(token),
                fields: ["format": "cloudflare", "account": acct, "api_token": token, "api_token_name": label],
                secrets: [token]
            )]
        }
        let values = TextParser.assignments(data)
        if let token = TextParser.lookupCaseInsensitive(values, "CLOUDFLARE_API_TOKEN")
            ?? TextParser.lookupCaseInsensitive(values, "CF_API_TOKEN"),
           token.count >= 8 {
            let acct = (TextParser.lookupCaseInsensitive(values, "CLOUDFLARE_ACCOUNT")
                ?? TextParser.lookupCaseInsensitive(values, "CLOUDFLARE_ACCOUNT_NAME")
                ?? "default").replacingOccurrences(of: "@", with: "-at-")
            return [PreparedCredential(
                name: "\(baseName)-\(acct)",
                kind: kind,
                detail: "Cloudflare \(acct)",
                fingerprint: Fingerprint.make(token),
                fields: ["format": "cloudflare", "account": acct, "api_token": token, "api_token_name": ""],
                secrets: [token],
                confidence: .medium
            )]
        }
        return []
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
        if let obj = TextParser.jsonObject(data),
           let secret = TextParser.field(obj, ["app_secret"]),
           secret.count >= 8 {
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
        let values = TextParser.assignments(data)
        let explicitSecret = TextParser.lookupCaseInsensitive(values, "FEISHU_APP_SECRET")
            ?? TextParser.lookupCaseInsensitive(values, "LARK_APP_SECRET")
        let genericSecret = TextParser.lookupCaseInsensitive(values, "app_secret")
        let app = TextParser.lookupCaseInsensitive(values, "FEISHU_APP_ID")
            ?? TextParser.lookupCaseInsensitive(values, "LARK_APP_ID")
            ?? TextParser.lookupCaseInsensitive(values, "app_id")
            ?? ""
        let secret: String? = explicitSecret ?? (!app.isEmpty ? genericSecret : nil)
        guard let secret, secret.count >= 8 else { return [] }
        return [PreparedCredential(
            name: baseName,
            kind: kind,
            detail: app.isEmpty ? "飞书应用" : "飞书 \(app)",
            fingerprint: Fingerprint.make(secret),
            fields: ["format": "feishu", "app_id": app, "app_secret": secret],
            secrets: [secret],
            confidence: .medium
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

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        guard text.contains("oauth_token:") else { return [] }
        var currentHost = ""
        var found: [PreparedCredential] = []
        for raw in TextParser.lines(text) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed == "---" { continue }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
            if indent == 0 {
                if trimmed.hasSuffix(":") {
                    let host = TextParser.unquote(String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces))
                    if host.contains(".") && !host.contains(" ") {
                        currentHost = host
                    } else {
                        currentHost = ""
                    }
                } else {
                    currentHost = ""
                }
                continue
            }
            if !currentHost.isEmpty, trimmed.hasPrefix("oauth_token:") {
                let token = TextParser.cleanValue(String(trimmed.dropFirst("oauth_token:".count)))
                guard token.count >= 8 else { continue }
                let hostSlug = currentHost.replacingOccurrences(of: ".", with: "-")
                found.append(PreparedCredential(
                    name: "\(baseName)-\(hostSlug)",
                    kind: kind,
                    detail: "GitHub \(currentHost)",
                    fingerprint: Fingerprint.make(token),
                    fields: ["format": "github", "host": currentHost, "token": token],
                    secrets: [token]
                ))
            }
        }
        return found
    }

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
    public let supportedBinaries: [String] = ["ossutil"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- ossutil ls" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        let iniFound: [PreparedCredential] = TextParser.sections(data).sorted { $0.key < $1.key }.compactMap { sec, v in
            guard let k = TextParser.lookupCaseInsensitive(v, "accessKeyID") ?? TextParser.lookupCaseInsensitive(v, "access_key_id"),
                  let s = TextParser.lookupCaseInsensitive(v, "accessKeySecret") ?? TextParser.lookupCaseInsensitive(v, "access_key_secret") else {
                return nil
            }
            let endpoint = TextParser.lookupCaseInsensitive(v, "endpoint") ?? ""
            let isOss = !endpoint.isEmpty
                || sec.lowercased().contains("oss")
                || baseName.lowercased().contains("oss")
            let resolvedKind = isOss ? "ossutil" : "aliyun"
            let detail = endpoint.isEmpty ? sec : endpoint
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
                    "endpoint": endpoint,
                    "access_key_id": k,
                    "access_key_secret": s,
                ],
                secrets: [k, s]
            )
        }
        if !iniFound.isEmpty { return iniFound }

        let values = TextParser.assignments(data)
        guard let k = TextParser.lookupCaseInsensitive(values, "OSS_ACCESS_KEY_ID"), !k.isEmpty,
              let s = TextParser.lookupCaseInsensitive(values, "OSS_ACCESS_KEY_SECRET"), !s.isEmpty else {
            return []
        }
        let region = TextParser.lookupCaseInsensitive(values, "OSS_REGION") ?? ""
        let endpoint = TextParser.lookupCaseInsensitive(values, "OSS_ENDPOINT") ?? ""
        let detail = !endpoint.isEmpty ? endpoint : (region.isEmpty ? "ossutil" : region)
        return [PreparedCredential(
            name: baseName,
            kind: kind,
            detail: detail,
            fingerprint: Fingerprint.make(k + ":" + s),
            fields: [
                "format": "ossutil",
                "section": "default",
                "profile": "default",
                "region": region,
                "endpoint": endpoint,
                "access_key_id": k,
                "access_key_secret": s,
            ],
            secrets: [k, s],
            confidence: .medium
        )]
    }

    private func extractSubcommand(_ rest: [String]) -> (String?, [String]) {
        let valueFlags: Set<String> = [
            "-e", "--endpoint", "-r", "--region", "--profile",
            "--proxy-host", "--proxy-user", "--proxy-pwd",
            "-c", "--config-file", "-i", "--access-key-id",
            "-k", "--access-key-secret", "-t", "--sts-token",
        ]
        var i = 0
        while i < rest.count {
            let tok = rest[i]
            if tok == "--" {
                i += 1
                break
            }
            if valueFlags.contains(tok) {
                i += 2
                continue
            }
            if tok.hasPrefix("-") {
                i += 1
                continue
            }
            return (tok.lowercased(), Array(rest.dropFirst(i + 1)))
        }
        if i < rest.count {
            return (rest[i].lowercased(), Array(rest.dropFirst(i + 1)))
        }
        return (nil, [])
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "ossutil" else { return nil }
        let rest = Array(command.dropFirst())
        if rest.contains("--delete") || rest.contains(where: { $0.hasPrefix("--delete=") }) {
            return "禁止通过 ossutil --delete 删除目标桶独有对象"
        }
        let secretFlags: Set<String> = ["-c", "--config-file", "-i", "--access-key-id", "-k", "--access-key-secret"]
        if rest.contains(where: { t in
            secretFlags.contains(t)
                || t.hasPrefix("--config-file=")
                || t.hasPrefix("--access-key-id=")
                || t.hasPrefix("--access-key-secret=")
        }) {
            return "禁止自行传入 --config-file / AK / SK，凭据由 Ferret9 自动注入"
        }
        let (sub, subArgs) = extractSubcommand(rest)
        if sub == "rb" {
            return "禁止通过 ossutil rb 删除存储桶"
        }
        if sub == "rm", subArgs.contains(where: { t in
            t == "--recursive" || t == "--all-types"
                || (t.hasPrefix("-") && !t.hasPrefix("--") && (t.lowercased().contains("r") || t.contains("a")))
        }) {
            return "禁止通过 ossutil rm 递归或全量删除对象"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let rest = Array(command.dropFirst())
        if rest.contains(where: { ["-h", "--help", "-v", "--version"].contains($0) }) {
            return false
        }
        let (sub, _) = extractSubcommand(rest)
        let readSubs: Set<String> = ["ls", "stat", "du", "hash", "probe", "version", "help"]
        guard let sub else { return false }
        return !readSubs.contains(sub)
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "ossutil",
              let ak = item.fields["access_key_id"], !ak.isEmpty,
              let sk = item.fields["access_key_secret"], !sk.isEmpty else {
            return nil
        }
        var lines = [
            "[default]",
            "accessKeyID=\(ak)",
            "accessKeySecret=\(sk)",
        ]
        if let region = item.fields["region"], !region.isEmpty {
            lines.append("region=\(region)")
        }
        if let endpoint = item.fields["endpoint"], !endpoint.isEmpty {
            lines.append("endpoint=\(endpoint)")
        }
        let body = lines.joined(separator: "\n") + "\n"
        let rest = Array(command.dropFirst())
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("ossutil"),
            needsTempFile: true,
            arguments: { path in ["--config-file", path] + rest },
            env: { _ in [:] },
            tempFileBody: body
        )
    }

    public func probe(item: StoredCredential) -> String {
        ProbeEngine.run(item)
    }
}

// MARK: - 10. Redis Provider

public struct RedisProvider: CredentialProvider {
    public let kind = "redis"
    public let detectorLabel = "redis-yaml"
    public let supportedBinaries: [String] = ["redis-cli"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- redis-cli PING" }

    private static let redisURIRegex = try? NSRegularExpression(pattern: #"rediss?://[^\s'"`]+"#)

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        if text.contains("password:") {
            let yamlFound = TextParser.yamlMapRecords(text, under: "instances").compactMap { name, fields -> PreparedCredential? in
                guard let password = fields["password"], password.count >= 6 else { return nil }
                let host = fields["host"] ?? ""
                let port = fields["port"] ?? ""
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
                        "port": port,
                        "region": region,
                        "user": fields["user"] ?? "",
                        "password": password,
                    ],
                    secrets: [password]
                )
            }
            if !yamlFound.isEmpty { return yamlFound }
        }

        if let regex = Self.redisURIRegex {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            var uriResults: [PreparedCredential] = []
            for (idx, m) in matches.enumerated() {
                guard let r = Range(m.range, in: text) else { continue }
                let raw = String(text[r])
                guard let comps = URLComponents(string: raw),
                      let host = comps.host, !host.isEmpty,
                      let password = comps.password, password.count >= 4 else {
                    continue
                }
                let port = comps.port.map(String.init) ?? "6379"
                let user = comps.user ?? ""
                let credName = matches.count == 1 ? baseName : "\(baseName)-\(idx + 1)"
                uriResults.append(PreparedCredential(
                    name: credName,
                    kind: kind,
                    detail: "\(host):\(port)",
                    fingerprint: Fingerprint.make("\(host):\(port):\(password)"),
                    fields: [
                        "format": "redis",
                        "instance": credName,
                        "host": host,
                        "port": port,
                        "user": user,
                        "password": password,
                    ],
                    secrets: [password]
                ))
            }
            if !uriResults.isEmpty { return uriResults }
        }

        let values = TextParser.assignments(data)
        if let password = TextParser.lookupCaseInsensitive(values, "REDIS_PASSWORD")
            ?? TextParser.lookupCaseInsensitive(values, "REDISCLI_AUTH"),
           password.count >= 4 {
            let host = TextParser.lookupCaseInsensitive(values, "REDIS_HOST") ?? ""
            let port = TextParser.lookupCaseInsensitive(values, "REDIS_PORT") ?? ""
            let user = TextParser.lookupCaseInsensitive(values, "REDIS_USER") ?? ""
            let detail = host.isEmpty ? "redis" : (port.isEmpty ? host : "\(host):\(port)")
            return [PreparedCredential(
                name: baseName,
                kind: kind,
                detail: detail,
                fingerprint: Fingerprint.make("\(host):\(port):\(password)"),
                fields: [
                    "format": "redis",
                    "instance": baseName,
                    "host": host,
                    "port": port,
                    "user": user,
                    "password": password,
                ],
                secrets: [password],
                confidence: .medium
            )]
        }
        return []
    }

    private func extractRedisCommand(_ rest: [String]) -> String? {
        let valueFlags: Set<String> = ["-h", "-p", "-s", "-n", "-u", "--user", "--pattern", "-r", "-i", "-c", "-d", "--pass", "-a"]
        var i = 0
        while i < rest.count {
            let tok = rest[i]
            if valueFlags.contains(tok) {
                i += 2
                continue
            }
            if tok.hasPrefix("-") {
                i += 1
                continue
            }
            return tok.lowercased()
        }
        return nil
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "redis-cli" else { return nil }
        let rest = Array(command.dropFirst())
        if rest.contains(where: { $0 == "-a" || $0 == "--pass" || $0 == "--askpass" || $0.hasPrefix("--pass=") || $0.hasPrefix("-a") }) {
            return "禁止自行传入 Redis 密码参数，凭据由 Ferret9 自动注入"
        }
        let lower = rest.map { $0.lowercased() }
        if lower.contains("flushall") || lower.contains("flushdb") {
            return "禁止通过 ferret9 执行 FLUSHALL / FLUSHDB 清空 Redis"
        }
        if let aclIdx = lower.firstIndex(of: "acl"), aclIdx + 1 < lower.count,
           ["list", "getuser"].contains(lower[aclIdx + 1]) {
            return "禁止导出 Redis 认证凭据"
        }
        if let cfgIdx = lower.firstIndex(of: "config"), cfgIdx + 2 < lower.count,
           lower[cfgIdx + 1] == "get", lower[cfgIdx + 2] == "requirepass" {
            return "禁止导出 Redis 认证凭据"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let rest = Array(command.dropFirst())
        if rest.contains(where: { ["-h", "--help", "-v", "--version"].contains($0) }) {
            return false
        }
        let readCmds: Set<String> = [
            "ping", "echo", "get", "mget", "strlen", "exists", "type", "ttl", "pttl",
            "dbsize", "info", "keys", "scan", "hget", "hgetall", "hkeys", "hlen",
            "hmget", "hscan", "lrange", "llen", "lindex", "smembers", "scard",
            "sismember", "sscan", "zrange", "zcard", "zscore", "zrank", "zscan", "time",
        ]
        guard let cmd = extractRedisCommand(rest) else { return true }
        return !readCmds.contains(cmd)
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "redis-cli",
              let password = item.fields["password"], !password.isEmpty else {
            return nil
        }
        let rest = Array(command.dropFirst())
        let hasHost = rest.contains("-h") || rest.contains("-u")
        let hasPort = rest.contains("-p") || rest.contains("-u")
        let hasUser = rest.contains("--user") || rest.contains("-u")

        var prefixArgs: [String] = []
        if !hasHost, let host = item.fields["host"], !host.isEmpty {
            prefixArgs += ["-h", host]
        }
        if !hasPort, let port = item.fields["port"], !port.isEmpty {
            prefixArgs += ["-p", port]
        }
        if !hasUser, let user = item.fields["user"], !user.isEmpty {
            prefixArgs += ["--user", user]
        }
        let finalArgs = prefixArgs + rest
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("redis-cli"),
            needsTempFile: false,
            arguments: { _ in finalArgs },
            env: { _ in ["REDISCLI_AUTH": password] }
        )
    }

    public func probe(item: StoredCredential) -> String {
        ProbeEngine.run(item)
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
