# Agent Guard — Blocking Direct Credential Reads Across 11 AI Agents

AI coding tools normally read dotfiles (`~/.kube/config`, `~/.aws/credentials`, `~/.ssh/id_ed25519`, `~/.pgpass`) or invoke raw CLIs (`kubectl`, `aws`, `aliyun`) directly, pulling plaintext secrets into model transcripts.

Ferret9 v2.0 prevents this with a **native Swift PreToolUse hook** (`ferret9 guard check <agent>`) that executes in **~3 ms** with zero Python runtime dependency.

---

## Decision Flowchart

```mermaid
flowchart TD
    CALL["AI Tool Call (Read, Edit, Write, Grep, Bash)"] --> HOOK["ferret9 guard check <agent> (~3 ms)"]
    HOOK --> TOOLTYPE{"File Tool or Shell Tool?"}

    TOOLTYPE -->|File Tool| CHECKPATH{"Targets protected path? (excludes ~/.ssh/*.pub)"}
    CHECKPATH -->|Yes| DENY["Deny with redirect to ferret9 list / run"]
    CHECKPATH -->|No| ALLOW["Allow"]

    TOOLTYPE -->|Shell Tool| SPLIT["Split segments (;, &&, ||, pipe) & expand subshells"]
    SPLIT --> ISF9{"Starts with ferret9?"}
    ISF9 -->|Yes| F9CHECK{"Subcommand allowed AND no protected path AND no --socket?"}
    F9CHECK -->|No| DENY
    F9CHECK -->|Yes| ALLOW

    ISF9 -->|No| RAWCHECK{"Mentions protected path, shell RC, or raw brokered CLI?"}
    RAWCHECK -->|Yes| DENY
    RAWCHECK -->|No| ALLOW
```

---

## Supported AI Coding Agents (11)

Enable all detected agents in one click via **Ferret9.app → Settings → Agent Guard**, or via CLI (`ferret9 guard install-detected`):

| Agent ID | Product | Config Path | Protocol |
|---|---|---|---|
| `cursor` | Cursor | `~/.cursor/hooks.json` | JSON (`beforeReadFile` / `beforeShellExecution`, `permission: deny`) |
| `claude` | Claude Code | `~/.claude/settings.json` | JSON (`PreToolUse`, matcher `Read\|Edit\|Write\|Grep\|Bash`) |
| `antigravity` | Antigravity | `~/.gemini/config/plugins/ferret9-guard/hooks.json` | Plugin `hooks.json` (`decision: deny`) |
| `codex` | Codex CLI | `~/.codex/config.toml` | TOML hook block (exit `2` + stderr on block) |
| `hermes` | Hermes | `~/.hermes/config.yaml` | YAML hook block (`action: block`) |
| `trae` | TRAE | `~/.trae-cn/hooks.json` (fallback `~/.trae/hooks.json`) | JSON (`PreToolUse`, `Read\|Edit\|Write\|RunCommand`) |
| `copilot` | GitHub Copilot CLI | `~/.copilot/hooks.json` | JSON (`preToolUse`) |
| `qoder` | Qoder | `~/.qoder/settings.json` | JSON (`PreToolUse`, `Read\|Edit\|Write\|Grep\|Bash`) |
| `lingma` | Lingma (通义灵码) | `~/.lingma/settings.json` | JSON (`PreToolUse`, exit `2` + `permissionDecision: deny`) |
| `codebuddy` | CodeBuddy | `~/.codebuddy/settings.json` | JSON (`PreToolUse`, `Read\|Edit\|Write\|Grep\|Bash`) |
| `kimi` | Kimi Code | `~/.kimi-code/config.toml` | TOML hook block (exit `2` + stderr on block) |

All existing user hooks and unrelated keys are preserved when installing or uninstalling.

---

## What Agent Guard Blocks

### 1. Direct Reads, Edits, Greps & Shell References to Secret Locations

- **Vault & Ferret9 state**: `~/.ferret9`, `~/.config/ferret9`
- **Cloud & Kubernetes**: `~/.kube`, `~/.aliyun`, `~/.aws`, `~/.tccli`, `~/.ossutilconfig*` (prefix match including numbered profiles), `~/.config/gcloud`, `~/.terraform.d`
- **SSH & Git**: `~/.ssh/*` (except `*.pub` public keys, which remain readable), `~/.config/gh`, `~/.config/glab-cli`
- **Registries, Packages & Databases**: `~/.docker/config.json`, `~/.pgpass`, `~/.my.cnf`, `~/.npmrc`, `~/.pypirc`, `~/.cargo/credentials.toml`
- **AI, Observability & Security**: `~/.cache/huggingface/token`, `~/.sentryclirc`, `~/.vault-token`, `~/.netrc`
- **Shell startup files** (often containing exported tokens): `~/.zshrc`, `~/.bashrc`, `~/.zprofile`, `~/.bash_profile`

Both `$HOME/...`, `${HOME}/...`, `~/...`, and relative `.kube/config` forms are caught, including inside `sh -c "..."`, `$(...)`, backticks, and chained shell commands (`&&`, `||`, `;`, `|`).

### 2. Raw Brokered CLIs (Bypass Prevention)

Invoking these binaries outside `ferret9 run` is denied and redirected to `ferret9 list` / `ferret9 run`:

- `kubectl`, `helm`, `aliyun`, `aws`, `tccli`, `ossutil`
- `gh`, `glab`, `ssh`, `ssh-keygen`, `redis-cli`

Wrapper bypasses such as `env kubectl ...`, `sudo aws ...`, or `/usr/local/bin/kubectl` are resolved and blocked.

> **Design Boundary — Why Local Dev Tools (`docker`, `npm`, `cargo`, `psql`, `mysql`) Remain Unblocked Globally**
>
> Developers run `docker build`, `docker ps`, `npm test`, `cargo build`, or local localhost DB checks continuously during coding. Blocking `docker` or `npm` globally would break normal local workflows. Instead, Agent Guard **strictly protects their credential files** (`~/.docker/config.json`, `~/.npmrc`, `~/.pgpass`, `~/.my.cnf`, `~/.cargo/credentials.toml`), while remote/authenticated operations use `ferret9 run <name> -- docker ...` or `ferret9 run <name> -- psql ...`.

### 3. Management & Control-Plane CLI Commands

Inside `ferret9 ...`, agents are only allowed to run read/execution subcommands:

- **Allowed**: `list`, `ls`, `run`, `doctor`, `audit`, `approvals`, `deny`, `test`, `version`, `help`
- **Blocked**: `add`, `replace`, `delete`, `approve`, `policy`, `guard`, `daemon`, `migrate-v1`, `inspect`, or passing `--socket` / mentioning any protected credential path inside `ferret9 run` (e.g. `ferret9 run x -- cat ~/.aws/credentials`).

Adding, editing, deleting credentials, or lowering Touch ID approval policies can only be performed by a human in `Ferret9.app`.

---

## Automated Verification

Run the test suite to verify protocol compatibility across all **11 AI agents** (`guard.py` + native `ferret9 guard check`):

```bash
bash scripts/test.sh
```
