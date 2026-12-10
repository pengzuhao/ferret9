import CryptoKit
import Foundation

public enum Fingerprint {
    public static func make(_ material: String) -> String {
        SHA256.hash(data: Data(material.utf8))
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public static func stamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    public static func containsSecret(_ text: String, secrets: [String]) -> Bool {
        if secrets.contains(where: { $0.count >= 6 && text.contains($0) }) {
            return true
        }
        return AuditLog.containsSensitivePattern(text)
    }
}
