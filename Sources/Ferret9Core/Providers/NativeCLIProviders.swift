import Foundation

// MARK: - 12. PostgreSQL Provider

public struct PostgresProvider: CredentialProvider {
    public let kind = "postgres"
    public let detectorLabel = "postgres"
    public let supportedBinaries = ["psql", "pg_dump"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- psql -c 'SELECT version();'" }

    private static let uriRegex = try? NSRegularExpression(pattern: #"postgres(?:ql)?://[^\s'"`]+"#)

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        if let regex = Self.uriRegex {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            var out: [PreparedCredential] = []
            for (idx, m) in matches.enumerated() {
                guard let r = Range(m.range, in: text),
                      let comps = URLComponents(string: String(text[r])),
                      let host = comps.host, !host.isEmpty,
                      let password = comps.password, !password.isEmpty else { continue }
                let port = comps.port.map(String.init) ?? "5432"
                let user = comps.user ?? "postgres"
                let db = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let name = matches.count == 1 ? "\(baseName)-postgres" : "\(baseName)-postgres-\(idx + 1)"
                out.append(PreparedCredential(
                    name: name,
                    kind: kind,
                    detail: db.isEmpty ? "\(host):\(port)" : "\(host):\(port)/\(db)",
                    fingerprint: Fingerprint.make("pg:\(host):\(port):\(user):\(password)"),
                    fields: ["format": "postgres", "host": host, "port": port, "user": user, "database": db, "password": password],
                    secrets: [password]
                ))
            }
            if !out.isEmpty { return out }
        }

        // ~/.pgpass format: hostname:port:database:username:password
        let pgpassMatches = TextParser.lines(text).compactMap { raw -> PreparedCredential? in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.contains("://") else { return nil }
            let parts = line.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 5, !parts[0].isEmpty, !parts[4].isEmpty else { return nil }
            let host = parts[0], port = parts[1], db = parts[2], user = parts[3], pass = parts[4]
            return PreparedCredential(
                name: "\(baseName)-\(host)",
                kind: kind,
                detail: "\(host):\(port)/\(db)",
                fingerprint: Fingerprint.make("pgpass:\(host):\(port):\(db):\(user):\(pass)"),
                fields: [
                    "format": "postgres",
                    "host": host == "*" ? "" : host,
                    "port": port == "*" ? "5432" : port,
                    "database": db == "*" ? "" : db,
                    "user": user == "*" ? "" : user,
                    "password": pass,
                ],
                secrets: [pass]
            )
        }
        if !pgpassMatches.isEmpty { return pgpassMatches }

        let values = TextParser.assignments(data)
        if let pass = TextParser.lookupCaseInsensitive(values, "PGPASSWORD"), !pass.isEmpty {
            let host = TextParser.lookupCaseInsensitive(values, "PGHOST") ?? ""
            let port = TextParser.lookupCaseInsensitive(values, "PGPORT") ?? "5432"
            let user = TextParser.lookupCaseInsensitive(values, "PGUSER") ?? ""
            let db = TextParser.lookupCaseInsensitive(values, "PGDATABASE") ?? ""
            let detail = host.isEmpty ? "PostgreSQL" : "\(host):\(port)"
            return [PreparedCredential(
                name: "\(baseName)-postgres",
                kind: kind,
                detail: detail,
                fingerprint: Fingerprint.make("pg:\(host):\(port):\(user):\(pass)"),
                fields: ["format": "postgres", "host": host, "port": port, "user": user, "database": db, "password": pass],
                secrets: [pass],
                confidence: .medium
            )]
        }
        return []
    }

    public func validatePolicy(command: [String]) -> String? {
        let joined = command.joined(separator: " ").uppercased()
        if joined.contains("DROP DATABASE") || joined.contains("DROP SCHEMA") {
            return "安全策略禁止通过 ferret9 执行 DROP DATABASE / DROP SCHEMA"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        if command.first == "pg_dump" { return false }
        let rest = Array(command.dropFirst())
        if rest.contains(where: { ["-h", "--help", "-V", "--version"].contains($0) }) { return false }
        guard let cIdx = rest.firstIndex(where: { $0 == "-c" || $0 == "--command" }), cIdx + 1 < rest.count else {
            return true
        }
        let sql = rest[cIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let writeWords = ["INSERT", "UPDATE", "DELETE", "DROP", "ALTER", "CREATE", "TRUNCATE", "GRANT", "REVOKE", "COPY"]
        if writeWords.contains(where: { sql.contains($0) }) { return true }
        return !["SELECT", "SHOW", "EXPLAIN", "\\D", "\\L"].contains(where: { sql.hasPrefix($0) })
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let password = item.fields["password"], !password.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        var env: [String: String] = ["PGPASSWORD": password]
        if let h = item.fields["host"], !h.isEmpty { env["PGHOST"] = h }
        if let p = item.fields["port"], !p.isEmpty { env["PGPORT"] = p }
        if let u = item.fields["user"], !u.isEmpty { env["PGUSER"] = u }
        if let d = item.fields["database"], !d.isEmpty { env["PGDATABASE"] = d }
        let frozenEnv = env
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary(bin),
            needsTempFile: false,
            arguments: { _ in rest },
            env: { _ in frozenEnv },
            extraSecrets: [password]
        )
    }

    public func probe(item: StoredCredential) -> String {
        "已保存 PostgreSQL \(item.fields["host"] ?? item.name)（本地字段完整）"
    }
}

// MARK: - 13. MySQL Provider

public struct MySQLProvider: CredentialProvider {
    public let kind = "mysql"
    public let detectorLabel = "mysql"
    public let supportedBinaries = ["mysql", "mysqldump"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- mysql -e 'SHOW DATABASES;'" }

    private static let uriRegex = try? NSRegularExpression(pattern: #"mysql://[^\s'"`]+"#)

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        if let regex = Self.uriRegex {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            var out: [PreparedCredential] = []
            for (idx, m) in matches.enumerated() {
                guard let r = Range(m.range, in: text),
                      let comps = URLComponents(string: String(text[r])),
                      let host = comps.host, !host.isEmpty,
                      let password = comps.password, !password.isEmpty else { continue }
                let port = comps.port.map(String.init) ?? "3306"
                let user = comps.user ?? "root"
                let db = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let name = matches.count == 1 ? "\(baseName)-mysql" : "\(baseName)-mysql-\(idx + 1)"
                out.append(PreparedCredential(
                    name: name,
                    kind: kind,
                    detail: db.isEmpty ? "\(host):\(port)" : "\(host):\(port)/\(db)",
                    fingerprint: Fingerprint.make("mysql:\(host):\(port):\(user):\(password)"),
                    fields: ["format": "mysql", "host": host, "port": port, "user": user, "database": db, "password": password],
                    secrets: [password]
                ))
            }
            if !out.isEmpty { return out }
        }

        let sections = TextParser.sections(data)
        if let client = sections["client"] ?? sections["mysql"],
           let pass = TextParser.lookupCaseInsensitive(client, "password"), !pass.isEmpty {
            let host = TextParser.lookupCaseInsensitive(client, "host") ?? "127.0.0.1"
            let port = TextParser.lookupCaseInsensitive(client, "port") ?? "3306"
            let user = TextParser.lookupCaseInsensitive(client, "user") ?? "root"
            let db = TextParser.lookupCaseInsensitive(client, "database") ?? ""
            return [PreparedCredential(
                name: "\(baseName)-mysql",
                kind: kind,
                detail: "\(host):\(port)",
                fingerprint: Fingerprint.make("mycnf:\(host):\(port):\(user):\(pass)"),
                fields: ["format": "mysql", "host": host, "port": port, "user": user, "database": db, "password": pass],
                secrets: [pass]
            )]
        }

        let values = TextParser.assignments(data)
        if let pass = TextParser.lookupCaseInsensitive(values, "MYSQL_PWD")
            ?? TextParser.lookupCaseInsensitive(values, "MYSQL_PASSWORD"), !pass.isEmpty {
            let host = TextParser.lookupCaseInsensitive(values, "MYSQL_HOST") ?? ""
            let port = TextParser.lookupCaseInsensitive(values, "MYSQL_PORT") ?? "3306"
            let user = TextParser.lookupCaseInsensitive(values, "MYSQL_USER") ?? ""
            let db = TextParser.lookupCaseInsensitive(values, "MYSQL_DATABASE") ?? ""
            return [PreparedCredential(
                name: "\(baseName)-mysql",
                kind: kind,
                detail: host.isEmpty ? "MySQL" : "\(host):\(port)",
                fingerprint: Fingerprint.make("mysql:\(host):\(port):\(user):\(pass)"),
                fields: ["format": "mysql", "host": host, "port": port, "user": user, "database": db, "password": pass],
                secrets: [pass],
                confidence: .medium
            )]
        }
        return []
    }

    public func validatePolicy(command: [String]) -> String? {
        let rest = Array(command.dropFirst())
        if rest.contains(where: { $0 == "-p" || $0.hasPrefix("-p") || $0 == "--password" || $0.hasPrefix("--password=") }) {
            return "禁止自行传入 MySQL 密码参数，凭据由 Ferret9 通过 MYSQL_PWD 注入"
        }
        if command.joined(separator: " ").uppercased().contains("DROP DATABASE") {
            return "安全策略禁止通过 ferret9 执行 DROP DATABASE"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        if command.first == "mysqldump" { return false }
        let rest = Array(command.dropFirst())
        if rest.contains(where: { ["-h", "--help", "-V", "--version"].contains($0) }) { return false }
        guard let eIdx = rest.firstIndex(where: { $0 == "-e" || $0 == "--execute" }), eIdx + 1 < rest.count else {
            return true
        }
        let sql = rest[eIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let writeWords = ["INSERT", "UPDATE", "DELETE", "DROP", "ALTER", "CREATE", "TRUNCATE", "GRANT", "REVOKE", "REPLACE"]
        if writeWords.contains(where: { sql.contains($0) }) { return true }
        return !["SELECT", "SHOW", "DESCRIBE", "DESC", "EXPLAIN"].contains(where: { sql.hasPrefix($0) })
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let password = item.fields["password"], !password.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        var prefix: [String] = []
        if !rest.contains("-h"), !rest.contains(where: { $0.hasPrefix("--host") }), let h = item.fields["host"], !h.isEmpty {
            prefix += ["-h", h]
        }
        if !rest.contains("-P"), !rest.contains(where: { $0.hasPrefix("--port") }), let p = item.fields["port"], !p.isEmpty {
            prefix += ["-P", p]
        }
        if !rest.contains("-u"), !rest.contains(where: { $0.hasPrefix("--user") }), let u = item.fields["user"], !u.isEmpty {
            prefix += ["-u", u]
        }
        let finalArgs = prefix + rest
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary(bin),
            needsTempFile: false,
            arguments: { _ in finalArgs },
            env: { _ in ["MYSQL_PWD": password] },
            extraSecrets: [password]
        )
    }

    public func probe(item: StoredCredential) -> String {
        "已保存 MySQL \(item.fields["host"] ?? item.name)（本地字段完整）"
    }
}

// MARK: - 14. MongoDB Provider

public struct MongoDBProvider: CredentialProvider {
    public let kind = "mongodb"
    public let detectorLabel = "mongodb"
    public let supportedBinaries = ["mongosh"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- mongosh --eval 'db.runCommand({ping:1})'" }

    private static let uriRegex = try? NSRegularExpression(pattern: #"mongodb(?:\+srv)?://[^\s'"`]+"#)

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        if let regex = Self.uriRegex {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            var out: [PreparedCredential] = []
            for (idx, m) in matches.enumerated() {
                guard let r = Range(m.range, in: text) else { continue }
                let uri = String(text[r])
                guard let comps = URLComponents(string: uri),
                      let host = comps.host, !host.isEmpty else { continue }
                let password = comps.password ?? ""
                let secrets = password.count >= 4 ? [uri, password] : [uri]
                let name = matches.count == 1 ? "\(baseName)-mongodb" : "\(baseName)-mongodb-\(idx + 1)"
                out.append(PreparedCredential(
                    name: name,
                    kind: kind,
                    detail: host,
                    fingerprint: Fingerprint.make(uri),
                    fields: ["format": "mongodb", "host": host, "uri": uri],
                    secrets: secrets
                ))
            }
            if !out.isEmpty { return out }
        }
        let values = TextParser.assignments(data)
        if let uri = TextParser.lookupCaseInsensitive(values, "MONGODB_URI")
            ?? TextParser.lookupCaseInsensitive(values, "MONGO_URI"),
           uri.hasPrefix("mongodb"), let comps = URLComponents(string: uri), let host = comps.host {
            let secrets = (comps.password?.count ?? 0) >= 4 ? [uri, comps.password!] : [uri]
            return [PreparedCredential(
                name: "\(baseName)-mongodb",
                kind: kind,
                detail: host,
                fingerprint: Fingerprint.make(uri),
                fields: ["format": "mongodb", "host": host, "uri": uri],
                secrets: secrets,
                confidence: .medium
            )]
        }
        return []
    }

    public func validatePolicy(command: [String]) -> String? {
        if command.joined(separator: " ").lowercased().contains("dropdatabase") {
            return "安全策略禁止通过 ferret9 执行 dropDatabase"
        }
        return nil
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let rest = Array(command.dropFirst())
        if rest.contains(where: { ["-h", "--help", "--version"].contains($0) }) { return false }
        guard let idx = rest.firstIndex(of: "--eval"), idx + 1 < rest.count else { return true }
        let expr = rest[idx + 1].lowercased()
        let writeWords = ["insert", "update", "delete", "drop", "remove", "replace", "bulkwrite", "createcollection"]
        if writeWords.contains(where: { expr.contains($0) }) { return true }
        return !["ping", "stats", "find", "count", "listcollections", "getcollectionnames"].contains(where: { expr.contains($0) })
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard command.first == "mongosh", let uri = item.fields["uri"], !uri.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        if let evalIdx = rest.firstIndex(of: "--eval"), evalIdx + 1 < rest.count {
            let expr = rest[evalIdx + 1]
            var passthrough = rest
            passthrough.removeSubrange(evalIdx...(evalIdx + 1))
            let js = "db = connect(process.env.FERRET9_MONGO_URI);\nconst __res = (\(expr));\nif (__res !== undefined) { printjson(__res); }\n"
            let extra = passthrough
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary("mongosh"),
                needsTempFile: true,
                arguments: { path in ["--nodb", "--quiet"] + extra + ["--file", path] },
                env: { _ in ["FERRET9_MONGO_URI": uri] },
                tempFileBody: js,
                extraSecrets: [uri]
            )
        }
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("mongosh"),
            needsTempFile: false,
            arguments: { _ in rest },
            env: { _ in ["FERRET9_MONGO_URI": uri] },
            extraSecrets: [uri]
        )
    }

    public func probe(item: StoredCredential) -> String {
        "已保存 MongoDB \(item.fields["host"] ?? item.name)（本地 URI 完整）"
    }
}

// MARK: - 15. GitLab Provider

public struct GitLabProvider: CredentialProvider {
    public let kind = "gitlab"
    public let detectorLabel = "gitlab"
    public let supportedBinaries = ["glab", "curl"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- glab auth status" }

    private static let glpatRegex = try? NSRegularExpression(pattern: #"\b(glpat-[A-Za-z0-9_-]{8,})\b"#)

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        // 1. Official ~/.config/glab-cli/config.yml
        if text.contains("hosts:") && text.contains("token:") {
            var currentHost = ""
            var out: [PreparedCredential] = []
            for raw in TextParser.lines(text) {
                let t = raw.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") { continue }
                let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
                if t == "hosts:" { currentHost = ""; continue }
                if indent >= 2 && indent <= 4 && t.hasSuffix(":") {
                    let h = TextParser.unquote(String(t.dropLast()).trimmingCharacters(in: .whitespaces))
                    if h.contains(".") { currentHost = h }
                    continue
                }
                if !currentHost.isEmpty, t.hasPrefix("token:") {
                    let tok = TextParser.cleanValue(String(t.dropFirst("token:".count)))
                    guard tok.count >= 8 else { continue }
                    let slug = currentHost.replacingOccurrences(of: ".", with: "-")
                    out.append(PreparedCredential(
                        name: "\(baseName)-\(slug)",
                        kind: kind,
                        detail: "GitLab \(currentHost)",
                        fingerprint: Fingerprint.make("gl:\(currentHost):\(tok)"),
                        fields: ["format": "gitlab", "host": currentHost, "token": tok],
                        secrets: [tok]
                    ))
                }
            }
            if !out.isEmpty { return out }
        }

        // 2. .env assignment
        let values = TextParser.assignments(data)
        if let tok = TextParser.lookupCaseInsensitive(values, "GITLAB_TOKEN")
            ?? TextParser.lookupCaseInsensitive(values, "GL_TOKEN"),
           tok.count >= 8 {
            let host = TextParser.lookupCaseInsensitive(values, "GITLAB_HOST") ?? "gitlab.com"
            return [PreparedCredential(
                name: "\(baseName)-gitlab",
                kind: kind,
                detail: "GitLab \(host)",
                fingerprint: Fingerprint.make("gl:\(host):\(tok)"),
                fields: ["format": "gitlab", "host": host, "token": tok],
                secrets: [tok],
                confidence: .medium
            )]
        }

        // 3. glpat- prefix
        if let regex = Self.glpatRegex,
           let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           m.numberOfRanges > 1,
           let r = Range(m.range(at: 1), in: text) {
            let tok = String(text[r])
            return [PreparedCredential(
                name: "\(baseName)-gitlab",
                kind: kind,
                detail: "GitLab",
                fingerprint: Fingerprint.make("gl:\(tok)"),
                fields: ["format": "gitlab", "host": "gitlab.com", "token": tok],
                secrets: [tok],
                confidence: .medium
            )]
        }
        return []
    }

    public func validatePolicy(command: [String]) -> String? {
        guard command.first == "curl" else { return nil }
        let rest = Array(command.dropFirst())
        if let bad = ProviderHelpers.forbiddenCurlFlag(in: rest) {
            return "安全策略拒绝 curl 参数 \(bad)"
        }
        guard let host = ProviderHelpers.extractCurlHost(from: rest) else {
            return "curl 命令必须包含明确的 https:// 目标地址"
        }
        let ok = host == "gitlab.com" || host.hasSuffix(".gitlab.com") || host.contains("gitlab")
        return ok ? nil : "GitLab 凭据仅允许访问 GitLab 域名，已拒绝 \(host)"
    }

    public func isWriteOperation(command: [String]) -> Bool {
        guard let bin = command.first else { return true }
        let rest = Array(command.dropFirst())
        if bin == "curl" { return ProviderHelpers.isCurlWrite(rest) }
        let lower = rest.map { $0.lowercased() }
        if lower.first == "api" {
            return lower.contains("-x") || lower.contains("--method") || lower.contains("-f") || lower.contains("--field")
        }
        if ["auth", "version", "-v", "--version", "help", "-h", "--help"].contains(lower.first ?? "") {
            return false
        }
        let verb = lower.dropFirst().first ?? ""
        return !["list", "view", "status", "ls", "diff", "get"].contains(verb)
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let token = item.fields["token"], !token.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        if bin == "curl" {
            guard let quoted = ProviderHelpers.curlQuoted("PRIVATE-TOKEN: \(token)") else { return nil }
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary("curl"),
                needsTempFile: true,
                arguments: { path in ["--config", path] + rest },
                env: { _ in [:] },
                tempFileBody: "header = \"\(quoted)\"\n",
                extraSecrets: [token]
            )
        }
        var env: [String: String] = ["GITLAB_TOKEN": token]
        if let host = item.fields["host"], !host.isEmpty { env["GITLAB_HOST"] = host }
        let frozen = env
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary("glab"),
            needsTempFile: false,
            arguments: { _ in rest },
            env: { _ in frozen },
            extraSecrets: [token]
        )
    }
}

// MARK: - 16. Docker / OCI Registry Provider

public struct DockerRegistryProvider: CredentialProvider {
    public let kind = "docker-registry"
    public let detectorLabel = "docker-config"
    public let supportedBinaries = ["docker", "helm", "crane"]
    public let exampleCommand: @Sendable (String) -> String = { "ferret9 run \($0) -- crane ls registry.example.com/ns/app" }

    public func detect(data: Data, text: String, baseName: String) -> [PreparedCredential] {
        if let obj = TextParser.jsonObject(data),
           let auths = obj["auths"] as? [String: Any], !auths.isEmpty {
            var validAuths: [String: Any] = [:]
            var secrets: [String] = []
            for (reg, rawVal) in auths {
                guard let entry = rawVal as? [String: Any] else { continue }
                let authStr = (entry["auth"] as? String) ?? ""
                let idTok = (entry["identitytoken"] as? String) ?? ""
                guard !authStr.isEmpty || !idTok.isEmpty else { continue }
                validAuths[reg] = entry
                if authStr.count >= 6 { secrets.append(authStr) }
                if idTok.count >= 6 { secrets.append(idTok) }
            }
            if !validAuths.isEmpty,
               let configJSON = ProviderHelpers.jsonText(["auths": validAuths]) {
                let firstReg = validAuths.keys.sorted().first ?? "registry"
                let detail = validAuths.count == 1 ? firstReg : "\(firstReg) 等 \(validAuths.count) 个仓库"
                return [PreparedCredential(
                    name: "\(baseName)-docker",
                    kind: kind,
                    detail: detail,
                    fingerprint: Fingerprint.make(configJSON),
                    fields: ["format": "docker-registry", "registry": firstReg, "document": configJSON],
                    secrets: secrets
                )]
            }
        }

        let values = TextParser.assignments(data)
        if let reg = TextParser.lookupCaseInsensitive(values, "DOCKER_REGISTRY"), !reg.isEmpty,
           let user = TextParser.lookupCaseInsensitive(values, "DOCKER_USERNAME"), !user.isEmpty,
           let pass = TextParser.lookupCaseInsensitive(values, "DOCKER_PASSWORD"), !pass.isEmpty {
            let b64 = Data("\(user):\(pass)".utf8).base64EncodedString()
            if let configJSON = ProviderHelpers.jsonText(["auths": [reg: ["auth": b64]]]) {
                return [PreparedCredential(
                    name: "\(baseName)-docker",
                    kind: kind,
                    detail: reg,
                    fingerprint: Fingerprint.make("\(reg):\(user):\(pass)"),
                    fields: ["format": "docker-registry", "registry": reg, "document": configJSON],
                    secrets: [pass, b64],
                    confidence: .medium
                )]
            }
        }
        return []
    }

    public func isWriteOperation(command: [String]) -> Bool {
        let lower = command.dropFirst().map { $0.lowercased() }
        if lower.contains("push") || lower.contains("delete") || lower.contains("tag") || lower.contains("login") {
            return true
        }
        let readVerbs: Set<String> = ["pull", "manifest", "inspect", "ls", "digest", "show", "version", "--help", "-h"]
        return !lower.contains(where: { readVerbs.contains($0) })
    }

    public func prepareExec(item: StoredCredential, command: [String]) -> ExecPlan? {
        guard let bin = command.first, supportedBinaries.contains(bin),
              let doc = item.fields["document"], !doc.isEmpty else { return nil }
        let rest = Array(command.dropFirst())
        if bin == "helm" {
            return ExecPlan(
                binary: BrokerExecutor.resolveBinary("helm"),
                needsTempFile: true,
                tempConfigDir: false,
                arguments: { path in ["--registry-config", path] + rest },
                env: { _ in [:] },
                tempFileBody: doc
            )
        }
        return ExecPlan(
            binary: BrokerExecutor.resolveBinary(bin),
            needsTempFile: true,
            tempConfigDir: true,
            arguments: { _ in rest },
            env: { dirPath in ["DOCKER_CONFIG": dirPath] },
            tempFileBody: doc
        )
    }

    public func probe(item: StoredCredential) -> String {
        "已保存镜像仓库凭据 \(item.fields["registry"] ?? item.name)（本地 config.json 完整）"
    }
}
