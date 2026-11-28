import Foundation

func check(_ condition: Bool, _ message: String) {
    if condition { return }
    fputs("FAIL \(message)\n", stderr)
    exit(1)
}

func kinds(_ text: String, source: String = "sample") -> [String] {
    Importer.analyze(data: Data(text.utf8), source: source).0.map(\.kind).sorted()
}

let cloudflare = """
accounts:
  - name: lab
    api-token-name: deploy
    api-token: placeholder-token-0001
"""
let cf = Importer.analyze(data: Data(cloudflare.utf8), source: "config.yaml").0
check(cf.count == 1 && cf[0].kind == "cloudflare" && cf[0].name == "config-lab", "cloudflare yaml")

let kube = """
apiVersion: v1
kind: Config
clusters:
- name: demo
contexts:
- name: demo
"""
check(kinds(kube, source: "config").contains("kubeconfig"), "kubeconfig")

let env = "ALIBABA_CLOUD_ACCESS_KEY_ID=LTAIheuristic0001\nALIBABA_CLOUD_ACCESS_KEY_SECRET=placeholder-secret-0001\n"
check(kinds(env, source: ".env").contains("aliyun"), "aliyun env")

let aliyunList = """
[{"current":"a","profiles":[{"name":"a","access_key_id":"[REDACTED:aliyun-key-id]","access_key_secret":"placeholder-secret-0001"}]},{"current":"b","profiles":[{"name":"b","access_key_id":"[REDACTED:aliyun-key-id]","access_key_secret":"placeholder-secret-0002"}]}]
"""
let aliyunItems = Importer.analyze(data: Data(aliyunList.utf8), source: "config.json-dns").0
check(aliyunItems.count == 2 && Set(aliyunItems.map(\.kind)) == ["aliyun"], "aliyun config array splits into two")
check(Set(aliyunItems.map(\.name)) == ["config.json-dns-1-a", "config.json-dns-2-b"], "aliyun array names stay distinct")

let aliyunFlat = """
[{"name":"chuang","access_key_id":"LTAIexample0001","access_key_secret":"placeholder-secret-0001"},{"name":"zs","access_key_id":"LTAIexample0002","access_key_secret":"placeholder-secret-0002"}]
"""
let flatItems = Importer.analyze(data: Data(aliyunFlat.utf8), source: "config.json-dz").0
check(flatItems.count == 2 && Set(flatItems.map(\.name)) == ["config.json-dz-chuang", "config.json-dz-zs"], "flat aliyun profile array")

let aliyunMiss = """
{"current":"default","profiles":[{"name":"chuang","access_key_id":"LTAIexample0001","access_key_secret":"placeholder-secret-0001"},{"name":"zs","access_key_id":"LTAIexample0002","access_key_secret":"placeholder-secret-0002"}]}
"""
check(Importer.analyze(data: Data(aliyunMiss.utf8), source: "config.json-dz").0.count == 2, "unmatched current keeps every profile")

let aws = """
[default]
aws_access_key_id = AKIAIOSFODNN7EXAMPLE
aws_secret_access_key = placeholderSecretKey0001
"""
check(kinds(aws, source: "credentials").contains("aws"), "aws ini")

let pem = "-----BEGIN PRIVATE KEY-----\nline one\n\nline two\n-----END PRIVATE KEY-----\n"
let pemItems = Importer.analyze(data: Data(pem.utf8), source: "id").0
check(pemItems.contains { $0.kind == "private-key" }, "pem")
let pemDoc = (try? JSONSerialization.jsonObject(with: Importer.prepare(data: Data(pem.utf8), source: "id").0[0].payload)) as? [String: String]
check(pemDoc?["document"]?.contains("line one") == true && pemDoc?["document"]?.contains("line two") == true, "pem keeps blank lines")

let oss = """
[default]
accessKeyId=LTAIheuristic0001
accessKeySecret=placeholder-secret-0001
region=ap-southeast-1
"""
check(kinds(oss, source: "ossutilconfig").contains("ossutil"), "ossutil")

let feishu = "{\"app_id\":\"cli_placeholder\",\"app_secret\":\"placeholder-secret-0001\"}"
check(kinds(feishu, source: "config.json").contains("feishu"), "feishu")

let redis = """
instances:
  sp-dev:
    host: example.redis.aliyuncs.com
    password: placeholder-secret-0001
"""
check(kinds(redis, source: "config.yaml").contains("redis"), "redis")

let tcloud = "{\"SecretId\":\"AKIDexample0001\",\"SecretKey\":\"placeholder-secret-0001\"}"
let tc = Importer.analyze(data: Data(tcloud.utf8), source: "config.json").0
check(tc.count == 1 && tc[0].kind == "tcloud" && tc[0].name == "config-tcloud", "tcloud json")

let token = "github token ghp_placeholderTokenValue0001 sits in notes\n"
let tokens = Importer.analyze(data: Data(token.utf8), source: "notes.txt").0
check(tokens.contains { $0.kind == "github" && $0.confidence == .medium }, "heuristic github")

let mixed = cloudflare + "\n---\n" + kube
let mixedItems = Importer.analyze(data: Data(mixed.utf8), source: "bundle.txt").0
check(Set(mixedItems.map(\.kind)).isSuperset(of: ["cloudflare", "kubeconfig"]), "segments")

let empty = Importer.analyze(data: Data("hello world\n".utf8), source: "note.txt")
check(empty.0.isEmpty && empty.1.encoding == "utf-8" && !empty.1.attempts.isEmpty, "empty still reports")

dir: do {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("coffer-test-\(UUID().uuidString)", isDirectory: true)
    let store = Store(directory: root)
    let broker = Broker(store: store) { _ in true }
    let b64 = Data(cloudflare.utf8).base64EncodedString()
    let added = broker.handle(.addInline(name: "config-lab", label: "config.yaml", contentBase64: b64 , origin: nil, overrideName: nil, overrideKind: nil, overrideDetail: nil, authorization: "ok"))
    check(added.ok && added.credentials.count == 1 && added.material == nil, "add inline")
    let stored = broker.handle(.material(name: "config-lab"))
    check(stored.ok && stored.material?.fields["api_token"] == "placeholder-token-0001", "material uses the stored record")
    let listedRaw = try JSONEncoder().encode(broker.handle(.list))
    check(!String(decoding: listedRaw, as: UTF8.self).contains("placeholder-token"), "list does not carry the token")
    check(PeerGate.allowsMaterial(peer: 501, console: 501) && !PeerGate.allowsMaterial(peer: 502, console: 501) && !PeerGate.allowsMaterial(peer: 0, console: 0), "material only for the console user")
    let renamed = broker.handle(.update(name: "config-lab", detail: "Cloudflare lab deploy token", kind: nil, rename: nil, source: nil, authorization: "ok"))
    check(renamed.ok && renamed.credentials.first?.detail == "Cloudflare lab deploy token", "rename detail")
    let listed = broker.handle(.list)
    check(listed.credentials.first?.detail == "Cloudflare lab deploy token", "list keeps detail")
    let tested = broker.handle(.test(name: "config-lab"))
    check(tested.ok && tested.message.contains("Cloudflare"), "probe")
    let renamedId = broker.handle(.update(name: "config-lab", detail: nil, kind: "阿里云", rename: "实验室", source: nil, authorization: "ok"))
    check(renamedId.ok && renamedId.credentials.contains { $0.name == "实验室" && $0.kind == "阿里云" }, "unicode name and kind")
    let rejected = broker.handle(.update(name: "实验室", detail: nil, kind: "a/b", rename: nil, source: nil, authorization: "ok"))
    check(!rejected.ok && rejected.credentials.isEmpty, "bad kind returns no list")
    let still = broker.handle(.list)
    check(still.credentials.contains { $0.name == "实验室" && $0.kind == "阿里云" }, "rejected update does not drop record")
    try FileManager.default.removeItem(at: root)
}

origins: do {
    let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ferret9-home-\(UUID().uuidString)", isDirectory: true)
    func touch(_ relative: String) {
        let url = home.appendingPathComponent(relative)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data("x".utf8).write(to: url)
    }
    touch(".kube/config-lab")
    touch(".redis/config.yaml")
    touch(".aliyun/config.json-sample-lab")
    touch(".ossutilconfig-lab")
    touch(".ssh/id_example")
    check(OriginLookup.locate(name: "config-lab", kind: "kubeconfig", home: home)?.hasSuffix(".kube/config-lab") == true, "kube path")
    check(OriginLookup.locate(name: "config-lab-extra", kind: "redis", home: home)?.hasSuffix(".redis/config.yaml") == true, "redis path")
    check(OriginLookup.locate(name: "config.json-samplelab", kind: "aliyun", home: home)?.hasSuffix("config.json-sample-lab") == true, "aliyun folded name")
    check(OriginLookup.locate(name: "ossutilconfig-lab-default", kind: "ossutil", home: home)?.hasSuffix(".ossutilconfig-lab") == true, "ossutil path")
    check(OriginLookup.locate(name: "id_example", kind: "private-key", home: home)?.hasSuffix(".ssh/id_example") == true, "key path")
    check(OriginLookup.locate(name: "missing", kind: "kubeconfig", home: home) == nil, "unknown stays empty")
    try FileManager.default.removeItem(at: home)
}

dispatch: do {
    let kube = StoredCredential(name: "demo", kind: "kubeconfig", fields: ["document": "apiVersion: v1\n"], secrets: [])
    let kubeCmd = Runner.prepare(kube, command: ["kubectl", "get", "ns"])
    check(kubeCmd != nil && kubeCmd!.arguments("/tmp/x") == ["--kubeconfig", "/tmp/x", "get", "ns"], "kubeconfig 走临时文件")
    check(Runner.prepare(kube, command: ["aliyun", "ecs"]) == nil, "kubeconfig 不代发 aliyun")
    check(Runner.prepare(kube, command: ["/usr/bin/kubectl", "get"]) == nil, "不接受带路径的命令")

    let ali = StoredCredential(name: "a", kind: "aliyun",
                               fields: ["access_key_id": "LTAIexample0001", "access_key_secret": "secret-value-0001", "region": "cn-hangzhou", "profile": "lab"],
                               secrets: ["secret-value-0001"])
    let aliCmd = Runner.prepare(ali, command: ["aliyun", "ecs", "DescribeRegions"])
    check(aliCmd != nil && aliCmd!.arguments("/tmp/x") == ["--config-path", "/tmp/x", "ecs", "DescribeRegions"], "aliyun 用 --config-path")
    check(!aliCmd!.arguments("/tmp/x").joined(separator: " ").contains("secret-value"), "aliyun 参数不含密钥")
    check(aliCmd!.body.contains("\"name\":\"lab\"") && !aliCmd!.body.contains("\n"), "aliyun 临时配置是单行")
    let quoted = StoredCredential(name: "a", kind: "aliyun",
                                  fields: ["access_key_id": "LTAIexample0001", "access_key_secret": "se\"cret\\0001", "region": "cn-hangzhou", "profile": "lab"],
                                  secrets: [])
    let quotedBody = Runner.prepare(quoted, command: ["aliyun", "ecs", "DescribeRegions"])?.body ?? ""
    let quotedJSON = try JSONSerialization.jsonObject(with: Data(quotedBody.utf8)) as? [String: Any]
    let quotedProfiles = quotedJSON?["profiles"] as? [[String: Any]]
    check(quotedProfiles?.first?["access_key_secret"] as? String == "se\"cret\\0001", "aliyun 密钥按 JSON 转义")

    let aws = StoredCredential(name: "a", kind: "aws", fields: ["access_key_id": "AKIAexample0001", "access_key_secret": "secret-value-0001", "profile": "lab"], secrets: [])
    let awsCmd = Runner.prepare(aws, command: ["aws", "sts", "get-caller-identity"])
    check(awsCmd?.arguments("/tmp/x") == ["sts", "get-caller-identity"], "aws 参数不含密钥")
    check(awsCmd?.env("/tmp/x")["AWS_SHARED_CREDENTIALS_FILE"] == "/tmp/x", "aws 用凭据文件")
    check(awsCmd?.body.contains("[lab]") == true, "aws 段名用 profile")
    let broken = StoredCredential(name: "a", kind: "aws", fields: ["access_key_id": "AKIAexample0001", "access_key_secret": "secret\naws_session_token=stolen", "profile": "lab"], secrets: [])
    check(Runner.prepare(broken, command: ["aws", "sts", "get-caller-identity"]) == nil, "aws 密钥里的换行不写进凭据文件")
    check(Runner.bearerHeader("tok\"en") == "header = \"Authorization: Bearer tok\\\"en\"\n", "请求头里的引号被转义")
    check(Runner.bearerHeader("tok\nen") == nil, "请求头里的换行不写进配置")

    let cf = StoredCredential(name: "c", kind: "cloudflare", fields: ["api_token": "token-value-0001"], secrets: [])
    let cfCmd = Runner.prepare(cf, command: ["curl", "-sS", "https://example.test/verify"])
    check(cfCmd?.arguments("/tmp/x") == ["--config", "/tmp/x", "-sS", "https://example.test/verify"], "cloudflare 用 curl 配置")
    check(cfCmd?.arguments("/tmp/x").joined(separator: " ").contains("token-value") == false, "cloudflare 参数不含 token")

    let key = StoredCredential(name: "k", kind: "private-key", fields: ["document": "-----BEGIN PRIVATE KEY-----\n"], secrets: [])
    check(Runner.prepare(key, command: ["ssh-keygen", "-lf"])?.arguments("/tmp/x") == ["-l", "-f", "/tmp/x"], "私钥给 ssh-keygen -f")
    check(Runner.prepare(key, command: ["ssh", "-o", "BatchMode=yes", "user@host"])?.arguments("/tmp/x").starts(with: ["-i", "/tmp/x"]) == true, "私钥给 ssh -i")
    let bare = StoredCredential(name: "k", kind: "private-key", fields: ["document": "-----BEGIN OPENSSH PRIVATE KEY-----\nline"], secrets: [])
    check(Runner.prepare(bare, command: ["ssh", "user@host"])?.body.hasSuffix("\n") == true, "私钥末尾补换行")
    check(Runner.prepare(key, command: ["ssh", "user@host"])?.body == "-----BEGIN PRIVATE KEY-----\n", "已有换行不重复补")

    let gh = StoredCredential(name: "t", kind: "github", fields: ["token": "ghp_exampletoken0001"], secrets: [])
    let ghCmd = Runner.prepare(gh, command: ["gh", "api", "user"])
    check(ghCmd?.arguments("/tmp/x") == ["api", "user"], "gh 参数不含密钥")
    check(ghCmd?.env("/tmp/x")["GH_TOKEN"] == "ghp_exampletoken0001", "github 走 GH_TOKEN")

    let tc = StoredCredential(name: "c", kind: "tcloud", fields: ["secret_id": "AKIDexample0001", "secret_key": "secret-value-0001"], secrets: [])
    let tcCmd = Runner.prepare(tc, command: ["tccli", "tke", "DescribeClusters", "--region", "ap-guangzhou"])
    check(tcCmd?.arguments("/tmp/x") == ["tke", "DescribeClusters", "--region", "ap-guangzhou"], "tcloud 参数不含密钥")
    check(tcCmd?.env("/tmp/x")["TENCENTCLOUD_SECRET_ID"] == "AKIDexample0001", "tcloud 走 TENCENTCLOUD_SECRET_ID")
    check(tcCmd?.env("/tmp/x")["TENCENTCLOUD_SECRET_KEY"] == "secret-value-0001", "tcloud 走 TENCENTCLOUD_SECRET_KEY")
    check(Runner.prepare(tc, command: ["kubectl", "get"]) == nil, "tcloud 不代发 kubectl")

    let leaked = Runner.Outcome(status: 0, output: "secret-value-0001", blocked: false)
    check(Fingerprint.containsSecret(leaked.output, secrets: ali.secrets), "输出里的密钥会被拦住")

    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ferret9-audit-\(UUID().uuidString)", isDirectory: true)
    AuditLog.record(.init(time: "t", session: "s1", name: "demo", kind: "kubeconfig", command: "kubectl get ns",
                           reviewed: false, status: 0, output: "default"), root: root)
    let file = root.appendingPathComponent(AuditLog.dayStamp()).appendingPathExtension("jsonl")
    let line = try String(contentsOf: file, encoding: .utf8)
    let saved = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    check(saved?["session"] as? String == "s1" && saved?["reviewed"] as? Bool == false, "审计落成一行")
    let secret = "LTAIexample0001abcd"
    let redacted = AuditLog.redact("key " + secret + " at " + NSHomeDirectory() + "/x")
    check(!redacted.contains(secret) && redacted.contains("[已脱敏]") && !redacted.contains(NSHomeDirectory()), "审计脱敏")
    let plain = AuditLog.redact("seen plain-secret-0001", secrets: ["plain-secret-0001"])
    check(!plain.contains("plain-secret-0001") && plain.contains("[已脱敏]"), "审计按本次密钥脱敏")
    check(!AuditLog.redact("id AKIDexample0001").contains("AKIDexample0001"), "审计盖住腾讯云 SecretId")
    let dirMode = try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int
    check(dirMode == 0o700, "审计目录只有本人可进")
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    check(mode == 0o600, "审计文件只有本人可读")
    try FileManager.default.removeItem(at: root)
}

print("ok")
