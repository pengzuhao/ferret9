import Foundation

/// High-speed secret & sensitive pattern redactor used both for live output filtering
/// and for audit log sanitization.
public enum Redactor {
    private static let patterns: [NSRegularExpression] = [
        "LTAI[A-Za-z0-9]{8,}",
        "AKID[A-Za-z0-9]{8,}",
        "AKIA[A-Z0-9]{16}",
        "ASIA[A-Z0-9]{16}",
        "gh[pousr]_[A-Za-z0-9]{16,}",
        "github_pat_[A-Za-z0-9_]{20,}",
        "sk-[A-Za-z0-9_-]{16,}",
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

    public static func redact(_ text: String, secrets: [String] = [], maxLength: Int? = 2000) -> String {
        var s = text
        for secret in secrets where secret.count >= 6 {
            s = s.replacingOccurrences(of: secret, with: "[已脱敏]")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if home.count > 1 {
            s = s.replacingOccurrences(of: home, with: "~")
        }
        for regex in patterns {
            let range = NSRange(s.startIndex..., in: s)
            s = regex.stringByReplacingMatches(in: s, range: range, withTemplate: "[已脱敏]")
        }
        if let maxLength, s.count > maxLength {
            s = String(s.prefix(maxLength)) + "…(已截断)"
        }
        return s
    }
}
