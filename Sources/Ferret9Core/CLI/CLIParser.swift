import Foundation

public enum CLICommand: Equatable, Sendable {
    case help
    case version
    case doctor
    case list
    case inspectFile(path: String)
    case inspectStdin(label: String)
    case test(name: String)
    case addFile(name: String, path: String, approval: ApprovalPolicy)
    case addStdin(name: String, label: String, approval: ApprovalPolicy)
    case addBatch
    case rename(name: String, detail: String)
    case setApproval(name: String, policy: ApprovalPolicy)
    case replaceFile(name: String, path: String, candidate: String?)
    case replaceStdin(name: String, label: String, candidate: String?)
    case delete(name: String)
    case run(name: String, reviewed: Bool, timeoutSeconds: TimeInterval, command: [String])
    case audit(limit: Int, credential: String?, session: String?, onlyWrites: Bool)
    case approvalsList
    case approve(id: String)
    case deny(id: String, reason: String?)
    case migrateFromV1(sourceDir: String, targetRoot: String, overwrite: Bool, dryRun: Bool)
    case guardCheck(agent: String)
    case guardStatus
    case guardInstall(agent: String)
    case guardUninstall(agent: String)
    case mcp
    case daemonInstall
    case daemonUninstall
    case unlock
    case lock
}

public struct ParsedCLI: Equatable, Sendable {
    public var socketPath: String
    public var jsonOutput: Bool
    public var command: CLICommand

    public init(socketPath: String, jsonOutput: Bool = false, command: CLICommand) {
        self.socketPath = socketPath
        self.jsonOutput = jsonOutput
        self.command = command
    }
}

public enum CLIParser {
    public static func parse(_ rawArgs: [String], defaultSocket: String = Ferret9Paths.defaultSocketPath()) throws -> ParsedCLI {
        var socketPath = defaultSocket
        var jsonOutput = false
        var args = rawArgs

        while let token = args.first {
            if token == "--" { break }
            if token == "--socket" {
                guard args.count >= 2 else { throw Ferret9Error.invalid("--socket 缺少路径参数") }
                socketPath = args[1]
                args.removeSubrange(0...1)
                continue
            }
            if token.hasPrefix("--socket=") {
                socketPath = String(token.dropFirst("--socket=".count))
                args.removeFirst()
                continue
            }
            if token == "--json" {
                jsonOutput = true
                args.removeFirst()
                continue
            }
            break
        }

        guard let sub = args.first else {
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .help)
        }
        let rest = Array(args.dropFirst())

        switch sub {
        case "-h", "--help", "help":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .help)
        case "-v", "--version", "version":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .version)
        case "doctor":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .doctor)
        case "mcp":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .mcp)
        case "list":
            guard rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 list") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .list)

        case "inspect":
            guard !rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 inspect <文件|-> [标签]") }
            if rest[0] == "-" {
                return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .inspectStdin(label: rest.count > 1 ? rest[1] : "stdin"))
            }
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 inspect <文件>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .inspectFile(path: rest[0]))

        case "paste":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .inspectStdin(label: rest.first ?? "clipboard"))

        case "test":
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 test <名称>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .test(name: rest[0]))

        case "add":
            let (approval, pos) = try parseApprovalFlag(rest)
            guard pos.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 add [--approval never|writes|always] <名称> <文件>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .addFile(name: pos[0], path: pos[1], approval: approval))

        case "add-paste":
            let (approval, pos) = try parseApprovalFlag(rest)
            guard pos.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 add-paste [--approval never|writes|always] <名称> <标签>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .addStdin(name: pos[0], label: pos[1], approval: approval))

        case "add-batch":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .addBatch)

        case "rename":
            guard rest.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 rename <名称> <说明>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .rename(name: rest[0], detail: rest[1]))

        case "policy":
            guard rest.count == 2, let policy = ApprovalPolicy(rawValue: rest[1]) else {
                throw Ferret9Error.invalid("用法：ferret9 policy <名称> <never|writes|always>")
            }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .setApproval(name: rest[0], policy: policy))

        case "replace":
            let (cand, pos) = parseCandidateFlag(rest)
            guard pos.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 replace [--candidate <候选名>] <名称> <文件>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .replaceFile(name: pos[0], path: pos[1], candidate: cand))

        case "replace-paste":
            let (cand, pos) = parseCandidateFlag(rest)
            guard pos.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 replace-paste [--candidate <候选名>] <名称> <标签>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .replaceStdin(name: pos[0], label: pos[1], candidate: cand))

        case "delete":
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 delete <名称>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .delete(name: rest[0]))

        case "run":
            return try parseRun(rest, socketPath: socketPath, jsonOutput: jsonOutput)

        case "audit":
            return try parseAudit(rest, socketPath: socketPath, jsonOutput: jsonOutput)

        case "approvals":
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .approvalsList)

        case "approve":
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 approve <审批ID>") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .approve(id: rest[0]))

        case "deny":
            guard !rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 deny <审批ID> [原因]") }
            let reason = rest.count > 1 ? rest.dropFirst().joined(separator: " ") : nil
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .deny(id: rest[0], reason: reason))

        case "migrate":
            return try parseMigrate(rest, socketPath: socketPath, jsonOutput: jsonOutput)

        case "guard":
            if rest.first == "status" {
                return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .guardStatus)
            }
            if rest.first == "install" {
                let target = rest.count >= 2 ? rest[1] : "all"
                return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .guardInstall(agent: target))
            }
            if rest.first == "uninstall" {
                guard rest.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 guard uninstall <agent|all>") }
                return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .guardUninstall(agent: rest[1]))
            }
            guard rest.count == 2, rest[0] == "check" else {
                throw Ferret9Error.invalid("用法：ferret9 guard <check <agent>|status|install [agent|all]|uninstall <agent|all>>")
            }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .guardCheck(agent: rest[1]))

        case "daemon":
            if rest.first == "install" {
                return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .daemonInstall)
            }
            if rest.first == "uninstall" {
                return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .daemonUninstall)
            }
            throw Ferret9Error.invalid("用法：ferret9 daemon <install|uninstall>")

        case "unlock":
            guard rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 unlock（交互式输入 6 位动态码）") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .unlock)

        case "lock":
            guard rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 lock") }
            return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .lock)

        default:
            throw Ferret9Error.invalid("未知子命令：\(sub)。运行 ferret9 --help 查看用法")
        }
    }

    private static func parseApprovalFlag(_ args: [String]) throws -> (ApprovalPolicy, [String]) {
        var policy: ApprovalPolicy = .never
        var pos: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "--approval", i + 1 < args.count {
                guard let parsed = ApprovalPolicy(rawValue: args[i + 1]) else {
                    throw Ferret9Error.invalid("--approval 只能是 never / writes / always")
                }
                policy = parsed
                i += 2
            } else {
                pos.append(args[i])
                i += 1
            }
        }
        return (policy, pos)
    }

    private static func parseCandidateFlag(_ args: [String]) -> (String?, [String]) {
        var cand: String?
        var pos: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "--candidate", i + 1 < args.count {
                cand = args[i + 1]
                i += 2
            } else {
                pos.append(args[i])
                i += 1
            }
        }
        return (cand, pos)
    }

    private static func parseRun(_ rest: [String], socketPath: String, jsonOutput: Bool) throws -> ParsedCLI {
        guard let cut = rest.firstIndex(of: "--") else {
            throw Ferret9Error.invalid("用法：ferret9 run [--reviewed] [--timeout <秒>] <名称> -- <命令> [参数...]")
        }
        let before = Array(rest[..<cut])
        let command = Array(rest[(cut + 1)...])
        guard !command.isEmpty else {
            throw Ferret9Error.invalid("用法：ferret9 run [--reviewed] <名称> -- <命令> [参数...]")
        }

        var reviewed = false
        var timeout = BrokerExecutor.defaultTimeoutSeconds
        var socket = socketPath
        var positional: [String] = []

        var i = 0
        while i < before.count {
            let arg = before[i]
            if arg == "--reviewed" {
                reviewed = true
                i += 1
            } else if arg == "--timeout", i + 1 < before.count {
                guard let seconds = TimeInterval(before[i + 1]), seconds > 0 else {
                    throw Ferret9Error.invalid("--timeout 必须为正数秒")
                }
                timeout = seconds
                i += 2
            } else if arg == "--socket", i + 1 < before.count {
                socket = before[i + 1]
                i += 2
            } else if arg.hasPrefix("-") {
                throw Ferret9Error.invalid("run 不支持参数：\(arg)")
            } else {
                positional.append(arg)
                i += 1
            }
        }

        guard positional.count == 1 else {
            throw Ferret9Error.invalid("用法：ferret9 run [--reviewed] [--timeout <秒>] <名称> -- <命令> [参数...]")
        }

        return ParsedCLI(
            socketPath: socket,
            jsonOutput: jsonOutput,
            command: .run(name: positional[0], reviewed: reviewed, timeoutSeconds: timeout, command: command)
        )
    }

    private static func parseAudit(_ rest: [String], socketPath: String, jsonOutput: Bool) throws -> ParsedCLI {
        var limit = 50
        var cred: String?
        var sess: String?
        var onlyWrites = false
        var i = 0
        while i < rest.count {
            let arg = rest[i]
            if arg == "--limit", i + 1 < rest.count {
                limit = Int(rest[i + 1]) ?? 50
                i += 2
            } else if arg == "--credential", i + 1 < rest.count {
                cred = rest[i + 1]
                i += 2
            } else if arg == "--session", i + 1 < rest.count {
                sess = rest[i + 1]
                i += 2
            } else if arg == "--writes" {
                onlyWrites = true
                i += 1
            } else {
                throw Ferret9Error.invalid("audit 不支持参数：\(arg)")
            }
        }
        return ParsedCLI(socketPath: socketPath, jsonOutput: jsonOutput, command: .audit(limit: limit, credential: cred, session: sess, onlyWrites: onlyWrites))
    }

    private static func parseMigrate(_ rest: [String], socketPath: String, jsonOutput: Bool) throws -> ParsedCLI {
        var sourceDir = Ferret9Paths.systemRoot.path
        var targetRoot = Ferret9Paths.userRoot.path
        var overwrite = false
        var dryRun = false
        var i = 0
        while i < rest.count {
            let arg = rest[i]
            if arg == "--from-v1" {
                if i + 1 < rest.count && !rest[i + 1].hasPrefix("-") {
                    sourceDir = rest[i + 1]
                    i += 2
                } else {
                    i += 1
                }
            } else if arg == "--target", i + 1 < rest.count {
                targetRoot = rest[i + 1]
                i += 2
            } else if arg == "--overwrite" {
                overwrite = true
                i += 1
            } else if arg == "--dry-run" {
                dryRun = true
                i += 1
            } else {
                throw Ferret9Error.invalid("migrate 不支持参数：\(arg)")
            }
        }
        return ParsedCLI(
            socketPath: socketPath,
            jsonOutput: jsonOutput,
            command: .migrateFromV1(sourceDir: sourceDir, targetRoot: targetRoot, overwrite: overwrite, dryRun: dryRun)
        )
    }

    public static let usageText = """
    ferret9 \(Ferret9Paths.version) — Zero-Leak Credential Broker & Approval Firewall for macOS & AI Agents

    用法:
      ferret9 [--socket <路径>] [--json] <子命令> [参数...]

    日常查询与代发:
      list                                                 列出已纳管凭据摘要（不含密钥）
      run [--reviewed] [--timeout <秒>] <名称> -- <命令...> 在 ferret9d 内安全代发官方 CLI
      test <名称>                                          探测指定凭据连通性
      audit [--limit N] [--credential 名称] [--writes]      查询审计日志
      approvals / approve <ID> / deny <ID>                 查看或处理待审批写操作
      unlock / lock                                        输入动态码解锁 / 立即锁定 Ferret9
      doctor                                               检查服务、加密 Vault、Socket 与自检状态

    凭据管理:
      inspect <文件|-> [标签]                               本地分析凭据候选
      add [--approval never|writes|always] <名称> <文件>    导入凭据至 AES-256-GCM 加密库
      add-paste [--approval ...] <名称> <标签>              从 stdin 导入
      add-batch                                            从 stdin 批量导入
      rename <名称> <说明>                                  更新说明
      policy <名称> <never|writes|always>                  设置凭据审批策略
      replace [--candidate <候选名>] <名称> <文件>          替换凭据密钥内容
      delete <名称>                                        删除库记录（不动源文件）

    AI Agent 集成与迁移:
      mcp                                                  启动 stdio MCP Server
      guard check <agent>                                  内置 Agent 守卫检查（无需 Python）
      migrate --from-v1 [源目录] [--overwrite] [--dry-run]  从 v0.x/v1 无损迁移至 v2 加密库
      daemon <install|uninstall>                           安装或移除零 sudo 用户态 LaunchAgent
    """
}
