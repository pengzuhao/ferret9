import Foundation

/// Parsed CLI command — strictly stops consuming Ferret9 options at `--` so
/// flags belonging to the wrapped command (like `--socket` or `--reviewed`) are never stolen.
public enum CLICommand: Equatable, Sendable {
    case help
    case version
    case doctor
    case list
    case inspectFile(path: String)
    case inspectStdin(label: String)
    case test(name: String)
    case addFile(name: String, path: String)
    case addStdin(name: String, label: String)
    case addBatch
    case rename(name: String, detail: String)
    case replaceFile(name: String, path: String, candidate: String?)
    case replaceStdin(name: String, label: String, candidate: String?)
    case delete(name: String)
    case run(name: String, reviewed: Bool, timeoutSeconds: TimeInterval, command: [String])
}

public struct ParsedCLI: Equatable, Sendable {
    public var socketPath: String
    public var command: CLICommand

    public init(socketPath: String, command: CLICommand) {
        self.socketPath = socketPath
        self.command = command
    }
}

public enum CLIParser {
    public static func parse(_ rawArgs: [String]) throws -> ParsedCLI {
        var socketPath = Ferret9Paths.socket
        var args = rawArgs

        // Only parse leading global flags BEFORE the subcommand or `--`.
        while let token = args.first {
            if token == "--" { break }
            if token == "--socket" {
                guard args.count >= 2 else {
                    throw Ferret9Error.invalid("--socket 缺少路径参数")
                }
                socketPath = args[1]
                args.removeSubrange(0...1)
                continue
            }
            if token.hasPrefix("--socket=") {
                socketPath = String(token.dropFirst("--socket=".count))
                args.removeFirst()
                continue
            }
            // Stop global scanning once we hit the subcommand.
            break
        }

        guard let sub = args.first else {
            return ParsedCLI(socketPath: socketPath, command: .help)
        }
        let rest = Array(args.dropFirst())

        switch sub {
        case "-h", "--help", "help":
            return ParsedCLI(socketPath: socketPath, command: .help)

        case "-v", "--version", "version":
            return ParsedCLI(socketPath: socketPath, command: .version)

        case "doctor":
            return ParsedCLI(socketPath: socketPath, command: .doctor)

        case "list":
            guard rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 list") }
            return ParsedCLI(socketPath: socketPath, command: .list)

        case "inspect":
            guard !rest.isEmpty else { throw Ferret9Error.invalid("用法：ferret9 inspect <文件|-> [标签]") }
            if rest[0] == "-" {
                let label = rest.count > 1 ? rest[1] : "stdin"
                return ParsedCLI(socketPath: socketPath, command: .inspectStdin(label: label))
            }
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 inspect <文件>") }
            return ParsedCLI(socketPath: socketPath, command: .inspectFile(path: rest[0]))

        case "paste":
            let label = rest.first ?? "clipboard"
            return ParsedCLI(socketPath: socketPath, command: .inspectStdin(label: label))

        case "test":
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 test <名称>") }
            return ParsedCLI(socketPath: socketPath, command: .test(name: rest[0]))

        case "add":
            guard rest.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 add <名称> <文件>") }
            return ParsedCLI(socketPath: socketPath, command: .addFile(name: rest[0], path: rest[1]))

        case "add-paste":
            guard rest.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 add-paste <名称> <标签>") }
            return ParsedCLI(socketPath: socketPath, command: .addStdin(name: rest[0], label: rest[1]))

        case "add-batch":
            return ParsedCLI(socketPath: socketPath, command: .addBatch)

        case "rename":
            guard rest.count == 2 else { throw Ferret9Error.invalid("用法：ferret9 rename <名称> <说明>") }
            return ParsedCLI(socketPath: socketPath, command: .rename(name: rest[0], detail: rest[1]))

        case "replace":
            var candidate: String?
            var pos: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--candidate", i + 1 < rest.count {
                    candidate = rest[i + 1]
                    i += 2
                } else {
                    pos.append(rest[i])
                    i += 1
                }
            }
            guard pos.count == 2 else {
                throw Ferret9Error.invalid("用法：ferret9 replace [--candidate <候选名>] <名称> <文件>")
            }
            return ParsedCLI(socketPath: socketPath, command: .replaceFile(name: pos[0], path: pos[1], candidate: candidate))

        case "replace-paste":
            var candidate: String?
            var pos: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--candidate", i + 1 < rest.count {
                    candidate = rest[i + 1]
                    i += 2
                } else {
                    pos.append(rest[i])
                    i += 1
                }
            }
            guard pos.count == 2 else {
                throw Ferret9Error.invalid("用法：ferret9 replace-paste [--candidate <候选名>] <名称> <标签>")
            }
            return ParsedCLI(socketPath: socketPath, command: .replaceStdin(name: pos[0], label: pos[1], candidate: candidate))

        case "delete":
            guard rest.count == 1 else { throw Ferret9Error.invalid("用法：ferret9 delete <名称>") }
            return ParsedCLI(socketPath: socketPath, command: .delete(name: rest[0]))

        case "run":
            return try parseRun(rest, socketPath: socketPath)

        default:
            throw Ferret9Error.invalid("未知子命令：\(sub)。运行 ferret9 --help 查看用法")
        }
    }

    private static func parseRun(_ rest: [String], socketPath: String) throws -> ParsedCLI {
        guard let cut = rest.firstIndex(of: "--") else {
            throw Ferret9Error.invalid("用法：ferret9 run [--reviewed] [--timeout <秒>] <名称> -- <命令> [参数...]")
        }
        let before = Array(rest[..<cut])
        let command = Array(rest[(cut + 1)...])
        guard !command.isEmpty else {
            throw Ferret9Error.invalid("用法：ferret9 run [--reviewed] <名称> -- <命令> [参数...]")
        }

        var reviewed = false
        var timeout = Runner.defaultTimeoutSeconds
        var socket = socketPath
        var positional: [String] = []

        var i = 0
        while i < before.count {
            let arg = before[i]
            if arg == Runner.reviewFlag {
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
            command: .run(name: positional[0], reviewed: reviewed, timeoutSeconds: timeout, command: command)
        )
    }

    public static let usageText = """
    ferret9 \(Ferret9Paths.version) — macOS 本机凭据库与 CLI 代发工具

    用法:
      ferret9 [--socket <路径>] <子命令> [参数...]

    只读与代发（无需管理员授权）:
      list                                       列出所有已纳管凭据摘要
      inspect <文件>                             本地读取文件并分析候选凭据
      inspect - [标签]                           从 stdin 分析候选凭据
      paste [标签]                               从 stdin 分析（等同 inspect -）
      test <名称>                                探测指定凭据连通性
      run [--reviewed] [--timeout <秒>] <名称> -- <命令> [参数...]
                                                 使用凭据代发官方 CLI（输出脱敏并写审计）
      doctor                                     检查服务、socket、权限与依赖状态

    写入操作（需一次管理员授权）:
      add <名称> <文件>                          本地读取文件并入库
      add-paste <名称> <标签>                    从 stdin 入库
      add-batch                                  批量从 stdin（名称\\t标签\\tBase64）入库
      rename <名称> <说明>                       更新凭据说明
      replace [--candidate <候选名>] <名称> <文件> 替换凭据内容
      replace-paste [--candidate <候选名>] <名称> <标签>
      delete <名称>                              删除凭据记录（不动家目录源文件）

    其他:
      --version, -v                              显示版本号
      --help, -h                                 显示帮助信息
    """
}
