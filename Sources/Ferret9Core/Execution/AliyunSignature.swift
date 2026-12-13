import CryptoKit
import Foundation

enum AliyunSignature {
    static func sign(method: String, parameters: [String: String], secret: String) -> String {
        let sorted = parameters.keys.sorted()
            .map { "\(percentEncode($0))=\(percentEncode(parameters[$0] ?? ""))" }
            .joined(separator: "&")
        let string = "\(method)&%2F&\(percentEncode(sorted))"
        let key = SymmetricKey(data: Data((secret + "&").utf8))
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(string.utf8), using: key)
        return Data(mac).base64EncodedString()
    }

    static func url(endpoint: String, parameters: [String: String], secret: String, now: Date = Date()) throws -> URL {
        guard endpoint.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            throw Ferret9Error.invalid("非法的阿里云接口地址：\(endpoint)")
        }
        var p = parameters
        p["SignatureMethod"] = "HMAC-SHA1"
        p["SignatureVersion"] = "1.0"
        p["SignatureNonce"] = UUID().uuidString
        p["Timestamp"] = Fingerprint.stamp(now)
        p["Format"] = "JSON"
        p["Signature"] = sign(method: "GET", parameters: p, secret: secret)
        let q = p.keys.sorted()
            .map { "\($0)=\(percentEncode(p[$0] ?? ""))" }
            .joined(separator: "&")
        guard let built = URL(string: "https://\(endpoint)/?\(q)") else {
            throw Ferret9Error.invalid("无法构造阿里云请求 URL")
        }
        return built
    }

    private static func percentEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
