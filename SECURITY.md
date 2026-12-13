# Security Policy & Threat Model

## Threat Model

Ferret9 is a **Zero-Leak Credential Broker & Approval Firewall** designed for macOS developers and AI coding agents (Cursor, Claude Code, Codex, Antigravity, MCP clients).

### What Ferret9 Protects Against
1. **Plaintext secret exposure to AI Agents**: Plaintext credentials never leave `ferret9d`. There is no `.material` RPC; commands execute inside the broker daemon with output scrubbed by `Redactor` before returning to the caller.
2. **Plaintext credential sprawl on disk**: All secrets are stored in an **AES-256-GCM** encrypted container (`~/.ferret9/vault.f9v`, `0600`) whose 256-bit master key is sealed in **macOS Keychain**.
3. **Unreviewed destructive actions by Agents**: Per-credential `ApprovalPolicy` (`never` / `writes` / `always`) pauses mutating commands until the user approves via **Touch ID** in `Ferret9.app` (or `ferret9 approve <id>`).
4. **Credential exfiltration via CLI flags**: Provider policies block `kubectl config view --raw`, curl `-v`/`--trace`/`-K`, and non-allowlisted hosts for Cloudflare/Feishu/custom HTTP providers.
5. **Direct file reads & CLI bypasses**: `ferret9 guard check <agent>` intercepts direct reads of `~/.kube`, `~/.aws`, `~/.ssh`, `~/.aliyun`, etc. as well as chained shell bypasses (`&&`, `;`, `$(...)`, `$HOME`).

### Out of Scope
- A local attacker with `root` privileges on the same macOS host.
- Compromised target binaries (e.g. a trojanized `kubectl` binary installed in `PATH`).

## Reporting a Vulnerability

Please report security vulnerabilities privately via GitHub Security Advisories instead of opening a public issue.
