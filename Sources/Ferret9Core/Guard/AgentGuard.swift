import Foundation

/// Native Swift AI-Agent Guard (`ferret9 guard check <agent>`).
/// Eliminates the Python runtime dependency (~3ms startup vs ~40ms) while preserving
/// full protocol compatibility across Cursor, Claude Code, Codex, Hermes, TRAE, Copilot,
/// Qoder, Lingma, CodeBuddy, and Kimi.
public enum AgentGuard {
    public static let reason = "凭据只能走 ferret9。先跑 ferret9 list 选凭据，再用 ferret9 run <名称> -- <命令>。不要直接读取家目录里的凭据文件。"

    private static let protectedRoots: Set<String> = [
        ".ferret9", ".kube", ".aliyun", ".aws", ".ssh", ".cloudflare", ".tcloud", ".tccli",
        ".ossutilconfig", ".netrc", ".feishu", ".redis",
        ".pgpass", ".my.cnf", ".npmrc", ".pypirc", ".sentryclirc", ".vault-token",
    ]
    private static let protectedPrefixes: [String] = [".ossutilconfig"]
    private static let protectedDirs: [String] = [
        ".config/gh", ".config/gcloud", ".config/ferret9", ".config/glab-cli",
        ".docker/config.json", ".cache/huggingface/token", ".cargo/credentials.toml", ".terraform.d",
    ]
    /// Subcommands safe for AI agents to invoke via CLI.
    /// Management / privilege-changing commands (`approve`, `policy`, `delete`, `replace`, `add`,
    /// `daemon`, `guard`, `migrate-v1`, `inspect`) are blocked so an agent cannot tamper with the vault
    /// or self-approve its own operations.
    private static let allowedFerretSubcommands: Set<String> = [
        "list", "ls", "run", "doctor", "audit", "approvals", "deny", "test",
        "version", "-v", "--version", "help", "-h", "--help",
    ]
    private static let shellFiles: Set<String> = [".zshrc", ".bashrc", ".zprofile", ".bash_profile"]
    private static let readTools: Set<String> = [
        "read", "read_file", "view", "view_file", "view_file_outline",
        "grep", "grep_search", "find_by_name", "edit", "edit_file", "write", "write_file",
    ]
    private static let shellTools: Set<String> = ["bash", "terminal", "shell", "runcommand", "run_command"]
    private static let brokeredBinaries: Set<String> = [
        "kubectl", "helm", "aliyun", "aws", "gh", "glab", "ssh", "ssh-keygen", "tccli", "ossutil", "redis-cli",
    ]
    private static let wrapperBinaries: Set<String> = ["env", "command", "exec", "nohup", "time", "sudo", "timeout", "nice"]

    public static func isProtectedPath(_ rawPath: String, home: String = NSHomeDirectory()) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "'\"`):;,() \t\n"))
        guard !trimmed.isEmpty else { return false }

        let expanded = trimmed
            .replacingOccurrences(of: "${HOME}", with: home)
            .replacingOccurrences(of: "$HOME", with: home)
        let absPath: String
        if expanded == "~" {
            absPath = home
        } else if expanded.hasPrefix("~/") {
            absPath = home + String(expanded.dropFirst())
        } else {
            absPath = (expanded as NSString).expandingTildeInPath
        }

        var rel: String
        if absPath.hasPrefix("/") {
            let norm = URL(fileURLWithPath: absPath).standardizedFileURL.path
            let normHome = URL(fileURLWithPath: home).standardizedFileURL.path
            let prefix = normHome.hasSuffix("/") ? normHome : normHome + "/"
            guard norm.hasPrefix(prefix) else { return false }
            rel = String(norm.dropFirst(prefix.count))
        } else {
            rel = URL(fileURLWithPath: "/" + trimmed).standardizedFileURL.path
            if rel.hasPrefix("/") { rel.removeFirst() }
        }

        while rel.hasPrefix("./") { rel.removeFirst(2) }
        guard !rel.isEmpty else { return false }

        // Public keys under ~/.ssh/*.pub are safe.
        if rel.hasPrefix(".ssh/") && rel.hasSuffix(".pub") { return false }

        let first = String(rel.split(separator: "/", maxSplits: 1).first ?? "")
        if protectedRoots.contains(first)
            || protectedPrefixes.contains(where: { first.hasPrefix($0) })
            || shellFiles.contains(rel) {
            return true
        }
        return protectedDirs.contains { rel == $0 || rel.hasPrefix($0 + "/") }
    }

    public static func isCommandBlocked(_ command: String, home: String = NSHomeDirectory()) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        for seg in splitShellSegments(trimmed) {
            if isSegmentBlocked(seg, home: home) { return true }
        }
        return false
    }

    public static func decide(payloadJSON: Data, home: String = NSHomeDirectory()) throws -> Bool {
        let obj: [String: Any]
        if payloadJSON.isEmpty {
            obj = [:]
        } else if let parsed = try JSONSerialization.jsonObject(with: payloadJSON) as? [String: Any] {
            obj = parsed
        } else {
            throw Ferret9Error.invalid("输入不是合法 JSON 对象")
        }

        let toolCall = obj["toolCall"] as? [String: Any]
        let tool = (
            (obj["tool_name"] as? String)
                ?? (obj["toolName"] as? String)
                ?? (toolCall?["name"] as? String)
                ?? ""
        ).lowercased()
        let inner = (obj["tool_input"] as? [String: Any])
            ?? (obj["toolArgs"] as? [String: Any])
            ?? (toolCall?["args"] as? [String: Any])
            ?? [:]

        let path = (obj["file_path"] as? String)
            ?? (obj["filePath"] as? String)
            ?? (obj["AbsolutePath"] as? String)
            ?? (inner["file_path"] as? String)
            ?? (inner["path"] as? String)
            ?? (inner["Path"] as? String)
            ?? (inner["TargetFile"] as? String)
            ?? (inner["AbsolutePath"] as? String)
            ?? (inner["SearchPath"] as? String)

        let command = (obj["command"] as? String)
            ?? (obj["CommandLine"] as? String)
            ?? (inner["command"] as? String)
            ?? (inner["CommandLine"] as? String)

        if readTools.contains(tool) || (path != nil && command == nil) {
            return path.map { isProtectedPath($0, home: home) } ?? false
        }
        if shellTools.contains(tool) || command != nil {
            return command.map { isCommandBlocked($0, home: home) } ?? false
        }
        return false
    }

    public static func formatResponse(agent: String, block: Bool) -> (stdout: String, stderr: String, exitCode: Int32) {
        switch agent {
        case "cursor":
            let dict: [String: Any] = block
                ? ["permission": "deny", "user_message": reason, "agent_message": reason]
                : ["permission": "allow"]
            return (encodeJSON(dict), "", 0)

        case "claude", "qoder", "lingma", "trae", "codebuddy", "copilot":
            let dict: [String: Any] = block
                ? ["hookSpecificOutput": [
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "deny",
                    "permissionDecisionReason": reason,
                ]]
                : [:]
            return (encodeJSON(dict), "", (agent == "lingma" && block) ? 2 : 0)

        case "hermes":
            let dict: [String: Any] = block
                ? ["action": "block", "message": reason]
                : ["action": "allow"]
            return (encodeJSON(dict), "", 0)

        case "antigravity":
            let dict: [String: Any] = block
                ? ["decision": "deny", "reason": reason]
                : ["decision": "allow"]
            return (encodeJSON(dict), "", 0)

        case "codex", "kimi":
            return block ? ("", reason + "\n", 2) : ("", "", 0)

        default:
            return ("", "未知 agent：\(agent)\n", 1)
        }
    }

    private static func isSegmentBlocked(_ segment: String, home: String) -> Bool {
        // Inspect command substitutions `$(...)` and backticks recursively.
        for sub in extractSubstitutions(segment) {
            if isCommandBlocked(sub, home: home) { return true }
        }

        let tokens = tokenize(segment)
        let (head, rest) = effectiveHead(tokens)
        if head == "ferret9" || head == "coffer" {
            // Even when invoking ferret9, never allow mentioning protected credential files
            // (e.g. `ferret9 run any -- cat ~/.ferret9/.master.key` or `ferret9 add ... ~/.aws/credentials`).
            if mentionsProtectedPath(segment, tokens: tokens, home: home) {
                return true
            }
            return !isAllowedFerretInvocation(rest)
        }

        if mentionsProtectedPath(segment, tokens: tokens, home: home) {
            return true
        }
        if brokeredBinaries.contains(head) {
            return true
        }
        if ["sh", "bash", "zsh"].contains(head), let cIdx = rest.firstIndex(of: "-c"), cIdx + 1 < rest.count {
            if isCommandBlocked(rest[cIdx + 1], home: home) { return true }
        }
        for tok in tokens {
            let base = URL(fileURLWithPath: tok.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))).lastPathComponent
            if brokeredBinaries.contains(base) { return true }
        }
        return false
    }

    private static func isAllowedFerretInvocation(_ rest: [String]) -> Bool {
        var i = 0
        while i < rest.count {
            let tok = rest[i]
            if tok == "--json" {
                i += 1
                continue
            }
            if tok == "--socket" || tok == "-s" {
                // Reject custom socket redirection from AI agents.
                return false
            }
            return allowedFerretSubcommands.contains(tok)
        }
        // Bare `ferret9` (prints usage) is harmless.
        return true
    }

    private static func mentionsProtectedPath(_ segment: String, tokens: [String], home: String) -> Bool {
        let escapedHome = NSRegularExpression.escapedPattern(for: home)
        let pats = [escapedHome + #"\S*"#, #"~\S*"#, #"\$\{?HOME\}?\S*"#]
        for pat in pats {
            guard let re = try? NSRegularExpression(pattern: pat) else { continue }
            for m in re.matches(in: segment, range: NSRange(segment.startIndex..., in: segment)) {
                if let r = Range(m.range, in: segment), isProtectedPath(String(segment[r]), home: home) {
                    return true
                }
            }
        }
        for tok in tokens {
            let cleaned = tok.trimmingCharacters(in: CharacterSet(charactersIn: "'\"`):;,()"))
            if (cleaned.hasPrefix(".") || cleaned.hasPrefix("./")) && isProtectedPath(cleaned, home: home) {
                return true
            }
        }
        return false
    }

    private static func splitShellSegments(_ command: String) -> [String] {
        var result: [String] = []
        var buf = ""
        var quote: Character?
        var escaped = false
        let chars = Array(command)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if escaped { buf.append(ch); escaped = false; i += 1; continue }
            if ch == "\\" && quote != "'" { buf.append(ch); escaped = true; i += 1; continue }
            if let q = quote {
                buf.append(ch)
                if ch == q { quote = nil }
                i += 1
                continue
            }
            if ch == "'" || ch == "\"" { quote = ch; buf.append(ch); i += 1; continue }
            if ch == ";" || ch == "\n" {
                let s = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { result.append(s) }
                buf = ""
                i += 1
                continue
            }
            if ch == "&" || ch == "|" {
                let s = buf.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { result.append(s) }
                buf = ""
                if i + 1 < chars.count && chars[i + 1] == ch { i += 2 } else { i += 1 }
                continue
            }
            buf.append(ch)
            i += 1
        }
        let tail = buf.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    private static func extractSubstitutions(_ text: String) -> [String] {
        var out: [String] = []
        for pat in [#"\$\(([^)]+)\)"#, #"`([^`]+)`"#] {
            guard let re = try? NSRegularExpression(pattern: pat) else { continue }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) where m.numberOfRanges > 1 {
                if let r = Range(m.range(at: 1), in: text) { out.append(String(text[r])) }
            }
        }
        return out
    }

    private static func tokenize(_ segment: String) -> [String] {
        var tokens: [String] = []
        var cur = ""
        var quote: Character?
        var escaped = false
        for ch in segment {
            if escaped { cur.append(ch); escaped = false; continue }
            if ch == "\\" && quote != "'" { escaped = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
                continue
            }
            if ch == "'" || ch == "\"" { quote = ch; continue }
            if ch.isWhitespace {
                if !cur.isEmpty { tokens.append(cur); cur = "" }
                continue
            }
            cur.append(ch)
        }
        if !cur.isEmpty { tokens.append(cur) }
        return tokens
    }

    private static func effectiveHead(_ tokens: [String]) -> (String, [String]) {
        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            if tok.range(of: "^[A-Za-z_][A-Za-z0-9_]*=.*$", options: .regularExpression) != nil {
                i += 1
                continue
            }
            let base = URL(fileURLWithPath: tok).lastPathComponent
            if wrapperBinaries.contains(base) {
                i += 1
                while i < tokens.count && (tokens[i].hasPrefix("-") || tokens[i].contains("=")) { i += 1 }
                if base == "timeout", i < tokens.count,
                   tokens[i].range(of: #"^\d+[smhd]?$"#, options: .regularExpression) != nil {
                    i += 1
                }
                continue
            }
            return (base, Array(tokens.dropFirst(i + 1)))
        }
        return ("", [])
    }

    private static func encodeJSON(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}
