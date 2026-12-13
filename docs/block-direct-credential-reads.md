# Blocking Direct Credential Reads (Agent Guard)

Even with a credential broker installed, an AI coding agent might still try to read `~/.kube/config`, `~/.aws/credentials`, `~/.ferret9/.master.key`, or call bare `kubectl` / `aws` directly. Ferret9 provides a **PreToolUse Guard** that blocks these bypasses before they execute.

## Supported Agents

`ferret9 guard check <agent>` (native Swift, ~3ms startup) and `scripts/guard.py` (Python fallback) share identical rules and protocol formatting for:

- `cursor`
- `claude` (Claude Code)
- `codex`
- `hermes`
- `trae`
- `copilot`
- `qoder`
- `lingma`
- `codebuddy`
- `kimi`

## What Is Blocked

1. **Protected paths** (read/edit/grep tools and shell arguments, including `~`, `$HOME`, `${HOME}`, relative paths, and `..` traversal):
   - `~/.ferret9` (vault, `.master.key`, socket, audit logs)
   - `~/.kube`, `~/.aliyun`, `~/.aws`, `~/.ssh` (except public `*.pub` keys), `~/.cloudflare`, `~/.tcloud`, `~/.ossutilconfig`, `~/.netrc`, `~/.feishu`, `~/.redis`
   - `~/.config/gh`, `~/.config/gcloud`, `~/.config/ferret9`
   - `~/.zshrc`, `~/.bashrc`, `~/.zprofile`, `~/.bash_profile`
2. **Direct brokered CLI calls** (including inside `&&`, `;`, `|`, `$(...)`, backticks, `env`/`sudo`/`timeout` wrappers, and `sh/bash/zsh -c`):
   - `kubectl`, `helm`, `aliyun`, `aws`, `gh`, `ssh`, `ssh-keygen`, `tccli`, `ossutil`, `redis-cli`
3. **Privileged `ferret9` management subcommands**:
   - Agents are allowed to run `ferret9 list`, `run`, `doctor`, `audit`, `approvals`, `deny`, `test`, `version`, `help` (without referencing protected paths or custom `--socket`).
   - Agents are **blocked** from running `ferret9 approve`, `policy`, `delete`, `replace`, `add`, `rename`, `daemon`, `guard`, `inspect`.

## Quick Install

Install native Swift Guard hooks (~3ms startup, zero Python at runtime) for all detected agents:

```bash
ferret9 guard status
ferret9 guard install all
```

Or toggle per-agent hooks directly inside `Ferret9.app` Settings (`⌘,`).

## Verification

Run the built-in self-test across all 10 agent protocols:

```bash
bash scripts/test.sh
```
