# Ferret9 Architecture & Security Design (v2.0)

Ferret9 is a pure-Swift 6 zero-leak credential broker and human approval firewall for macOS (Apple Silicon & Intel, macOS 14+). It prevents AI coding agents and terminal scripts from ever seeing plaintext secrets while allowing them to run authorized DevOps, database, cloud, and SaaS commands with full human oversight and auditability.

---

## 1. System Architecture Diagram

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/architecture-en-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="diagrams/architecture-en-light.png">
  <img alt="Ferret9 v2.0 System Architecture" src="diagrams/architecture-en-light.png">
</picture>

> Interactive diagram: [diagrams/architecture-en.html](diagrams/architecture-en.html).

---

## 2. Two-Layer Provider Resolution Model

Every credential stored in Ferret9 is assigned a `kind` string (such as `kubeconfig`, `postgres`, `openai`, or a user-defined custom kind). `ProviderRegistry` resolves providers in strict 3-tier precedence order:

1. **Built-in Native CLI Providers (15 kinds)** → Swift native adapters with multi-profile parsing, flag validation, and ephemeral file/dir minting.
2. **User Custom YAML (`~/.config/ferret9/providers/*.yaml`)** → `CustomYAMLProvider`, allowing new internal endpoints or overriding a built-in preset of the same `kind`.
3. **Built-in Catalog Presets (45 kinds)** → `PresetTokenProvider` supplying HTTP header templates, host allowlists, or env variable injection.

- **Layer 1 — 15 Native CLI Brokers**: Purpose-built Swift adapters in `BuiltinProviders.swift` and `NativeCLIProviders.swift` (`kubeconfig`, `aliyun`, `aws`, `tcloud`, `cloudflare`, `feishu`, `redis`, `private-key`, `github`, `ossutil`, `postgres`, `mysql`, `mongodb`, `gitlab`, `docker-registry`).
- **Layer 2 — 45 Declarative Presets**: Generated from `CredentialCatalog.swift` (33 HTTP API Presets + 12 Env/Token Vault Presets) covering Cloud, CI/CD, Databases, AI/ML, Observability, and SaaS.
- **User Override Layer**: Dropping a YAML file into `~/.config/ferret9/providers/` lets teams add internal gateways or override a built-in preset's `allowed_hosts` / `header_template` without modifying Ferret9 source code.

---

## 3. Execution, Approval & Leak-Prevention Flow

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="diagrams/request-flow-en-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="diagrams/request-flow-en-light.png">
  <img alt="Ferret9 Execution and Approval Sequence" src="diagrams/request-flow-en-light.png">
</picture>

> Interactive sequence diagram: [diagrams/request-flow-en.html](diagrams/request-flow-en.html).

---

## 4. Storage Layout (`~/.ferret9` & `~/.config/ferret9`)

Ferret9 v2 runs as a **per-user LaunchAgent (`com.ferret9.agent`)** and stores all state in user-owned directories locked to `0700`/`0600` (no `sudo` required):

| Path | Mode | Contents |
|---|---|---|
| `~/.ferret9/vault.f9v` | `0600` | AES-256-GCM encrypted credential store (zero-resident on-demand decryption) |
| Secure Enclave / Keychain / `.master.key` | Hardware / `0600` | 3-tier sealing for the 256-bit vault master key (Secure Enclave ECIES → Keychain → `0600` keyfile) |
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
6. **Zero-Resident Memory & OS Process Hardening (`ProcessHardening`, `EncryptedVault`)**: Plaintext credentials and the vault master key are never held resident in memory; `EncryptedVault` caches only non-secret `CredentialSummary` metadata, decrypts on demand per request, and wipes transient plaintext buffers via C11 `memset_s`. `ferret9d` enforces `RLIMIT_CORE = 0` (no core dumps), `PT_DENY_ATTACH` (anti-debugger attach), Hardened Runtime (`CS_RUNTIME`, no `get-task-allow` / `DYLD_INSERT_LIBRARIES`), and 3-tier key sealing (Apple Silicon Secure Enclave ECIES → macOS Keychain → `0600` keyfile fallback).
7. **TOTP Two-Factor Lock (`TOTPManager`, `TOTPCrypto`, `SystemBootSession`)**: Optional offline RFC 6238 dynamic-code 2FA (compatible with Apple Passwords, 1Password, Google Authenticator) with customizable validity lease (default 7 days). Persists encrypted state in `totp-auth.f9t` (AES-256-GCM) bound to macOS `kern.bootsessionuuid` — survives sleep and user logout/login within the lease, automatically locks on every OS reboot, lease expiry, or clock rollback, and blocks **all** `ferret9` operations (`list`, `run`, `test`, `audit`, export, management) until verified. Disabling 2FA or lengthening the lease requires a live 6-digit TOTP code (or one-time recovery code) inside `Ferret9.app`.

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
│                       ProcessHardening.swift, Redactor.swift, SecureFile.swift,
│                       TOTPManager.swift, VaultBackup.swift
├── Ferret9Daemon/      main.swift
├── Ferret9CLI/         main.swift
└── Ferret9App/         AppState.swift, Ferret9App.swift, L10n.swift,
                        OnboardingWizardView.swift, CatalogView.swift,
                        VaultTableView.swift, ImportSheetView.swift,
                        InspectorDrawerView.swift, ApprovalBannerView.swift,
                        AuditTimelineView.swift, ProbeSheetView.swift,
                        ProviderBadge.swift, SettingsView.swift, TOTPLockView.swift
```
