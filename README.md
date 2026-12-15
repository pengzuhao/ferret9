# Ferret9

**Zero-Leak Credential Broker & Human Approval Firewall for macOS AI Agents.**

[English](README.md) · [简体中文](README.zh-CN.md)

Let Cursor, Claude Code, Codex, Antigravity, and terminal scripts run `kubectl`, `aws`, `aliyun`, `tccli`, `gh`, `glab`, `psql`, `mysql`, `mongosh`, `docker`, `redis-cli`, `ossutil`, `ssh`, and 45+ Cloud / AI / DevOps / SaaS APIs **without ever exposing plaintext keys, tokens, or private keys to AI context or disk.**

---

## Why Ferret9?

| Without Ferret9 | With Ferret9 v2.0 |
|---|---|
| Plaintext files in `~/.kube`, `~/.aws`, `~/.ssh`, `.env` get read into LLM context | **Native Swift Agent Guard (~3 ms)** blocks direct secret reads across **11 AI coding agents** |
| Prompt injection or rogue agent commands silently extract tokens (`kubectl config view --raw`, `curl -v`) | **Command Policy Firewall** blocks secret-dumping flags and unapproved HTTP hosts |
| Mutating commands (`kubectl delete`, `terraform`, DB writes) run unattended | **Human Approval Firewall**: mutating or gated runs pause for **Touch ID** in `Ferret9.app` |
| Every developer stores credentials differently and struggles to onboard | **60 built-in credential formats (6×10)**, **Transparent Onboarding Wizard**, live **EN / 中文 UI** |

---

## Architecture Overview

Ferret9 separates **Untrusted AI Execution**, the **Encrypted Broker Daemon**, and the **Human Trust Boundary**:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/architecture-en-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/architecture-en-light.png">
  <img alt="Ferret9 v2.0 Architecture Diagram" src="docs/diagrams/architecture-en-light.png">
</picture>

> Interactive diagram: open [docs/diagrams/architecture-en.html](docs/diagrams/architecture-en.html) in a browser (Dark/Light toggle, Guided Views, Semantic Lens, SVG/PNG export).

---

## How a Request Flows (`ferret9 run`)

AI agents only ever see credential names and descriptions via `ferret9 list`. Secrets stay inside `ferret9d` and are injected directly into child processes for a single run:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/request-flow-en-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/request-flow-en-light.png">
  <img alt="Ferret9 Execution and Touch ID Approval Sequence" src="docs/diagrams/request-flow-en-light.png">
</picture>

> Interactive sequence diagram: [docs/diagrams/request-flow-en.html](docs/diagrams/request-flow-en.html).

---

## Out-of-the-Box Onboarding Flow

First-time setup never imports behind your back. The **Onboarding Wizard** shows the exact 18 standard CLI paths before scanning, reads them in read-only mode, and lets you check or uncheck every item:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/workflow-en-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/workflow-en-light.png">
  <img alt="Ferret9 Onboarding and Agent Guard Workflow" src="docs/diagrams/workflow-en-light.png">
</picture>

> Interactive workflow diagram: [docs/diagrams/workflow-en.html](docs/diagrams/workflow-en.html).

You can also add credentials anytime via the top-level **Catalog & Formats (60)** tab (**Copy Template** → **Import →**), drag-and-drop any custom config file, or fill guided fields.

---

## 60 Built-in Credentials (6 Categories × Top 10)

Ferret9 v2.0 ships a 2-layer extensible provider engine: **15 Native CLI Brokers** (full multi-profile parsing, flag validation, and write/read detection) + **45 Declarative Presets** (33 HTTP API presets + 12 Env/Token vault presets) + **User Custom YAML** (`~/.config/ferret9/providers/*.yaml`).

| Category | Top 10 Built-in Services |
|---|---|
| **Cloud & Infrastructure** | AWS (`aws`), Aliyun (`aliyun`), Tencent Cloud (`tccli`), GCP, Azure, Kubernetes (`kubectl`/`helm`), SSH Keys (`ssh`), Aliyun OSS (`ossutil`), Cloudflare (`curl`), Terraform Cloud |
| **Code, CI/CD & Packages** | GitHub (`gh`), GitLab (`glab`/`curl`), Docker/OCI Registry (`docker`/`helm`/`crane`), npm/pnpm, PyPI/uv, Cargo, Maven/Gradle, Vercel, Fly.io/Railway/Netlify, App Store/Google Play |
| **Databases & Messaging** | PostgreSQL (`psql`/`pg_dump`), MySQL/TiDB (`mysql`/`mysqldump`), Redis/Valkey (`redis-cli`), MongoDB (`mongosh`), ClickHouse, Elasticsearch, Supabase, Snowflake, Kafka, RabbitMQ/NATS |
| **AI Models & ML Platforms** | OpenAI, Anthropic (Claude), Google Gemini, Hugging Face, OpenRouter, DeepSeek, Aliyun DashScope, Volcengine Ark, Weights & Biases, LangSmith / Pinecone |
| **Observability & Security** | Grafana, Datadog, Sentry, PostHog, Prometheus, PagerDuty, New Relic, Snyk/SonarQube, HashiCorp Vault, 1Password Service Account |
| **Collaboration & SaaS** | Feishu/Lark, Slack, DingTalk/WeCom, Notion, Linear, Jira/Confluence, Figma, Stripe, Resend/SendGrid, Telegram/Discord Bot |

See the complete format & official path reference in [docs/credential-formats.md](docs/credential-formats.md).

---

## Key Features

- **Zero-Dependency Pure Swift 6**: Built with `swiftc` directly on macOS (macOS 14+ Apple Silicon & Intel). Zero external packages, no Python runtime needed for hooks (~3 ms guard check).
- **Top-Level Catalog & Formats (60) View**: Browse all 60 services by role/category, search by binary or env var, copy `.env`/JSON templates, and jump straight into guided import.
- **Native Bilingual UI (`English` / `简体中文`)**: Switch live from the top bar (`🌐`), Settings, or Onboarding Wizard.
- **11 Supported AI Coding Agents**: One-click install for **Cursor**, **Claude Code**, **Antigravity**, **Codex CLI**, **Hermes**, **TRAE**, **GitHub Copilot CLI**, **Qoder**, **Lingma**, **CodeBuddy**, and **Kimi Code**. See [docs/block-direct-credential-reads.md](docs/block-direct-credential-reads.md).
- **Strict Control Plane Isolation**: Adding, deleting, approving, or lowering approval policies can **only** be performed by a human in `Ferret9.app` — blocked from CLI agents by both `AgentGuard` and `ferret9d`.
- **MCP Server Included**: Run `ferret9 mcp` as a standard stdio MCP server (`list_credentials`, `test_credential`, `run_command`) for MCP-capable clients.

---

## Quick Start

### 1. Install (One Command — No `git clone` Needed)

**Option A — One-Command Install (Recommended)**

Downloads the latest Universal 2 release (`Apple Silicon` + `Intel`), verifies `SHA256SUMS.txt`, installs `Ferret9.app` and `ferret9` / `ferret9d` CLIs, and starts the user daemon:

```bash
curl -fsSL https://raw.githubusercontent.com/pengzuhao/ferret9/main/install.sh | bash
```

**Option B — Download Installer from [GitHub Releases](https://github.com/pengzuhao/ferret9/releases/latest)**

- **`Ferret9-<version>.pkg`** — All-in-one macOS Universal 2 installer (`/Applications/Ferret9.app` + `/usr/local/bin/ferret9` + `/usr/local/bin/ferret9d`), then run `ferret9 daemon install`.
- **`Ferret9-<version>-macos.zip`** — Standalone `Ferret9.app` bundle (drag to `/Applications`; includes CLI & daemon inside `Contents/Resources/bin/`).
- **`SHA256SUMS.txt`** — Checksums for verification.

<details>
<summary>Build from Source (For Contributors)</summary>

```bash
git clone https://github.com/pengzuhao/ferret9.git
cd ferret9
bash scripts/test.sh
bash scripts/package.sh
```

</details>

### 2. Onboarding & Enable Agent Guard

```bash
open -a Ferret9
ferret9 doctor
```

Inside **Ferret9.app**:
1. Complete the **Onboarding Wizard** (or click **Import**) to encrypt existing local credentials into the vault.
2. Open **Settings → Agent Guard** and click **Protect Detected Agents**.

### 3. Run Commands Safely

```bash
# Discover credential names (metadata only, zero secrets)
ferret9 list

# Cloud & Kubernetes
ferret9 run prod-k8s -- kubectl get pods -n default
ferret9 run prod-aws -- aws sts get-caller-identity
ferret9 run prod-oss -- ossutil ls oss://my-bucket/

# Databases & GitLab & OCI Registry
ferret9 run app-pg -- psql -c "SELECT now();"
ferret9 run team-gitlab -- glab mr list
ferret9 run registry-prod -- crane ls registry.example.com/app

# AI / SaaS APIs (curl header auto-injected from vault)
ferret9 run my-anthropic -- curl -sS https://api.anthropic.com/v1/models
ferret9 run my-openai -- curl -sS https://api.openai.com/v1/models

# Audit & health
ferret9 audit --limit 20
ferret9 test prod-k8s
```

---

## Documentation

- [Architecture & Security Design](docs/ferret9-design.md) — Daemon internals, Touch ID gate, 2-layer provider model, and storage layout.
- [Credential Formats & Full 60 Catalog](docs/credential-formats.md) — Official CLI paths, accepted file formats, injection rules, and custom YAML schema.
- [Agent Guard (11 AI Agents)](docs/block-direct-credential-reads.md) — How PreToolUse hooks protect local secret files while keeping everyday dev tools working.
- [Agent Skill Prompt](skills/ferret9/SKILL.md) — Drop-in skill file teaching AI agents to use `ferret9 list` and `ferret9 run`.

## License

[MIT](LICENSE)
