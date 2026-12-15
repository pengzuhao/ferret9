import Foundation

public enum AgentHookState: String, Codable, Equatable, Sendable {
    case nativeSwift = "native"
    case legacyPython = "python"
    case notInstalled = "none"

    public var displayName: String {
        switch self {
        case .nativeSwift: return "原生 Swift"
        case .legacyPython: return "旧版 Python"
        case .notInstalled: return "未启用"
        }
    }
}

public struct AgentGuardStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var detected: Bool
    public var state: AgentHookState
    public var configPath: String

    public init(id: String, displayName: String, detected: Bool, state: AgentHookState, configPath: String) {
        self.id = id
        self.displayName = displayName
        self.detected = detected
        self.state = state
        self.configPath = configPath
    }
}

/// Native Swift installer/inspector for AI coding agent PreToolUse hooks.
/// Installs fast (~3ms) `ferret9 guard check <agent>` hooks without Python, preserving
/// all existing user hooks and config entries.
public enum AgentGuardInstaller {
    private enum Format {
        case cursorJSON
        case claudeStyleJSON(eventKey: String, matcher: String, includeVersion: Bool)
        case antigravityPluginJSON
        case codexTOML
        case hermesYAML
        case kimiTOML
    }

    private struct AgentSpec {
        var id: String
        var displayName: String
        var primaryDir: String
        var fallbackDir: String?
        var fileName: String
        var format: Format
    }

    private static let startMarker = "# >>> ferret9-guard >>>"
    private static let endMarker = "# <<< ferret9-guard <<<"

    private static let specs: [AgentSpec] = [
        AgentSpec(id: "cursor", displayName: "Cursor", primaryDir: ".cursor", fallbackDir: nil, fileName: "hooks.json", format: .cursorJSON),
        AgentSpec(id: "claude", displayName: "Claude Code", primaryDir: ".claude", fallbackDir: nil, fileName: "settings.json", format: .claudeStyleJSON(eventKey: "PreToolUse", matcher: "Read|Edit|Write|Grep|Bash", includeVersion: false)),
        AgentSpec(id: "antigravity", displayName: "Antigravity", primaryDir: ".gemini/config/plugins/ferret9-guard", fallbackDir: nil, fileName: "hooks.json", format: .antigravityPluginJSON),
        AgentSpec(id: "codex", displayName: "Codex CLI", primaryDir: ".codex", fallbackDir: nil, fileName: "config.toml", format: .codexTOML),
        AgentSpec(id: "hermes", displayName: "Hermes", primaryDir: ".hermes", fallbackDir: nil, fileName: "config.yaml", format: .hermesYAML),
        AgentSpec(id: "trae", displayName: "TRAE", primaryDir: ".trae-cn", fallbackDir: ".trae", fileName: "hooks.json", format: .claudeStyleJSON(eventKey: "PreToolUse", matcher: "Read|Edit|Write|RunCommand", includeVersion: true)),
        AgentSpec(id: "copilot", displayName: "GitHub Copilot CLI", primaryDir: ".copilot", fallbackDir: nil, fileName: "hooks.json", format: .claudeStyleJSON(eventKey: "preToolUse", matcher: "read_file|view|edit_file|write_file|bash", includeVersion: true)),
        AgentSpec(id: "qoder", displayName: "Qoder", primaryDir: ".qoder", fallbackDir: nil, fileName: "settings.json", format: .claudeStyleJSON(eventKey: "PreToolUse", matcher: "Read|Edit|Write|Grep|Bash", includeVersion: false)),
        AgentSpec(id: "lingma", displayName: "通义灵码 (Lingma)", primaryDir: ".lingma", fallbackDir: nil, fileName: "settings.json", format: .claudeStyleJSON(eventKey: "PreToolUse", matcher: "Read|Edit|Write|Grep|Bash", includeVersion: false)),
        AgentSpec(id: "codebuddy", displayName: "CodeBuddy", primaryDir: ".codebuddy", fallbackDir: nil, fileName: "settings.json", format: .claudeStyleJSON(eventKey: "PreToolUse", matcher: "Read|Edit|Write|Grep|Bash", includeVersion: false)),
        AgentSpec(id: "kimi", displayName: "Kimi Code", primaryDir: ".kimi-code", fallbackDir: nil, fileName: "config.toml", format: .kimiTOML),
    ]

    public static var supportedAgentIDs: [String] {
        specs.map(\.id)
    }

    public static func defaultFerret9Binary() -> String {
        let candidates = ["/usr/local/bin/ferret9", "/opt/homebrew/bin/ferret9"]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "/usr/local/bin/ferret9"
    }

    public static func inspectAll(home: String = NSHomeDirectory()) -> [AgentGuardStatus] {
        specs.map { inspect(spec: $0, home: home) }
    }

    public static func install(
        agent: String,
        home: String = NSHomeDirectory(),
        ferret9Binary: String = defaultFerret9Binary()
    ) throws -> AgentGuardStatus {
        guard let spec = specs.first(where: { $0.id == agent }) else {
            throw Ferret9Error.invalid("未知 agent：\(agent)。支持：\(supportedAgentIDs.joined(separator: ", "))")
        }
        let dir = resolveDir(spec: spec, home: home)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let configPath = (dir as NSString).appendingPathComponent(spec.fileName)
        let command = "\(ferret9Binary) guard check \(spec.id)"

        switch spec.format {
        case .cursorJSON:
            try installCursorJSON(path: configPath, command: command)
        case .claudeStyleJSON(let eventKey, let matcher, let includeVersion):
            try installClaudeStyleJSON(path: configPath, eventKey: eventKey, matcher: matcher, command: command, includeVersion: includeVersion)
        case .antigravityPluginJSON:
            try installAntigravityPluginJSON(dir: dir, path: configPath, command: command)
        case .codexTOML:
            try installTextBlock(path: configPath, body: codexBlock(command: command))
        case .hermesYAML:
            try installTextBlock(path: configPath, body: hermesBlock(command: command))
        case .kimiTOML:
            try installTextBlock(path: configPath, body: kimiBlock(command: command))
        }
        return inspect(spec: spec, home: home)
    }

    public static func installDetected(
        home: String = NSHomeDirectory(),
        ferret9Binary: String = defaultFerret9Binary()
    ) throws -> [AgentGuardStatus] {
        var updated: [AgentGuardStatus] = []
        for spec in specs {
            let status = inspect(spec: spec, home: home)
            if status.detected {
                updated.append(try install(agent: spec.id, home: home, ferret9Binary: ferret9Binary))
            }
        }
        return updated
    }

    public static func uninstall(agent: String, home: String = NSHomeDirectory()) throws -> AgentGuardStatus {
        guard let spec = specs.first(where: { $0.id == agent }) else {
            throw Ferret9Error.invalid("未知 agent：\(agent)")
        }
        let dir = resolveDir(spec: spec, home: home)
        let configPath = (dir as NSString).appendingPathComponent(spec.fileName)
        guard FileManager.default.fileExists(atPath: configPath) else {
            return inspect(spec: spec, home: home)
        }

        switch spec.format {
        case .cursorJSON:
            try uninstallCursorJSON(path: configPath)
        case .claudeStyleJSON(let eventKey, _, _):
            try uninstallClaudeStyleJSON(path: configPath, eventKey: eventKey)
        case .antigravityPluginJSON:
            try uninstallAntigravityPluginJSON(path: configPath)
        case .codexTOML, .hermesYAML, .kimiTOML:
            try uninstallTextBlock(path: configPath)
        }
        return inspect(spec: spec, home: home)
    }

    // MARK: - Inspection

    private static func resolveDir(spec: AgentSpec, home: String) -> String {
        let primary = (home as NSString).appendingPathComponent(spec.primaryDir)
        if FileManager.default.fileExists(atPath: primary) { return primary }
        if let fb = spec.fallbackDir {
            let fallback = (home as NSString).appendingPathComponent(fb)
            if FileManager.default.fileExists(atPath: fallback) { return fallback }
        }
        return primary
    }

    private static func isDetected(spec: AgentSpec, dir: String, home: String) -> Bool {
        var isDir: ObjCBool = false
        if case .antigravityPluginJSON = spec.format {
            let candidates = [".gemini/config/plugins", ".gemini/antigravity"]
            return candidates.contains { rel in
                let p = (home as NSString).appendingPathComponent(rel)
                var d: ObjCBool = false
                return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
            }
        }
        return FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) && isDir.boolValue
    }

    private static func inspect(spec: AgentSpec, home: String) -> AgentGuardStatus {
        let dir = resolveDir(spec: spec, home: home)
        let detected = isDetected(spec: spec, dir: dir, home: home)
        let configPath = (dir as NSString).appendingPathComponent(spec.fileName)

        guard detected, let text = try? String(contentsOfFile: configPath, encoding: .utf8) else {
            return AgentGuardStatus(id: spec.id, displayName: spec.displayName, detected: detected, state: .notInstalled, configPath: configPath)
        }

        let state: AgentHookState
        if text.contains("guard check \(spec.id)") {
            state = .nativeSwift
        } else if text.contains("ferret9-guard.py") || text.contains("\"_ferret9\"") || text.contains(startMarker) {
            state = .legacyPython
        } else {
            state = .notInstalled
        }
        return AgentGuardStatus(id: spec.id, displayName: spec.displayName, detected: detected, state: state, configPath: configPath)
    }

    // MARK: - JSON Editors

    private static func readJSONObject(path: String) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: path) else { return [:] }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard !data.isEmpty else { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Ferret9Error.invalid("\(path) 不是有效的 JSON 对象")
        }
        return obj
    }

    private static func writeJSONObject(_ obj: [String: Any], path: String) throws {
        var data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
    }

    private static func installCursorJSON(path: String, command: String) throws {
        var doc = try readJSONObject(path: path)
        if doc["version"] == nil { doc["version"] = 1 }
        var hooks = (doc["hooks"] as? [String: Any]) ?? [:]
        let entry: [String: Any] = ["command": command, "failClosed": true, "_ferret9": true]

        for event in ["beforeReadFile", "beforeShellExecution"] {
            var list = (hooks[event] as? [[String: Any]]) ?? []
            list.removeAll { ($0["_ferret9"] as? Bool) == true || (($0["command"] as? String)?.contains("ferret9-guard") == true) }
            list.append(entry)
            hooks[event] = list
        }
        doc["hooks"] = hooks
        try writeJSONObject(doc, path: path)
    }

    private static func uninstallCursorJSON(path: String) throws {
        var doc = try readJSONObject(path: path)
        guard var hooks = doc["hooks"] as? [String: Any] else { return }
        for event in ["beforeReadFile", "beforeShellExecution"] {
            if var list = hooks[event] as? [[String: Any]] {
                list.removeAll { ($0["_ferret9"] as? Bool) == true || (($0["command"] as? String)?.contains("ferret9-guard") == true) }
                hooks[event] = list
            }
        }
        doc["hooks"] = hooks
        try writeJSONObject(doc, path: path)
    }

    private static func installClaudeStyleJSON(
        path: String,
        eventKey: String,
        matcher: String,
        command: String,
        includeVersion: Bool
    ) throws {
        var doc = try readJSONObject(path: path)
        if includeVersion && doc["version"] == nil { doc["version"] = 1 }
        var hooks = (doc["hooks"] as? [String: Any]) ?? [:]
        var groups = (hooks[eventKey] as? [[String: Any]]) ?? []

        groups.removeAll { group in
            let items = (group["hooks"] as? [[String: Any]]) ?? []
            return items.contains { ($0["_ferret9"] as? Bool) == true || (($0["command"] as? String)?.contains("ferret9-guard") == true) }
        }
        groups.append([
            "matcher": matcher,
            "hooks": [
                [
                    "type": "command",
                    "command": command,
                    "timeout": 10,
                    "_ferret9": true,
                ],
            ],
        ])
        hooks[eventKey] = groups
        doc["hooks"] = hooks
        try writeJSONObject(doc, path: path)
    }

    private static func installAntigravityPluginJSON(dir: String, path: String, command: String) throws {
        let manifestPath = (dir as NSString).appendingPathComponent("plugin.json")
        if !FileManager.default.fileExists(atPath: manifestPath) {
            try writeJSONObject([
                "name": "ferret9-guard",
                "version": Ferret9Paths.version,
                "description": "Ferret9 native PreToolUse credential guard",
            ], path: manifestPath)
        }
        var doc = try readJSONObject(path: path)
        doc["ferret9-guard"] = [
            "PreToolUse": [
                [
                    "matcher": "run_command|read_file|view_file|write_file|edit_file",
                    "hooks": [
                        [
                            "type": "command",
                            "command": command,
                            "timeout": 10,
                            "_ferret9": true,
                        ],
                    ],
                ],
            ],
        ]
        try writeJSONObject(doc, path: path)
    }

    private static func uninstallAntigravityPluginJSON(path: String) throws {
        var doc = try readJSONObject(path: path)
        doc.removeValue(forKey: "ferret9-guard")
        try writeJSONObject(doc, path: path)
    }

    private static func uninstallClaudeStyleJSON(path: String, eventKey: String) throws {
        var doc = try readJSONObject(path: path)
        guard var hooks = doc["hooks"] as? [String: Any],
              var groups = hooks[eventKey] as? [[String: Any]] else { return }
        groups.removeAll { group in
            let items = (group["hooks"] as? [[String: Any]]) ?? []
            return items.contains { ($0["_ferret9"] as? Bool) == true || (($0["command"] as? String)?.contains("ferret9-guard") == true) }
        }
        hooks[eventKey] = groups
        doc["hooks"] = hooks
        try writeJSONObject(doc, path: path)
    }

    // MARK: - TOML / YAML Block Editors

    private static func stripManagedBlock(_ text: String) -> String {
        guard let sRange = text.range(of: startMarker),
              let eRange = text.range(of: endMarker, range: sRange.upperBound..<text.endIndex) else {
            return text
        }
        var out = String(text[..<sRange.lowerBound]) + String(text[eRange.upperBound...])
        while out.hasSuffix("\n\n\n") { out.removeLast() }
        return out
    }

    private static func installTextBlock(path: String, body: String) throws {
        let existing = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let cleaned = stripManagedBlock(existing).trimmingCharacters(in: .whitespacesAndNewlines)
        let final = cleaned.isEmpty ? (body + "\n") : (cleaned + "\n\n" + body + "\n")
        try Data(final.utf8).write(to: URL(fileURLWithPath: path), options: [.atomic])
    }

    private static func uninstallTextBlock(path: String) throws {
        guard let existing = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        let cleaned = stripManagedBlock(existing).trimmingCharacters(in: .whitespacesAndNewlines)
        let final = cleaned.isEmpty ? "" : (cleaned + "\n")
        try Data(final.utf8).write(to: URL(fileURLWithPath: path), options: [.atomic])
    }

    private static func codexBlock(command: String) -> String {
        """
        \(startMarker)
        [permissions.filesystem]
        "~/.ferret9" = "deny"
        "~/.kube" = "deny"
        "~/.aliyun" = "deny"
        "~/.aws" = "deny"
        "~/.ssh" = "deny"
        "~/.cloudflare" = "deny"
        "~/.tccli" = "deny"
        "~/.tcloud" = "deny"
        "~/.config/gh" = "deny"
        "~/.config/glab-cli" = "deny"
        "~/.docker/config.json" = "deny"
        "~/.pgpass" = "deny"
        "~/.my.cnf" = "deny"
        "~/.npmrc" = "deny"
        "~/.ossutilconfig" = "deny"
        "~/.feishu" = "deny"
        "~/.redis" = "deny"
        "~/.netrc" = "deny"

        [[hooks.PreToolUse]]
        matcher = "^Bash$"

        [[hooks.PreToolUse.hooks]]
        type = "command"
        command = "\(command)"
        timeout = 10
        \(endMarker)
        """
    }

    private static func hermesBlock(command: String) -> String {
        """
        \(startMarker)
        hooks:
          pre_tool_call:
            - matcher: "read_file|terminal"
              command: "\(command)"
              timeout: 10
              fail_closed: true
        \(endMarker)
        """
    }

    private static func kimiBlock(command: String) -> String {
        """
        \(startMarker)
        [[hooks]]
        event = "PreToolUse"
        matcher = "Read|Bash"
        command = "\(command)"
        timeout = 10
        \(endMarker)
        """
    }
}
