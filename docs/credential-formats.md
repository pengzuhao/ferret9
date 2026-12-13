# Supported Credential Formats & Probes (v2)

Ferret9 v2 stores all credentials inside the AES-256-GCM encrypted vault (`~/.ferret9/vault.f9v` in user mode, or `/var/db/ferret9/vault.f9v` in `--system` mode). **Runtime execution never re-reads plaintext files from `$HOME`**; `ferret9d` injects decrypted secrets strictly into short-lived `0600` temp files or scoped child environment variables and immediately shreds/unlinks them when the command exits.

## Built-in Providers

| Kind | Recognized Inputs | Broker Injection (`ferret9 run`) | Transparent Read-Only Probe (`ferret9 test` / App) |
|---|---|---|---|
| `kubeconfig` | Kubeconfig YAML (multi-context supported) | Ephemeral `0600` `KUBECONFIG` file | `kubectl get --raw /version --request-timeout=8s` (network, read-only) |
| `aliyun` | `~/.aliyun/config.json*` (per-profile extraction) | Ephemeral `0600` `config.json` via `--config-path` / `HOME` isolation | `aliyun ecs DescribeRegions` (network, read-only) |
| `aws` | AWS INI credentials / `AKIA`+secret pairs | Ephemeral `0600` `AWS_SHARED_CREDENTIALS_FILE` & `AWS_CONFIG_FILE` | `aws sts get-caller-identity` (network, read-only) |
| `tcloud` | Tencent Cloud `SecretId`/`SecretKey` JSON/INI | Ephemeral `0600` `tccli` config (`--profile`) | `tccli sts GetCallerIdentity` (network, read-only) |
| `cloudflare` | `api-token` YAML/JSON/INI | Injects `Authorization: Bearer` header for `api.cloudflare.com` `curl` calls | `GET https://api.cloudflare.com/client/v4/user/tokens/verify` (network, read-only) |
| `feishu` | `app_id` + `app_secret` JSON/YAML | Exchanges short-lived `tenant_access_token` inside `ferret9d` for `open.feishu.cn` `curl` calls | `POST auth/v3/tenant_access_token/internal` + `GET bot/v3/info` (network, read-only) |
| `github` | `ghp_` / `github_pat_` / `gho_` tokens | Scoped `GH_TOKEN` / `GITHUB_TOKEN` env var | `gh api user` (network, read-only) |
| `private-key` | PEM OpenSSH / RSA / Ed25519 private keys | Ephemeral `0600` key file injected via `ssh -i` | Local `ssh-keygen -lf <tmp>` fingerprint verification (offline, zero network) |
| `ossutil` | `.ossutilconfig` INI | Ephemeral `0600` config passed via `-c` | Local required-field & endpoint validation (offline, zero network) |
| `redis` | Redis URI / host+port+password config | Scoped `REDISCLI_AUTH` env + connection flags | Local required-field & host/port validation (offline, zero network) |

## Declarative Custom Providers (Zero Code)

Add YAML files under `~/.config/ferret9/providers/*.yaml` to support internal HTTP APIs or SaaS tokens without recompiling Ferret9:

- Define `kind`, `display_name`, detection `keys`, allowed `hosts` (strict host allowlist prevents token exfiltration to arbitrary URLs), and `auth_header` injection template.
- Restart `ferret9d` (or check `ferret9 doctor`) to verify `customProviderCount`.
