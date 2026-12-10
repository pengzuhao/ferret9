import Ferret9Core
import Foundation
import Testing

@Suite("Importer & YAML Parser Tests")
struct ImporterTests {
    private func kinds(_ text: String, source: String = "sample") -> [String] {
        Importer.analyze(data: Data(text.utf8), source: source).0.map(\.kind).sorted()
    }

    @Test("Cloudflare YAML ignores sibling keys after accounts list")
    func cloudflareYaml() {
        let yaml = """
        accounts:
          - name: lab
            api-token-name: deploy
            api-token: placeholder-token-0001 # inline comment
        zones:
          - name: should-not-overwrite
            api-token: ignored-outside-accounts
        """
        let items = Importer.analyze(data: Data(yaml.utf8), source: "config.yaml").0
        #expect(items.count == 1)
        #expect(items[0].kind == "cloudflare")
        #expect(items[0].name == "config-lab")
        let prep = Importer.prepare(data: Data(yaml.utf8), source: "config.yaml").0[0]
        let fields = (try? JSONSerialization.jsonObject(with: prep.payload)) as? [String: String]
        #expect(fields?["api_token"] == "placeholder-token-0001")
    }

    @Test("Kubeconfig with blank lines and embedded secrets extracts secrets")
    func kubeconfigWithBlankLinesAndSecrets() {
        let kube = """
        apiVersion: v1
        kind: Config

        clusters:
        - name: demo
          cluster:
            server: https://k8s.example.com

        contexts:
        - name: demo-ctx
          context:
            cluster: demo

        current-context: demo-ctx

        users:
        - name: demo-user
          user:
            token: kube-secret-token-value-12345
            client-key-data: LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQ==
        """
        let (items, _) = Importer.prepare(data: Data(kube.utf8), source: "config")
        #expect(items.count == 1)
        #expect(items[0].kind == "kubeconfig")
        #expect(items[0].secrets.contains("kube-secret-token-value-12345"))
        #expect(items[0].secrets.contains("LS0tLS1CRUdJTiBSU0EgUFJJVkFURSBLRVktLS0tLQ=="))
    }

    @Test("Aliyun JSON preserves all profiles and lists current profile first")
    func aliyunMultiProfilePreserved() {
        let json = """
        {"current":"prod","profiles":[
            {"name":"dev","access_key_id":"LTAIexample0001","access_key_secret":"placeholder-secret-0001"},
            {"name":"prod","access_key_id":"LTAIexample0002","access_key_secret":"placeholder-secret-0002"}
        ]}
        """
        let items = Importer.analyze(data: Data(json.utf8), source: "config.json").0
        #expect(items.count == 2)
        #expect(items[0].name == "config-prod")
        #expect(items[1].name == "config-dev")
    }

    @Test("Aliyun JSON array variants")
    func aliyunArrays() {
        let aliyunList = """
        [{"current":"a","profiles":[{"name":"a","access_key_id":"LTAIexample0001","access_key_secret":"placeholder-secret-0001"}]},
         {"current":"b","profiles":[{"name":"b","access_key_id":"LTAIexample0002","access_key_secret":"placeholder-secret-0002"}]}]
        """
        let listItems = Importer.analyze(data: Data(aliyunList.utf8), source: "config.json-dns").0
        #expect(listItems.count == 2)
        #expect(Set(listItems.map(\.name)) == ["config.json-dns-1-a", "config.json-dns-2-b"])

        let aliyunFlat = """
        [{"name":"chuang","access_key_id":"LTAIexample0001","access_key_secret":"placeholder-secret-0001"},
         {"name":"zs","access_key_id":"LTAIexample0002","access_key_secret":"placeholder-secret-0002"}]
        """
        let flatItems = Importer.analyze(data: Data(aliyunFlat.utf8), source: "config.json-dz").0
        #expect(flatItems.count == 2)
        #expect(Set(flatItems.map(\.name)) == ["config.json-dz-chuang", "config.json-dz-zs"])
    }

    @Test("Redis YAML supports both 2-space and 4-space indentation")
    func redisFourSpaceYaml() {
        let redis = """
        instances:
            sp-dev:
                host: example.redis.aliyuncs.com
                password: placeholder-secret-0001
        """
        let items = Importer.analyze(data: Data(redis.utf8), source: "config.yaml").0
        #expect(items.count == 1)
        #expect(items[0].kind == "redis")
        #expect(items[0].name == "config-sp-dev")
    }

    @Test("PEM keeps blank lines and extracts body chunks as secrets")
    func pemSecretExtraction() {
        let pem = """
        -----BEGIN PRIVATE KEY-----
        MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC7

        lineTwoBase64SecretChunk1234567890
        -----END PRIVATE KEY-----
        """
        let (items, _) = Importer.prepare(data: Data(pem.utf8), source: "id_rsa")
        #expect(items.count == 1)
        #expect(items[0].kind == "private-key")
        #expect(!items[0].secrets.isEmpty)
        let doc = (try? JSONSerialization.jsonObject(with: items[0].payload)) as? [String: String]
        #expect(doc?["document"]?.contains("lineTwoBase64SecretChunk1234567890") == true)
    }

    @Test("AWS, OSSUtil, Feishu, TCloud, env assignments")
    func standardFormats() {
        let aws = "[default]\naws_access_key_id = AKIAIOSFODNN7EXAMPLE\naws_secret_access_key = placeholderSecretKey0001\n"
        #expect(kinds(aws, source: "credentials").contains("aws"))

        let oss = "[default]\naccessKeyId=LTAIheuristic0001\naccessKeySecret=placeholder-secret-0001\nendpoint=oss-cn-shanghai.aliyuncs.com\n"
        #expect(kinds(oss, source: "ossutilconfig").contains("ossutil"))

        let feishu = #"{"app_id":"cli_placeholder","app_secret":"placeholder-secret-0001"}"#
        #expect(kinds(feishu, source: "config.json").contains("feishu"))

        let tcloud = #"{"SecretId":"AKIDexample0001","SecretKey":"placeholder-secret-0001"}"#
        let tc = Importer.analyze(data: Data(tcloud.utf8), source: "config.json").0
        #expect(tc.count == 1 && tc[0].kind == "tcloud" && tc[0].name == "config-tcloud")

        let env = "ALIBABA_CLOUD_ACCESS_KEY_ID=LTAIheuristic0001\nALIBABA_CLOUD_ACCESS_KEY_SECRET=placeholder-secret-0001\n"
        #expect(kinds(env, source: ".env").contains("aliyun"))
    }

    @Test("OpenAI sk- tokens are not misclassified as github")
    func heuristicTokenKinds() {
        let gh = "github token ghp_placeholderTokenValue0001 sits in notes\n"
        let ghItems = Importer.analyze(data: Data(gh.utf8), source: "notes.txt").0
        #expect(ghItems.contains { $0.kind == "github" && $0.confidence == .medium })

        let openai = "OPENAI_API_KEY=sk-placeholderOpenAIKeyValue0001\n"
        let aiItems = Importer.analyze(data: Data(openai.utf8), source: ".env").0
        #expect(!aiItems.contains { $0.kind == "github" })
        #expect(aiItems.contains { $0.kind == "openai" })
    }

    @Test("Multi-document bundle separated by ---")
    func multiDocumentBundle() {
        let cloudflare = "accounts:\n  - name: lab\n    api-token: placeholder-token-0001\n"
        let kube = "apiVersion: v1\nkind: Config\nclusters:\n- name: demo\ncontexts:\n- name: demo\n"
        let mixed = cloudflare + "\n---\n" + kube
        let items = Importer.analyze(data: Data(mixed.utf8), source: "bundle.txt").0
        #expect(Set(items.map(\.kind)).isSuperset(of: ["cloudflare", "kubeconfig"]))
    }

    @Test("OriginLookup resolves standard credential directories")
    func originLookup() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferret9-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }

        func touch(_ relative: String) throws {
            let url = home.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        try touch(".kube/config-lab")
        try touch(".redis/config.yaml")
        try touch(".aliyun/config.json-sample-lab")
        try touch(".ossutilconfig-lab")
        try touch(".ssh/id_example")

        #expect(OriginLookup.locate(name: "config-lab", kind: "kubeconfig", home: home)?.hasSuffix(".kube/config-lab") == true)
        #expect(OriginLookup.locate(name: "config-lab-extra", kind: "redis", home: home)?.hasSuffix(".redis/config.yaml") == true)
        #expect(OriginLookup.locate(name: "config.json-samplelab", kind: "aliyun", home: home)?.hasSuffix("config.json-sample-lab") == true)
        #expect(OriginLookup.locate(name: "ossutilconfig-lab-default", kind: "ossutil", home: home)?.hasSuffix(".ossutilconfig-lab") == true)
        #expect(OriginLookup.locate(name: "id_example", kind: "private-key", home: home)?.hasSuffix(".ssh/id_example") == true)
        #expect(OriginLookup.locate(name: "missing", kind: "kubeconfig", home: home) == nil)
    }
}
