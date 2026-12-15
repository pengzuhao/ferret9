# Credential Formats & Built-in Catalog (60 Services)

Ferret9 v2.0 uses a **two-layer extensible provider architecture** covering **60 common services (6 categories × Top 10)** out of the box, plus user-defined YAML overrides for internal APIs and enterprise gateways.

---

## How to Import Credentials (3 Ways)

1. **Transparent Onboarding Wizard (First Launch)**: Click **Scan** to read 18 official CLI paths in strictly read-only mode, review the checklist, uncheck anything you don't want, edit names/Touch ID policies, and import an AES-256-GCM encrypted copy. Original files are never modified.
2. **Catalog & Formats (60) → Import**: Open the top-level **Catalog & Formats** tab in `Ferret9.app`, search or pick any service, inspect its official path & format template, copy `.env`/JSON/YAML samples, or click **Import →** to pre-select that credential type in the guided form.
3. **Drag-and-Drop / Paste Any File**: Drop any custom config file, `.env`, JSON, YAML, INI, URI, or PEM private key into **Import** regardless of filename or directory. File extensions are not restricted.

---

## Resolution Precedence

When `ProviderRegistry` resolves a `kind` at import or execution time, it follows this order:

1. **15 Native CLI Brokers** (`BuiltinProviders.swift` + `NativeCLIProviders.swift`) — Full multi-profile parsing, specialized injection (`0600` temp files, `0700` `DOCKER_CONFIG`, minting Feishu tenant tokens, etc.), read/write detection, and flag validation.
2. **User Custom YAML** (`~/.config/ferret9/providers/*.yaml`) — Lets you add new `curl` / env-token services or override a built-in preset's `allowed_hosts` / `header_template`.
3. **45 Built-in Declarative Presets** (`CredentialCatalog.swift` → `PresetTokenProvider`) — 33 HTTP API presets (`curl` with host allowlist + auth header config) and 12 Env/Token vault presets (`env` injection + secret redaction).

---

## Part 1: 15 Native CLI Brokers

| `kind` | Supported CLIs | Official Local Path | Accepted Import Formats | Runtime Injection Mechanism |
|---|---|---|---|---|
| `kubeconfig` | `kubectl`, `helm` | `~/.kube/config` | Standard multi-context Kubeconfig YAML (auto-splits contexts) | Ephemeral `0600` file via `KUBECONFIG=<tmp>` (or `--kubeconfig` when flags allow); blocks `--raw` |
| `aliyun` | `aliyun` | `~/.aliyun/config.json` | Official `config.json` (`profiles[]`), flat AK JSON, `.env` (`ALIBABA_CLOUD_ACCESS_KEY_ID/SECRET`) | Ephemeral `0600` `config.json` via `--config-path <tmp>` |
| `aws` | `aws` | `~/.aws/credentials` | Official INI (`[profile]`), `.env` (`AWS_ACCESS_KEY_ID/SECRET`) | Ephemeral `0600` credentials via `AWS_SHARED_CREDENTIALS_FILE=<tmp>` + `AWS_CONFIG_FILE=/dev/null` |
| `tcloud` | `tccli` | `~/.tccli/*.credential` | Official `*.credential` JSON (`SecretId`/`SecretKey`), `.env` (`TENCENTCLOUD_SECRET_ID/KEY`) | Isolated child env `TENCENTCLOUD_SECRET_ID` + `TENCENTCLOUD_SECRET_KEY` |
| `ossutil` | `ossutil` | `~/.ossutilconfig` | Official INI (`accessKeyID`, `accessKeySecret`, `region`, `endpoint`) or `.env` (`OSS_*`) | Ephemeral `0600` config via `ossutil -c <tmp>` |
| `private-key` | `ssh`, `ssh-keygen` | `~/.ssh/id_ed25519` / `id_rsa` | Full PEM private key (`OPENSSH` / `RSA` / `EC` / `ED25519`) | Ephemeral `0600` key via `ssh -i <tmp> -o IdentitiesOnly=yes` or `ssh-keygen -f <tmp>` |
| `github` | `gh` | `~/.config/gh/hosts.yml` | Official `hosts.yml` (`oauth_token`), `.env` (`GH_TOKEN`), `ghp_`/`github_pat_`/`gho_` | Isolated child env `GH_TOKEN` + `GH_PROMPT_DISABLED=1` |
| `gitlab` | `glab`, `curl` | `~/.config/glab-cli/config.yml` | Official `config.yml` (`hosts.*.token`), `.env` (`GITLAB_TOKEN`), `glpat-` | `GITLAB_TOKEN` + `GITLAB_HOST` for `glab`; `PRIVATE-TOKEN` `--config` file for `curl` |
| `docker-registry` | `docker`, `helm`, `crane` | `~/.docker/config.json` | Official `config.json` (`auths`), `.env` (`DOCKER_REGISTRY`/`USERNAME`/`PASSWORD`) | Ephemeral `0700` dir `DOCKER_CONFIG=<dir>` for `docker`/`crane`; `--registry-config` for `helm` |
| `postgres` | `psql`, `pg_dump` | `~/.pgpass` | `postgresql://` URI, `~/.pgpass` (`host:port:db:user:pass`), `.env` (`PG*`) | Isolated child env `PGPASSWORD` (+ `PGHOST`, `PGPORT`, `PGUSER`, `PGDATABASE`); blocks `DROP DATABASE` / `DROP SCHEMA` |
| `mysql` | `mysql`, `mysqldump` | `~/.my.cnf` | `mysql://` URI, `~/.my.cnf` (`[client]`), `.env` (`MYSQL_*` / `MYSQL_PWD`) | Isolated child env `MYSQL_PWD` (+ host/port/user flags); blocks explicit `-p`/`--password` and `DROP DATABASE` |
| `redis` | `redis-cli` | None (`.env` / URI) | `redis://` or `rediss://` URI, `.env` (`REDIS_HOST/PORT/PASSWORD/USER`) | Isolated child env `REDISCLI_AUTH` (+ `-h`/`-p`/`--tls` flags); blocks `-a`/`--pass`/`CONFIG GET` |
| `mongodb` | `mongosh` | None (`.env` / URI) | `mongodb://` or `mongodb+srv://` URI, `.env` (`MONGODB_URI`) | Isolated `FERRET9_MONGO_URI` env + ephemeral `0600` `--file` wrapper; blocks `dropDatabase` |
| `cloudflare` | `curl` | None (`.env` / JSON / token) | `.env` (`CLOUDFLARE_API_TOKEN`), JSON (`api_token`), or typed raw token | Ephemeral `0600` curl `--config` (`Authorization: Bearer`); host locked to `*.cloudflare.com` |
| `feishu` | `curl` | None (`.env` / JSON) | JSON (`app_id` + `app_secret`) or `.env` (`FEISHU_APP_ID/SECRET`) | Broker exchanges `app_id`/`app_secret` for tenant access token on demand; injects `--config` `Authorization: Bearer`; host locked to `open.feishu.cn` / `open.larksuite.com` |

---

## Part 2: Complete 6 Categories × Top 10 Catalog (60 Built-in)

### 1. Cloud & Infrastructure (10)

| `kind` | Service | Tier | CLI / Target | Official Path / Standard Format |
|---|---|---|---|---|
| `aws` | AWS CLI | Native CLI | `aws` | `~/.aws/credentials` |
| `aliyun` | Aliyun CLI | Native CLI | `aliyun` | `~/.aliyun/config.json` |
| `tcloud` | Tencent Cloud CLI | Native CLI | `tccli` | `~/.tccli/*.credential` |
| `gcp` | Google Cloud (GCP) | Env / Token | `gcloud` / `curl` (`*.googleapis.com`) | `~/.config/gcloud/application_default_credentials.json` |
| `azure` | Microsoft Azure | Env / Token | `az` / `curl` (`*.azure.com`) | `~/.azure/azureProfile.json` |
| `kubeconfig` | Kubernetes | Native CLI | `kubectl` / `helm` | `~/.kube/config` |
| `private-key` | SSH Keys | Native CLI | `ssh` / `ssh-keygen` | `~/.ssh/id_ed25519` or `id_rsa` |
| `ossutil` | Aliyun OSS | Native CLI | `ossutil` | `~/.ossutilconfig` |
| `cloudflare` | Cloudflare API | Native CLI | `curl` (`*.cloudflare.com`) | `CLOUDFLARE_API_TOKEN` |
| `terraform` | Terraform Cloud / HCP | HTTP Preset | `terraform` / `curl` (`app.terraform.io`) | `~/.terraform.d/credentials.tfrc.json` |

### 2. Code, CI/CD & Packages (10)

| `kind` | Service | Tier | CLI / Target | Official Path / Standard Format |
|---|---|---|---|---|
| `github` | GitHub CLI | Native CLI | `gh` | `~/.config/gh/hosts.yml` |
| `gitlab` | GitLab CLI | Native CLI | `glab` / `curl` | `~/.config/glab-cli/config.yml` |
| `docker-registry` | Docker / OCI Registry | Native CLI | `docker` / `helm` / `crane` | `~/.docker/config.json` |
| `npm` | npm / pnpm | Env / Token | `npm` / `pnpm` (`NPM_TOKEN`) | `~/.npmrc` |
| `pypi` | PyPI / uv | Env / Token | `uv` / `twine` (`UV_PUBLISH_TOKEN`) | `~/.pypirc` |
| `cargo` | Cargo (crates.io) | Env / Token | `cargo` (`CARGO_REGISTRY_TOKEN`) | `~/.cargo/credentials.toml` |
| `maven` | Maven / Gradle Registry | Env / Token | `mvn` (`MAVEN_PASSWORD`) | `~/.m2/settings.xml` / `~/.gradle/gradle.properties` |
| `vercel` | Vercel | HTTP Preset | `curl` / `vercel` (`api.vercel.com`) | `~/Library/Application Support/com.vercel.cli/auth.json` |
| `flyio` | Fly.io / Railway / Netlify | HTTP Preset | `curl` / `flyctl` | `~/.fly/config.yml` |
| `appstore` | App Store / Google Play | Env / Token | `curl` (`api.appstoreconnect.apple.com`) | `~/private_keys/AuthKey_*.p8` |

### 3. Databases & Messaging (10)

| `kind` | Service | Tier | CLI / Target | Official Path / Standard Format |
|---|---|---|---|---|
| `postgres` | PostgreSQL | Native CLI | `psql` / `pg_dump` | `~/.pgpass` or `postgresql://` URI |
| `mysql` | MySQL / MariaDB / TiDB | Native CLI | `mysql` / `mysqldump` | `~/.my.cnf` or `mysql://` URI |
| `redis` | Redis / Valkey | Native CLI | `redis-cli` | `redis://` / `rediss://` URI or `.env` |
| `mongodb` | MongoDB | Native CLI | `mongosh` | `mongodb://` / `mongodb+srv://` URI or `.env` |
| `clickhouse` | ClickHouse | Env / Token | `clickhouse-client` (`CLICKHOUSE_PASSWORD`) | `~/.clickhouse-client/config.xml` |
| `elasticsearch` | Elasticsearch / OpenSearch | HTTP Preset | `curl` (`Authorization: ApiKey ...`) | `ELASTIC_API_KEY` |
| `supabase` | Supabase | HTTP Preset | `curl` / `supabase` (`*.supabase.co`) | `SUPABASE_ACCESS_TOKEN` (`sbp_...`) |
| `snowflake` | Snowflake | Env / Token | `snowsql` (`SNOWSQL_PWD`) | `~/.snowsql/config` |
| `kafka` | Kafka / Redpanda | Env / Token | `KAFKA_SASL_PASSWORD` | `~/.config/kcat.conf` |
| `rabbitmq` | RabbitMQ / NATS | Env / Token | `RABBITMQ_API_TOKEN` | `.env` / AMQP URI |

### 4. AI Models & ML Platforms (10)

| `kind` | Service | Tier | CLI / Target | Official Env Var / Prefix |
|---|---|---|---|---|
| `openai` | OpenAI | HTTP Preset | `curl` (`api.openai.com`) | `OPENAI_API_KEY` (`sk-...`) |
| `anthropic` | Anthropic (Claude) | HTTP Preset | `curl` (`api.anthropic.com`) | `ANTHROPIC_API_KEY` (`sk-ant-...`, `x-api-key`) |
| `gemini` | Google Gemini | HTTP Preset | `curl` (`generativelanguage.googleapis.com`) | `GEMINI_API_KEY` (`AIzaSy...`, `x-goog-api-key`) |
| `huggingface` | Hugging Face | HTTP Preset | `curl` / `hf` / `huggingface-cli` | `~/.cache/huggingface/token` (`hf_...`) |
| `openrouter` | OpenRouter | HTTP Preset | `curl` (`openrouter.ai`) | `OPENROUTER_API_KEY` (`sk-or-...`) |
| `deepseek` | DeepSeek | HTTP Preset | `curl` (`api.deepseek.com`) | `DEEPSEEK_API_KEY` |
| `dashscope` | Aliyun DashScope | HTTP Preset | `curl` (`dashscope.aliyuncs.com`) | `DASHSCOPE_API_KEY` |
| `volcengine-ark` | Volcengine Ark | HTTP Preset | `curl` (`*.volces.com`) | `ARK_API_KEY` |
| `wandb` | Weights & Biases (W&B) | HTTP Preset | `wandb` / `curl` (`api.wandb.ai`) | `~/.netrc` / `WANDB_API_KEY` |
| `langsmith` | LangSmith / Pinecone | HTTP Preset | `curl` (`api.smith.langchain.com` / `*.pinecone.io`) | `LANGSMITH_API_KEY` (`lsv2_...`) / `PINECONE_API_KEY` (`pcsk_...`) |

### 5. Observability & Security (10)

| `kind` | Service | Tier | CLI / Target | Official Path / Standard Format |
|---|---|---|---|---|
| `grafana` | Grafana | HTTP Preset | `curl` (`Authorization: Bearer`) | `GRAFANA_API_KEY` (`glsa_...`) |
| `datadog` | Datadog | HTTP Preset | `curl` (`*.datadoghq.com`, `DD-API-KEY`) | `DD_API_KEY` |
| `sentry` | Sentry | HTTP Preset | `sentry-cli` / `curl` (`sentry.io`) | `~/.sentryclirc` (`sntrys_...`) |
| `posthog` | PostHog | HTTP Preset | `curl` (`*.posthog.com`) | `POSTHOG_PERSONAL_API_KEY` (`phx_...`) |
| `prometheus` | Prometheus / Alertmanager | HTTP Preset | `curl` (`Authorization: Bearer`) | `PROMETHEUS_BEARER_TOKEN` |
| `pagerduty` | PagerDuty | HTTP Preset | `curl` (`api.pagerduty.com`, `Token token=...`) | `PAGERDUTY_API_KEY` |
| `newrelic` | New Relic | HTTP Preset | `curl` (`api.newrelic.com`, `Api-Key`) | `NEW_RELIC_API_KEY` (`NRAK-...`) |
| `snyk` | Snyk / SonarQube | HTTP Preset | `snyk` / `curl` (`api.snyk.io`, `sonarcloud.io`) | `~/.config/configstore/snyk.json` |
| `vault` | HashiCorp Vault | HTTP Preset | `vault` / `curl` (`X-Vault-Token`) | `~/.vault-token` (`hvs....`) |
| `onepassword` | 1Password Service Account | Env / Token | `op` (`OP_SERVICE_ACCOUNT_TOKEN`) | `ops_...` |

### 6. Collaboration & SaaS (10)

| `kind` | Service | Tier | CLI / Target | Official Env Var / Prefix |
|---|---|---|---|---|
| `feishu` | Feishu / Lark | Native CLI | `curl` (`open.feishu.cn` / `open.larksuite.com`) | `FEISHU_APP_ID` + `FEISHU_APP_SECRET` |
| `slack` | Slack | HTTP Preset | `curl` (`slack.com`) | `SLACK_BOT_TOKEN` (`xoxb-...` / `xoxp-...`) |
| `dingtalk` | DingTalk / WeCom | HTTP Preset | `curl` (`api.dingtalk.com`, `qyapi.weixin.qq.com`) | `DINGTALK_ACCESS_TOKEN` / `WECOM_ACCESS_TOKEN` |
| `notion` | Notion | HTTP Preset | `curl` (`api.notion.com`) | `NOTION_TOKEN` (`ntn_...`) |
| `linear` | Linear | HTTP Preset | `curl` (`api.linear.app`) | `LINEAR_API_KEY` (`lin_api_...`) |
| `atlassian` | Jira / Confluence | HTTP Preset | `curl` (`*.atlassian.net`) | `ATLASSIAN_API_TOKEN` (`ATATT3x...`) |
| `figma` | Figma | HTTP Preset | `curl` (`api.figma.com`, `X-Figma-Token`) | `FIGMA_TOKEN` (`figd_...`) |
| `stripe` | Stripe | HTTP Preset | `curl` (`api.stripe.com`) | `STRIPE_API_KEY` (`sk_live_` / `rk_live_`) |
| `resend` | Resend / SendGrid | HTTP Preset | `curl` (`api.resend.com` / `api.sendgrid.com`) | `RESEND_API_KEY` (`re_...`) / `SENDGRID_API_KEY` (`SG....`) |
| `telegram` | Telegram / Discord Bot | HTTP Preset | `curl` (`api.telegram.org` / `discord.com`) | `TELEGRAM_BOT_TOKEN` / `DISCORD_BOT_TOKEN` |

---

## Part 3: Custom YAML Providers (`~/.config/ferret9/providers/*.yaml`)

Drop a `.yaml` file into `~/.config/ferret9/providers/` to define an internal company service or customize host allowlists for an existing preset:

```yaml
# ~/.config/ferret9/providers/internal-gateway.yaml
kind: internal-gateway
binary: curl
secret_field: api_key
allowed_hosts: api.internal.example.com
header_template: "Authorization: Bearer {{secret}}"
env_var: INTERNAL_GATEWAY_KEY
```

Restart `ferret9d` (`ferret9 daemon install`) or reopen `Ferret9.app` after adding custom provider YAML files.
