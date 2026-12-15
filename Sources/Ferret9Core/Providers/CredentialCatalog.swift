import Foundation

public enum CredentialCategory: String, CaseIterable, Identifiable, Sendable {
    case cloud
    case devtools
    case database
    case ai
    case observability
    case saas

    public var id: String { rawValue }

    public var title: String {
        title(isEnglish: false)
    }

    public func title(isEnglish: Bool) -> String {
        switch self {
        case .cloud: return isEnglish ? "Cloud & Infrastructure" : "云厂商与基础设施"
        case .devtools: return isEnglish ? "Code, CI/CD & Packages" : "代码、CI/CD 与包管理"
        case .database: return isEnglish ? "Databases & Messaging" : "数据库与中间件"
        case .ai: return isEnglish ? "AI Models & ML Platforms" : "AI 模型与算法平台"
        case .observability: return isEnglish ? "Observability & Security" : "监控、日志与安全"
        case .saas: return isEnglish ? "Collaboration & SaaS" : "办公协同与业务 SaaS"
        }
    }

    public var icon: String {
        switch self {
        case .cloud: return "cloud.fill"
        case .devtools: return "shippingbox.fill"
        case .database: return "cylinder.split.1x2.fill"
        case .ai: return "cpu.fill"
        case .observability: return "waveform.path.ecg"
        case .saas: return "bubble.left.and.bubble.right.fill"
        }
    }
}

public enum SupportTier: String, Sendable {
    case nativeCLI = "原生 CLI 代发"
    case httpPreset = "HTTP API 预设"
    case envToken = "环境变量 / Token 托管"

    public func label(isEnglish: Bool) -> String {
        switch self {
        case .nativeCLI: return isEnglish ? "Native CLI Broker" : "原生 CLI 代发"
        case .httpPreset: return isEnglish ? "HTTP API Preset" : "HTTP API 预设"
        case .envToken: return isEnglish ? "Env / Token Vault" : "环境变量 / Token 托管"
        }
    }
}

public struct CredentialCatalogEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let shortBadge: String
    public let category: CredentialCategory
    public let roles: String
    public let tier: SupportTier
    public let cliBinary: String
    public let officialPath: String
    public let formatSummary: String
    public let template: String
    public let defaultLabel: String
    public let envKeys: [String]
    public let tokenPrefixes: [String]
    public let allowedHosts: [String]
    public let headerTemplate: String?
    public let primaryEnvVar: String?
    public let cliBinaries: [String]

    public init(
        id: String,
        title: String,
        shortBadge: String,
        category: CredentialCategory,
        roles: String,
        tier: SupportTier,
        cliBinary: String,
        officialPath: String,
        formatSummary: String,
        template: String,
        defaultLabel: String,
        envKeys: [String] = [],
        tokenPrefixes: [String] = [],
        allowedHosts: [String] = [],
        headerTemplate: String? = nil,
        primaryEnvVar: String? = nil,
        cliBinaries: [String] = []
    ) {
        self.id = id
        self.title = title
        self.shortBadge = shortBadge
        self.category = category
        self.roles = roles
        self.tier = tier
        self.cliBinary = cliBinary
        self.officialPath = officialPath
        self.formatSummary = formatSummary
        self.template = template
        self.defaultLabel = defaultLabel
        self.envKeys = envKeys
        self.tokenPrefixes = tokenPrefixes
        self.allowedHosts = allowedHosts
        self.headerTemplate = headerTemplate
        self.primaryEnvVar = primaryEnvVar
        self.cliBinaries = cliBinaries
    }
}

public enum CredentialCatalog {
    public static let customProviderYAML = """
    kind: stripe
    binary: curl
    secret_field: api_key
    allowed_hosts: api.stripe.com
    header_template: "Authorization: Bearer {{secret}}"
    env_var: STRIPE_API_KEY
    """

    public static func entry(for kind: String) -> CredentialCatalogEntry? {
        let lower = kind.lowercased()
        return all.first { $0.id == lower }
    }

    public static func entries(in category: CredentialCategory) -> [CredentialCatalogEntry] {
        all.filter { $0.category == category }
    }

    public static let all: [CredentialCatalogEntry] = [
        // MARK: - 1. 云厂商与基础设施 (10)
        CredentialCatalogEntry(
            id: "aws",
            title: "AWS CLI",
            shortBadge: "AWS",
            category: .cloud,
            roles: "DevOps / SRE / 后端",
            tier: .nativeCLI,
            cliBinary: "aws",
            officialPath: "~/.aws/credentials",
            formatSummary: "支持官方 credentials INI 分段格式，或 .env（AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY）。",
            template: "[default]\naws_access_key_id = AKIAEXAMPLEKEYID1234\naws_secret_access_key = ExampleAwsSecretKeyValue1234567890",
            defaultLabel: "credentials"
        ),
        CredentialCatalogEntry(
            id: "aliyun",
            title: "阿里云 CLI",
            shortBadge: "ALI",
            category: .cloud,
            roles: "DevOps / SRE / 运维",
            tier: .nativeCLI,
            cliBinary: "aliyun",
            officialPath: "~/.aliyun/config.json",
            formatSummary: "支持官方 config.json（profiles 数组）、扁平 JSON 或 .env（ALIBABA_CLOUD_ACCESS_KEY_ID/SECRET）。",
            template: "{\n  \"current\": \"default\",\n  \"profiles\": [{\n    \"name\": \"default\",\n    \"mode\": \"AK\",\n    \"access_key_id\": \"LTAI5tExampleKeyID\",\n    \"access_key_secret\": \"ExampleSecretValue123456\",\n    \"region_id\": \"cn-hangzhou\"\n  }]\n}",
            defaultLabel: "config.json"
        ),
        CredentialCatalogEntry(
            id: "tcloud",
            title: "腾讯云 CLI",
            shortBadge: "TC",
            category: .cloud,
            roles: "DevOps / SRE / 后端",
            tier: .nativeCLI,
            cliBinary: "tccli",
            officialPath: "~/.tccli/*.credential",
            formatSummary: "支持官方 *.credential JSON（SecretId / SecretKey）或 .env（TENCENTCLOUD_SECRET_ID/KEY）。",
            template: "{\n  \"SecretId\": \"AKIDExampleSecretId123456\",\n  \"SecretKey\": \"ExampleSecretKey1234567890\"\n}",
            defaultLabel: "default.credential"
        ),
        CredentialCatalogEntry(
            id: "gcp",
            title: "Google Cloud (GCP)",
            shortBadge: "GCP",
            category: .cloud,
            roles: "DevOps / AI / 数据工程",
            tier: .envToken,
            cliBinary: "gcloud / curl",
            officialPath: "~/.config/gcloud/application_default_credentials.json",
            formatSummary: "支持 GCP Service Account JSON / ADC JSON 或 GOOGLE_APPLICATION_CREDENTIALS_JSON。",
            template: "GOOGLE_API_KEY=example-gcp-api-key-value",
            defaultLabel: "gcp-sa.json",
            envKeys: ["GOOGLE_API_KEY", "GCP_API_KEY", "GCP_ACCESS_TOKEN"],
            allowedHosts: ["googleapis.com", "*.googleapis.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "GCP_ACCESS_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "azure",
            title: "Microsoft Azure",
            shortBadge: "AZ",
            category: .cloud,
            roles: "DevOps / 企业云架构",
            tier: .envToken,
            cliBinary: "az / curl",
            officialPath: "~/.azure/azureProfile.json",
            formatSummary: "支持 Azure Service Principal .env（AZURE_CLIENT_SECRET / AZURE_ACCESS_TOKEN）。",
            template: "AZURE_CLIENT_SECRET=example-azure-client-secret",
            defaultLabel: "azure.env",
            envKeys: ["AZURE_CLIENT_SECRET", "AZURE_ACCESS_TOKEN"],
            allowedHosts: ["management.azure.com", "*.azure.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "AZURE_CLIENT_SECRET",
            cliBinaries: ["az"]
        ),
        CredentialCatalogEntry(
            id: "kubeconfig",
            title: "Kubernetes",
            shortBadge: "K8S",
            category: .cloud,
            roles: "DevOps / SRE / 后端",
            tier: .nativeCLI,
            cliBinary: "kubectl / helm",
            officialPath: "~/.kube/config",
            formatSummary: "支持标准 Kubeconfig YAML（多 context 自动拆分，临时 KUBECONFIG 注入）。",
            template: "apiVersion: v1\nkind: Config\nclusters:\n- name: example-cluster\n  cluster:\n    server: https://k8s.example.com:6443\ncontexts:\n- name: example-ctx\n  context:\n    cluster: example-cluster\n    user: example-user\ncurrent-context: example-ctx\nusers:\n- name: example-user\n  user:\n    token: kube-token-example-value",
            defaultLabel: "config"
        ),
        CredentialCatalogEntry(
            id: "private-key",
            title: "SSH 私钥",
            shortBadge: "SSH",
            category: .cloud,
            roles: "SRE / 运维 / 后端",
            tier: .nativeCLI,
            cliBinary: "ssh / ssh-keygen",
            officialPath: "~/.ssh/id_ed25519 或 id_rsa",
            formatSummary: "支持 PEM OpenSSH / RSA / Ed25519 私钥全文（0600 临时文件 + ssh -i 注入）。",
            template: "-----BEGIN OPENSSH PRIVATE KEY-----\n(请在此粘贴完整的 PEM 私钥内容)\n-----END OPENSSH PRIVATE KEY-----",
            defaultLabel: "id_ed25519"
        ),
        CredentialCatalogEntry(
            id: "ossutil",
            title: "阿里云 OSS",
            shortBadge: "OSS",
            category: .cloud,
            roles: "运维 / 后端 / 前端发布",
            tier: .nativeCLI,
            cliBinary: "ossutil",
            officialPath: "~/.ossutilconfig",
            formatSummary: "支持 .ossutilconfig INI 或 .env（OSS_ACCESS_KEY_ID / OSS_ACCESS_KEY_SECRET / OSS_ENDPOINT）。",
            template: "[default]\naccessKeyID=LTAI5tExampleKeyID\naccessKeySecret=ExampleSecretValue123456\nregion=cn-hangzhou\nendpoint=oss-cn-hangzhou.aliyuncs.com",
            defaultLabel: ".ossutilconfig"
        ),
        CredentialCatalogEntry(
            id: "cloudflare",
            title: "Cloudflare API",
            shortBadge: "CF",
            category: .cloud,
            roles: "SRE / 运维 / 全栈",
            tier: .nativeCLI,
            cliBinary: "curl (*.cloudflare.com)",
            officialPath: "无固定本地文件（常用环境变量 / JSON）",
            formatSummary: "支持 CLOUDFLARE_API_TOKEN .env、JSON（api_token）或指定类型后粘贴裸 Token。",
            template: "CLOUDFLARE_API_TOKEN=cf_example_api_token_1234567890",
            defaultLabel: "cloudflare.env"
        ),
        CredentialCatalogEntry(
            id: "terraform",
            title: "Terraform Cloud / HCP",
            shortBadge: "TF",
            category: .cloud,
            roles: "DevOps / 基础设施工程师",
            tier: .httpPreset,
            cliBinary: "terraform / curl",
            officialPath: "~/.terraform.d/credentials.tfrc.json",
            formatSummary: "支持 TF_TOKEN_app_terraform_io / TFE_TOKEN .env 或 credentials.tfrc.json。",
            template: "TFE_TOKEN=example-terraform-cloud-token",
            defaultLabel: "terraform.env",
            envKeys: ["TFE_TOKEN", "TF_TOKEN_app_terraform_io", "HCP_CLIENT_SECRET"],
            allowedHosts: ["app.terraform.io", "api.cloud.hashicorp.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "TFE_TOKEN",
            cliBinaries: ["terraform"]
        ),

        // MARK: - 2. 代码、CI/CD 与包管理 (10)
        CredentialCatalogEntry(
            id: "github",
            title: "GitHub CLI",
            shortBadge: "GH",
            category: .devtools,
            roles: "全研发岗位 / DevOps",
            tier: .nativeCLI,
            cliBinary: "gh",
            officialPath: "~/.config/gh/hosts.yml",
            formatSummary: "支持 hosts.yml（oauth_token）、GH_TOKEN .env 或 ghp_/github_pat_/gho_ Token。",
            template: "github.com:\n    user: your-username\n    oauth_token: gho_example_token_1234567890",
            defaultLabel: "hosts.yml"
        ),
        CredentialCatalogEntry(
            id: "gitlab",
            title: "GitLab CLI",
            shortBadge: "GL",
            category: .devtools,
            roles: "全研发岗位 / DevOps",
            tier: .nativeCLI,
            cliBinary: "glab / curl",
            officialPath: "~/.config/glab-cli/config.yml",
            formatSummary: "支持 glab config.yml、GITLAB_TOKEN .env 或 glpat- 前缀 Token。",
            template: "GITLAB_TOKEN=glpat-example-token-1234567890",
            defaultLabel: "gitlab.env"
        ),
        CredentialCatalogEntry(
            id: "docker-registry",
            title: "Docker / OCI 镜像仓库",
            shortBadge: "DKR",
            category: .devtools,
            roles: "DevOps / 后端 / 算法",
            tier: .nativeCLI,
            cliBinary: "docker / helm / crane",
            officialPath: "~/.docker/config.json",
            formatSummary: "支持 ~/.docker/config.json（auths）或 DOCKER_REGISTRY + USERNAME + PASSWORD .env。",
            template: "DOCKER_REGISTRY=registry.example.com\nDOCKER_USERNAME=deploy\nDOCKER_PASSWORD=example-registry-password",
            defaultLabel: "docker-config.json"
        ),
        CredentialCatalogEntry(
            id: "npm",
            title: "npm / pnpm",
            shortBadge: "NPM",
            category: .devtools,
            roles: "前端 / Node.js 全栈",
            tier: .envToken,
            cliBinary: "npm / pnpm",
            officialPath: "~/.npmrc",
            formatSummary: "支持 NPM_TOKEN .env、npm_ 前缀 Token 或 .npmrc（_authToken=）。",
            template: "NPM_TOKEN=npm_exampleAuthToken1234567890",
            defaultLabel: "npm.env",
            envKeys: ["NPM_TOKEN", "NODE_AUTH_TOKEN", "_authToken"],
            tokenPrefixes: ["npm_"],
            allowedHosts: ["registry.npmjs.org"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "NPM_TOKEN",
            cliBinaries: ["npm", "pnpm"]
        ),
        CredentialCatalogEntry(
            id: "pypi",
            title: "PyPI / uv",
            shortBadge: "PYP",
            category: .devtools,
            roles: "Python / AI / 后端",
            tier: .envToken,
            cliBinary: "uv / twine",
            officialPath: "~/.pypirc",
            formatSummary: "支持 UV_PUBLISH_TOKEN / TWINE_PASSWORD .env 或 pypi- 前缀 Token。",
            template: "UV_PUBLISH_TOKEN=pypi-example-token-1234567890",
            defaultLabel: "pypi.env",
            envKeys: ["UV_PUBLISH_TOKEN", "TWINE_PASSWORD", "PYPI_TOKEN"],
            tokenPrefixes: ["pypi-"],
            allowedHosts: ["pypi.org", "upload.pypi.org"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "UV_PUBLISH_TOKEN",
            cliBinaries: ["uv", "twine"]
        ),
        CredentialCatalogEntry(
            id: "cargo",
            title: "Cargo (crates.io)",
            shortBadge: "CRG",
            category: .devtools,
            roles: "Rust 研发",
            tier: .envToken,
            cliBinary: "cargo",
            officialPath: "~/.cargo/credentials.toml",
            formatSummary: "支持 CARGO_REGISTRY_TOKEN .env、cio 前缀 Token 或 credentials.toml。",
            template: "CARGO_REGISTRY_TOKEN=cioExampleCargoToken1234567890",
            defaultLabel: "cargo.env",
            envKeys: ["CARGO_REGISTRY_TOKEN", "CARGO_REGISTRIES_CRATES_IO_TOKEN"],
            allowedHosts: ["crates.io"],
            headerTemplate: "Authorization: {{secret}}",
            primaryEnvVar: "CARGO_REGISTRY_TOKEN",
            cliBinaries: ["cargo"]
        ),
        CredentialCatalogEntry(
            id: "maven",
            title: "Maven / Gradle 制品库",
            shortBadge: "MVN",
            category: .devtools,
            roles: "Java / Kotlin / Android",
            tier: .envToken,
            cliBinary: "mvn / gradle",
            officialPath: "~/.m2/settings.xml 或 ~/.gradle/gradle.properties",
            formatSummary: "支持 MAVEN_PASSWORD / GRADLE_PUBLISH_SECRET .env。",
            template: "MAVEN_PASSWORD=example-maven-repo-secret",
            defaultLabel: "maven.env",
            envKeys: ["MAVEN_PASSWORD", "MAVEN_TOKEN", "GRADLE_PUBLISH_SECRET"],
            primaryEnvVar: "MAVEN_PASSWORD",
            cliBinaries: ["mvn"]
        ),
        CredentialCatalogEntry(
            id: "vercel",
            title: "Vercel",
            shortBadge: "VCL",
            category: .devtools,
            roles: "前端 / 全栈工程师",
            tier: .httpPreset,
            cliBinary: "curl / vercel",
            officialPath: "~/Library/Application Support/com.vercel.cli/auth.json",
            formatSummary: "支持 VERCEL_TOKEN .env 或 auth.json（token 字段）。",
            template: "VERCEL_TOKEN=example-vercel-access-token",
            defaultLabel: "vercel.env",
            envKeys: ["VERCEL_TOKEN"],
            allowedHosts: ["api.vercel.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "VERCEL_TOKEN",
            cliBinaries: ["vercel"]
        ),
        CredentialCatalogEntry(
            id: "flyio",
            title: "Fly.io / Railway / Netlify",
            shortBadge: "FLY",
            category: .devtools,
            roles: "全栈 / 独立开发者",
            tier: .httpPreset,
            cliBinary: "curl / flyctl",
            officialPath: "~/.fly/config.yml",
            formatSummary: "支持 FLY_API_TOKEN / RAILWAY_TOKEN / NETLIFY_AUTH_TOKEN .env。",
            template: "FLY_API_TOKEN=FlyV1-example-token-1234567890",
            defaultLabel: "fly.env",
            envKeys: ["FLY_API_TOKEN", "RAILWAY_TOKEN", "NETLIFY_AUTH_TOKEN"],
            allowedHosts: ["api.fly.io", "api.machines.dev", "backboard.railway.app", "api.netlify.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "FLY_API_TOKEN",
            cliBinaries: ["flyctl"]
        ),
        CredentialCatalogEntry(
            id: "appstore",
            title: "App Store / Google Play",
            shortBadge: "APP",
            category: .devtools,
            roles: "iOS / Android / 移动端发布",
            tier: .envToken,
            cliBinary: "xcrun notarytool / curl",
            officialPath: "~/private_keys/AuthKey_*.p8 或 Play JSON",
            formatSummary: "支持 APP_STORE_CONNECT_API_KEY .env 或 PEM .p8 私钥。",
            template: "APP_STORE_CONNECT_API_KEY=example-asc-api-key-value",
            defaultLabel: "appstore.env",
            envKeys: ["APP_STORE_CONNECT_API_KEY", "ASC_KEY_CONTENT"],
            allowedHosts: ["api.appstoreconnect.apple.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "APP_STORE_CONNECT_API_KEY"
        ),

        // MARK: - 3. 数据库与中间件 (10)
        CredentialCatalogEntry(
            id: "postgres",
            title: "PostgreSQL",
            shortBadge: "PG",
            category: .database,
            roles: "后端 / DBA / 数据开发",
            tier: .nativeCLI,
            cliBinary: "psql / pg_dump",
            officialPath: "~/.pgpass",
            formatSummary: "支持 postgresql:// URI、~/.pgpass 或 .env（PGHOST / PGUSER / PGPASSWORD / PGDATABASE）。",
            template: "postgresql://postgres:your-password@db.example.com:5432/app",
            defaultLabel: "postgres.env"
        ),
        CredentialCatalogEntry(
            id: "mysql",
            title: "MySQL / MariaDB / TiDB",
            shortBadge: "SQL",
            category: .database,
            roles: "后端 / DBA / 运维",
            tier: .nativeCLI,
            cliBinary: "mysql / mysqldump",
            officialPath: "~/.my.cnf",
            formatSummary: "支持 mysql:// URI、~/.my.cnf（[client]）或 .env（MYSQL_HOST / MYSQL_USER / MYSQL_PWD）。",
            template: "mysql://root:your-password@db.example.com:3306/app",
            defaultLabel: "mysql.env"
        ),
        CredentialCatalogEntry(
            id: "redis",
            title: "Redis / Valkey",
            shortBadge: "RDS",
            category: .database,
            roles: "后端 / 运维 / AI 缓存",
            tier: .nativeCLI,
            cliBinary: "redis-cli",
            officialPath: "无固定本地文件（常用 URI / .env）",
            formatSummary: "支持 redis:// 或 rediss:// URI，以及 .env（REDIS_HOST / REDIS_PORT / REDIS_PASSWORD）。",
            template: "redis://:your-password@redis.example.com:6379/0",
            defaultLabel: "redis.env"
        ),
        CredentialCatalogEntry(
            id: "mongodb",
            title: "MongoDB",
            shortBadge: "MGO",
            category: .database,
            roles: "后端 / 全栈 / 数据",
            tier: .nativeCLI,
            cliBinary: "mongosh",
            officialPath: "无固定本地文件（常用 URI / .env）",
            formatSummary: "支持标准 mongodb:// 或 mongodb+srv:// URI，以及 .env（MONGODB_URI）。",
            template: "mongodb://admin:your-password@mongo.example.com:27017/app?authSource=admin",
            defaultLabel: "mongodb.env"
        ),
        CredentialCatalogEntry(
            id: "clickhouse",
            title: "ClickHouse",
            shortBadge: "CK",
            category: .database,
            roles: "数据工程 / SRE / 可观测性",
            tier: .envToken,
            cliBinary: "clickhouse-client / curl",
            officialPath: "~/.clickhouse-client/config.xml",
            formatSummary: "支持 CLICKHOUSE_PASSWORD .env。",
            template: "CLICKHOUSE_PASSWORD=example-clickhouse-password",
            defaultLabel: "clickhouse.env",
            envKeys: ["CLICKHOUSE_PASSWORD", "CH_PASSWORD"],
            primaryEnvVar: "CLICKHOUSE_PASSWORD",
            cliBinaries: ["clickhouse-client"]
        ),
        CredentialCatalogEntry(
            id: "elasticsearch",
            title: "Elasticsearch / OpenSearch",
            shortBadge: "ES",
            category: .database,
            roles: "后端 / SRE / 搜索",
            tier: .httpPreset,
            cliBinary: "curl",
            officialPath: "无固定本地文件（API Key / .env）",
            formatSummary: "支持 ELASTIC_API_KEY / OPENSEARCH_API_KEY .env。",
            template: "ELASTIC_API_KEY=example-elastic-base64-api-key",
            defaultLabel: "elastic.env",
            envKeys: ["ELASTIC_API_KEY", "ES_API_KEY", "OPENSEARCH_API_KEY"],
            headerTemplate: "Authorization: ApiKey {{secret}}",
            primaryEnvVar: "ELASTIC_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "supabase",
            title: "Supabase",
            shortBadge: "SUP",
            category: .database,
            roles: "全栈 / 独立开发者 / 前端",
            tier: .httpPreset,
            cliBinary: "curl / supabase",
            officialPath: "无固定本地文件（Access Token / .env）",
            formatSummary: "支持 SUPABASE_ACCESS_TOKEN（sbp_...）或 SUPABASE_SERVICE_ROLE_KEY .env。",
            template: "SUPABASE_ACCESS_TOKEN=sbp_example_access_token_1234567890",
            defaultLabel: "supabase.env",
            envKeys: ["SUPABASE_ACCESS_TOKEN", "SUPABASE_SERVICE_ROLE_KEY"],
            tokenPrefixes: ["sbp_"],
            allowedHosts: ["api.supabase.com", "*.supabase.co"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "SUPABASE_ACCESS_TOKEN",
            cliBinaries: ["supabase"]
        ),
        CredentialCatalogEntry(
            id: "snowflake",
            title: "Snowflake",
            shortBadge: "SNW",
            category: .database,
            roles: "数据开发 / BI / 分析师",
            tier: .envToken,
            cliBinary: "snowsql",
            officialPath: "~/.snowsql/config",
            formatSummary: "支持 SNOWSQL_PWD / SNOWFLAKE_PASSWORD .env。",
            template: "SNOWSQL_PWD=example-snowflake-password",
            defaultLabel: "snowflake.env",
            envKeys: ["SNOWSQL_PWD", "SNOWFLAKE_PASSWORD", "SNOWFLAKE_PAT"],
            allowedHosts: ["*.snowflakecomputing.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "SNOWSQL_PWD",
            cliBinaries: ["snowsql"]
        ),
        CredentialCatalogEntry(
            id: "kafka",
            title: "Kafka / Redpanda",
            shortBadge: "KFK",
            category: .database,
            roles: "后端 / 实时数仓",
            tier: .envToken,
            cliBinary: "kcat / rpk",
            officialPath: "~/.config/kcat.conf",
            formatSummary: "支持 KAFKA_SASL_PASSWORD / REDPANDA_API_TOKEN .env。",
            template: "KAFKA_SASL_PASSWORD=example-kafka-sasl-password",
            defaultLabel: "kafka.env",
            envKeys: ["KAFKA_SASL_PASSWORD", "REDPANDA_API_TOKEN"],
            primaryEnvVar: "KAFKA_SASL_PASSWORD"
        ),
        CredentialCatalogEntry(
            id: "rabbitmq",
            title: "RabbitMQ / NATS",
            shortBadge: "MQ",
            category: .database,
            roles: "后端 / 分布式系统",
            tier: .envToken,
            cliBinary: "curl / rabbitmqadmin",
            officialPath: "无固定本地文件（AMQP URI / .env）",
            formatSummary: "支持 RABBITMQ_PASSWORD / RABBITMQ_API_TOKEN .env。",
            template: "RABBITMQ_API_TOKEN=example-rabbitmq-admin-token",
            defaultLabel: "rabbitmq.env",
            envKeys: ["RABBITMQ_API_TOKEN", "RABBITMQ_PASSWORD", "NATS_CREDS"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "RABBITMQ_API_TOKEN"
        ),

        // MARK: - 4. AI 模型与算法平台 (10)
        CredentialCatalogEntry(
            id: "openai",
            title: "OpenAI",
            shortBadge: "OAI",
            category: .ai,
            roles: "AI 工程师 / 全栈 / 算法",
            tier: .httpPreset,
            cliBinary: "curl (api.openai.com)",
            officialPath: "无固定本地文件（常用 OPENAI_API_KEY）",
            formatSummary: "支持 OPENAI_API_KEY .env 或 sk-（含 sk-proj-）前缀 Key 直接粘贴。",
            template: "OPENAI_API_KEY=sk-proj-exampleOpenAIKey1234567890",
            defaultLabel: "openai.env",
            envKeys: ["OPENAI_API_KEY"],
            tokenPrefixes: ["sk-"],
            allowedHosts: ["api.openai.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "OPENAI_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "anthropic",
            title: "Anthropic (Claude)",
            shortBadge: "ANT",
            category: .ai,
            roles: "AI 工程师 / 全栈 / Agent",
            tier: .httpPreset,
            cliBinary: "curl (api.anthropic.com)",
            officialPath: "无固定本地文件（常用 ANTHROPIC_API_KEY）",
            formatSummary: "支持 ANTHROPIC_API_KEY .env 或 sk-ant- 前缀 Key（自动注入 x-api-key 头）。",
            template: "ANTHROPIC_API_KEY=sk-ant-api03-exampleKey1234567890",
            defaultLabel: "anthropic.env",
            envKeys: ["ANTHROPIC_API_KEY"],
            tokenPrefixes: ["sk-ant-"],
            allowedHosts: ["api.anthropic.com"],
            headerTemplate: "x-api-key: {{secret}}",
            primaryEnvVar: "ANTHROPIC_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "gemini",
            title: "Google Gemini",
            shortBadge: "GEM",
            category: .ai,
            roles: "AI 工程师 / 多模态开发",
            tier: .httpPreset,
            cliBinary: "curl (generativelanguage.googleapis.com)",
            officialPath: "无固定本地文件（常用 GEMINI_API_KEY）",
            formatSummary: "支持 GEMINI_API_KEY / GOOGLE_GEMINI_API_KEY .env（自动注入 x-goog-api-key 头）。",
            template: "GEMINI_API_KEY=AIzaSyExampleGeminiKeyValue123456",
            defaultLabel: "gemini.env",
            envKeys: ["GEMINI_API_KEY", "GOOGLE_GEMINI_API_KEY"],
            tokenPrefixes: ["AIzaSy"],
            allowedHosts: ["generativelanguage.googleapis.com"],
            headerTemplate: "x-goog-api-key: {{secret}}",
            primaryEnvVar: "GEMINI_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "huggingface",
            title: "Hugging Face",
            shortBadge: "HF",
            category: .ai,
            roles: "算法 / 模型训练 / ML",
            tier: .httpPreset,
            cliBinary: "curl / hf / huggingface-cli",
            officialPath: "~/.cache/huggingface/token",
            formatSummary: "支持 HF_TOKEN / HUGGINGFACE_HUB_TOKEN .env 或 hf_ 前缀 Token。",
            template: "HF_TOKEN=hf_exampleHuggingFaceToken1234567890",
            defaultLabel: "hf-token.env",
            envKeys: ["HF_TOKEN", "HUGGING_FACE_HUB_TOKEN", "HUGGINGFACE_HUB_TOKEN"],
            tokenPrefixes: ["hf_"],
            allowedHosts: ["huggingface.co", "*.huggingface.co"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "HF_TOKEN",
            cliBinaries: ["hf", "huggingface-cli"]
        ),
        CredentialCatalogEntry(
            id: "openrouter",
            title: "OpenRouter",
            shortBadge: "OR",
            category: .ai,
            roles: "AI 应用开发 / 多模型路由",
            tier: .httpPreset,
            cliBinary: "curl (openrouter.ai)",
            officialPath: "无固定本地文件（常用 OPENROUTER_API_KEY）",
            formatSummary: "支持 OPENROUTER_API_KEY .env 或 sk-or- 前缀 Key。",
            template: "OPENROUTER_API_KEY=sk-or-v1-exampleKey1234567890",
            defaultLabel: "openrouter.env",
            envKeys: ["OPENROUTER_API_KEY"],
            tokenPrefixes: ["sk-or-"],
            allowedHosts: ["openrouter.ai"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "OPENROUTER_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "deepseek",
            title: "DeepSeek",
            shortBadge: "DS",
            category: .ai,
            roles: "AI 应用 / 后端",
            tier: .httpPreset,
            cliBinary: "curl (api.deepseek.com)",
            officialPath: "无固定本地文件（常用 DEEPSEEK_API_KEY）",
            formatSummary: "支持 DEEPSEEK_API_KEY .env。",
            template: "DEEPSEEK_API_KEY=sk-exampleDeepSeekKeyValue",
            defaultLabel: "deepseek.env",
            envKeys: ["DEEPSEEK_API_KEY"],
            allowedHosts: ["api.deepseek.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "DEEPSEEK_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "dashscope",
            title: "阿里云百炼 (DashScope)",
            shortBadge: "QW",
            category: .ai,
            roles: "AI 应用 / 国内企业接入",
            tier: .httpPreset,
            cliBinary: "curl (dashscope.aliyuncs.com)",
            officialPath: "无固定本地文件（常用 DASHSCOPE_API_KEY）",
            formatSummary: "支持 DASHSCOPE_API_KEY .env。",
            template: "DASHSCOPE_API_KEY=sk-exampleDashScopeKeyValue",
            defaultLabel: "dashscope.env",
            envKeys: ["DASHSCOPE_API_KEY"],
            allowedHosts: ["dashscope.aliyuncs.com", "dashscope-intl.aliyuncs.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "DASHSCOPE_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "volcengine-ark",
            title: "火山引擎 Ark (豆包)",
            shortBadge: "ARK",
            category: .ai,
            roles: "AI 应用 / 国内企业接入",
            tier: .httpPreset,
            cliBinary: "curl (ark.cn-beijing.volces.com)",
            officialPath: "无固定本地文件（常用 ARK_API_KEY）",
            formatSummary: "支持 ARK_API_KEY .env。",
            template: "ARK_API_KEY=example-volcengine-ark-api-key",
            defaultLabel: "ark.env",
            envKeys: ["ARK_API_KEY"],
            allowedHosts: ["ark.cn-beijing.volces.com", "*.volces.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "ARK_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "wandb",
            title: "Weights & Biases (W&B)",
            shortBadge: "WB",
            category: .ai,
            roles: "算法训练 / 实验追踪",
            tier: .httpPreset,
            cliBinary: "wandb / curl",
            officialPath: "~/.netrc (api.wandb.ai)",
            formatSummary: "支持 WANDB_API_KEY .env。",
            template: "WANDB_API_KEY=example-wandb-40hex-api-key-value",
            defaultLabel: "wandb.env",
            envKeys: ["WANDB_API_KEY"],
            allowedHosts: ["api.wandb.ai"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "WANDB_API_KEY",
            cliBinaries: ["wandb"]
        ),
        CredentialCatalogEntry(
            id: "langsmith",
            title: "LangSmith / Pinecone",
            shortBadge: "LS",
            category: .ai,
            roles: "AI Agent 评测 / 向量库",
            tier: .httpPreset,
            cliBinary: "curl",
            officialPath: "无固定本地文件（API Key / .env）",
            formatSummary: "支持 LANGSMITH_API_KEY（lsv2_...）/ PINECONE_API_KEY .env。",
            template: "LANGSMITH_API_KEY=lsv2_pt_exampleLangSmithKey123456",
            defaultLabel: "langsmith.env",
            envKeys: ["LANGSMITH_API_KEY", "LANGCHAIN_API_KEY", "PINECONE_API_KEY"],
            tokenPrefixes: ["lsv2_", "pcsk_"],
            allowedHosts: ["api.smith.langchain.com", "api.pinecone.io", "*.pinecone.io"],
            headerTemplate: "x-api-key: {{secret}}",
            primaryEnvVar: "LANGSMITH_API_KEY"
        ),

        // MARK: - 5. 监控、日志与安全 (10)
        CredentialCatalogEntry(
            id: "grafana",
            title: "Grafana",
            shortBadge: "GFN",
            category: .observability,
            roles: "SRE / 运维 / 研发",
            tier: .httpPreset,
            cliBinary: "curl",
            officialPath: "无固定本地文件（Service Account Token）",
            formatSummary: "支持 GRAFANA_API_KEY / GRAFANA_TOKEN .env 或 glsa_ 前缀 Token。",
            template: "GRAFANA_API_KEY=glsa_exampleGrafanaToken1234567890",
            defaultLabel: "grafana.env",
            envKeys: ["GRAFANA_API_KEY", "GRAFANA_TOKEN"],
            tokenPrefixes: ["glsa_"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "GRAFANA_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "datadog",
            title: "Datadog",
            shortBadge: "DD",
            category: .observability,
            roles: "SRE / 运维 / 后端",
            tier: .httpPreset,
            cliBinary: "curl (api.datadoghq.com)",
            officialPath: "无固定本地文件（DD_API_KEY）",
            formatSummary: "支持 DD_API_KEY / DD_APP_KEY .env。",
            template: "DD_API_KEY=example-datadog-api-key-value",
            defaultLabel: "datadog.env",
            envKeys: ["DD_API_KEY", "DATADOG_API_KEY"],
            allowedHosts: ["api.datadoghq.com", "*.datadoghq.com", "*.datadoghq.eu"],
            headerTemplate: "DD-API-KEY: {{secret}}",
            primaryEnvVar: "DD_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "sentry",
            title: "Sentry",
            shortBadge: "SNT",
            category: .observability,
            roles: "全栈 / 前端 / 移动端 / QA",
            tier: .httpPreset,
            cliBinary: "sentry-cli / curl",
            officialPath: "~/.sentryclirc",
            formatSummary: "支持 SENTRY_AUTH_TOKEN .env 或 sntrys_ 前缀 Token。",
            template: "SENTRY_AUTH_TOKEN=sntrys_exampleSentryAuthToken123456",
            defaultLabel: "sentry.env",
            envKeys: ["SENTRY_AUTH_TOKEN"],
            tokenPrefixes: ["sntrys_"],
            allowedHosts: ["sentry.io", "*.sentry.io"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "SENTRY_AUTH_TOKEN",
            cliBinaries: ["sentry-cli"]
        ),
        CredentialCatalogEntry(
            id: "posthog",
            title: "PostHog",
            shortBadge: "PH",
            category: .observability,
            roles: "产品 / 数据分析 / 全栈",
            tier: .httpPreset,
            cliBinary: "curl (*.posthog.com)",
            officialPath: "无固定本地文件（Personal API Key）",
            formatSummary: "支持 POSTHOG_PERSONAL_API_KEY .env 或 phx_ 前缀 Key。",
            template: "POSTHOG_PERSONAL_API_KEY=phx_examplePostHogKey1234567890",
            defaultLabel: "posthog.env",
            envKeys: ["POSTHOG_PERSONAL_API_KEY", "POSTHOG_API_KEY"],
            tokenPrefixes: ["phx_"],
            allowedHosts: ["us.posthog.com", "eu.posthog.com", "app.posthog.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "POSTHOG_PERSONAL_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "prometheus",
            title: "Prometheus / Alertmanager",
            shortBadge: "PRM",
            category: .observability,
            roles: "SRE / 运维",
            tier: .httpPreset,
            cliBinary: "curl / promtool",
            officialPath: "无固定本地文件（Bearer Token / .env）",
            formatSummary: "支持 PROMETHEUS_BEARER_TOKEN / ALERTMANAGER_TOKEN .env。",
            template: "PROMETHEUS_BEARER_TOKEN=example-prometheus-bearer-token",
            defaultLabel: "prometheus.env",
            envKeys: ["PROMETHEUS_BEARER_TOKEN", "ALERTMANAGER_TOKEN"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "PROMETHEUS_BEARER_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "pagerduty",
            title: "PagerDuty",
            shortBadge: "PD",
            category: .observability,
            roles: "SRE / On-Call 运维",
            tier: .httpPreset,
            cliBinary: "curl (api.pagerduty.com)",
            officialPath: "无固定本地文件（API Key）",
            formatSummary: "支持 PAGERDUTY_API_KEY .env。",
            template: "PAGERDUTY_API_KEY=example-pagerduty-api-key",
            defaultLabel: "pagerduty.env",
            envKeys: ["PAGERDUTY_API_KEY"],
            allowedHosts: ["api.pagerduty.com"],
            headerTemplate: "Authorization: Token token={{secret}}",
            primaryEnvVar: "PAGERDUTY_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "newrelic",
            title: "New Relic",
            shortBadge: "NR",
            category: .observability,
            roles: "SRE / 性能排查",
            tier: .httpPreset,
            cliBinary: "curl (api.newrelic.com)",
            officialPath: "无固定本地文件（User API Key）",
            formatSummary: "支持 NEW_RELIC_API_KEY .env 或 NRAK- 前缀 Key。",
            template: "NEW_RELIC_API_KEY=NRAK-EXAMPLEKEYVALUE123456",
            defaultLabel: "newrelic.env",
            envKeys: ["NEW_RELIC_API_KEY"],
            tokenPrefixes: ["NRAK-"],
            allowedHosts: ["api.newrelic.com", "api.eu.newrelic.com"],
            headerTemplate: "Api-Key: {{secret}}",
            primaryEnvVar: "NEW_RELIC_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "snyk",
            title: "Snyk / SonarQube",
            shortBadge: "SNK",
            category: .observability,
            roles: "安全工程师 / DevSecOps",
            tier: .httpPreset,
            cliBinary: "snyk / curl",
            officialPath: "~/.config/configstore/snyk.json",
            formatSummary: "支持 SNYK_TOKEN / SONAR_TOKEN .env。",
            template: "SNYK_TOKEN=example-snyk-api-token-value",
            defaultLabel: "snyk.env",
            envKeys: ["SNYK_TOKEN", "SONAR_TOKEN"],
            allowedHosts: ["api.snyk.io", "sonarcloud.io"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "SNYK_TOKEN",
            cliBinaries: ["snyk"]
        ),
        CredentialCatalogEntry(
            id: "vault",
            title: "HashiCorp Vault",
            shortBadge: "VLT",
            category: .observability,
            roles: "安全 / SRE / 平台工程",
            tier: .httpPreset,
            cliBinary: "vault / curl",
            officialPath: "~/.vault-token",
            formatSummary: "支持 VAULT_TOKEN .env 或 hvs. 前缀 Token。",
            template: "VAULT_TOKEN=hvs.exampleVaultToken1234567890",
            defaultLabel: "vault.env",
            envKeys: ["VAULT_TOKEN"],
            tokenPrefixes: ["hvs."],
            headerTemplate: "X-Vault-Token: {{secret}}",
            primaryEnvVar: "VAULT_TOKEN",
            cliBinaries: ["vault"]
        ),
        CredentialCatalogEntry(
            id: "onepassword",
            title: "1Password Service Account",
            shortBadge: "1P",
            category: .observability,
            roles: "安全 / DevOps",
            tier: .envToken,
            cliBinary: "op",
            officialPath: "无固定本地文件（OP_SERVICE_ACCOUNT_TOKEN）",
            formatSummary: "支持 OP_SERVICE_ACCOUNT_TOKEN .env 或 ops_ 前缀 Token。",
            template: "OP_SERVICE_ACCOUNT_TOKEN=ops_exampleOnePasswordToken123456",
            defaultLabel: "1password.env",
            envKeys: ["OP_SERVICE_ACCOUNT_TOKEN"],
            tokenPrefixes: ["ops_"],
            primaryEnvVar: "OP_SERVICE_ACCOUNT_TOKEN",
            cliBinaries: ["op"]
        ),

        // MARK: - 6. 办公协同与业务 SaaS (10)
        CredentialCatalogEntry(
            id: "feishu",
            title: "飞书 / Lark",
            shortBadge: "FS",
            category: .saas,
            roles: "全员 / 运营 / 运维自动化",
            tier: .nativeCLI,
            cliBinary: "curl (open.feishu.cn)",
            officialPath: "无固定本地文件（JSON / 环境变量）",
            formatSummary: "支持 JSON（app_id + app_secret）或 .env（FEISHU_APP_ID / FEISHU_APP_SECRET），自动换票。",
            template: "{\n  \"app_id\": \"cli_a1234567890abcd\",\n  \"app_secret\": \"ExampleFeishuAppSecret123456\"\n}",
            defaultLabel: "feishu.json"
        ),
        CredentialCatalogEntry(
            id: "slack",
            title: "Slack",
            shortBadge: "SLK",
            category: .saas,
            roles: "研发 / 运营 / 告警自动化",
            tier: .httpPreset,
            cliBinary: "curl (slack.com)",
            officialPath: "无固定本地文件（Bot / User Token）",
            formatSummary: "支持 SLACK_BOT_TOKEN .env 或 xoxb- / xoxp- 前缀 Token。",
            template: "SLACK_BOT_TOKEN=xoxb-example-slack-bot-token",
            defaultLabel: "slack.env",
            envKeys: ["SLACK_BOT_TOKEN", "SLACK_TOKEN"],
            tokenPrefixes: ["xoxb-", "xoxp-"],
            allowedHosts: ["slack.com", "api.slack.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "SLACK_BOT_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "dingtalk",
            title: "钉钉 / 企业微信",
            shortBadge: "DT",
            category: .saas,
            roles: "国内研发 / 运营 / 运维",
            tier: .httpPreset,
            cliBinary: "curl (api.dingtalk.com)",
            officialPath: "无固定本地文件（Token / .env）",
            formatSummary: "支持 DINGTALK_ACCESS_TOKEN / WECOM_ACCESS_TOKEN .env。",
            template: "DINGTALK_ACCESS_TOKEN=example-dingtalk-access-token",
            defaultLabel: "dingtalk.env",
            envKeys: ["DINGTALK_ACCESS_TOKEN", "WECOM_ACCESS_TOKEN"],
            allowedHosts: ["api.dingtalk.com", "oapi.dingtalk.com", "qyapi.weixin.qq.com"],
            headerTemplate: "x-acs-dingtalk-access-token: {{secret}}",
            primaryEnvVar: "DINGTALK_ACCESS_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "notion",
            title: "Notion",
            shortBadge: "NTN",
            category: .saas,
            roles: "产品 / 运营 / 研发",
            tier: .httpPreset,
            cliBinary: "curl (api.notion.com)",
            officialPath: "无固定本地文件（Integration Token）",
            formatSummary: "支持 NOTION_TOKEN / NOTION_API_KEY .env 或 ntn_ / secret_ 前缀 Token。",
            template: "NOTION_TOKEN=ntn_exampleNotionToken1234567890",
            defaultLabel: "notion.env",
            envKeys: ["NOTION_TOKEN", "NOTION_API_KEY"],
            tokenPrefixes: ["ntn_"],
            allowedHosts: ["api.notion.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "NOTION_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "linear",
            title: "Linear",
            shortBadge: "LIN",
            category: .saas,
            roles: "研发 / 产品 / PM",
            tier: .httpPreset,
            cliBinary: "curl (api.linear.app)",
            officialPath: "无固定本地文件（API Key）",
            formatSummary: "支持 LINEAR_API_KEY .env 或 lin_api_ 前缀 Key。",
            template: "LINEAR_API_KEY=lin_api_exampleLinearKey123456",
            defaultLabel: "linear.env",
            envKeys: ["LINEAR_API_KEY"],
            tokenPrefixes: ["lin_api_"],
            allowedHosts: ["api.linear.app"],
            headerTemplate: "Authorization: {{secret}}",
            primaryEnvVar: "LINEAR_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "atlassian",
            title: "Jira / Confluence",
            shortBadge: "JRA",
            category: .saas,
            roles: "产品 / 测试 / 研发",
            tier: .httpPreset,
            cliBinary: "curl (*.atlassian.net)",
            officialPath: "无固定本地文件（API Token）",
            formatSummary: "支持 ATLASSIAN_API_TOKEN / JIRA_API_TOKEN .env。",
            template: "ATLASSIAN_API_TOKEN=ATATT3xExampleAtlassianToken123456",
            defaultLabel: "atlassian.env",
            envKeys: ["ATLASSIAN_API_TOKEN", "JIRA_API_TOKEN", "CONFLUENCE_API_TOKEN"],
            tokenPrefixes: ["ATATT3x"],
            allowedHosts: ["api.atlassian.com", "*.atlassian.net"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "ATLASSIAN_API_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "figma",
            title: "Figma",
            shortBadge: "FIG",
            category: .saas,
            roles: "设计 / 前端工程师",
            tier: .httpPreset,
            cliBinary: "curl (api.figma.com)",
            officialPath: "无固定本地文件（Personal Access Token）",
            formatSummary: "支持 FIGMA_TOKEN .env 或 figd_ 前缀 Token（自动注入 X-Figma-Token 头）。",
            template: "FIGMA_TOKEN=figd_exampleFigmaToken1234567890",
            defaultLabel: "figma.env",
            envKeys: ["FIGMA_TOKEN", "FIGMA_ACCESS_TOKEN"],
            tokenPrefixes: ["figd_"],
            allowedHosts: ["api.figma.com"],
            headerTemplate: "X-Figma-Token: {{secret}}",
            primaryEnvVar: "FIGMA_TOKEN"
        ),
        CredentialCatalogEntry(
            id: "stripe",
            title: "Stripe",
            shortBadge: "STR",
            category: .saas,
            roles: "后端 / 支付 / 财务对账",
            tier: .httpPreset,
            cliBinary: "curl (api.stripe.com)",
            officialPath: "无固定本地文件（Secret / Restricted Key）",
            formatSummary: "支持 STRIPE_API_KEY .env 或 sk_live_ / sk_test_ / rk_live_ 前缀 Key。",
            template: "STRIPE_API_KEY=rk_test_exampleStripeRestrictedKey123456",
            defaultLabel: "stripe.env",
            envKeys: ["STRIPE_API_KEY", "STRIPE_SECRET_KEY"],
            tokenPrefixes: ["sk_live_", "sk_test_", "rk_live_", "rk_test_"],
            allowedHosts: ["api.stripe.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "STRIPE_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "resend",
            title: "Resend / SendGrid",
            shortBadge: "EML",
            category: .saas,
            roles: "后端 / 增长运营",
            tier: .httpPreset,
            cliBinary: "curl (api.resend.com)",
            officialPath: "无固定本地文件（API Key）",
            formatSummary: "支持 RESEND_API_KEY（re_...）/ SENDGRID_API_KEY（SG....） .env。",
            template: "RESEND_API_KEY=re_exampleResendApiKey1234567890",
            defaultLabel: "resend.env",
            envKeys: ["RESEND_API_KEY", "SENDGRID_API_KEY"],
            tokenPrefixes: ["re_", "SG."],
            allowedHosts: ["api.resend.com", "api.sendgrid.com"],
            headerTemplate: "Authorization: Bearer {{secret}}",
            primaryEnvVar: "RESEND_API_KEY"
        ),
        CredentialCatalogEntry(
            id: "telegram",
            title: "Telegram / Discord Bot",
            shortBadge: "BOT",
            category: .saas,
            roles: "运营 / 社区 / 告警机器人",
            tier: .httpPreset,
            cliBinary: "curl (discord.com / telegram.org)",
            officialPath: "无固定本地文件（Bot Token）",
            formatSummary: "支持 TELEGRAM_BOT_TOKEN / DISCORD_BOT_TOKEN .env。",
            template: "TELEGRAM_BOT_TOKEN=123456789:AAExampleTelegramBotToken123456",
            defaultLabel: "bot.env",
            envKeys: ["TELEGRAM_BOT_TOKEN", "DISCORD_BOT_TOKEN"],
            allowedHosts: ["api.telegram.org", "discord.com"],
            headerTemplate: "Authorization: Bot {{secret}}",
            primaryEnvVar: "TELEGRAM_BOT_TOKEN"
        ),
    ]
}

// MARK: - Declarative Preset Token / HTTP API Provider

public struct PresetTokenProvider: CredentialProvider {
    public let entry: CredentialCatalogEntry
    public var kind: String { entry.id }
    public var detectorLabel: String { "preset-\(entry.id)" }
    public let supportedBinaries: [String]
    public let exampleCommand: @Sendable (String) -> String

    public init(entry: CredentialCatalogEntry) {
        self.entry = entry
        var bins: [String] = entry.headerTemplate != nil ? ["curl"] : []
        for b in entry.cliBinaries where !bins.contains(b) {
            bins.append(b)
        }
        self.supportedBinaries = bins
        let kindId = entry.id
        let preferredBin = bins.first ?? "env"
        let firstHost = entry.allowedHosts.first(where: { !$0.hasPrefix("*.") }) ?? entry.allowedHosts.first
        if preferredBin == "curl", let firstHost {
            self.exampleCommand = { name in "ferret9 run \(name) -- curl -sS https://\(firstHost)/" }
        } else {
            self.exampleCommand = { name in "ferret9 run \(name) -- \(preferredBin) ..." }
        }
        _ = kindId
    }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        let values = TextParser.assignments(data)
        for key in entry.envKeys {
            if let v = TextParser.lookupCaseInsensitive(values, key), v.count >= 8 {
                return [makePrepared(secret: v, baseName: baseName, confidence: .high)]
            }
        }
        if let obj = TextParser.jsonObject(data) {
            var jsonKeys = entry.envKeys.map { $0.lowercased() } + entry.envKeys
            if baseName.lowercased().contains(entry.id) {
                jsonKeys += ["token", "api_key", "apiKey", "secret"]
            }
            if let v = TextParser.field(obj, jsonKeys), v.count >= 8 {
                return [makePrepared(secret: v, baseName: baseName, confidence: .medium)]
            }
        }
        for prefix in entry.tokenPrefixes {
            let escaped = NSRegularExpression.escapedPattern(for: prefix)
            let pattern = #"(?:^|[\s"'`=])("# + escaped + #"[A-Za-z0-9._-]{8,})"#
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) where m.numberOfRanges > 1 {
                guard let r = Range(m.range(at: 1), in: text) else { continue }
                let tok = String(text[r])
                if entry.id == "openai" && (tok.hasPrefix("sk-ant-") || tok.hasPrefix("sk-or-") || tok.hasPrefix("sk_live_") || tok.hasPrefix("sk_test_")) {
                    continue
                }
                if prefix == "re_" && tok.count < 24 {
                    continue
                }
                return [makePrepared(secret: tok, baseName: baseName, confidence: .medium)]
            }
        }
        return []
    }

    private func makePrepared(secret: String, baseName: String, confidence: ImportConfidence) -> PreparedCredential {
        let cleanBase = baseName.isEmpty ? entry.id : baseName
        let name = cleanBase.lowercased() == entry.id ? entry.id : "\(cleanBase)-\(entry.id)"
        return PreparedCredential(
            name: name,
            kind: entry.id,
            detail: entry.title,
            fingerprint: Fingerprint.make("\(entry.id):\(secret)"),
            fields: ["format": entry.id, "token": secret],
            secrets: [secret],
            confidence: confidence
        )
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
        if !entry.allowedHosts.isEmpty {
            let ok = entry.allowedHosts.contains { allowed in
                host == allowed || (allowed.hasPrefix("*.") && host.hasSuffix(String(allowed.dropFirst())))
            }
            if !ok {
                return "\(entry.title) 仅允许访问 \(entry.allowedHosts.joined(separator: ", "))，已拒绝 \(host)"
            }
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        guard let bin = command.first else { return true }
        let rest = Array(command.dropFirst())
        if bin == "curl" {
            return ProviderHelpers.isCurlWrite(rest)
        }
        let lower = rest.map { $0.lowercased() }
        let safeWords: Set<String> = ["-h", "--help", "-v", "--version", "version", "whoami", "status", "list", "ls", "get", "view", "info"]
        return !lower.contains(where: { safeWords.contains($0) })
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let secret = item.fields["token"] ?? item.fields["api_key"], !secret.isEmpty else {
            return nil
        }
        let rest = Array(command.dropFirst())
        if bin == "curl", let headerTemplate = entry.headerTemplate {
            let rendered = headerTemplate.replacingOccurrences(of: "{{secret}}", with: secret)
            guard let quoted = ProviderHelpers.curlQuoted(rendered) else { return nil }
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary("curl"),
                needsTempFile: true,
                arguments: { path in ["--config", path] + rest },
                env: { _ in [:] },
                tempFileBody: "header = \"\(quoted)\"\n",
                extraSecrets: [secret]
            )
        }
        if let envVar = entry.primaryEnvVar, !envVar.isEmpty, entry.cliBinaries.contains(bin) {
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

    public func probe(item: StoredCredential) -> String {
        "已保存 \(entry.title) 凭据（本地字段完整，不连线上接口）"
    }
}
