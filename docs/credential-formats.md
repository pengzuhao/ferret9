# Supported Credential Formats & Probes (v2)

Ferret9 v2 stores all credentials inside the AES-256-GCM encrypted vault (`~/.ferret9/vault.f9v` in user mode, or `/var/db/ferret9/vault.f9v` in `--system` mode). **Runtime execution never re-reads plaintext files from `$HOME`**; `ferret9d` injects decrypted secrets strictly into short-lived `0600` temp files or scoped child environment variables and immediately shreds/unlinks them when the command exits.

Any custom filename or directory path can be imported—the paths listed below are standard CLI defaults for quick discovery.

## Built-in Providers

| Kind | Official Default Path | Recognized Formats | Broker Injection (`ferret9 run`) | Transparent Read-Only Probe (`ferret9 test` / App) |
|---|---|---|---|---|
| `kubeconfig` | `~/.kube/config` | Standard Kubeconfig YAML (multi-context supported) | Ephemeral `0600` `KUBECONFIG` file | `kubectl get --raw /version --request-timeout=8s` (network, read-only) |
| `aliyun` | `~/.aliyun/config.json` | Official `config.json` (per-profile), flat JSON, or `.env` | Ephemeral `0600` `config.json` via `--config-path` | `aliyun ecs DescribeRegions` (network, read-only) |
| `aws` | `~/.aws/credentials` | Official INI credentials or `.env` (`AWS_ACCESS_KEY_ID/SECRET`) | Ephemeral `0600` `AWS_SHARED_CREDENTIALS_FILE` & `AWS_CONFIG_FILE` | `aws sts get-caller-identity` (network, read-only) |
| `tcloud` | `~/.tccli/*.credential` | Tencent Cloud `SecretId`/`SecretKey` JSON or `.env` | Scoped `TENCENTCLOUD_SECRET_ID` / `TENCENTCLOUD_SECRET_KEY` env | `tccli sts GetCallerIdentity` (network, read-only) |
| `github` | `~/.config/gh/hosts.yml` | Official `hosts.yml` (`oauth_token`), `GH_TOKEN=` `.env`, or `ghp_`/`github_pat_`/`gho_` tokens | Scoped `GH_TOKEN` env var | `gh api user` (network, read-only) |
| `private-key` | `~/.ssh/id_ed25519` / `id_rsa` | PEM OpenSSH / RSA / Ed25519 private keys | Ephemeral `0600` key file injected via `ssh -i` | Local `ssh-keygen -lf <tmp>` fingerprint verification (offline, zero network) |
| `ossutil` | `~/.ossutilconfig` | `.ossutilconfig` INI (`[Credentials]` / `[default]`) or `.env` (`OSS_ACCESS_KEY_ID/SECRET`) | Ephemeral `0600` config passed via `--config-file` | Local required-field & endpoint validation (offline, zero network) |
| `cloudflare` | *(no fixed local file)* | `CLOUDFLARE_API_TOKEN` `.env`, flat JSON (`api_token`), YAML, or raw token | Injects `Authorization: Bearer` header for `*.cloudflare.com` `curl` calls | `GET https://api.cloudflare.com/client/v4/user/tokens/verify` (network, read-only) |
| `feishu` | *(no fixed local file)* | JSON (`app_id` + `app_secret`) or `.env` (`FEISHU_APP_ID` / `FEISHU_APP_SECRET`) | Exchanges short-lived `tenant_access_token` inside `ferret9d` for `open.feishu.cn` `curl` calls | `POST auth/v3/tenant_access_token/internal` + `GET bot/v3/info` (network, read-only) |
| `redis` | *(no fixed local file)* | `redis://` / `rediss://` URI, or `.env` (`REDIS_HOST/PORT/PASSWORD`) | Scoped `REDISCLI_AUTH` env + connection flags | Local required-field & host/port validation (offline, zero network) |

## Quick Paste & CLI Examples

In `Ferret9.app` (**Import → By Type**), you can fill fields directly without memorizing any file syntax, or click **格式说明** for an interactive template reference. For **Paste** or `ferret9 add` / `ferret9 add-paste`:

- **GitHub (`hosts.yml` or token)**:
  ```yaml
  github.com:
      user: your-username
      oauth_token: gho_example_token_1234567890
  ```
- **Redis URI / `.env`**:
  ```text
  redis://:your-password@redis.example.com:6379/0
  ```
  or
  ```env
  REDIS_HOST=redis.example.com
  REDIS_PORT=6379
  REDIS_PASSWORD=your-password
  ```
- **Aliyun OSS (`.ossutilconfig` or `.env`)**:
  ```ini
  [default]
  accessKeyID=LTAI...
  accessKeySecret=...
  region=cn-hangzhou
  endpoint=oss-cn-hangzhou.aliyuncs.com
  ```
- **Cloudflare (`.env` / JSON)**: `CLOUDFLARE_API_TOKEN=...` or `{"api_token":"..."}`
- **Feishu (JSON / `.env`)**: `{"app_id":"cli_...","app_secret":"..."}` or `FEISHU_APP_ID=...` + `FEISHU_APP_SECRET=...`
- **CLI import**: `ferret9 add prod-kube ~/.kube/config` or `pbpaste | ferret9 add-paste my-redis redis.env`

## Declarative Custom Providers (Zero Code)

Add YAML files under `~/.config/ferret9/providers/*.yaml` to support internal HTTP APIs or SaaS tokens without recompiling Ferret9:

```yaml
kind: stripe
binary: curl
secret_field: api_key
allowed_hosts: api.stripe.com
header_template: "Authorization: Bearer {{secret}}"
```

- `allowed_hosts` enforces a strict destination allowlist so secrets can never be sent to arbitrary URLs.
- Restart `ferret9d` (or run `ferret9 doctor`) to verify the loaded custom provider count.
