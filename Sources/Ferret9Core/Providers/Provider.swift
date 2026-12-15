import Foundation

public struct PreparedCredential: Equatable, Sendable {
    public var name: String
    public var kind: String
    public var detail: String
    public var fingerprint: String
    public var fields: [String: String]
    public var secrets: [String]
    public var confidence: ImportConfidence

    public init(
        name: String,
        kind: String,
        detail: String,
        fingerprint: String,
        fields: [String: String],
        secrets: [String],
        confidence: ImportConfidence = .high
    ) {
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.fields = fields.filter { !$0.value.isEmpty }
        self.secrets = Array(Set(secrets.filter { $0.count >= 6 }))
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

    public func toStored(source: String? = nil, approval: ApprovalPolicy = .never, tags: [String] = []) -> StoredCredential {
        StoredCredential(
            name: name,
            kind: kind,
            detail: detail,
            fingerprint: fingerprint,
            added: Fingerprint.stamp(),
            source: source,
            approval: approval,
            tags: tags,
            fields: fields,
            secrets: secrets
        )
    }
}

public struct ExecPlan: Sendable {
    public var binary: String
    public var needsTempFile: Bool
    public var tempConfigDir: Bool
    public var arguments: @Sendable (String) -> [String]
    public var env: @Sendable (String) -> [String: String]
    public var tempFileBody: String
    public var extraSecrets: [String]
    public var mint: (@Sendable () throws -> (body: String, secrets: [String]))?

    public init(
        binary: String,
        needsTempFile: Bool,
        tempConfigDir: Bool = false,
        arguments: @escaping @Sendable (String) -> [String],
        env: @escaping @Sendable (String) -> [String: String],
        tempFileBody: String = "",
        extraSecrets: [String] = [],
        mint: (@Sendable () throws -> (body: String, secrets: [String]))? = nil
    ) {
        self.binary = binary
        self.needsTempFile = needsTempFile
        self.tempConfigDir = tempConfigDir
        self.arguments = arguments
        self.env = env
        self.tempFileBody = tempFileBody
        self.extraSecrets = extraSecrets
        self.mint = mint
    }
}

/// Unified extensible interface for every credential type (built-in or user-defined YAML).
public protocol CredentialProvider: Sendable {
    var kind: String { get }
    var detectorLabel: String { get }
    var supportedBinaries: [String] { get }
    var exampleCommand: @Sendable (_ name: String) -> String { get }

    func detect(data: Data, text: String, baseName: String) -> [PreparedCredential]
    func validatePolicy(command: [String]) -> String?
    func isWriteOperation(command: [String]) -> Bool
    func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan?
    func probe(item: StoredCredential) -> String
}

public extension CredentialProvider {
    func validatePolicy(command: [String]) -> String? { nil }
    func isWriteOperation(command: [String]) -> Bool { false }
    func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? { nil }
    func probe(item: StoredCredential) -> String { "已保存 \(kind)" }
}

/// Central registry combining built-in providers and declarative YAML custom providers
/// loaded from `~/.config/ferret9/providers/*.yaml`.
public final class ProviderRegistry: @unchecked Sendable {
    public static let shared = ProviderRegistry()

    public let providers: [any CredentialProvider]
    public let customCount: Int

    public init(customDirectory: URL? = Ferret9Paths.customProvidersDir) {
        var list: [any CredentialProvider] = [
            KubeconfigProvider(),
            AliyunProvider(),
            AWSProvider(),
            TCloudProvider(),
            CloudflareProvider(),
            FeishuProvider(),
            RedisProvider(),
            PrivateKeyProvider(),
            GitHubProvider(),
            OssutilProvider(),
            PostgresProvider(),
            MySQLProvider(),
            MongoDBProvider(),
            GitLabProvider(),
            DockerRegistryProvider(),
        ]
        var custom = 0
        if let customDirectory {
            let loaded = CustomYAMLProvider.loadAll(from: customDirectory)
            list.append(contentsOf: loaded)
            custom = loaded.count
        }
        var registeredKinds = Set(list.map(\.kind))
        for entry in CredentialCatalog.all where !registeredKinds.contains(entry.id) {
            list.append(PresetTokenProvider(entry: entry))
            registeredKinds.insert(entry.id)
        }
        self.providers = list
        self.customCount = custom
    }

    public func provider(for kind: String) -> (any CredentialProvider)? {
        providers.first { $0.kind == kind }
    }

    public func exampleCommand(name: String, kind: String) -> String {
        if let p = provider(for: kind) {
            return p.exampleCommand(name)
        }
        return "ferret9 test \(name)"
    }
}

/// Unified Importer delegating structured parsing to registered providers, with clean fallback
/// to generic key-value / flat-JSON / heuristic token detection.
public enum Importer {
    public struct ScanDiagnostics: Equatable, Sendable {
        public var encoding: String
        public var segmentCount: Int
        public var attempts: [String]
        public var warnings: [String]
    }

    private static let githubTokenRegex = try? NSRegularExpression(
        pattern: #"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"#
    )
    private static let openaiTokenRegex = try? NSRegularExpression(
        pattern: #"\bsk-[A-Za-z0-9_-]{20,}\b"#
    )

    public static func analyze(
        data: Data,
        source: String,
        registry: ProviderRegistry = .shared
    ) -> ([ImportCandidate], ScanDiagnostics) {
        let (items, diag) = prepare(data: data, source: source, registry: registry)
        return (items.map { $0.candidate(source: source) }, diag)
    }

    public static func prepare(
        data: Data,
        source: String,
        registry: ProviderRegistry = .shared
    ) -> ([PreparedCredential], ScanDiagnostics) {
        var warnings: [String] = []
        var attempts = Set<String>()
        if TextParser.looksBinary(data) { warnings.append("内容含二进制字节") }

        guard let decoded = TextParser.decode(data) else {
            return ([], ScanDiagnostics(encoding: "unknown", segmentCount: 0, attempts: [], warnings: ["无法解码"]))
        }

        let base = baseName(from: source)
        let docs = TextParser.documentBlocks(decoded.text)
        var found: [PreparedCredential] = []

        if docs.count > 1 {
            attempts.insert("multi-document")
            for doc in docs {
                found += scanBlock(data: Data(doc.utf8), text: doc, base: base, registry: registry, attempts: &attempts)
            }
        } else {
            found += scanBlock(data: data, text: decoded.text, base: base, registry: registry, attempts: &attempts)
        }

        let segments = TextParser.segments(decoded.text)
        if found.isEmpty {
            if segments.count > 1 { attempts.insert("segment-split") }
            for seg in segments {
                found += scanBlock(data: Data(seg.utf8), text: seg, base: base, registry: registry, attempts: &attempts)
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

    public static func select(
        _ data: Data,
        source: String,
        name: String,
        registry: ProviderRegistry = .shared
    ) throws -> PreparedCredential {
        let (items, _) = prepare(data: data, source: source, registry: registry)
        guard let item = items.first(where: { $0.name == name }) else {
            throw Ferret9Error.notFound(name)
        }
        return item
    }

    public static func baseName(from source: String) -> String {
        var s = URL(fileURLWithPath: source).lastPathComponent
        while s.hasPrefix(".") { s.removeFirst() }
        let known = ["yaml", "yml", "json", "txt", "pem", "ini", "cfg", "conf"]
        if let dot = s.lastIndex(of: "."), dot != s.startIndex {
            let ext = String(s[s.index(after: dot)...]).lowercased()
            if known.contains(ext) { s = String(s[..<dot]) }
        }
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.replacingOccurrences(of: "@", with: "-at-")
            .replacingOccurrences(of: " ", with: "-")
        return s.isEmpty ? "clipboard" : s
    }

    private static func scanBlock(
        data: Data,
        text: String,
        base: String,
        registry: ProviderRegistry,
        attempts: inout Set<String>
    ) -> [PreparedCredential] {
        var found: [PreparedCredential] = []
        for provider in registry.providers {
            attempts.insert(provider.detectorLabel)
            found += provider.detect(data: data, text: text, baseName: base)
        }
        // Only run generic flat-JSON / .env assignment detectors when dedicated providers did not match.
        if found.isEmpty {
            attempts.insert("json-flat")
            found += detectFlatAliyunJSON(data, base)
            attempts.insert("assignments")
            found += detectAssignments(data, base)
        }
        return found
    }

    private static func detectFlatAliyunJSON(_ data: Data, _ base: String) -> [PreparedCredential] {
        guard let obj = TextParser.jsonObject(data), obj["profiles"] == nil else { return [] }
        if let k = TextParser.fieldDeep(obj, names: ["access_key_id"]),
           let s = TextParser.fieldDeep(obj, names: ["access_key_secret"]) {
            return [PreparedCredential(
                name: base,
                kind: "aliyun",
                detail: "json",
                fingerprint: Fingerprint.make(k + ":" + s),
                fields: ["format": "aliyun", "access_key_id": k, "access_key_secret": s],
                secrets: [k, s],
                confidence: .medium
            )]
        }
        return []
    }

    private static func detectAssignments(_ data: Data, _ base: String) -> [PreparedCredential] {
        let values = TextParser.assignments(data)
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
            let fields: [String: String] = kind == "tcloud"
                ? ["format": "tcloud", "secret_id": k, "secret_key": s]
                : ["format": kind, "access_key_id": k, "access_key_secret": s]
            found.append(PreparedCredential(
                name: "\(base)-\(suf)",
                kind: kind,
                detail: suf,
                fingerprint: Fingerprint.make(k + ":" + s),
                fields: fields,
                secrets: [k, s]
            ))
        }

        let tokenKeys = ["GH_TOKEN", "GITHUB_TOKEN", "API_KEY", "TOKEN", "ACCESS_TOKEN", "token_value", "apikey", "api_key", "value"]
        for keyName in tokenKeys {
            guard let v = TextParser.lookupCaseInsensitive(values, keyName), v.count >= 8 else { continue }
            let label = (keyName == "value" ? values["name"] : nil) ?? keyName
            let inferredKind = classifyToken(keyName: keyName, value: v, base: base)
            found.append(PreparedCredential(
                name: "\(base)-\(keyName.lowercased())",
                kind: inferredKind,
                detail: label,
                fingerprint: Fingerprint.make(keyName + ":" + v),
                fields: ["format": inferredKind, "field": keyName, "token": v],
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
        if value.hasPrefix("sk-") { return "openai" }
        let lk = keyName.lowercased()
        let lb = base.lowercased()
        if lk.contains("gh") || lk.contains("github") || lb.contains("github") || lb.contains("gh") {
            return "github"
        }
        return "token"
    }

    private static func heuristicTokens(_ text: String, _ base: String) -> [PreparedCredential] {
        let specs: [(NSRegularExpression?, String, String)] = [
            (githubTokenRegex, "github", "github"),
            (openaiTokenRegex, "openai", "openai"),
        ]
        var found: [PreparedCredential] = []
        var idx = 0
        for (regex, kind, label) in specs {
            guard let regex,
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let r = Range(m.range, in: text) else { continue }
            let tok = String(text[r])
            idx += 1
            found.append(PreparedCredential(
                name: "\(base)-\(label)-\(idx)",
                kind: kind,
                detail: label,
                fingerprint: Fingerprint.make(tok),
                fields: ["format": kind, "token": tok, "vendor": label],
                secrets: [tok],
                confidence: .medium
            ))
        }
        return found
    }

    private static func unique(_ items: [PreparedCredential]) -> [PreparedCredential] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.name).inserted }
    }
}
