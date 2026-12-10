import Foundation

public enum Ferret9Paths {
    public static let socket = "/var/run/ferret9.sock"
    public static let root = "/var/db/ferret9"
    public static let serviceUser = "_ferret9"
    public static let label = "com.ferret9.service"
    public static let right = "com.ferret9.manage"
    public static let version = "0.1.0"

    public static let trustedExecutables: [String] = [
        "/usr/local/bin/ferret9",
        "/opt/homebrew/bin/ferret9",
        "/Applications/Ferret9.app/Contents/MacOS/Ferret9",
    ]
}

public enum Ferret9Error: Error, Equatable, LocalizedError, Sendable {
    case invalid(String)
    case refused(String)
    case notFound(String)
    case exists(String)
    case unavailable(String)
    case timeout(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let m): return m
        case .refused(let m): return m
        case .notFound(let m): return "未找到 \(m)"
        case .exists(let m): return "已存在 \(m)"
        case .unavailable(let m): return m
        case .timeout(let m): return m
        }
    }
}

public enum ImportConfidence: String, Codable, Equatable, Sendable {
    case high, medium, low
}

public struct CredentialSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var kind: String
    public var detail: String
    public var fingerprint: String
    public var added: String
    public var source: String?

    public init(
        name: String,
        kind: String,
        detail: String,
        fingerprint: String,
        added: String,
        source: String? = nil
    ) {
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.added = added
        self.source = source
    }
}

public struct ImportCandidate: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var kind: String
    public var detail: String
    public var fingerprint: String
    public var source: String
    public var confidence: ImportConfidence

    public init(
        name: String,
        kind: String,
        detail: String,
        fingerprint: String,
        source: String,
        confidence: ImportConfidence = .high
    ) {
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.source = source
        self.confidence = confidence
    }
}

public struct InspectReport: Codable, Equatable, Sendable {
    public var encoding: String
    public var segmentCount: Int
    public var attempts: [String]
    public var warnings: [String]

    public init(encoding: String, segmentCount: Int, attempts: [String], warnings: [String]) {
        self.encoding = encoding
        self.segmentCount = segmentCount
        self.attempts = attempts
        self.warnings = warnings
    }
}

public struct CredentialMaterial: Codable, Equatable, Sendable {
    public var name: String
    public var kind: String
    public var fields: [String: String]
    public var secrets: [String]

    public init(name: String, kind: String, fields: [String: String], secrets: [String]) {
        self.name = name
        self.kind = kind
        self.fields = fields
        self.secrets = secrets
    }
}

public enum Request: Codable, Equatable, Sendable {
    case ping
    case list
    case inspectText(label: String, contentBase64: String)
    case addInline(
        name: String,
        label: String,
        contentBase64: String,
        origin: String?,
        overrideName: String?,
        overrideKind: String?,
        overrideDetail: String?,
        authorization: String?
    )
    case update(
        name: String,
        detail: String?,
        clearDetail: Bool?,
        kind: String?,
        rename: String?,
        authorization: String?
    )
    case updateInline(
        name: String,
        candidateName: String?,
        label: String,
        contentBase64: String,
        origin: String?,
        authorization: String?
    )
    case delete(name: String, authorization: String?)
    case test(name: String)
    case material(name: String)
}

public struct Response: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String
    public var version: String?
    public var credentials: [CredentialSummary]
    public var candidates: [ImportCandidate]
    public var inspect: InspectReport?
    public var material: CredentialMaterial?

    public init(
        ok: Bool,
        message: String,
        version: String? = nil,
        credentials: [CredentialSummary] = [],
        candidates: [ImportCandidate] = [],
        inspect: InspectReport? = nil,
        material: CredentialMaterial? = nil
    ) {
        self.ok = ok
        self.message = message
        self.version = version
        self.credentials = credentials
        self.candidates = candidates
        self.inspect = inspect
        self.material = material
    }
}

public enum Wire {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
