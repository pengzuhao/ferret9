import Foundation

public struct PreparedCredential: Equatable, Sendable {
    public var name: String
    public var kind: String
    public var detail: String
    public var fingerprint: String
    public var payload: Data
    public var secrets: [String]
    public var confidence: ImportConfidence

    public init(
        name: String,
        kind: String,
        detail: String,
        fingerprint: String,
        payload: Data,
        secrets: [String],
        confidence: ImportConfidence = .high
    ) {
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.payload = payload
        self.secrets = secrets
        self.confidence = confidence
    }

    public func candidate(source: String) -> ImportCandidate {
        ImportCandidate(
            name: name,
            kind: kind,
            detail: detail,
            fingerprint: fingerprint,
            source: source,
            confidence: confidence
        )
    }

    public var candidate: ImportCandidate { candidate(source: "") }
}

public enum Importer {
    public struct ScanDiagnostics: Equatable, Sendable {
        public var encoding: String
        public var segmentCount: Int
        public var attempts: [String]
        public var warnings: [String]
    }

    private static let pemRegex = try? NSRegularExpression(
        pattern: "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"
    )
    private static let githubTokenRegex = try? NSRegularExpression(
        pattern: #"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"#
    )
    private static let openaiTokenRegex = try? NSRegularExpression(
        pattern: #"\bsk-[A-Za-z0-9_-]{20,}\b"#
    )

    public static func analyze(data: Data, source: String) -> ([ImportCandidate], ScanDiagnostics) {
        let (items, diag) = prepare(data: data, source: source)
        return (items.map { $0.candidate(source: source) }, diag)
    }

    public static func prepare(data: Data, source: String) -> ([PreparedCredential], ScanDiagnostics) {
        var warnings: [String] = []
        var attempts = Set<String>()
        if Text.looksBinary(data) { warnings.append("内容含二进制字节") }

        guard let decoded = Text.decode(data) else {
            return ([], ScanDiagnostics(encoding: "unknown", segmentCount: 0, attempts: [], warnings: ["无法解码"]))
        }

        let base = baseName(from: source)
        let docs = Text.documentBlocks(decoded.text)
        var found: [PreparedCredential] = []

        if docs.count > 1 {
            // Explicit multi-document bundle (`---` separated)
            attempts.insert("multi-document")
            for doc in docs {
                found += scanStructured(data: Data(doc.utf8), text: doc, base: base, attempts: &attempts)
            }
        } else {
            // Scan the complete document first so blank lines inside valid YAML/JSON/INI/PEM never break parsing!
            found += scanStructured(data: data, text: decoded.text, base: base, attempts: &attempts)
        }

        // Fall back to blank-line segment scanning + heuristic token detection when structured parsers found nothing.
        let segments = Text.segments(decoded.text)
        if found.isEmpty {
            if segments.count > 1 { attempts.insert("segment-split") }
            for segment in segments {
                found += scanStructured(data: Data(segment.utf8), text: segment, base: base, attempts: &attempts)
            }
        }
        if found.isEmpty {
            attempts.insert("heuristic-tokens")
            found += heuristicTokens(decoded.text, base)
        }

        let deduped = unique(found)
        let diag = ScanDiagnostics(
            encoding: decoded.encoding,
            segmentCount: max(docs.count, segments.count),
            attempts: attempts.sorted(),
            warnings: warnings
        )
        return (deduped, diag)
    }

    public static func select(_ data: Data, source: String, name: String) throws -> PreparedCredential {
        let (items, _) = prepare(data: data, source: source)
        guard let item = items.first(where: { $0.name == name }) else {
            throw Ferret9Error.notFound(name)
        }
        return item
    }

    static func baseName(from source: String) -> String {
        var s = URL(fileURLWithPath: source).lastPathComponent
        while s.hasPrefix(".") { s.removeFirst() }
        let known = ["yaml", "yml", "json", "txt", "pem", "ini", "cfg", "conf"]
        if let dot = s.lastIndex(of: "."), dot != s.startIndex {
            let ext = String(s[s.index(after: dot)...]).lowercased()
            if known.contains(ext) { s = String(s[..<dot]) }
        }
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.replacingOccurrences(of: "@", with: "-at-")
        // Sanitize spaces or characters rejected by Store.accepts
        s = s.replacingOccurrences(of: " ", with: "-")
        return s.isEmpty ? "clipboard" : s
    }

    private static func scanStructured(
        data: Data,
        text: String,
        base: String,
        attempts: inout Set<String>
    ) -> [PreparedCredential] {
        let specific: [(String, () -> [PreparedCredential])] = [
            ("kubeconfig", { kube(text, base) }),
            ("aliyun-json", { aliyunJson(data, base) }),
            ("ini", { ini(data, base) }),
            ("tcloud", { tcloud(data, base) }),
            ("cloudflare-yaml", { cloudflare(text, base) }),
            ("feishu", { feishu(data, base) }),
            ("redis", { redis(text, base) }),
            ("pem", { pem(text, base) }),
        ]
        var found: [PreparedCredential] = []
        for (label, run) in specific {
            attempts.insert(label)
            found += run()
        }
        // Only run generic key-value/flat-JSON parsers if no dedicated structured format matched,
        // preventing false-positive duplicate tokens from kubeconfig/YAML fields like `token:`.
        if found.isEmpty {
            let generic: [(String, () -> [PreparedCredential])] = [
                ("json", { jsonFlat(data, base) }),
                ("assignments", { assignments(data, base) }),
            ]
            for (label, run) in generic {
                attempts.insert(label)
                found += run()
            }
        }
        return found
    }

    private static func unique(_ items: [PreparedCredential]) -> [PreparedCredential] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.name).inserted }
    }

    private static func make(
        name: String,
        kind: String,
        detail: String,
        material: String,
        payload: [String: String],
        secrets: [String],
        confidence: ImportConfidence = .high
    ) -> PreparedCredential {
        let clean = payload.filter { !$0.value.isEmpty }
        let encoded = (try? JSONSerialization.data(withJSONObject: clean, options: [.sortedKeys])) ?? Data()
        let cleanSecrets = Array(Set(secrets.filter { $0.count >= 6 }))
        return PreparedCredential(
            name: name,
            kind: kind,
            detail: detail,
            fingerprint: Fingerprint.make(material),
            payload: encoded,
            secrets: cleanSecrets,
            confidence: confidence
        )
    }

    private static func kube(_ text: String, _ base: String) -> [PreparedCredential] {
        guard text.contains("apiVersion:") && (text.contains("clusters:") || text.contains("kind: Config")) else {
            return []
        }
        let current = Text.lines(text).compactMap { line -> String? in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("current-context:") else { return nil }
            let name = Text.cleanValue(String(t.dropFirst("current-context:".count)))
            return name.isEmpty ? nil : name
        }.first ?? "default"

        // Extract embedded kubeconfig secrets so output redaction/blocking catches `kubectl config view --raw`.
        var extractedSecrets: [String] = []
        let secretKeys = ["token:", "password:", "client-key-data:"]
        for line in Text.lines(text) {
            let t = line.trimmingCharacters(in: .whitespaces)
            for key in secretKeys where t.hasPrefix(key) {
                let value = Text.cleanValue(String(t.dropFirst(key.count)))
                if value.count >= 8 {
                    extractedSecrets.append(value)
                }
            }
        }

        let conf: ImportConfidence = text.contains("contexts:") ? .high : .medium
        let shown = current.count > 24 ? String(current.suffix(12)) : current
        return [make(
            name: base,
            kind: "kubeconfig",
            detail: "context \(shown)",
            material: "kube\n\(current)\n\(text)",
            payload: ["format": "kubeconfig", "context": current, "document": text],
            secrets: extractedSecrets,
            confidence: conf
        )]
    }

    private static func lookup(_ values: [String: String], _ name: String) -> String? {
        values.first { $0.key.caseInsensitiveCompare(name) == .orderedSame && !$0.value.isEmpty }?.value
    }

    private static func aliyunJson(_ data: Data, _ base: String) -> [PreparedCredential] {
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let docs: [[String: Any]]
        if let one = parsed as? [String: Any] {
            docs = [one]
        } else if let many = parsed as? [[String: Any]] {
            let wrapped = many.contains { ($0["profiles"] as? [[String: Any]])?.isEmpty == false }
            let bare = many.contains { Text.field($0, ["access_key_id"]) != nil }
            docs = wrapped ? many : (bare ? [["profiles": many]] : [])
        } else {
            return []
        }

        var found: [PreparedCredential] = []
        for (index, obj) in docs.enumerated() {
            guard let profiles = obj["profiles"] as? [[String: Any]], !profiles.isEmpty else { continue }
            let current = Text.field(obj, ["current"]) ?? ""
            let prefix = docs.count == 1 ? base : "\(base)-\(index + 1)"

            var activeItems: [PreparedCredential] = []
            var otherItems: [PreparedCredential] = []

            for p in profiles {
                guard let key = Text.field(p, ["access_key_id"]),
                      let secret = Text.field(p, ["access_key_secret"]) else { continue }
                let pn = Text.field(p, ["name"]) ?? "default"
                let region = Text.field(p, ["region_id"]) ?? ""
                let detail = region.isEmpty ? pn : "\(pn) \(region)"
                let item = make(
                    name: "\(prefix)-\(pn)",
                    kind: "aliyun",
                    detail: detail,
                    material: key + ":" + secret,
                    payload: [
                        "format": "aliyun",
                        "profile": pn,
                        "region": region,
                        "access_key_id": key,
                        "access_key_secret": secret,
                    ],
                    secrets: [key, secret]
                )
                if !current.isEmpty && pn == current {
                    activeItems.append(item)
                } else {
                    otherItems.append(item)
                }
            }
            // Keep all valid profiles (active profile listed first) so none are silently lost.
            found += activeItems + otherItems
        }
        return found
    }

    private static func ini(_ data: Data, _ base: String) -> [PreparedCredential] {
        Text.sections(data).sorted { $0.key < $1.key }.compactMap { sec, v in
            if let k = lookup(v, "aws_access_key_id"), let s = lookup(v, "aws_secret_access_key") {
                return make(
                    name: "\(base)-\(sec)",
                    kind: "aws",
                    detail: "profile \(sec)",
                    material: k + ":" + s,
                    payload: ["format": "aws", "profile": sec, "access_key_id": k, "access_key_secret": s],
                    secrets: [k, s]
                )
            }
            if let k = lookup(v, "accessKeyID") ?? lookup(v, "access_key_id"),
               let s = lookup(v, "accessKeySecret") ?? lookup(v, "access_key_secret") {
                let isOss = lookup(v, "endpoint") != nil || sec.lowercased().contains("oss") || base.lowercased().contains("oss")
                let kind = isOss ? "ossutil" : "aliyun"
                let detail = lookup(v, "endpoint") ?? sec
                return make(
                    name: "\(base)-\(sec)",
                    kind: kind,
                    detail: detail,
                    material: k + ":" + s,
                    payload: [
                        "format": kind,
                        "section": sec,
                        "profile": sec,
                        "region": lookup(v, "region") ?? "",
                        "access_key_id": k,
                        "access_key_secret": s,
                    ],
                    secrets: [k, s]
                )
            }
            return nil
        }
    }

    private static func assignments(_ data: Data, _ base: String) -> [PreparedCredential] {
        let values = Text.assignments(data)
        let pairs = [
            ("ALIBABA_CLOUD_ACCESS_KEY_ID", "ALIBABA_CLOUD_ACCESS_KEY_SECRET", "aliyun"),
            ("ALICLOUD_ACCESS_KEY_ID", "ALICLOUD_ACCESS_KEY_SECRET", "aliyun"),
            ("ALICLOUD_ACCESS_KEY_ID_PUBLIC", "ALICLOUD_ACCESS_KEY_SECRET_PUBLIC", "aliyun"),
            ("ALICLOUD_ACCESS_KEY_ID_PRIVATE", "ALICLOUD_ACCESS_KEY_SECRET_PRIVATE", "aliyun"),
            ("AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "aws"),
            ("TENCENTCLOUD_SECRET_ID", "TENCENTCLOUD_SECRET_KEY", "tcloud"),
        ]
        var found: [PreparedCredential] = []
        for (id, sec, kind) in pairs {
            guard let k = values[id], let s = values[sec], !k.isEmpty, !s.isEmpty else { continue }
            let suf = id
                .replacingOccurrences(of: "_ACCESS_KEY_ID", with: "")
                .replacingOccurrences(of: "_SECRET_ID", with: "")
                .lowercased()
            let payload: [String: String] = kind == "tcloud"
                ? ["format": "tcloud", "secret_id": k, "secret_key": s]
                : ["format": kind, "access_key_id": k, "access_key_secret": s]
            found.append(make(
                name: "\(base)-\(suf)",
                kind: kind,
                detail: suf,
                material: k + ":" + s,
                payload: payload,
                secrets: [k, s]
            ))
        }

        let tokenKeys = ["GH_TOKEN", "GITHUB_TOKEN", "API_KEY", "TOKEN", "ACCESS_TOKEN", "token_value", "apikey", "api_key", "value"]
        for keyName in tokenKeys {
            guard let v = lookup(values, keyName), v.count >= 8 else { continue }
            // Avoid misclassifying kubeconfig/yaml boilerplate keys like `token:` when kube already matched
            let label = (keyName == "value" ? values["name"] : nil) ?? keyName
            let inferredKind = classifyToken(keyName: keyName, value: v, base: base)
            found.append(make(
                name: "\(base)-\(keyName.lowercased())",
                kind: inferredKind,
                detail: label,
                material: keyName + ":" + v,
                payload: ["format": inferredKind, "field": keyName, "token": v],
                secrets: [v]
            ))
        }
        return found
    }

    private static func classifyToken(keyName: String, value: String, base: String) -> String {
        if value.hasPrefix("ghp_") || value.hasPrefix("gho_") || value.hasPrefix("ghu_")
            || value.hasPrefix("ghs_") || value.hasPrefix("github_pat_") {
            return "github"
        }
        if value.hasPrefix("sk-") {
            return "openai"
        }
        let lowerKey = keyName.lowercased()
        let lowerBase = base.lowercased()
        if lowerKey.contains("gh") || lowerKey.contains("github") || lowerBase.contains("github") || lowerBase.contains("gh") {
            return "github"
        }
        return "token"
    }

    private static func tcloud(_ data: Data, _ base: String) -> [PreparedCredential] {
        guard let obj = Text.jsonObject(data),
              let id = Text.field(obj, ["SecretId", "secret_id"]),
              let key = Text.field(obj, ["SecretKey", "secret_key"]),
              key.count >= 8 else { return [] }
        return [make(
            name: "\(base)-tcloud",
            kind: "tcloud",
            detail: "tcloud",
            material: id + ":" + key,
            payload: ["format": "tcloud", "secret_id": id, "secret_key": key],
            secrets: [id, key]
        )]
    }

    private static func jsonFlat(_ data: Data, _ base: String) -> [PreparedCredential] {
        guard let obj = Text.jsonObject(data), obj["profiles"] == nil else { return [] }
        if let k = Text.fieldDeep(obj, names: ["access_key_id"]),
           let s = Text.fieldDeep(obj, names: ["access_key_secret"]) {
            return [make(
                name: base,
                kind: "aliyun",
                detail: "json",
                material: k + ":" + s,
                payload: ["format": "aliyun", "access_key_id": k, "access_key_secret": s],
                secrets: [k, s],
                confidence: .medium
            )]
        }
        return []
    }

    private static func cloudflare(_ text: String, _ base: String) -> [PreparedCredential] {
        guard text.contains("api-token") else { return [] }
        let records = Text.yamlListRecords(text, under: "accounts")
        return records.compactMap { r -> PreparedCredential? in
            guard let token = r["api-token"], token.count >= 8 else { return nil }
            let acct = (r["name"] ?? "default").replacingOccurrences(of: "@", with: "-at-")
            let label = r["api-token-name"] ?? ""
            return make(
                name: "\(base)-\(acct)",
                kind: "cloudflare",
                detail: label.isEmpty ? "Cloudflare \(acct)" : "\(acct) · \(label)",
                material: token,
                payload: ["format": "cloudflare", "account": acct, "api_token": token, "api_token_name": label],
                secrets: [token]
            )
        }
    }

    private static func feishu(_ data: Data, _ base: String) -> [PreparedCredential] {
        guard let obj = Text.jsonObject(data),
              let secret = Text.field(obj, ["app_secret"]),
              secret.count >= 8 else { return [] }
        let app = Text.field(obj, ["app_id"]) ?? ""
        return [make(
            name: base,
            kind: "feishu",
            detail: app.isEmpty ? "飞书应用" : "飞书 \(app)",
            material: secret,
            payload: ["format": "feishu", "app_id": app, "app_secret": secret],
            secrets: [secret]
        )]
    }

    private static func redis(_ text: String, _ base: String) -> [PreparedCredential] {
        guard text.contains("password:") else { return [] }
        return Text.yamlMapRecords(text, under: "instances").compactMap { name, fields in
            guard let password = fields["password"], password.count >= 6 else { return nil }
            let host = fields["host"] ?? ""
            let region = fields["region"] ?? ""
            let detail = [name, region, host].filter { !$0.isEmpty }.joined(separator: " ")
            return make(
                name: "\(base)-\(name)",
                kind: "redis",
                detail: detail,
                material: name + ":" + password,
                payload: [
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

    private static func pem(_ text: String, _ base: String) -> [PreparedCredential] {
        guard text.contains("-----BEGIN "), text.contains("PRIVATE KEY"), let regex = pemRegex else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: range)
        guard !matches.isEmpty else { return [] }

        return matches.enumerated().compactMap { idx, match -> PreparedCredential? in
            guard let r = Range(match.range, in: text) else { return nil }
            let block = String(text[r]) + "\n"
            let bodySecrets = Text.lines(block)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("-----") && $0.count >= 16 }
                .prefix(4)
            let name = matches.count == 1 ? base : "\(base)-\(idx + 1)"
            return make(
                name: name,
                kind: "private-key",
                detail: "pem",
                material: block,
                payload: ["format": "pem", "document": block],
                secrets: Array(bodySecrets)
            )
        }
    }

    private static func heuristicTokens(_ text: String, _ base: String) -> [PreparedCredential] {
        let specs: [(NSRegularExpression?, String, String)] = [
            (githubTokenRegex, "github", "github"),
            (openaiTokenRegex, "openai", "openai"),
        ]
        var found: [PreparedCredential] = []
        var idx = 0
        for (regex, kind, label) in specs {
            guard let regex, let tok = firstMatch(text, regex) else { continue }
            idx += 1
            found.append(make(
                name: "\(base)-\(label)-\(idx)",
                kind: kind,
                detail: label,
                material: tok,
                payload: ["format": kind, "token": tok, "vendor": label],
                secrets: [tok],
                confidence: .medium
            ))
        }
        return found
    }

    private static func firstMatch(_ text: String, _ regex: NSRegularExpression) -> String? {
        guard let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range, in: text) else { return nil }
        return String(text[r])
    }
}
