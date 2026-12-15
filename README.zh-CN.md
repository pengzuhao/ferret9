# Ferret9

**macOS 零泄漏凭据代发器 & 人工审批防火墙。**

[English](README.md) · [简体中文](README.zh-CN.md)

让 Cursor、Claude Code、Codex、Antigravity 和终端脚本正常执行 `kubectl`、`aws`、`aliyun`、`tccli`、`gh`、`glab`、`psql`、`mysql`、`mongosh`、`docker`、`redis-cli`、`ossutil`、`ssh` 以及 45+ 常用云厂商 / AI / SaaS API，**但从头到尾不把任何明文密钥、Token 或私钥暴露给 AI 上下文或临时磁盘。**

---

## 为什么要用 Ferret9？

| 不用 Ferret9 | 使用 Ferret9 v2.0 |
|---|---|
| AI 顺手读取 `~/.kube`、`~/.aws`、`~/.ssh`、`.env`，明文密钥直接进入对话上下文和模型日志 | **原生 Swift Agent Guard（~3 ms）** 拦截 **11 款主流 AI 编程工具** 的直接读密和裸 CLI 调用 |
| Prompt 注入或误操作用 `kubectl config view --raw`、`curl -v` 套取凭据 | **命令安全策略防火墙** 自动拦截套密参数与未授权 HTTP 域名 |
| 删资源、改配置、写数据库等高危操作在无人工确认下直接执行 | **Touch ID 人工审批防火墙**：写操作或受控凭据自动暂停，弹出 `Ferret9.app` 确认框 |
| 各软件凭据目录、格式五花八门，新人不知道怎么导入 | **内置 60 种常用凭据目录（6 大类 × Top 10）**、**透明只读导入向导**、支持 **中文 / English 实时切换** |

---

## 系统架构图

Ferret9 把 **非可信的 AI 执行区**、**加密代发守护进程（ferret9d）** 和 **人工信任边界（Ferret9.app）** 彻底隔离：

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/architecture-zh-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/architecture-zh-light.png">
  <img alt="Ferret9 v2.0 系统架构图" src="docs/diagrams/architecture-zh-light.png">
</picture>

> 交互式图表：在浏览器打开 [docs/diagrams/architecture-zh.html](docs/diagrams/architecture-zh.html)（支持亮/暗模式切换、节点溯源及 SVG/PNG 导出）。

---

## 一次请求的工作流程（`ferret9 run`）

AI 通过 `ferret9 list` 只能看到凭据名称和用途说明；真密钥全程留在 `ferret9d` 内存中，单次调用时注入子进程并在退出时物理清理：

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/request-flow-zh-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/request-flow-zh-light.png">
  <img alt="Ferret9 命令代发与 Touch ID 审批时序图" src="docs/diagrams/request-flow-zh-light.png">
</picture>

> 交互式时序图：[docs/diagrams/request-flow-zh.html](docs/diagrams/request-flow-zh.html)。

---

## 开箱即用：透明导入向导

首次打开 `Ferret9.app` 时不会偷偷扫描、更不会私自入库。引导页会先写清楚全部扫描位置与只读保证，让你逐项勾选后才加密复制进库：

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/workflow-zh-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/diagrams/workflow-zh-light.png">
  <img alt="Ferret9 开箱引导与 Agent Guard 拦截流程图" src="docs/diagrams/workflow-zh-light.png">
</picture>

> 交互式流程图：[docs/diagrams/workflow-zh.html](docs/diagrams/workflow-zh.html)。

后续你还可以随时点开主导航第 3 个顶层菜单 **「凭据目录与格式 (60)」**：查看官方默认路径和格式样例、一键复制模板、或直接点 **「立即导入 →」** 进入对应类型的引导表单；支持任意自定义文件名和目录的配置文件。

---

## 内置 60 种常用凭据（6 大分类 × Top 10）

Ferret9 v2.0 采用两层可扩展适配器架构：**15 个原生 CLI 代发器**（完整解析官方多配置档、命令级读写判断、防套密策略）+ **45 个声明式预设**（33 个 HTTP API 预设 + 12 个环境变量/Token 托管）+ **自定义 YAML 扩展**（`~/.config/ferret9/providers/*.yaml`）。

| 分类 | 内置 Top 10 凭据 |
|---|---|
| **云厂商与基础设施** | AWS (`aws`)、阿里云 (`aliyun`)、腾讯云 (`tccli`)、GCP、Azure、Kubernetes (`kubectl`/`helm`)、SSH 私钥 (`ssh`)、阿里云 OSS (`ossutil`)、Cloudflare (`curl`)、Terraform Cloud |
| **代码、CI/CD 与包管理** | GitHub (`gh`)、GitLab (`glab`/`curl`)、Docker/OCI 仓库 (`docker`/`helm`/`crane`)、npm/pnpm、PyPI/uv、Cargo、Maven/Gradle、Vercel、Fly.io/Railway/Netlify、App Store/Google Play |
| **数据库与中间件** | PostgreSQL (`psql`/`pg_dump`)、MySQL/TiDB (`mysql`/`mysqldump`)、Redis/Valkey (`redis-cli`)、MongoDB (`mongosh`)、ClickHouse、Elasticsearch、Supabase、Snowflake、Kafka、RabbitMQ/NATS |
| **AI 模型与算法平台** | OpenAI、Anthropic (Claude)、Google Gemini、Hugging Face、OpenRouter、DeepSeek、阿里云百炼 (DashScope)、火山引擎 Ark、Weights & Biases、LangSmith / Pinecone |
| **监控、日志与安全** | Grafana、Datadog、Sentry、PostHog、Prometheus、PagerDuty、New Relic、Snyk/SonarQube、HashiCorp Vault、1Password Service Account |
| **办公协同与业务 SaaS** | 飞书/Lark、Slack、钉钉/企业微信、Notion、Linear、Jira/Confluence、Figma、Stripe、Resend/SendGrid、Telegram/Discord Bot |

完整路径、格式与注入方式速查表见 [docs/credential-formats.md](docs/credential-formats.md)。

---

## 核心特性

- **零第三方依赖纯 Swift 6**：直接用 `swiftc` 原生编译（支持 macOS 14+ Apple Silicon 与 Intel），Agent Hook 启动仅 **~3 ms**，完全不依赖 Python 运行时。
- **独立顶层「凭据目录与格式 (60)」菜单**：按岗位与分类检索、看官方默认位置、复制 `.env`/JSON/YAML 模板、一键直达导入表单。
- **原生多语言支持（简体中文 / English）**：顶部栏 `🌐` 按钮、设置页、引导页均可实时切换。
- **11 款 AI 工具原生防护**：支持 **Cursor**、**Claude Code**、**Antigravity**、**Codex CLI**、**Hermes**、**TRAE**、**GitHub Copilot CLI**、**Qoder**、**通义灵码 (Lingma)**、**CodeBuddy**、**Kimi Code**。详见 [docs/block-direct-credential-reads.md](docs/block-direct-credential-reads.md)。
- **管理面与执行面严格隔离**：新增、删除、审批、降级审批策略**只能由人类在 `Ferret9.app` 内操作**，CLI 侧与 Agent Hook 均明确封禁。
- **内置 MCP Server**：执行 `ferret9 mcp` 即可作为标准 stdio MCP 服务向客户端暴露 `list_credentials`、`test_credential`、`run_command`。

---

## 快速上手

### 1. 一键安装（无需 `git clone` 与本地编译）

**方式 A — 一键脚本安装（推荐）**

自动下载最新 Universal 2 发布包（支持 `Apple Silicon` 与 `Intel`）、校验 `SHA256SUMS.txt`、安装 `Ferret9.app` 与 `ferret9` / `ferret9d` 并启动用户态守护进程：

```bash
curl -fsSL https://raw.githubusercontent.com/pengzuhao/ferret9/main/install.sh | bash
```

**方式 B — 从 [GitHub Releases](https://github.com/pengzuhao/ferret9/releases/latest) 直接下载安装包**

- **`Ferret9-<version>.pkg`** — 开箱即用全量 macOS Universal 2 安装包（同时安装 `/Applications/Ferret9.app`、`/usr/local/bin/ferret9` 和 `/usr/local/bin/ferret9d`），装完运行 `ferret9 daemon install` 即可。
- **`Ferret9-<version>-macos.zip`** — 独立 `Ferret9.app` 应用包（拖入 `/Applications` 即可，内部 `Contents/Resources/bin/` 自带 CLI 与 Daemon）。
- **`SHA256SUMS.txt`** — 发布产物 SHA-256 校验文件。

<details>
<summary>从源码编译（仅开发者参考）</summary>

```bash
git clone https://github.com/pengzuhao/ferret9.git
cd ferret9
bash scripts/test.sh
bash scripts/package.sh
```

</details>

### 2. 打开应用并启用 Agent 防护

```bash
open -a Ferret9
ferret9 doctor
```

在 **Ferret9.app** 中：
1. 按 **开箱引导向导** 确认并导入现有本地凭据（或点击主界面的 **导入**）。
2. 打开 **设置 → Agent 防护**，点击一键启用全部已检测到的 AI 工具防护。

### 3. 日常安全调用示例

```bash
# 查看可用凭据名称（只有元数据，无任何明文密钥）
ferret9 list

# 云厂商与 Kubernetes
ferret9 run prod-k8s -- kubectl get pods -n default
ferret9 run prod-aws -- aws sts get-caller-identity
ferret9 run prod-oss -- ossutil ls oss://my-bucket/

# 数据库、GitLab 与镜像仓库
ferret9 run app-pg -- psql -c "SELECT now();"
ferret9 run team-gitlab -- glab mr list
ferret9 run registry-prod -- crane ls registry.example.com/app

# AI 与 SaaS HTTP API（自动注入对应认证 Header）
ferret9 run my-anthropic -- curl -sS https://api.anthropic.com/v1/models
ferret9 run my-openai -- curl -sS https://api.openai.com/v1/models

# 审计与状态诊断
ferret9 audit --limit 20
ferret9 test prod-k8s
```

---

## 相关文档

- [系统架构与安全设计](docs/ferret9-design.md) — 守护进程模型、Touch ID 审批、两层 Adapter 架构与存储布局。
- [60 种凭据格式与目录参考](docs/credential-formats.md) — 15 个原生 CLI 与 45 个声明式预设的官方路径、支持格式与自定义 YAML 规范。
- [Agent Guard 拦截机制（11 款 AI 工具）](docs/block-direct-credential-reads.md) — Hook 拦截路径清单、受管 CLI 范围与本地开发边界说明。
- [AI Agent 使用提示词（Skill）](skills/ferret9/SKILL.md) — 可直接安装给 Agent 的标准工作流规范。

## 开源协议

[MIT](LICENSE)
