# Ferret9

macOS 本机凭据库与 CLI 代发工具。菜单栏 App、命令行和 launchd 拉起的服务共用一个 Unix socket；清单只含摘要与指纹，密钥材料不暴露在命令参数中。

```bash
ferret9 list
ferret9 run <名称> -- kubectl get ns
ferret9 run <名称> -- aws sts get-caller-identity
ferret9 doctor
```

写操作建议显式加 `--reviewed`（设置 `FERRET9_REQUIRE_REVIEW=1` 时将强制拒绝未审核的写操作）；每次代发均记录结构化审计日志。

## 组件与安全边界

| 组件 | 位置 | 运行身份 / 权限 |
|------|------|-----------------|
| App | `/Applications/Ferret9.app` | 当前登录用户 |
| 命令行 | `/usr/local/bin/ferret9` | 当前登录用户（root 拥有、不可被普通用户篡改） |
| 服务 | `/Library/PrivilegedHelperTools/ferret9-service` | `_ferret9`（系统隐藏账号），由 `com.ferret9.service` 拉起 |
| 记录与服务审计 | `/var/db/ferret9/`（含 `grants/`、`audit/`） | `_ferret9`，目录模式 `0700`，文件 `0600` |
| socket | `/var/run/ferret9.sock` | launchd 以 root 创建后交给服务 |
| 客户端审计 | `~/.ferret9/audit/<当天>.jsonl` | 当前登录用户，目录 `0700`，文件 `0600` |

`/usr/local/bin/coffer` 为指向 `ferret9` 的兼容软链。

- **调用方进程校验**：服务端对 `.material` 请求同时校验 `getpeereid`、`LOCAL_PEERPID`/`LOCAL_PEERTOKEN` 与代码签名 / 受信任二进制路径（`/usr/local/bin/ferret9` 等），拦截任意脚本或未授权进程直接读取密钥，并在 `/var/db/ferret9/audit/` 落盘服务端审计。
- **单次管理员授权票据**：`add`、`rename`、`replace`、`delete` 仅弹一次系统管理员授权，在 `0700` 的 `/var/db/ferret9/grants/` 原子写入绑定调用方 UID 与使用次数的短效票据，消费完毕立即销毁，过期自动清理。
- **CLI 本地读取、服务端解析**：`inspect`、`add`、`replace` 由 CLI 在当前用户权限下读取本地文件后以内联方式送服务解析，避免 `_ferret9` 无权读取家目录文件或越权探测路径。

## 一次 `run` 的执行链

| 类型 | `--` 后面的命令 | 凭据传递与策略 |
|------|----------------|----------------|
| kubeconfig | `kubectl` | `0600` 临时文件 `--kubeconfig`；禁止 `kubectl config view --raw` |
| aliyun | `aliyun` | `0600` 临时文件 `--config-path` |
| aws | `aws` | `AWS_SHARED_CREDENTIALS_FILE` + `AWS_CONFIG_FILE=/dev/null` |
| cloudflare | `curl` | `curl --config` 注入 Bearer 头；仅允许发往 `*.cloudflare.com`，禁止 `-v`/`--trace`/`-K` |
| feishu | `curl` | 自动换票后经 `curl --config` 注入；仅允许发往飞书/Lark 官方域名 |
| private-key | `ssh` 或 `ssh-keygen` | `-i` 或 `-f` 指向 `0600` 临时文件（`IdentitiesOnly=yes`） |
| github | `gh` | 环境变量 `GH_TOKEN`（不写临时文件） |
| tcloud | `tccli` | 环境变量 `TENCENTCLOUD_SECRET_ID` / `TENCENTCLOUD_SECRET_KEY`（不写临时文件） |
| ossutil、redis | 暂不支持代发 | `run` 直接拒绝 |

- **并发管道排空与流分离**：并发读取 stdout/stderr（避免大输出 64KB 管道死锁），保持 stdout/stderr 分离以兼容 `| jq` 等管道，支持 `--timeout <秒>` 超时终止与 `SIGINT`/`SIGTERM` 临时文件覆写清理。
- **输出拦截与脱敏**：清理子进程中残留的各类云厂商环境变量；若输出命中当前凭据密钥（含 kubeconfig 内嵌 token/key、PEM 私钥片段、飞书临时票）或敏感正则，整段拦截。

## 命令行

```bash
ferret9 list
ferret9 inspect <文件>
ferret9 inspect - [标签]
ferret9 paste [标签]
ferret9 add <名称> <文件>
ferret9 add-paste <名称> <标签>
ferret9 add-batch
ferret9 rename <名称> <说明>
ferret9 replace [--candidate <候选名>] <名称> <文件>
ferret9 replace-paste [--candidate <候选名>] <名称> <标签>
ferret9 delete <名称>
ferret9 test <名称>
ferret9 run [--reviewed] [--timeout <秒>] <名称> -- <命令> [参数...]
ferret9 doctor
ferret9 --version
ferret9 --help
```

全局参数 `--socket <路径>` 须放在子命令之前；`--` 之后的参数原样透传给目标命令。

## Skill 与守卫

```bash
bash scripts/install-guard.sh
```

守卫（`scripts/guard.py`）解析管道与链式命令（`&&`/`||`/`;`/`|`）、命令替换（`$(...)`/反引号）、`$HOME`/`${HOME}`/相对路径与常见 shell 包装器，阻止直接读取家目录凭据文件或绕过 `ferret9` 直接调用云/集群 CLI。

## 构建、测试与卸载

项目采用标准 SwiftPM（`Package.swift`，零第三方依赖，Swift 6 模块化分包：`Ferret9Core` / `Ferret9Service` / `Ferret9CLI` / `Ferret9App`）。

```bash
# 运行全部 Swift Testing 用例与全套 Agent 守卫测试
bash scripts/test.sh

# 编译 release 二进制到 build/bin
bash scripts/build.sh build/bin

# 打包 .pkg 与 Ferret9.app（可选配置 DEVELOPER_ID_APP / DEVELOPER_ID_INSTALLER 签名）
bash scripts/package.sh

# 卸载（默认保留 /var/db/ferret9；加 --purge-data 一并清空）
sudo bash scripts/uninstall.sh
```

版本号维护在 [Sources/Ferret9Core/Protocol.swift](Sources/Ferret9Core/Protocol.swift) 的 `Ferret9Paths.version`。
