# Security Policy & Threat Model

## Security Philosophy

Ferret9 is a **100% local, zero-telemetry, zero-third-party-dependency** credential broker and approval firewall for macOS developers and AI coding agents (Cursor, Claude Code, Codex, Antigravity, MCP clients).

Every line of cryptography, IPC, and UI uses Apple system frameworks (`CryptoKit`, `Security`, `LocalAuthentication`, `SwiftUI`) and the Swift standard library so anyone can audit the entire codebase in minutes.

## Threat Model

### What Ferret9 Protects Against

1. **Plaintext secret exposure to AI Agents & shell history**:
   - Secrets never leave `ferret9d`. There is no `.material` or secret-export RPC.
   - Commands execute inside `ferret9d` with secrets injected into ephemeral `0600` temp files or scoped child env vars (immediately shredded/unlinked on exit), and stdout/stderr are scrubbed by `Redactor` before returning to the caller.
2. **Plaintext credential sprawl on disk**:
   - All credentials are stored in an **AES-256-GCM** encrypted container (`~/.ferret9/vault.f9v`, `0600`) with atomic writes and external-update detection.
3. **Unreviewed destructive actions & Agent self-approval**:
   - Per-credential `ApprovalPolicy` (`never` / `writes` / `always`) pauses mutating commands until a human approves in `Ferret9.app` (with Touch ID).
   - **Daemon-enforced Peer Authorization**: `ferret9d` inspects peer identity via `getpeereid` + `LOCAL_PEERPID` + `proc_pidpath` (and `SecCode` Team ID + bundle ID on signed builds). Approving pending executions (`resolveApproval(approve: true)`), deleting/replacing credentials, or weakening an approval policy (`always` → `writes` → `never`) is **strictly restricted to `Ferret9.app`**. CLI callers and AI agents cannot self-approve or downgrade protection; denied attempts are recorded in the audit log as `auth-denied`.
4. **Credential exfiltration via CLI flags**:
   - Provider policies block `kubectl config view --raw`, `kubectl get secret -o yaml` exfiltration patterns, `curl -v`/`--trace`/`-K`, and non-allowlisted HTTP hosts.
5. **Direct file reads & guard bypasses**:
   - `ferret9 guard check <agent>` (native Swift) and `scripts/guard.py` intercept reads of `~/.ferret9`, `~/.kube`, `~/.aws`, `~/.ssh`, `~/.aliyun`, `~/.cloudflare`, `~/.tcloud`, shell RC files, chained shell bypasses (`&&`, `;`, `$(...)`, `$HOME`, `bash -c`), and management subcommands (`ferret9 policy`, `approve`, `delete`, `replace`, `daemon`, `guard`, `inspect`).
6. **Transparent connectivity probes**:
   - Clicking **测试 / 测试连通** in `Ferret9.app` never silently invokes cloud APIs; it first fetches a read-only `ProbePlan`, displays the exact command and target for explicit confirmation, runs only fixed read-only endpoints, redacts output, and records an audit entry.
7. **Offline TOTP 2FA Lock (`TOTPManager`)**:
   - Optional RFC 6238 dynamic-code two-factor lock with customizable lease duration (default 7 days) bound to macOS `kern.bootsessionuuid`. Survives sleep and user logout/login within the lease, automatically re-locks after every shutdown/reboot, expiry, or clock rollback, and blocks **all** `ferret9` operations until unlocked. Persisted encrypted (`totp-auth.f9t`, AES-256-GCM) with brute-force lockout (5 failures → 5 min), single-use time-step anti-replay, 8 one-time recovery codes, and live-code verification required to disable or lengthen the lease.

### User Mode vs. System Mode Boundaries

Ferret9 supports two deployment modes with clear, honest trust boundaries:

| Mode | Socket & Vault Location | Master Key Storage | Best For | Trust Boundary |
|---|---|---|---|---|
| **User Mode (Default, zero `sudo`)** | `~/.ferret9/ferret9d.sock` (`0600`), `~/.ferret9/vault.f9v` (`0600`) | Signed release: **macOS Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).<br>Unsigned local dev build: `~/.ferret9/.master.key` (`0600`, blocked by Agent Guard). | Everyday developer workstations & AI agents | Protects against LLM context leaks, accidental file reads, CLI exfiltration, and Agent policy tampering. **Does not** protect against an arbitrary unsandboxed malicious binary already executing as your own macOS user outside Agent hooks. |
| **System Mode (`ferret9d --system`)** | `/var/run/ferret9.sock`, `/var/db/ferret9/vault.f9v` (`root:wheel 0600`) | Root-owned macOS System Keychain / `root`-only `0600` key file | High-assurance workstations requiring OS-level UID isolation | Even an unsandboxed process running as your non-root user cannot read `vault.f9v` or the master key from disk. |

### Out of Scope

- A local attacker with `root` privileges on the same macOS host.
- Compromised target binaries (e.g., a trojanized `kubectl` or `aws` installed earlier in `PATH`).
- Secrets you manually copy outside Ferret9 or paste directly into an AI chat prompt.

## Reporting a Vulnerability

Please report security vulnerabilities privately via **GitHub Security Advisories** instead of opening a public issue. We aim to acknowledge reports within 48 hours and provide a fix timeline promptly.
