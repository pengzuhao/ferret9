# Ferret9 Architecture & Security Design (v2.0)

Ferret9 is a pure-Swift 6 zero-leak credential broker and human approval firewall for macOS (Apple Silicon & Intel, macOS 14+). It prevents AI coding agents and terminal scripts from ever seeing plaintext secrets while allowing them to run authorized DevOps, database, cloud, and SaaS commands with full human oversight and auditability.

---

## 1. System Architecture Diagram

```mermaid
flowchart TD
    subgraph CLIENT["Client & Untrusted Execution Plane"]
        AI["AI Agent (Cursor, Claude Code, Codex, Antigravity, ...)"]
        GUARD["AgentGuard (~3 ms native Swift hook)"]
        CLI["ferret9 CLI / ferret9 mcp"]
        AI -->|Tool Call| GUARD
        GUARD -->|Allows list, run, test, audit| CLI
    end

    subgraph IPC["Local Trust Boundary (~/.ferret9/ferret9d.sock)"]
        PEER["PeerIdentity + PeerTrustPolicy (UID & process check)"]
    end

    subgraph DAEMON["ferret9d User LaunchAgent (com.ferret9.agent)"]
        RPC["Unix Domain Socket Server"]
        REG["ProviderRegistry (15 Native CLI + Custom YAML + 45 Presets)"]
        EXEC["BrokerExecutor (Policy, Write Detection, Process Sandbox)"]
        GATE["ApprovalGate (Timeout & Pending Queue)"]
        VAULT["EncryptedVault (AES-256-GCM)"]
        KEYCHAIN["macOS Keychain (KeychainSeal Master Key)"]
        REDACT["Redactor (Output Leak Gate + Audit Masking)"]
        AUDIT["AuditStore (~/.ferret9/audit/YYYY-MM-DD.jsonl)"]

        RPC --> EXEC
        REG --> EXEC
        VAULT --> EXEC
        KEYCHAIN -.->|Unseals Master Key| VAULT
        EXEC --> GATE
        EXEC --> REDACT
        REDACT --> AUDIT
    end

    subgraph GUI["Human Management Plane (Ferret9.app)"]
        UI_VAULT["VaultTable & Inspector (CRUD, Policy Edit)"]
        UI_CAT["CatalogView (60 Services, Formats & Templates)"]
        UI_ONBOARD["OnboardingWizardView (Transparent Opt-in Scan)"]
        UI_APPROVE["ApprovalBannerView (Touch ID / Human Click)"]
        UI_GUARD["SettingsView (11-Agent Hook Installer, EN / ZH)"]
        SCANNER["LocalCredentialScanner (18 Standard Paths, Read-Only)"]

        UI_ONBOARD --> SCANNER
    end

    CLI <-->|NDJSON / Length-Prefixed Frames| PEER
    PEER <--> RPC
    GATE <-->|Poll & Resolve via GUI-Only Methods| UI_APPROVE
    GUI <-->|Same-UID Signed Management Frames| RPC
```

---

## 2. Two-Layer Provider Resolution Model

Every credential stored in Ferret9 is assigned a `kind` string (such as `kubeconfig`, `postgres`, `openai`, or a user-defined custom kind). `ProviderRegistry` resolves providers in strict precedence order:

```mermaid
flowchart LR
    KIND["Credential kind (e.g. kubeconfig, postgres, stripe)"] --> L1{"1. Built-in Native CLI Provider? (15 kinds)"}
    L1 -->|Match| P1["Swift Native Provider (Multi-profile parsing, flag validation, temp file/dir minting)"]
    L1 -->|No| L2{"2. User Custom YAML Exists? (~/.config/ferret9/providers/*.yaml)"}
    L2 -->|Match| P2["CustomYAMLProvider (Overrides built-in preset of same kind)"]
    L2 -->|No| L3{"3. Built-in Catalog Entry? (45 Preset kinds)"}
    L3 -->|Match| P3["PresetTokenProvider (HTTP Header or Env Var + Host Allowlist)"]
    L3 -->|No| NONE["Unsupported Kind Error"]
```

- **Layer 1 — 15 Native CLI Brokers**: Purpose-built Swift adapters in `BuiltinProviders.swift` and `NativeCLIProviders.swift` (`kubeconfig`, `aliyun`, `aws`, `tcloud`, `cloudflare`, `feishu`, `redis`, `private-key`, `github`, `ossutil`, `postgres`, `mysql`, `mongodb`, `gitlab`, `docker-registry`).
- **Layer 2 — 45 Declarative Presets**: Generated from `CredentialCatalog.swift` (33 HTTP API Presets + 12 Env/Token Vault Presets) covering Cloud, CI/CD, Databases, AI/ML, Observability, and SaaS.
- **User Override Layer**: Dropping a YAML file into `~/.config/ferret9/providers/` lets teams add internal gateways or override a built-in preset's `allowed_hosts` / `header_template` without modifying Ferret9 source code.

---

## 3. Execution, Approval & Leak-Prevention Flow

```mermaid
sequenceDiagram
    participant Caller as ferret9 CLI / MCP
    participant Socket as ferret9d IPC
    participant Executor as BrokerExecutor
    participant Gate as ApprovalGate
    participant App as Ferret9.app (Human)
    participant Child as Official Binary (kubectl/psql/curl...)

    Caller->>Socket: ExecRequest(name, command, cwd, reviewed)
    Socket->>Socket: PeerIdentity check (UID match)
    Socket->>Executor: Resolve StoredCredential & Provider
    Executor->>Executor: Reject paths containing "/" in command[0]
    Executor->>Executor: provider.validatePolicy(command)
    Executor->>Executor: Detect write vs read operation

    alt Policy requires Touch ID (always, or writes when isWrite=true)
        Executor->>Gate: Enqueue pending approval
        Gate->>App: Render ApprovalBanner (command, cwd, peer path)
        App-->>Gate: Human Touch ID approve / deny
        alt Denied or Timed Out
            Executor-->>Caller: Exit 2 (blocked=true)
        end
    end

    Executor->>Executor: Strip sensitive env vars; keep safe locale/proxy keys
    alt Ephemeral File or Config Dir Required
        Executor->>Executor: Write 0600 file or 0700 dir (e.g. DOCKER_CONFIG, KUBECONFIG)
    end
    Executor->>Child: Spawn binary with isolated env + temp file path
    Child-->>Executor: Stream stdout & stderr
    Executor->>Executor: Shred temp file / remove temp dir immediately (defer)
    Executor->>Executor: Redactor.containsSecret() check over all vault secrets
    alt Secret Detected in Output
        Executor-->>Caller: Drop output, emit leak-intercepted error, exit blocked
    else Clean Output
        Executor->>Executor: AuditStore appends redacted JSONL entry
        Executor-->>Caller: Stream stdout / stderr + exit status
    end
```

---

## 4. Storage Layout (`~/.ferret9` & `~/.config/ferret9`)

Ferret9 v2 runs as a **per-user LaunchAgent (`com.ferret9.agent`)** and stores all state in user-owned directories locked to `0700`/`0600` (no `sudo` required):

| Path | Mode | Contents |
|---|---|---|
| `~/.ferret9/vault.enc` | `0600` | AES-256-GCM encrypted credential store (metadata, fields, secret strings) |
| macOS Keychain (`KeychainSeal`) | Keychain | AES-256 master key sealing `vault.enc` |
| `~/.ferret9/ferret9d.sock` | `0600` | Unix domain socket for CLI / MCP / App IPC |
| `~/.ferret9/audit/YYYY-MM-DD.jsonl` | `0600` | Daily append-only execution audit log (all vault secrets redacted) |
| `~/.config/ferret9/providers/*.yaml` | User | Optional declarative custom YAML provider definitions |

*(A legacy v1 migration path from `/var/db/ferret9` is handled cleanly by `V1Migrator.swift`, and `Paths.defaultSocketPath()` verifies socket liveliness so stale system sockets never hijack user mode.)*

---

## 5. Security Guarantees

1. **Zero Plaintext Secrets in AI Context**: `ferret9 list` and MCP `list_credentials` only return `name`, `kind`, `detail`, `approval`, and `tags`. Secrets never leave `ferret9d`.
2. **Environment Isolation (`BrokerExecutor`)**: Before launching any target binary, Ferret9 builds a minimal child environment keeping only allowlisted terminal/proxy variables (`LANG`, `TERM`, `HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`, `TZ`, etc.) and explicitly strips 30+ secret variables (`AWS_*`, `KUBECONFIG`, `PGPASSWORD`, `MYSQL_PWD`, `DOCKER_CONFIG`, `OPENAI_API_KEY`, etc.) unless freshly injected by the selected provider.
3. **Output Leak Interception (`Redactor`)**: `BrokerExecutor` inspects both `stdout` and `stderr` against all stored secrets across the vault plus run-specific minted credentials. Any leaked secret causes the entire output frame to be suppressed before reaching the caller.
4. **Control Plane Lockdown**: Management requests (add, update, replace, delete, policy change, approve) are restricted to the GUI and rejected by both `AgentGuard` (`ferret9 add/approve/policy/guard` are blocked at PreToolUse) and daemon command rules.
5. **Opt-In Local Scanner (`LocalCredentialScanner`)**: Scans 18 standard CLI paths strictly read-only, skips `*.pub` public keys and files > 512 KB, deduplicates via cryptographic fingerprint, flags already-imported entries, and leaves all original files untouched.

---

## 6. Source Code Layout

```text
Sources/
├── Ferret9Core/
│   ├── Audit/          AuditStore.swift
│   ├── CLI/            CLIParser.swift
│   ├── Execution/      AliyunSignature.swift, BrokerExecutor.swift, ProbeEngine.swift
│   ├── Guard/          AgentGuard.swift, AgentGuardInstaller.swift
│   ├── IPC/            LocalSocket.swift, PeerIdentity.swift, StreamClient.swift
│   ├── MCP/            MCPServer.swift
│   ├── Migration/      V1Migrator.swift
│   ├── Protocol/       Models.swift, Paths.swift, WireProtocol.swift
│   ├── Providers/      BuiltinProviders.swift, CredentialCatalog.swift,
│   │                   LocalCredentialScanner.swift, NativeCLIProviders.swift,
│   │                   OriginLookup.swift, Provider.swift, TextParser.swift
│   └── Security/       ApprovalGate.swift, EncryptedVault.swift, KeychainSeal.swift,
│                       Redactor.swift, SecureFile.swift, VaultBackup.swift
├── Ferret9Daemon/      main.swift
├── Ferret9CLI/         main.swift
└── Ferret9App/         AppState.swift, Ferret9App.swift, L10n.swift,
                        OnboardingWizardView.swift, CatalogView.swift,
                        VaultTableView.swift, ImportSheetView.swift,
                        InspectorDrawerView.swift, ApprovalBannerView.swift,
                        AuditTimelineView.swift, ProbeSheetView.swift,
                        ProviderBadge.swift, SettingsView.swift
```
