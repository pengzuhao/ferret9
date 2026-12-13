# Ferret9

**Zero-Leak Credential Broker & Human-in-the-Loop Approval Firewall for macOS & AI Agents.**

[English](README.md) | [简体中文](README.zh-CN.md)

> **100% Local · Zero Telemetry · Zero External Dependencies**  
> Built purely with Swift 6 and Apple system frameworks (`CryptoKit`, `Security`, `LocalAuthentication`, `SwiftUI`). No third-party packages, no cloud sync, no analytics.

Ferret9 lets developers and AI coding agents (Cursor, Claude Code, Codex, Antigravity, MCP clients) run `kubectl`, `helm`, `aliyun`, `aws`, `tccli`, `gh`, `ssh`, `ossutil`, `redis-cli`, and HTTP APIs **without ever exposing raw secrets** to LLM context windows, tool transcripts, shell history, or command arguments.

---

## Why Ferret9?

| Risk with AI Coding Agents | How Ferret9 Solves It |
|---|---|
| Agent reads `~/.kube/config`, `~/.aws/credentials`, `~/.ssh/id_rsa` into prompt context | **Agent Guard** blocks direct file reads & direct cloud CLI calls across 10+ AI agents; forces `ferret9 run` |
| Secrets leak back through `stdout` / `stderr` / error traces | **Broker-First Execution**: `ferret9d` injects secrets in ephemeral `0600` files/envs and scrubs all output via `Redactor` |
| Agent runs `kubectl delete` / `aws s3 rm` without human review | **Touch ID Approval Firewall**: per-credential policy (`never` / `writes` / `always`) pauses writes until approved in `Ferret9.app` |
| Rogue Agent tries to run `ferret9 approve` or `ferret9 policy prod never` | **Daemon Peer Authorization + Guard Subcommand Lock**: approvals, deletions, replacements, and policy downgrades are strictly restricted to `Ferret9.app` |
| Testing credentials runs opaque commands behind your back | **Transparent Read-Only Probes**: clicking Test shows the exact read-only command/endpoint first and waits for confirmation |

---

## Key Features

- **Encrypted Local Vault (AES-256-GCM)**: Zero-`sudo` default user mode (`~/.ferret9/vault.f9v`), with optional root-isolated `--system` mode.
- **Native SwiftUI macOS App**: Full-width sortable credential table (sorted by type or name), collapsible inspector drawer, drag-and-drop & multi-line paste import, searchable **Audit Timeline**, **Transparent Probe Confirmation Sheet**, **Settings (`⌘,`)**, and **Menu Bar Approval HUD**.
- **Built-in Providers + Custom YAML Providers**: Supports `kubeconfig`, `aliyun`, `aws`, `tcloud`, `cloudflare`, `feishu`, `github`, `private-key`, `ossutil`, `redis` out of the box, plus declarative providers in `~/.config/ferret9/providers/*.yaml`.
- **Native MCP Server & Fast Swift Guard**: Built-in `ferret9 mcp` (JSON-RPC 2.0 stdio) and `ferret9 guard check <agent>` (~3ms startup, zero Python required).
- **Encrypted Backup & Restore (`.f9b`)**: Passphrase-protected **PBKDF2-HMAC-SHA256 (600,000 iterations) + AES-256-GCM** portable vault export/import in `Ferret9.app` Settings (`⌘,`).

---

## Quick Start

### Requirements
- macOS 14.0+ (Sonoma or newer)
- Swift 6 / Xcode Command Line Tools (when building from source)

### 1. Build & Verify (Safe Offline Test Suite)

```bash
bash scripts/test.sh
bash scripts/build.sh
bash scripts/package.sh
```

### 2. Start the Zero-`sudo` User Daemon

```bash
ferret9 daemon install
ferret9 doctor
```

### 3. Import Credentials & Run Safely

Open `Ferret9.app` to import credentials via file picker, drag-and-drop, or paste, and set approval policies (`自动放行` / `写操作审批` / `每次审批`).

Then use `ferret9` from your terminal or AI agent:

```bash
# List managed credentials (metadata & fingerprints only — never secrets)
ferret9 list

# Run read-only commands
ferret9 run <name> -- kubectl get pods -n dev

# Run write commands (triggers Touch ID approval in Ferret9.app if policy is writes/always)
ferret9 run --reviewed <name> -- kubectl apply -f deploy.yaml

# Run transparent read-only connectivity probe
ferret9 test <name>

# Inspect local audit log
ferret9 audit --writes
```

---

## Enable Native AI Agent Guard

Protect Cursor, Claude Code, Codex, TRAE, Copilot, and more with zero-Python PreToolUse hooks (~3ms startup):

```bash
# Check detected AI agents and hook status
ferret9 guard status

# Install native Swift hooks for all detected agents (or a single agent like `cursor`)
ferret9 guard install all
```

You can also toggle Agent Guard hooks and export/restore encrypted `.f9b` backups directly inside `Ferret9.app` Settings (`⌘,`).

---

## MCP Server Configuration

Register Ferret9 in any MCP-compatible client:

```json
{
  "mcpServers": {
    "ferret9": {
      "command": "/usr/local/bin/ferret9",
      "args": ["mcp"]
    }
  }
}
```

---

## Documentation

- [Security Policy & Threat Model](SECURITY.md)
- [Architecture & Design](docs/ferret9-design.md)
- [Supported Credential Formats & Probes](docs/credential-formats.md)
- [Blocking Direct Credential Reads (Agent Guard)](docs/block-direct-credential-reads.md)
- [Contributing Guide](CONTRIBUTING.md)

## License

[MIT](LICENSE)
