import Foundation

/// High-speed secret & sensitive pattern redactor used both for live output filtering
/// and for audit log sanitization.
public enum Redactor {
    private static let patterns: [NSRegularExpression] = [
        "(?<![A-Za-z0-9_-])LTAI[A-Za-z0-9]{12,}(?![A-Za-z0-9])",
        "(?<![A-Za-z0-9_-])AKID[A-Za-z0-9]{12,}(?![A-Za-z0-9])",
        "(?<![A-Za-z0-9_-])AKIA[A-Z0-9]{16}(?![A-Za-z0-9])",
        "(?<![A-Za-z0-9_-])ASIA[A-Z0-9]{16}(?![A-Za-z0-9])",
        "(?<![A-Za-z0-9_-])gh[pousr]_[A-Za-z0-9]{20,}(?![A-Za-z0-9])",
        "(?<![A-Za-z0-9_-])github_pat_[A-Za-z0-9_]{20,}(?![A-Za-z0-9_])",
        "(?<![A-Za-z0-9_-])sk-(?:proj-|live-|test-|ant-)?[A-Za-z0-9_-]{20,}",
        "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
        "client-key-data:\\s*[A-Za-z0-9+/=]{24,}",
        "Authorization:\\s*Bearer\\s+[A-Za-z0-9._-]{12,}",
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static func containsSecret(_ text: String, secrets: [String]) -> Bool {
        if secrets.contains(where: { $0.count >= 6 && text.contains($0) }) {
            return true
        }
        let range = NSRange(text.startIndex..., in: text)
        return patterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    /// Redacts secrets and sensitive token patterns in-place without truncating or rewriting paths.
    /// Used for live command output so matched tokens become `[已脱敏]` instead of dropping all stdout/stderr.
    public static func redactOutput(_ text: String, secrets: [String] = []) -> (text: String, redacted: Bool) {
        guard !text.isEmpty else { return (text, false) }
        var s = text
        var redacted = false
        let sortedSecrets = secrets.filter { $0.count >= 6 }.sorted { $0.count > $1.count }
        for secret in sortedSecrets {
            if s.contains(secret) {
                s = s.replacingOccurrences(of: secret, with: "[已脱敏]")
                redacted = true
            }
        }
        for regex in patterns {
            let range = NSRange(s.startIndex..., in: s)
            if regex.firstMatch(in: s, range: range) != nil {
                s = regex.stringByReplacingMatches(in: s, range: range, withTemplate: "[已脱敏]")
                redacted = true
            }
        }
        return (s, redacted)
    }

    public static func redact(_ text: String, secrets: [String] = [], maxLength: Int? = 2000) -> String {
        var (s, _) = redactOutput(text, secrets: secrets)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if home.count > 1 {
            s = s.replacingOccurrences(of: home, with: "~")
        }
        if let maxLength, s.count > maxLength {
            s = String(s.prefix(maxLength)) + "…(已截断)"
        }
        return s
    }
}
