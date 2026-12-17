import Foundation

/// Broker-First IPC requests. Notice there is NO `.material` request:
/// plaintext secrets never leave `ferret9d`. All command execution happens inside the daemon.
public enum Request: Codable, Equatable, Sendable {
    case ping
    case status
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
        approval: ApprovalPolicy?,
        tags: [String]?
    )
    case update(
        name: String,
        detail: String?,
        clearDetail: Bool?,
        kind: String?,
        rename: String?,
        approval: ApprovalPolicy?,
        tags: [String]?
    )
    case replaceInline(
        name: String,
        candidateName: String?,
        label: String,
        contentBase64: String,
        origin: String?
    )
    case delete(name: String)
    case probePlan(name: String)
    case test(name: String)
    case exec(ExecRequest)
    case auditList(limit: Int, credential: String?, session: String?, onlyWrites: Bool?)
    case pendingApprovals
    case resolveApproval(id: String, approve: Bool, reason: String?)
    case migrateFromV1(sourceDir: String, overwrite: Bool, dryRun: Bool)
    case exportBackup(passphrase: String)
    case importBackup(backupBase64: String, passphrase: String, overwrite: Bool)
    case totpStatus
    case totpBeginSetup(account: String?, leaseDurationSeconds: Int?)
    case totpConfirmSetup(code: String)
    case totpCancelSetup
    case totpUnlock(code: String)
    case totpLock
    case totpUpdateLease(leaseDurationSeconds: Int, code: String?)
    case totpDisable(code: String)
}

public struct ExecRequest: Codable, Equatable, Sendable {
    public var name: String
    public var command: [String]
    public var cwd: String
    public var reviewed: Bool
    public var session: String
    public var timeoutSeconds: Double
    public var requireReviewForWrites: Bool
    /// Optional non-secret environment variables forwarded from caller (e.g. LANG, TERM, HTTP_PROXY).
    public var passthroughEnv: [String: String]

    public init(
        name: String,
        command: [String],
        cwd: String = FileManager.default.currentDirectoryPath,
        reviewed: Bool = false,
        session: String = "",
        timeoutSeconds: Double = 120,
        requireReviewForWrites: Bool = false,
        passthroughEnv: [String: String] = [:]
    ) {
        self.name = name
        self.command = command
        self.cwd = cwd
        self.reviewed = reviewed
        self.session = session
        self.timeoutSeconds = timeoutSeconds
        self.requireReviewForWrites = requireReviewForWrites
        self.passthroughEnv = passthroughEnv
    }
}

public struct Response: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String
    public var version: String?
    public var status: DaemonStatus?
    public var credentials: [CredentialSummary]
    public var candidates: [ImportCandidate]
    public var inspect: InspectReport?
    public var audits: [AuditEntry]
    public var approvals: [PendingApproval]
    public var migration: MigrationReport?
    public var probePlan: ProbePlan?
    public var probeResult: ProbeResult?
    public var backupBase64: String?
    public var backupImport: BackupImportReport?
    public var totpStatus: TOTPStatus?
    public var totpSetup: TOTPSetupChallenge?

    public init(
        ok: Bool,
        message: String,
        version: String? = nil,
        status: DaemonStatus? = nil,
        credentials: [CredentialSummary] = [],
        candidates: [ImportCandidate] = [],
        inspect: InspectReport? = nil,
        audits: [AuditEntry] = [],
        approvals: [PendingApproval] = [],
        migration: MigrationReport? = nil,
        probePlan: ProbePlan? = nil,
        probeResult: ProbeResult? = nil,
        backupBase64: String? = nil,
        backupImport: BackupImportReport? = nil,
        totpStatus: TOTPStatus? = nil,
        totpSetup: TOTPSetupChallenge? = nil
    ) {
        self.ok = ok
        self.message = message
        self.version = version
        self.status = status
        self.credentials = credentials
        self.candidates = candidates
        self.inspect = inspect
        self.audits = audits
        self.approvals = approvals
        self.migration = migration
        self.probePlan = probePlan
        self.probeResult = probeResult
        self.backupBase64 = backupBase64
        self.backupImport = backupImport
        self.totpStatus = totpStatus
        self.totpSetup = totpSetup
    }
}

/// Framed streaming messages sent from `ferret9d` back to CLI/App over Unix Socket.
public enum StreamFrame: Codable, Equatable, Sendable {
    case response(Response)
    case stdout(Data)
    case stderr(Data)
    case notice(String)
    case exit(status: Int32, blocked: Bool, timedOut: Bool)
}

public enum Wire {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
