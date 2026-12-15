---
name: ferret9
description: Use ferret9 list to select credentials and ferret9 run to execute kubectl, helm, aliyun, aws, tccli, gh, glab, ssh, ossutil, psql, mysql, mongosh, redis-cli, docker, or API curl calls without exposing secrets. Trigger whenever a task needs cluster, cloud, database, registry, DNS, OSS, SSH, or API credentials, or when direct file reads are blocked by Agent Guard.
metadata:
  version: "2.0.0"
---

# Ferret9 v2 Usage Guide for AI Agents

Ferret9 is a zero-leak credential broker and human approval firewall supporting **60 built-in credential types** (15 native CLI brokers + 45 declarative HTTP/Token presets). **Never read credential files directly** from `~/.kube`, `~/.aliyun`, `~/.aws`, `~/.tccli`, `~/.ssh`, `~/.ossutilconfig*`, `~/.pgpass`, `~/.my.cnf`, `~/.docker/config.json`, `~/.config/gh`, `~/.config/glab-cli`, `~/.npmrc`, `~/.pypirc`, `~/.sentryclirc`, `~/.vault-token`, `~/.ferret9`, or shell RC files.

## Standard Workflow

1. **Discover credentials** (metadata only, no secrets):
   ```bash
   ferret9 list
   ```
   Match the exact `<name>` by its `kind` and `detail` description. If multiple credentials match or the target environment (dev/pre/prod) is ambiguous, ask the user before executing.

2. **Execute commands through the broker**:
   ```bash
   ferret9 run <name> -- <command...>
   ```
   Examples (Native CLIs):
   - Kubernetes / Helm: `ferret9 run prod-k8s -- kubectl get pods -n dev`
   - Aliyun CLI: `ferret9 run ali-dns -- aliyun ecs DescribeRegions`
   - AWS CLI: `ferret9 run aws-prod -- aws sts get-caller-identity`
   - Tencent Cloud: `ferret9 run tc-main -- tccli sts GetCallerIdentity`
   - GitHub / GitLab CLI: `ferret9 run gh-ops -- gh api user` / `ferret9 run gl-ops -- glab mr list`
   - OCI / Docker Registry: `ferret9 run reg-prod -- crane ls registry.example.com/app`
   - PostgreSQL / MySQL / MongoDB / Redis: `ferret9 run app-pg -- psql -c "SELECT now();"` / `ferret9 run app-redis -- redis-cli PING`
   - SSH / OSS: `ferret9 run bastion-key -- ssh user@host uptime` / `ferret9 run oss-prod -- ossutil ls oss://bucket/`

   Examples (HTTP API Presets via `curl`, auto-injects auth headers + checks host allowlist):
   - AI APIs (OpenAI / Anthropic / Gemini): `ferret9 run my-anthropic -- curl -sS https://api.anthropic.com/v1/models`
   - Cloudflare / Feishu / Stripe / Sentry: `ferret9 run cf-prod -- curl -sS https://api.cloudflare.com/client/v4/zones`

3. **Write / mutating operations**:
   - Confirm with the user before running mutating commands (`kubectl apply/delete/patch`, `aws s3 rm`, database writes, etc.).
   - If the credential's approval policy is `writes` or `always`, `ferret9 run` pauses and displays a Touch ID approval banner in `Ferret9.app`. Wait for the human to approve — **do not attempt to approve or change policies via CLI**.
   - When `FERRET9_REQUIRE_REVIEW=1` is enabled, include `--reviewed` only after explicit user confirmation:
     ```bash
     ferret9 run --reviewed <name> -- kubectl apply -f deploy.yaml
     ```

4. **Read-only diagnostics & audit**:
   - Check daemon health: `ferret9 doctor`
   - Run read-only connectivity probe: `ferret9 test <name>`
   - Inspect audit history: `ferret9 audit --limit 20` or `ferret9 audit --writes`

## Rules & Boundaries

- **Do not bypass Ferret9**: Never invoke bare `kubectl`, `helm`, `aliyun`, `aws`, `tccli`, `gh`, `glab`, `ssh`, `ossutil`, `redis-cli`, or read protected dotfiles directly.
- **Management operations belong to the human in `Ferret9.app`**: Adding, replacing, deleting credentials, approving pending actions, installing hooks, and lowering approval policies are restricted to `Ferret9.app` and blocked by both Agent Guard and `ferret9d`.
- **Do not extract secrets**: Commands like `kubectl config view --raw`, `mysql -p...`, `redis-cli CONFIG GET requirepass`, or `curl -v` / `--trace` are intentionally blocked by broker policies, and `Redactor` blocks any output containing vault secrets.
