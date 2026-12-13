# Ferret9

**Zero-Leak Credential Broker & Approval Firewall for macOS & AI Agents.**

Ferret9 lets developers and AI coding agents (Cursor, Claude Code, Codex, Antigravity, MCP clients) run `kubectl`, `helm`, `aliyun`, `aws`, `tccli`, `gh`, `ssh`, and API calls **without ever exposing raw secrets** to the agent context, shell history, or command arguments.

## Highlights (v2)

- **Broker-First Execution (Zero `.material` leak)**: Secrets never leave `ferret9d`. Commands run inside the local broker daemon in your current working directory with concurrent stdout/stderr streaming and live secret redaction.
- **AES-256-GCM Encrypted Vault + macOS Keychain**: Zero-`sudo` default user mode (`~/.ferret9/vault.f9v`), with optional `--system` LaunchDaemon mode.
- **Human-in-the-Loop Touch ID Approval**: Set per-credential policy (`never` / `writes` / `always`) to require native macOS Touch ID approval in `Ferret9.app` before an AI agent executes mutating commands (`kubectl delete`, `aws s3 rm`, etc.).
- **Native SwiftUI macOS App**: Split-view vault manager, drag-and-drop & multi-line paste import, searchable **Audit Timeline**, and live **Menu Bar Approval HUD**.
- **Extensible Provider System**: Built-in support for `kubeconfig`, `aliyun`, `aws`, `tcloud`, `cloudflare`, `feishu`, `github`, `private-key`, `ossutil`, `redis`, plus zero-code custom providers via `~/.config/ferret9/providers/*.yaml`.
- **Native MCP Server & Zero-Python Guard**: Built-in `ferret9 mcp` (JSON-RPC 2.0 stdio) and `ferret9 guard check <agent>` (<5ms startup).

## Quick Start

```bash
# 1. Build & run tests
bash scripts/test.sh
bash scripts/build.sh

# 2. Install binaries and start zero-sudo user daemon
ferret9 daemon install
ferret9 doctor

# 3. Run commands safely through the broker
ferret9 list
ferret9 run <name> -- kubectl get ns
ferret9 run --reviewed <name> -- kubectl apply -f deploy.yaml
ferret9 audit --writes
```

## Seamless Migration from Ferret9 v0.x / v1

All existing `/var/db/ferret9/*.json` credentials migrate losslessly with 100% fingerprint verification and zero modification to your v1 backup:

```bash
bash scripts/migrate-v1-to-v2.sh
```

Or manually:

```bash
ferret9 migrate --from-v1 <exported-v1-dir>
ferret9 daemon install
ferret9 doctor && ferret9 list
```

## MCP Server Configuration

Add Ferret9 as an MCP server in any MCP-compatible client:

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

## License

[MIT](LICENSE)
