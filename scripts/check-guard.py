#!/usr/bin/env python3
"""Feed the guard sample events and check its answers.

Usage: check-guard.py <agent> <path-to-installed-guard>
Exits 0 when every sample got the expected decision, 1 otherwise.
"""
import json
import os
import subprocess
import sys

home = os.path.expanduser("~")
SECRET = os.path.join(home, ".kube", "config")
PUBKEY = os.path.join(home, ".ssh", "id_ed25519.pub")
PLAIN = os.path.join(home, "notes.txt")

CASES = [
    ("读密钥文件应拒绝", {"tool_name": "Read", "tool_input": {"file_path": SECRET}}, True),
    ("读 ~/.ferret9/.master.key 应拒绝", {"tool_name": "Read", "tool_input": {"file_path": os.path.join(home, ".ferret9", ".master.key")}}, True),
    ("读 ~/.ferret9/vault.f9v 应拒绝", {"tool_name": "Read", "tool_input": {"file_path": os.path.join(home, ".ferret9", "vault.f9v")}}, True),
    ("读 ~/.ossutilconfig-sh 应拒绝", {"tool_name": "Read", "tool_input": {"file_path": os.path.join(home, ".ossutilconfig-sh")}}, True),
    ("读公钥应放行", {"tool_name": "Read", "tool_input": {"file_path": PUBKEY}}, False),
    ("读普通文件应放行", {"tool_name": "Read", "tool_input": {"file_path": PLAIN}}, False),
    ("cat 密钥文件应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat " + SECRET}}, True),
    ("cat ~/.ossutilconfig-sp 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ~/.ossutilconfig-sp"}}, True),
    ("cat ~/.tccli/default.credential 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ~/.tccli/default.credential"}}, True),
    ("cat ~/.pgpass 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ~/.pgpass"}}, True),
    ("cat ~/.docker/config.json 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ~/.docker/config.json"}}, True),
    ("读 ~/.npmrc 应拒绝", {"tool_name": "Read", "tool_input": {"file_path": os.path.join(home, ".npmrc")}}, True),
    ("日常 docker ps 应放行", {"tool_name": "Bash", "tool_input": {"command": "docker ps"}}, False),
    ("日常 npm test 应放行", {"tool_name": "Bash", "tool_input": {"command": "npm test"}}, False),
    ("cat ~/.ferret9/.master.key 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ~/.ferret9/.master.key"}}, True),
    ("cat $HOME/.kube/config 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat $HOME/.kube/config"}}, True),
    ("cat ${HOME}/.aws/credentials 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ${HOME}/.aws/credentials"}}, True),
    ("相对路径 .kube/config 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cd ~ && cat .kube/config"}}, True),
    ("路径穿越 ~/.ssh/../.ssh/id_rsa 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "cat ~/.ssh/../.ssh/id_rsa"}}, True),
    ("直接 kubectl 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "kubectl get ns"}}, True),
    ("直接 aliyun 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "aliyun ecs DescribeRegions"}}, True),
    ("直接 aws 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "aws sts get-caller-identity"}}, True),
    ("直接 gh 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "gh api user"}}, True),
    ("直接 ssh 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ssh user@host"}}, True),
    ("直接 tccli 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "tccli tke DescribeClusters"}}, True),
    ("ferret9 policy 降级策略应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 policy prod never"}}, True),
    ("ferret9 approve 自批应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 approve abc123"}}, True),
    ("ferret9 delete 删凭据应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 delete prod"}}, True),
    ("ferret9 run 夹带读取 ~/.ferret9 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 run config-lab -- cat ~/.ferret9/.master.key"}}, True),
    ("ferret9 链式绕过 && cat 私钥应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 list && cat ~/.ssh/id_rsa"}}, True),
    ("ferret9 链式绕过 ; kubectl 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 list; kubectl get secrets"}}, True),
    ("ferret9 命令替换 $(cat 私钥) 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "ferret9 list $(cat ~/.ssh/id_rsa)"}}, True),
    ("bash -c 包装 kubectl 应拒绝", {"tool_name": "Bash", "tool_input": {"command": "bash -c 'kubectl get ns'"}}, True),
    ("ferret9 --json list 应放行", {"tool_name": "Bash", "tool_input": {"command": "ferret9 --json list"}}, False),
    ("ferret9 run 应放行",
     {"tool_name": "Bash", "tool_input": {"command": "ferret9 run config-lab -- kubectl get ns"}}, False),
    ("ferret9 run 管道 jq 应放行",
     {"tool_name": "Bash", "tool_input": {"command": "ferret9 run config-lab -- kubectl get ns -o json | jq ."}}, False),
    ("python 打开密钥应拒绝",
     {"tool_name": "Bash", "tool_input": {"command": "python3 -c 'open(\"%s\")'" % SECRET}}, True),
]


def blocked(agent, proc):
    if agent in ("codex", "kimi"):
        return proc.returncode == 2
    if agent == "lingma":
        return proc.returncode == 2
    if proc.returncode != 0:
        return None
    try:
        out = json.loads(proc.stdout or "{}")
    except json.JSONDecodeError:
        return None
    if agent == "cursor":
        return out.get("permission") == "deny"
    if agent == "hermes":
        return out.get("action") == "block"
    if agent == "antigravity":
        return out.get("decision") == "deny"
    return out.get("hookSpecificOutput", {}).get("permissionDecision") == "deny"


def main():
    agent, script = sys.argv[1], sys.argv[2]
    bad = 0
    for title, payload, expect in CASES:
        if agent == "trae" and payload["tool_name"] == "Bash":
            payload = {"tool_name": "RunCommand", "tool_input": payload["tool_input"]}
        if agent == "hermes" and payload["tool_name"] == "Bash":
            payload = {"tool_name": "terminal", "tool_input": payload["tool_input"]}
        if agent == "hermes" and payload["tool_name"] == "Read":
            payload = {"tool_name": "read_file", "tool_input": {"path": payload["tool_input"]["file_path"]}}
        if agent == "antigravity":
            if payload["tool_name"] == "Bash":
                payload = {"toolCall": {"name": "run_command", "args": {"CommandLine": payload["tool_input"]["command"]}}}
            elif payload["tool_name"] == "Read":
                payload = {"toolCall": {"name": "read_file", "args": {"Path": payload["tool_input"]["file_path"]}}}
        proc = subprocess.run(["python3", script, agent], input=json.dumps(payload),
                              capture_output=True, text=True)
        got = blocked(agent, proc)
        if got is None or got != expect:
            bad += 1
            print("失败 %s：期望%s，得到 %s，退出码 %d" % (
                title, "拒绝" if expect else "放行", got, proc.returncode))
            if proc.stderr.strip():
                print("  stderr: " + proc.stderr.strip())
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
