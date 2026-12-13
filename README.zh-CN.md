# Ferret9

**面向 macOS 开发者与 AI Agent 的零泄露凭据代发器与人工审批防火墙。**

[English](README.md) | [简体中文](README.zh-CN.md)

> **100% 本地运行 · 零遥测 · 零第三方依赖**  
> 全栈使用 Swift 6 与 Apple 原生系统框架（`CryptoKit`、`Security`、`LocalAuthentication`、`SwiftUI`）构建，无任何外部依赖包、不联网上报、不上传云端，整库代码清晰可审计。

Ferret9 让开发者和 AI 编程助手（Cursor、Claude Code、Codex、Antigravity、MCP 客户端等）能够安全执行 `kubectl`、`helm`、`aliyun`、`aws`、`tccli`、`gh`、`ssh`、`ossutil`、`redis-cli` 及 HTTP API 调用，**同时确保明文密钥永远不进入对话上下文、工具日志、Shell 历史或命令行参数**。

---

## 为什么需要 Ferret9？

| AI Agent 使用凭据的典型风险 | Ferret9 的防护机制 |
|---|---|
| Agent 直接读取 `~/.kube/config`、`~/.aws/credentials`、`~/.ssh/id_rsa` 导致密钥进入 LLM 上下文 | **Agent Guard** 在工具调用前拦截 10+ 种 AI 工具对敏感路径与裸 CLI 的直接访问，强制走 `ferret9 run` |
| 命令报错或输出中意外回显 Token / AK / SK | **Broker-First 代发执行**：密钥不出 `ferret9d`，仅注入临时 `0600` 文件/子进程环境变量并在退出即擦除，所有输出经 `Redactor` 实时脱敏 |
| Agent 未经确认执行 `kubectl delete`、`aws s3 rm` 等破坏性操作 | **Touch ID 人工审批防火墙**：按凭据配置 `自动放行` / `写操作审批` / `每次审批`，写操作暂停并在 `Ferret9.app` 弹窗等待人工确认 |
| 失控的 Agent 试图执行 `ferret9 approve` 自批或 `ferret9 policy prod never` 降级策略 | **Daemon 进程鉴权 + Guard 子命令封锁**：批准审批、删除/替换凭据、降低审批等级**仅放行可信 `Ferret9.app`**，CLI 与外部进程一律拒绝并记入 `auth-denied` 审计 |
| 测试凭据连通性时在后台偷偷发请求 | **透明只读探活**：点击「测试」先弹窗展示将要执行的精确只读命令与目标，用户确认后才执行，并展示脱敏输出 |

---

## 核心特性

- **AES-256-GCM 加密本地凭据库**：默认零 `sudo` 用户态运行（`~/.ferret9/vault.f9v`），同时支持 `root` 隔离的 `--system` 系统级模式。
- **原生 SwiftUI macOS 应用**：支持按**类型 / 名称**排序的全宽表格、可折叠右侧详情抽屉、拖拽与多行粘贴导入、可检索的**审计时间线**、**透明连通测试弹窗**、**设置面板（`⌘,`）**与**菜单栏审批 HUD**。
- **内置 10 类 Provider + YAML 零代码扩展**：开箱支持 `kubeconfig`、`aliyun`、`aws`、`tcloud`、`cloudflare`、`feishu`、`github`、`private-key`、`ossutil`、`redis`，并支持在 `~/.config/ferret9/providers/*.yaml` 声明自定义 HTTP Provider。
- **原生 MCP Server & 极速 Swift Guard**：内置 `ferret9 mcp`（JSON-RPC 2.0 stdio）和 `ferret9 guard check <agent>`（~3ms 启动，无需 Python）。
- **加密备份与恢复（`.f9b`）**：在 `Ferret9.app` 设置页（`⌘,`）支持 **PBKDF2-HMAC-SHA256（600,000 次迭代）+ AES-256-GCM** 口令加密导出与跨机恢复。

---

## 快速开始

### 环境要求
- macOS 14.0+（Sonoma 及以上）
- 源码构建需 Swift 6 / Xcode Command Line Tools

### 1. 编译与运行安全测试套件

```bash
bash scripts/test.sh
bash scripts/build.sh
bash scripts/package.sh
```

### 2. 安装并启动零 `sudo` 用户态服务

```bash
ferret9 daemon install
ferret9 doctor
```

### 3. 导入凭据并代发命令

打开 `Ferret9.app`，通过选择文件、拖拽或粘贴导入凭据，并为生产凭据设置审批策略（`写操作审批` 或 `每次审批`）。

随后在终端或 AI Agent 中调用：

```bash
# 查看已纳管凭据列表（仅返回名称、类型、说明、指纹，绝不返回密钥）
ferret9 list

# 代发只读命令
ferret9 run <名称> -- kubectl get pods -n dev

# 代发写操作（策略为 writes/always 时将在 Ferret9.app 弹出 Touch ID 审批）
ferret9 run --reviewed <名称> -- kubectl apply -f deploy.yaml

# 执行只读连通性测试
ferret9 test <名称>

# 查看本地审计日志
ferret9 audit --writes
```

---

## 启用原生 AI Agent 防护（Agent Guard）

为 Cursor、Claude Code、Codex、TRAE、Copilot 等工具一键配置零 Python 的原生 PreToolUse Hook（~3ms 启动）：

```bash
# 查看本机检测到的 AI 工具与防护状态
ferret9 guard status

# 为全部已检测工具一键启用原生 Guard（也可指定单个，如 cursor / claude）
ferret9 guard install all
```

也可以直接在 `Ferret9.app` 设置面板（`⌘,`）中一键启停各工具防护，以及导出/恢复 `.f9b` 加密备份。

---

## MCP Server 配置

在支持 MCP 的客户端中添加：

```json
{
  "mcpServers": {
    "ferret9": {
      "command": "/usr/local/bin/ferret9",
      "args": ["mcp"]
    }
  }
}
```

---

## 文档导航

- [安全策略与威胁模型](SECURITY.md)
- [系统架构设计](docs/ferret9-design.md)
- [凭据格式与探活说明](docs/credential-formats.md)
- [拦截 AI Agent 直读凭据（Agent Guard）](docs/block-direct-credential-reads.md)
- [贡献指南](CONTRIBUTING.md)

## 开源协议

[MIT](LICENSE)
