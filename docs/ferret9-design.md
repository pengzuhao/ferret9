# Ferret9 v2 Architecture & Design

## Overview

Ferret9 is structured as a modular **Swift 6** workspace with zero external dependencies:

```
Sources/
├── Ferret9Core/          # Shared library (Protocol, Crypto, Providers, Broker, IPC, Audit, Guard, MCP)
│   ├── Protocol/         # WireProtocol (length-prefixed JSON + StreamFrame), Models, Paths
│   ├── Security/         # EncryptedVault (AES-256-GCM), KeychainSeal, Redactor, SecureFile
│   ├── Providers/        # Built-in providers + declarative YAML ProviderRegistry + Importer
│   ├── Execution/        # BrokerExecutor (concurrent pipe draining + timeout), ProbeEngine, Policies
│   ├── IPC/              # LocalSocket (Unix socket), PeerIdentity + PeerTrustPolicy, BrokerRouter
│   ├── Audit/            # Append-only daily JSONL AuditStore + ApprovalGate
│   ├── Guard/            # Native Swift AgentGuard (10+ AI agents)
│   ├── MCP/              # Built-in JSON-RPC 2.0 stdio MCPServer
│   ├── Migration/        # Lossless V1Migrator (/var/db/ferret9/*.json -> vault.f9v)
│   └── CLI/              # CLIParser
├── Ferret9Daemon/        # `ferret9d` broker daemon (user LaunchAgent or --system LaunchDaemon)
├── Ferret9CLI/           # `ferret9` CLI (run, list, test, audit, doctor, mcp, guard, daemon, migrate)
└── Ferret9App/           # Native SwiftUI macOS App (Table + Inspector Drawer, Probe Sheet, Approval HUD)
```

## Core Design Principles

1. **Secrets Never Cross IPC**:
   - `ferret9d` owns decryption and command execution.
   - `ferret9` CLI and `Ferret9.app` only ever receive metadata (`CredentialSummary`), redacted stdout/stderr `StreamFrame`s, and `AuditEntry` records.
2. **Strict Separation Between Execution and Administration**:
   - Any same-UID client (CLI / AI Agent) can list metadata, inspect audit logs, or request `run` / `test`.
   - Privileged vault mutations — **approving pending executions**, **deleting or replacing credentials**, and **weakening an approval policy** — are strictly restricted by `PeerTrustPolicy.strictGUIOnly` to a verified `Ferret9.app` GUI process.
3. **Concurrent Output Draining & Live Redaction**:
   - `BrokerExecutor` drains `stdout` and `stderr` pipes concurrently so large outputs (>64KB pipe buffer) never deadlock, enforces hard timeouts, and scrubs every known secret (raw, Base64, URL-encoded) before emitting output or writing audit previews.
4. **Hot-Reloadable Encrypted Vault**:
   - `EncryptedVault` encrypts the entire payload with AES-256-GCM (256-bit key), writes atomically with `0600` permissions, and tracks `(mtime, size, inode)` so external migrations or updates are detected automatically without stale in-memory state.
5. **Transparent, Explicit Probes**:
   - `ProbeEngine.describe(_:)` returns a `ProbePlan` showing the exact read-only command, target endpoint, and whether network access is involved. `Ferret9.app` always presents this plan in `ProbeSheetView` for confirmation before calling `ProbeEngine.execute(_:)`.
