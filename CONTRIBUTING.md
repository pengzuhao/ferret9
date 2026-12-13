# Contributing to Ferret9

Thank you for your interest in contributing to Ferret9!

## Architecture Overview

Ferret9 v2 is a pure Swift 6, zero-external-dependency macOS 14+ project structured as four targets in `Package.swift`:

- `Ferret9Core`: Encrypted Vault (AES-256-GCM + Keychain), Broker execution engine, extensible Provider system, ApprovalGate, AuditStore, native AgentGuard, MCP Server, and v1 migrator.
- `Ferret9Daemon` (`ferret9d`): Background broker daemon (user-mode LaunchAgent by default; optional `--system` LaunchDaemon).
- `Ferret9CLI` (`ferret9`): Streaming CLI, MCP stdio server, built-in guard, and migration tool.
- `Ferret9App` (`Ferret9.app`): Native SwiftUI macOS 14+ desktop & menu bar app.

## Adding a New Provider

1. **No-code custom provider**: Drop a YAML file into `~/.config/ferret9/providers/<name>.yaml`:
   ```yaml
   kind: stripe
   binary: curl
   secret_field: api_key
   allowed_hosts: api.stripe.com
   header_template: "Authorization: Bearer {{secret}}"
   ```
2. **Built-in provider**: Implement `CredentialProvider` in `Sources/Ferret9Core/Providers/`, register it in `ProviderRegistry`, and add tests in `Tests/Ferret9CoreTests/`.

## Running Tests & Builds

```bash
bash scripts/test.sh
bash scripts/build.sh
```
