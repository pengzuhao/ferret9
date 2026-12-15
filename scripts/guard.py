#!/usr/bin/env python3
"""Block reading credential files into an agent transcript or bypassing ferret9.

One script, every agent. The caller passes the agent name as the first
argument and the event JSON on stdin. Exit 0 always means "answered"; the
decision lives in the JSON on stdout, except for agents that only honour an
exit code, which get exit 2 on a block. A crash exits non-zero so the agents
configured fail-closed will block rather than let the read through.
"""
import json
import os
import re
import shlex
import sys

REASON = "凭据只能走 ferret9。先跑 ferret9 list 选凭据，再用 ferret9 run <名称> -- <命令>。不要把家目录里的凭据文件交给 CLI。"

PROTECTED = (
    ".ferret9", ".kube", ".aliyun", ".aws", ".ssh", ".cloudflare", ".tcloud", ".tccli",
    ".ossutilconfig", ".netrc", ".feishu", ".redis",
    ".pgpass", ".my.cnf", ".npmrc", ".pypirc", ".sentryclirc", ".vault-token",
)
PROTECTED_PREFIXES = (".ossutilconfig",)
PROTECTED_DIRS = (
    ".config/gh", ".config/gcloud", ".config/ferret9", ".config/glab-cli",
    ".docker/config.json", ".cache/huggingface/token", ".cargo/credentials.toml", ".terraform.d",
)
ALLOWED_FERRET_SUBCOMMANDS = {
    "list", "ls", "run", "doctor", "audit", "approvals", "deny", "test",
    "version", "-v", "--version", "help", "-h", "--help",
}
SHELL_FILES = (".zshrc", ".bashrc", ".zprofile", ".bash_profile")
READ_TOOLS = {
    "read", "read_file", "view", "view_file", "view_file_outline",
    "grep", "grep_search", "find_by_name", "edit", "edit_file", "write", "write_file",
}
SHELL_TOOLS = {"bash", "terminal", "shell", "runcommand", "run_command"}
# 这些命令会直接读家目录凭据或绕过审计，必须经 ferret9 run 调用。
BROKERED = {
    "kubectl", "aliyun", "aws", "gh", "glab", "ssh", "ssh-keygen",
    "tccli", "ossutil", "redis-cli",
}
ENV_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=.*$")
WRAPPER_CMDS = {"env", "command", "exec", "nohup", "time", "sudo", "timeout", "nice"}


def home_path(value):
    """Return normalized path relative to $HOME, or None when outside."""
    if not isinstance(value, str) or not value:
        return None
    home = os.path.realpath(os.path.expanduser("~"))
    # Expand $HOME / ${HOME} explicitly before os.path.expanduser
    s = value.replace("${HOME}", home).replace("$HOME", home)
    expanded = os.path.expanduser(s)
    if not os.path.isabs(expanded):
        return None
    norm = os.path.normpath(expanded)
    if norm == home:
        return ""
    prefix = home + os.sep
    if norm.startswith(prefix):
        return norm[len(prefix):]
    return None


def is_protected_relative(rel):
    if not rel:
        return False
    rel = os.path.normpath(rel)
    while rel.startswith("./"):
        rel = rel[2:]
    # 公钥不是密钥；私钥和 config 仍然拒绝。
    if rel.startswith(".ssh" + os.sep) and rel.endswith(".pub"):
        return False
    first = rel.split(os.sep, 1)[0]
    if first in PROTECTED or any(first.startswith(p) for p in PROTECTED_PREFIXES) or rel in SHELL_FILES:
        return True
    return any(rel == d or rel.startswith(d + os.sep) for d in PROTECTED_DIRS)


def protected(path):
    if not isinstance(path, str) or not path:
        return False
    rel = home_path(path)
    if rel is not None:
        return is_protected_relative(rel)
    # Also catch relative references like `.kube/config` or `./.ssh/id_rsa`
    stripped = path.strip("'\"`):;,()")
    if stripped.startswith("./"):
        stripped = stripped[2:]
    return is_protected_relative(stripped)


def split_shell_segments(command):
    """Split a shell command on unquoted `;`, `&&`, `||`, `|`, `&`, or newlines."""
    segments = []
    buf = []
    quote = None
    escaped = False
    i = 0
    n = len(command)
    while i < n:
        ch = command[i]
        if escaped:
            buf.append(ch)
            escaped = False
            i += 1
            continue
        if ch == "\\" and quote != "'":
            buf.append(ch)
            escaped = True
            i += 1
            continue
        if quote:
            buf.append(ch)
            if ch == quote:
                quote = None
            i += 1
            continue
        if ch in ("'", '"'):
            quote = ch
            buf.append(ch)
            i += 1
            continue
        if ch in (";", "\n"):
            seg = "".join(buf).strip()
            if seg:
                segments.append(seg)
            buf = []
            i += 1
            continue
        if ch in ("&", "|"):
            seg = "".join(buf).strip()
            if seg:
                segments.append(seg)
            buf = []
            # Consume `&&` or `||`
            if i + 1 < n and command[i + 1] == ch:
                i += 2
            else:
                i += 1
            continue
        buf.append(ch)
        i += 1
    tail = "".join(buf).strip()
    if tail:
        segments.append(tail)
    return segments


def extract_substitutions(command):
    """Extract command substitutions `$(...)` and backticks to inspect nested commands."""
    nested = []
    for m in re.finditer(r"\$\(([^)]+)\)", command):
        nested.append(m.group(1))
    for m in re.finditer(r"`([^`]+)`", command):
        nested.append(m.group(1))
    return nested


def tokenize_segment(segment):
    try:
        return shlex.split(segment, posix=True)
    except ValueError:
        return re.findall(r"[^\s|&;()<>]+", segment)


def segment_head(tokens):
    """Return the effective command basename after skipping env assignments and wrappers."""
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if ENV_ASSIGN_RE.match(tok):
            i += 1
            continue
        base = os.path.basename(tok)
        if base in WRAPPER_CMDS:
            i += 1
            # Skip flags belonging to wrappers like `env -u FOO` or `timeout 10`
            while i < len(tokens) and (tokens[i].startswith("-") or ENV_ASSIGN_RE.match(tokens[i])):
                i += 1
            if base == "timeout" and i < len(tokens) and re.match(r"^\d+[smhd]?$", tokens[i]):
                i += 1
            continue
        return base, tokens[i + 1:]
    return "", []


def protected_mentioned(segment):
    home = os.path.expanduser("~")
    patterns = [
        re.escape(home) + r"\S*",
        r"~\S*",
        r"\$\{?HOME\}?\S*",
    ]
    for pat in patterns:
        for match in re.finditer(pat, segment):
            if protected(match.group(0).strip("'\"`):;,()")):
                return True
    # Catch relative references in shell tokens (e.g. `cd ~ && cat .kube/config`)
    for tok in tokenize_segment(segment):
        cleaned = tok.strip("'\"`):;,()")
        if cleaned.startswith((".", "./")) and protected(cleaned):
            return True
    return False


def is_allowed_ferret_invocation(rest):
    i = 0
    while i < len(rest):
        tok = rest[i]
        if tok == "--json":
            i += 1
            continue
        if tok in ("--socket", "-s"):
            return False
        return tok in ALLOWED_FERRET_SUBCOMMANDS
    return True


def segment_blocked(segment):
    # Inspect any nested command substitutions `$(...)` or backticks first!
    for sub in extract_substitutions(segment):
        if command_blocked(sub):
            return True

    tokens = tokenize_segment(segment)
    head, rest = segment_head(tokens)
    if head in ("ferret9", "coffer"):
        # Never allow reading protected vault/credential files via ferret9 arguments.
        if protected_mentioned(segment):
            return True
        return not is_allowed_ferret_invocation(rest)

    if protected_mentioned(segment):
        return True

    if head in BROKERED:
        return True

    # Also catch `sh -c "kubectl ..."` / `bash -c "cat ~/.ssh/id_rsa"`
    if head in ("sh", "bash", "zsh") and "-c" in rest:
        idx = rest.index("-c")
        if idx + 1 < len(rest) and command_blocked(rest[idx + 1]):
            return True

    # Catch direct brokered binaries referenced in sub-arguments (e.g. xargs kubectl)
    for tok in tokens:
        if os.path.basename(tok.strip("'\"")) in BROKERED:
            return True

    return False


def command_blocked(command):
    if not isinstance(command, str) or not command.strip():
        return False
    for seg in split_shell_segments(command):
        if segment_blocked(seg):
            return True
    return False


def decide(payload):
    tool_call = payload.get("toolCall") if isinstance(payload.get("toolCall"), dict) else {}
    tool = str(payload.get("tool_name") or payload.get("toolName") or tool_call.get("name") or "").lower()
    inner = payload.get("tool_input") or payload.get("toolArgs") or tool_call.get("args") or {}
    if not isinstance(inner, dict):
        inner = {}
    path = (
        payload.get("file_path")
        or payload.get("filePath")
        or payload.get("AbsolutePath")
        or inner.get("file_path")
        or inner.get("path")
        or inner.get("Path")
        or inner.get("TargetFile")
        or inner.get("AbsolutePath")
        or inner.get("SearchPath")
    )
    command = (
        payload.get("command")
        or payload.get("CommandLine")
        or inner.get("command")
        or inner.get("CommandLine")
    )
    if tool in READ_TOOLS or (path and not command):
        return protected(path)
    if tool in SHELL_TOOLS or command:
        return command_blocked(command)
    return False


def emit(agent, block):
    if agent == "cursor":
        if block:
            out = {"permission": "deny", "user_message": REASON, "agent_message": REASON}
        else:
            out = {"permission": "allow"}
    elif agent in ("claude", "qoder", "lingma", "trae", "codebuddy", "copilot"):
        if block:
            out = {"hookSpecificOutput": {
                "hookEventName": "PreToolUse", "permissionDecision": "deny",
                "permissionDecisionReason": REASON}}
        else:
            out = {}
    elif agent == "hermes":
        out = {"action": "block", "message": REASON} if block else {"action": "allow"}
    elif agent == "antigravity":
        out = {"decision": "deny", "reason": REASON} if block else {"decision": "allow"}
    elif agent in ("codex", "kimi"):
        if block:
            print(REASON, file=sys.stderr)
            return 2
        return 0
    else:
        print("未知 agent：" + agent, file=sys.stderr)
        return 1
    json.dump(out, sys.stdout, ensure_ascii=False)
    return 2 if agent == "lingma" and block else 0


def main():
    agent = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("FERRET9_AGENT", "")
    if not agent:
        print("用法：guard.py <agent>", file=sys.stderr)
        return 1
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw) if raw.strip() else {}
    except json.JSONDecodeError:
        print("输入不是 JSON", file=sys.stderr)
        return 1
    return emit(agent, decide(payload))


if __name__ == "__main__":
    sys.exit(main())
