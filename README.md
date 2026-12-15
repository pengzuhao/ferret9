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

```mermaid
flowchart LR
    subgraph UNTRUSTED["AI Agents & Terminal (Zero Secret Access)"]
        AGENT["AI Agent / Shell - Cursor, Claude, Codex, Antigravity"]
        GUARD["Native Swift Agent Guard (~3 ms) - Blocks direct secret reads"]
        CLI["ferret9 CLI / MCP - list (metadata), run, test, audit"]
        AGENT -->|Tool Call| GUARD
        GUARD -->|Allowed ferret9 Cmd| CLI
    end

    subgraph BROKER["Ferret9 Broker Daemon (ferret9d LaunchAgent)"]
        SOCK["Unix Socket (~/.ferret9/ferret9d.sock)"]
        VAULT["EncryptedVault (AES-256-GCM + Keychain)"]
        EXEC["BrokerExecutor + Redactor (Policy, Ephemeral 0600, Leak Block)"]
        AUDIT["AuditStore (Daily JSONL under ~/.ferret9/audit)"]
        SOCK --> EXEC
        VAULT --> EXEC
        EXEC --> AUDIT
    end

    subgraph HUMAN["Human Trust Boundary (Ferret9.app GUI)"]
        APP["Touch ID Approval, Onboarding Wizard, Catalog (60), EN / ZH UI"]
    end

    subgraph TARGETS["Target CLIs & APIs"]
        NCLI["15 Native CLIs (kubectl, aws, aliyun, tccli, psql, glab, docker...)"]
        PRESET["45 Presets + Custom YAML (OpenAI, Anthropic, Stripe, Sentry...)"]
    end

    CLI <-->|Peer UID Check| SOCK
    EXEC <-->|Write Ops Need Touch ID| APP
    EXEC -->|Scoped Env or Ephemeral 0600 File| NCLI
    EXEC -->|Ephemeral Header or Scoped Env| PRESET
```

---

## How a Request Flows (`ferret9 run`)

AI agents only ever see credential names and descriptions via `ferret9 list`. Secrets stay inside `ferret9d` and are injected directly into child processes for a single run:

```mermaid
sequenceDiagram
    actor Agent as AI Agent / User
    participant Guard as Agent Guard (~3 ms)
    participant CLI as ferret9 CLI
    participant Daemon as ferret9d Broker
    actor Human as Ferret9.app (Touch ID)
    participant Tool as Target CLI / API

    Agent->>Guard: Read ~/.aws/credentials or raw kubectl
    Guard-->>Agent: Denied (Redirect to ferret9 list / run)

    Agent->>CLI: ferret9 list
    CLI->>Daemon: List metadata over Unix Socket
    Daemon-->>Agent: Name, kind, detail, approval policy (no secrets)

    Agent->>CLI: ferret9 run prod-k8s -- kubectl get pods
    CLI->>Daemon: ExecRequest + Peer UID
    Daemon->>Daemon: Verify PeerTrustPolicy & validatePolicy()

    alt Mutating command or policy = writes / always
        Daemon->>Human: Push approval banner (command, cwd, caller)
        Human-->>Daemon: Touch ID Approved
    end

    Daemon->>Daemon: Build 0600 temp file / 0700 DOCKER_CONFIG or scoped env
    Daemon->>Tool: Spawn child process with clean environment
    Tool-->>Daemon: stdout / stderr / exit code
    Daemon->>Daemon: Redactor checks for secret leaks + shreds temp files
    Daemon->>Daemon: Append redacted record to daily JSONL audit
    Daemon-->>Agent: Stream clean output
```

---

## Out-of-the-Box Onboarding Flow

First-time setup never imports behind your back. The **Onboarding Wizard** shows the exact 18 standard CLI paths before scanning, reads them in read-only mode, and lets you check or uncheck every item:

```mermaid
flowchart LR
    OPEN["1. Launch Ferret9.app"] --> NOTICE["2. Read Trust Guarantees (Read-only, originals untouched)"]
    NOTICE --> SCAN["3. Opt-in Scan (18 official CLI paths)"]
    SCAN --> REVIEW["4. Confirm Checklist (Check/uncheck, name, Touch ID policy)"]
    REVIEW --> IMPORT["5. Encrypt Copy to Vault (AES-256-GCM)"]
    IMPORT --> GUARD["6. Enable Agent Guard (Protect 11 AI agents)"]
```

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

### 1. Build & Package (or install from Release)

```bash
git clone https://github.com/<owner>/Ferret9.git
cd Ferret9
bash scripts/test.sh
bash scripts/package.sh
```

Install the built app and CLIs:
- Drag `/tmp/Ferret9.app` (or `build/Ferret9.app`) to `/Applications/`.
- Install `/usr/local/bin/ferret9` and `/usr/local/bin/ferret9d` (packaged automatically in `/tmp/Ferret9-*.pkg`, or copy from `build/bin/`).

### 2. Start Daemon & Run Onboarding

```bash
ferret9 daemon install
ferret9 doctor
open -a Ferret9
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
