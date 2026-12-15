import Foundation

public enum Ferret9Error: Error, Equatable, LocalizedError, Sendable {
    case invalid(String)
    case refused(String)
    case notFound(String)
    case exists(String)
    case unavailable(String)
    case timeout(String)
    case crypto(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let m): return m
        case .refused(let m): return m
        case .notFound(let m): return "未找到 \(m)"
        case .exists(let m): return "已存在 \(m)"
        case .unavailable(let m): return m
        case .timeout(let m): return m
        case .crypto(let m): return "加密存储错误：\(m)"
        }
    }
}

public enum ImportConfidence: String, Codable, Equatable, Sendable {
    case high, medium, low
}

/// Controls when human-in-the-loop approval (Touch ID / App HUD) is required before executing a command.
public enum ApprovalPolicy: String, Codable, Equatable, CaseIterable, Sendable {
    case never = "never"
    case writes = "writes"
    case always = "always"

    public var displayName: String {
        switch self {
        case .never: return "自动放行"
        case .writes: return "写操作审批"
        case .always: return "每次审批"
        }
    }

    /// Higher rank means stricter human-approval protection.
    public var strictnessRank: Int {
        switch self {
        case .never: return 0
        case .writes: return 1
        case .always: return 2
        }
    }
}

public struct CredentialSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var kind: String
    public var detail: String
    public var fingerprint: String
    public var added: String
    public var source: String?
    public var approval: ApprovalPolicy
    public var tags: [String]

    public init(
        name: String,
        kind: String,
        detail: String,
        fingerprint: String,
        added: String,
        source: String? = nil,
        approval: ApprovalPolicy = .never,
        tags: [String] = []
    ) {
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.added = added
        self.source = source
        self.approval = approval
        self.tags = tags
    }
}

public struct StoredCredential: Codable, Equatable, Sendable {
    public var name: String
    public var kind: String
    public var detail: String
    public var fingerprint: String
    public var added: String
    public var source: String?
    public var approval: ApprovalPolicy
    public var tags: [String]
    public var fields: [String: String]
    public var secrets: [String]

    public init(
        name: String,
        kind: String,
        detail: String = "",
        fingerprint: String = "",
        added: String = Fingerprint.stamp(),
        source: String? = nil,
        approval: ApprovalPolicy = .never,
        tags: [String] = [],
        fields: [String: String],
        secrets: [String]
    ) {
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.added = added
        self.source = source
        self.approval = approval
        self.tags = tags
        self.fields = fields
        self.secrets = secrets
    }

    public var summary: CredentialSummary {
        CredentialSummary(
            name: name,
            kind: kind,
            detail: detail,
            fingerprint: fingerprint,
            added: added,
            source: source,
            approval: approval,
            tags: tags
        )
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

public struct AuditEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var time: String
    public var action: String
    public var session: String
    public var credential: String
    public var kind: String
    public var command: String
    public var reviewed: Bool
    public var writeOperation: Bool
    public var approvedByHuman: Bool
    public var blocked: Bool
    public var status: Int32
    public var durationMs: Int
    public var peerPID: Int32?
    public var peerPath: String?
    public var outputPreview: String

    public init(
        id: String = UUID().uuidString,
        time: String = Fingerprint.stamp(),
        action: String,
        session: String = "",
        credential: String,
        kind: String = "",
        command: String = "",
        reviewed: Bool = false,
        writeOperation: Bool = false,
        approvedByHuman: Bool = false,
        blocked: Bool = false,
        status: Int32 = 0,
        durationMs: Int = 0,
        peerPID: Int32? = nil,
        peerPath: String? = nil,
        outputPreview: String = ""
    ) {
        self.id = id
        self.time = time
        self.action = action
        self.session = session
        self.credential = credential
        self.kind = kind
        self.command = command
        self.reviewed = reviewed
        self.writeOperation = writeOperation
        self.approvedByHuman = approvedByHuman
        self.blocked = blocked
        self.status = status
        self.durationMs = durationMs
        self.peerPID = peerPID
        self.peerPath = peerPath
        self.outputPreview = outputPreview
    }
}

public struct PendingApproval: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var createdAt: String
    public var expiresAt: String
    public var credential: String
    public var kind: String
    public var command: String
    public var cwd: String
    public var session: String
    public var writeOperation: Bool
    public var peerPID: Int32?
    public var peerPath: String?

    public init(
        id: String,
        createdAt: String,
        expiresAt: String,
        credential: String,
        kind: String,
        command: String,
        cwd: String,
        session: String,
        writeOperation: Bool,
        peerPID: Int32?,
        peerPath: String?
    ) {
        self.id = id
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.credential = credential
        self.kind = kind
        self.command = command
        self.cwd = cwd
        self.session = session
        self.writeOperation = writeOperation
        self.peerPID = peerPID
        self.peerPath = peerPath
    }
}

public struct SecurityPosture: Codable, Equatable, Sendable {
    public var zeroResidentMemory: Bool
    public var coreDumpsDisabled: Bool
    public var antiAttachEnabled: Bool
    public var hardenedRuntime: Bool
    public var keySealBackend: String

    public init(
        zeroResidentMemory: Bool,
        coreDumpsDisabled: Bool,
        antiAttachEnabled: Bool,
        hardenedRuntime: Bool,
        keySealBackend: String
    ) {
        self.zeroResidentMemory = zeroResidentMemory
        self.coreDumpsDisabled = coreDumpsDisabled
        self.antiAttachEnabled = antiAttachEnabled
        self.hardenedRuntime = hardenedRuntime
        self.keySealBackend = keySealBackend
    }
}

public struct DaemonStatus: Codable, Equatable, Sendable {
    public var version: String
    public var mode: DaemonMode
    public var vaultPath: String
    public var socketPath: String
    public var credentialCount: Int
    public var pendingApprovalCount: Int
    public var customProviderCount: Int
    public var securityPosture: SecurityPosture?

    public init(
        version: String,
        mode: DaemonMode,
        vaultPath: String,
        socketPath: String,
        credentialCount: Int,
        pendingApprovalCount: Int,
        customProviderCount: Int,
        securityPosture: SecurityPosture? = nil
    ) {
        self.version = version
        self.mode = mode
        self.vaultPath = vaultPath
        self.socketPath = socketPath
        self.credentialCount = credentialCount
        self.pendingApprovalCount = pendingApprovalCount
        self.customProviderCount = customProviderCount
        self.securityPosture = securityPosture
    }
}

public enum ProbeMode: String, Codable, Equatable, Sendable {
    case remoteReadOnly
    case localOnly
    case fieldCheckOnly

    public var badgeTitle: String {
        switch self {
        case .remoteReadOnly: return "远端只读请求"
        case .localOnly: return "仅本地校验"
        case .fieldCheckOnly: return "仅字段完整性校验"
        }
    }
}

public struct ProbePlan: Codable, Equatable, Sendable {
    public var credential: String
    public var kind: String
    public var mode: ProbeMode
    public var target: String
    public var commandDisplay: String
    public var summary: String
    public var supported: Bool

    public init(
        credential: String,
        kind: String,
        mode: ProbeMode,
        target: String,
        commandDisplay: String,
        summary: String,
        supported: Bool = true
    ) {
        self.credential = credential
        self.kind = kind
        self.mode = mode
        self.target = target
        self.commandDisplay = commandDisplay
        self.summary = summary
        self.supported = supported
    }
}

public struct ProbeResult: Codable, Equatable, Sendable {
    public var ok: Bool
    public var mode: ProbeMode
    public var commandDisplay: String
    public var summary: String
    public var output: String
    public var exitCode: Int32
    public var durationMs: Int
    public var timestamp: String
    public var blocked: Bool

    public init(
        ok: Bool,
        mode: ProbeMode,
        commandDisplay: String,
        summary: String,
        output: String,
        exitCode: Int32,
        durationMs: Int,
        timestamp: String = Fingerprint.stamp(),
        blocked: Bool = false
    ) {
        self.ok = ok
        self.mode = mode
        self.commandDisplay = commandDisplay
        self.summary = summary
        self.output = output
        self.exitCode = exitCode
        self.durationMs = durationMs
        self.timestamp = timestamp
        self.blocked = blocked
    }
}

public enum Fingerprint {
    public static func make(_ material: String) -> String {
        CryptoHash.sha256Prefix8(material)
    }

    public static func stamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}

import CryptoKit

enum CryptoHash {
    static func sha256Prefix8(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
