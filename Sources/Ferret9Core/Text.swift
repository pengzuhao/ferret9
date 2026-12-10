import Foundation

enum Text {
    static func decode(_ data: Data) -> (text: String, encoding: String)? {
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        let candidates: [(String.Encoding, String)] = [
            (.utf8, "utf-8"),
            (gb, "gb18030"),
            (.isoLatin1, "latin-1"),
        ]
        for (enc, name) in candidates {
            if let t = String(data: data, encoding: enc), !t.isEmpty {
                var clean = t
                if clean.hasPrefix("\u{FEFF}") { clean.removeFirst() }
                return (clean, name)
            }
        }
        return nil
    }

    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    static func lines(_ data: Data) -> [String] {
        decode(data).map { lines($0.text) } ?? []
    }

    /// Strips unquoted inline `# ...` comments preceded by whitespace, then trims quotes.
    static func cleanValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 2, let first = trimmed.first, first == "\"" || first == "'" {
            if let closing = findClosingQuote(in: trimmed, quote: first) {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<closing])
            }
        }
        // Strip inline comment only when `#` follows whitespace.
        var prevWasSpace = false
        var cutIndex: String.Index?
        for idx in trimmed.indices {
            let ch = trimmed[idx]
            if ch == "#" && prevWasSpace {
                cutIndex = idx
                break
            }
            prevWasSpace = (ch == " " || ch == "\t")
        }
        let body = cutIndex.map { String(trimmed[..<$0]) } ?? trimmed
        return unquote(body)
    }

    private static func findClosingQuote(in s: String, quote: Character) -> String.Index? {
        var escaped = false
        var idx = s.index(after: s.startIndex)
        while idx < s.endIndex {
            let ch = s[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" && quote == "\"" {
                escaped = true
            } else if ch == quote {
                return idx
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    static func unquote(_ raw: String) -> String {
        let v = raw.trimmingCharacters(in: .whitespaces)
        guard v.count >= 2, let first = v.first, let last = v.last, first == last,
              first == "\"" || first == "'" else { return v }
        return String(v.dropFirst().dropLast())
    }

    /// Splits explicit YAML multi-document bundles (`---` on its own line).
    static func documentBlocks(_ text: String) -> [String] {
        var docs: [String] = []
        var current: [String] = []
        for raw in lines(text) {
            if raw.trimmingCharacters(in: .whitespaces) == "---" {
                if !current.isEmpty {
                    let joined = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !joined.isEmpty { docs.append(joined) }
                    current = []
                }
                continue
            }
            current.append(raw)
        }
        if !current.isEmpty {
            let joined = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { docs.append(joined) }
        }
        return docs
    }

    /// Splits free-form notes by blank lines or `---` separators.
    static func segments(_ text: String) -> [String] {
        var blocks: [String] = []
        var cur: [String] = []
        for raw in lines(text) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "---" {
                if !cur.isEmpty {
                    blocks.append(cur.joined(separator: "\n"))
                    cur = []
                }
                continue
            }
            cur.append(raw)
        }
        if !cur.isEmpty { blocks.append(cur.joined(separator: "\n")) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return blocks.isEmpty && !trimmed.isEmpty ? [text] : blocks
    }

    static func splitAssignment(_ body: String) -> (String, String)? {
        if let m = body.firstIndex(of: "=") {
            let k = String(body[..<m]).trimmingCharacters(in: .whitespaces)
            let v = cleanValue(String(body[body.index(after: m)...]))
            guard k.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return nil }
            return (k, v)
        }
        if let m = body.firstIndex(of: ":") {
            let k = String(body[..<m]).trimmingCharacters(in: .whitespaces)
            let v = cleanValue(String(body[body.index(after: m)...]))
            guard k.range(of: "^[A-Za-z_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil,
                  !v.isEmpty else { return nil }
            return (k, v)
        }
        return nil
    }

    static func assignments(text: String) -> [String: String] {
        var r: [String: String] = [:]
        for raw in lines(text) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";") else { continue }
            if line.hasPrefix("export ") { line.removeFirst(7) }
            if let p = splitAssignment(line) { r[p.0] = p.1 }
        }
        return r
    }

    static func assignments(_ data: Data) -> [String: String] {
        assignments(text: decode(data)?.text ?? (String(data: data, encoding: .utf8) ?? ""))
    }

    static func sections(_ data: Data) -> [String: [String: String]] {
        guard let text = decode(data)?.text ?? String(data: data, encoding: .utf8) else { return [:] }
        var result: [String: [String: String]] = [:]
        var current = ""
        for raw in lines(text) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";") else { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                current = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                result[current] = result[current] ?? [:]
                continue
            }
            guard !current.isEmpty, let p = splitAssignment(line) else { continue }
            result[current, default: [:]][p.0] = p.1
        }
        return result
    }

    static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Indentation-aware YAML list parser (`accounts: \n  - name: ...`).
    /// Properly exits the list when indentation returns to or below `listIndent`.
    static func yamlListRecords(_ text: String, under listKey: String) -> [[String: String]] {
        guard text.contains("\(listKey):") else { return [] }
        var records: [[String: String]] = []
        var current: [String: String] = [:]
        var inList = false
        var listIndent = 0
        var itemIndent: Int?

        func finishItem() {
            if !current.isEmpty { records.append(current) }
            current = [:]
        }

        for raw in lines(text) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let indent = leadingSpaces(raw)

            if !inList {
                if trimmed == "\(listKey):" || trimmed.hasPrefix("\(listKey): ") {
                    inList = true
                    listIndent = indent
                    itemIndent = nil
                }
                continue
            }

            // Exit when a non-list sibling/parent key appears at or left of listIndent.
            if indent <= listIndent && !trimmed.hasPrefix("- ") {
                finishItem()
                inList = false
                continue
            }

            if trimmed.hasPrefix("- ") {
                if let expected = itemIndent, indent > expected {
                    // Nested list under current item — ignore instead of starting a new top-level record.
                    continue
                }
                itemIndent = indent
                finishItem()
                let first = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if let p = splitAssignment(first) { current[p.0] = p.1 }
                continue
            }

            if let expected = itemIndent, indent <= expected {
                // Sibling outside list item.
                finishItem()
                inList = false
                continue
            }

            if let p = splitAssignment(trimmed) {
                current[p.0] = p.1
            }
        }
        finishItem()
        return records
    }

    /// Indentation-aware YAML map parser supporting both 2-space and 4-space (or arbitrary) indentation.
    static func yamlMapRecords(_ text: String, under mapKey: String) -> [(String, [String: String])] {
        guard text.contains("\(mapKey):") else { return [] }
        var records: [(String, [String: String])] = []
        var currentName = ""
        var current: [String: String] = [:]
        var inMap = false
        var mapIndent = 0
        var childIndent: Int?

        func finish() {
            if !currentName.isEmpty { records.append((currentName, current)) }
            currentName = ""
            current = [:]
        }

        for raw in lines(text) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let indent = leadingSpaces(raw)

            if !inMap {
                if trimmed == "\(mapKey):" || trimmed.hasPrefix("\(mapKey): ") {
                    inMap = true
                    mapIndent = indent
                    childIndent = nil
                }
                continue
            }

            if indent <= mapIndent {
                finish()
                inMap = false
                continue
            }

            if childIndent == nil {
                childIndent = indent
            }

            if indent == childIndent, trimmed.hasSuffix(":") {
                finish()
                currentName = unquote(String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces))
                continue
            }

            if !currentName.isEmpty, let pair = splitAssignment(trimmed) {
                current[pair.0] = pair.1
            }
        }
        finish()
        return records
    }

    private static func leadingSpaces(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 2 }
            else { break }
        }
        return count
    }

    static func field(_ object: [String: Any], _ names: [String]) -> String? {
        for name in names {
            for (k, v) in object where k.caseInsensitiveCompare(name) == .orderedSame {
                if let s = v as? String, !s.isEmpty { return s }
            }
        }
        return nil
    }

    static func fieldDeep(_ object: Any, names: [String]) -> String? {
        if let d = object as? [String: Any] {
            if let x = field(d, names) { return x }
            for v in d.values {
                if let x = fieldDeep(v, names: names) { return x }
            }
        }
        if let a = object as? [Any] {
            for v in a {
                if let x = fieldDeep(v, names: names) { return x }
            }
        }
        return nil
    }

    static func looksBinary(_ data: Data) -> Bool {
        data.prefix(4096).contains(0)
    }
}
