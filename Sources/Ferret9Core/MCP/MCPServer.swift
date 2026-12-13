import Foundation

/// Native JSON-RPC 2.0 MCP (Model Context Protocol) server over stdio (`ferret9 mcp`).
/// Exposes zero-leak tools (`list_credentials`, `run_with_credential`, `test_credential`)
/// directly to MCP-capable AI agents (Claude Desktop, Cursor, Antigravity, etc.).
public enum MCPServer {
    public static func runStdio(socketPath: String = Ferret9Paths.defaultSocketPath()) {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            if let reply = handleMessage(data, socketPath: socketPath) {
                print(reply)
                fflush(stdout)
            }
        }
    }

    public static func handleMessage(_ data: Data, socketPath: String) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let method = obj["method"] as? String else {
            return jsonLine(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let id = obj["id"]
        let params = obj["params"] as? [String: Any] ?? [:]

        // Notifications have no `id` and expect no reply.
        if id == nil { return nil }

        switch method {
        case "initialize":
            return resultLine(id: id!, result: [
                "protocolVersion": "2024-11-05",
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "ferret9", "version": Ferret9Paths.version],
            ])

        case "tools/list":
            return resultLine(id: id!, result: [
                "tools": [
                    [
                        "name": "list_credentials",
                        "description": "List all managed Ferret9 credential summaries (name, kind, detail, fingerprint). Never returns secrets.",
                        "inputSchema": ["type": "object", "properties": [:]],
                    ],
                    [
                        "name": "run_with_credential",
                        "description": "Execute an official CLI command brokered by ferret9d using a named credential. Secrets never leave the daemon.",
                        "inputSchema": [
                            "type": "object",
                            "properties": [
                                "credential": ["type": "string", "description": "Credential name from list_credentials"],
                                "command": ["type": "array", "items": ["type": "string"], "description": "Command argv, e.g. [\"kubectl\", \"get\", \"ns\"]"],
                                "reviewed": ["type": "boolean", "description": "Set true for reviewed write operations"],
                                "cwd": ["type": "string", "description": "Optional working directory"],
                            ],
                            "required": ["credential", "command"],
                        ],
                    ],
                    [
                        "name": "test_credential",
                        "description": "Run a read-only connectivity probe for a named credential.",
                        "inputSchema": [
                            "type": "object",
                            "properties": [
                                "credential": ["type": "string"],
                            ],
                            "required": ["credential"],
                        ],
                    ],
                ],
            ])

        case "tools/call":
            let toolName = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            return handleToolCall(id: id!, tool: toolName, args: args, socketPath: socketPath)

        default:
            return jsonLine(["jsonrpc": "2.0", "id": id!, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    private static func handleToolCall(id: Any, tool: String, args: [String: Any], socketPath: String) -> String {
        do {
            switch tool {
            case "list_credentials":
                let res = try BrokerClient.call(.list, socketPath: socketPath)
                let lines = res.credentials.map { "\($0.name)\t\($0.kind)\t\($0.detail)\t\($0.fingerprint)\t\($0.approval.rawValue)" }
                let text = ([res.message] + lines).joined(separator: "\n")
                return toolResult(id: id, text: text, isError: !res.ok)

            case "test_credential":
                guard let name = args["credential"] as? String, !name.isEmpty else {
                    return toolResult(id: id, text: "缺少 credential 参数", isError: true)
                }
                let res = try BrokerClient.call(.test(name: name), socketPath: socketPath)
                return toolResult(id: id, text: res.message, isError: !res.ok)

            case "run_with_credential":
                guard let name = args["credential"] as? String, !name.isEmpty,
                      let cmd = args["command"] as? [String], !cmd.isEmpty else {
                    return toolResult(id: id, text: "缺少 credential 或 command 参数", isError: true)
                }
                let reviewed = args["reviewed"] as? Bool ?? false
                let cwd = (args["cwd"] as? String) ?? FileManager.default.currentDirectoryPath
                var outText = ""
                var errText = ""
                let exit = try BrokerClient.exec(
                    ExecRequest(name: name, command: cmd, cwd: cwd, reviewed: reviewed, session: "mcp"),
                    socketPath: socketPath,
                    onStdout: { outText += String(decoding: $0, as: UTF8.self) },
                    onStderr: { errText += String(decoding: $0, as: UTF8.self) },
                    onNotice: { errText += "[ferret9] \($0)\n" }
                )
                let combined = [outText, errText].filter { !$0.isEmpty }.joined(separator: "\n")
                return toolResult(id: id, text: combined.isEmpty ? "(exit \(exit.status))" : combined, isError: exit.status != 0)

            default:
                return toolResult(id: id, text: "未知工具：\(tool)", isError: true)
            }
        } catch {
            return toolResult(id: id, text: error.localizedDescription, isError: true)
        }
    }

    private static func toolResult(id: Any, text: String, isError: Bool) -> String {
        resultLine(id: id, result: [
            "content": [["type": "text", "text": text]],
            "isError": isError,
        ])
    }

    private static func resultLine(id: Any, result: [String: Any]) -> String {
        jsonLine(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func jsonLine(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}
