import Darwin
import Foundation

public struct ExecExit: Equatable, Sendable {
    public var status: Int32
    public var blocked: Bool
    public var timedOut: Bool
}

public enum BrokerClient {
    public static func call(
        _ request: Request,
        socketPath: String = Ferret9Paths.defaultSocketPath(),
        timeoutSeconds: Int = 35
    ) throws -> Response {
        let fd = try LocalSocket.connect(socketPath, timeoutSeconds: timeoutSeconds)
        defer { Darwin.close(fd) }
        try LocalSocket.send(fd, Wire.encode(request))
        let frame = try Wire.decode(StreamFrame.self, from: LocalSocket.receive(fd))
        if case .response(let res) = frame {
            return res
        }
        throw Ferret9Error.invalid("意外的流式响应帧")
    }

    public static func callAsync(
        _ request: Request,
        socketPath: String = Ferret9Paths.defaultSocketPath(),
        timeoutSeconds: Int = 35
    ) async throws -> Response {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let response = try call(request, socketPath: socketPath, timeoutSeconds: timeoutSeconds)
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public static func exec(
        _ request: ExecRequest,
        socketPath: String = Ferret9Paths.defaultSocketPath(),
        onStdout: (Data) -> Void,
        onStderr: (Data) -> Void,
        onNotice: (String) -> Void
    ) throws -> ExecExit {
        let sockTimeout = max(90, Int(request.timeoutSeconds) + 75)
        let fd = try LocalSocket.connect(socketPath, timeoutSeconds: sockTimeout)
        defer { Darwin.close(fd) }
        try LocalSocket.send(fd, Wire.encode(Request.exec(request)))

        while true {
            let data = try LocalSocket.receive(fd)
            let frame = try Wire.decode(StreamFrame.self, from: data)
            switch frame {
            case .stdout(let chunk):
                onStdout(chunk)
            case .stderr(let chunk):
                onStderr(chunk)
            case .notice(let text):
                onNotice(text)
            case .exit(let status, let blocked, let timedOut):
                return ExecExit(status: status, blocked: blocked, timedOut: timedOut)
            case .response(let res):
                if !res.ok {
                    onStderr(Data((res.message + "\n").utf8))
                    return ExecExit(status: 2, blocked: false, timedOut: false)
                }
                return ExecExit(status: 0, blocked: false, timedOut: false)
            }
        }
    }
}

/// Core request router inside `ferret9d` handling vault management, audits, approvals,
/// and broker-side streaming command execution.
public final class BrokerRouter: @unchecked Sendable {
    public let vault: EncryptedVault
    public let audit: AuditStore
    public let approvalGate: ApprovalGate
    public let registry: ProviderRegistry
    public let mode: DaemonMode
    public let socketPath: String
    public let peerTrust: PeerTrustPolicy
    public let bleManager: BLEProximityManager?
    public let bleScanTrigger: (@Sendable (Int) -> Void)?
    public let adminAuthorizer: @Sendable (String?) throws -> Void

    public init(
        vault: EncryptedVault,
        audit: AuditStore,
        approvalGate: ApprovalGate = ApprovalGate(),
        registry: ProviderRegistry = .shared,
        mode: DaemonMode = .user,
        socketPath: String = Ferret9Paths.userSocket,
        peerTrust: PeerTrustPolicy = .strictGUIOnly,
        bleManager: BLEProximityManager? = nil,
        bleScanTrigger: (@Sendable (Int) -> Void)? = nil,
        adminAuthorizer: @escaping @Sendable (String?) throws -> Void = { try AdminAuthorization.verifyExternalForm(base64: $0) }
    ) {
        self.vault = vault
        self.audit = audit
        self.approvalGate = approvalGate
        self.registry = registry
        self.mode = mode
        self.socketPath = socketPath
        self.peerTrust = peerTrust
        self.bleManager = bleManager
        self.bleScanTrigger = bleScanTrigger
        self.adminAuthorizer = adminAuthorizer
    }

    private func requireTrustedGUI(peer: PeerIdentity?, credential: String, action: String) throws {
        guard peerTrust.isTrustedGUI(peer) else {
            audit.append(AuditEntry(
                action: "auth-denied",
                credential: credential,
                command: action,
                blocked: true,
                status: 2,
                peerPID: peer?.pid,
                peerPath: peer?.executablePath,
                outputPreview: "拒绝非 Ferret9.app 进程执行高权限管理操作"
            ))
            throw Ferret9Error.refused("安全拦截：\(action)仅允许在 Ferret9.app 内操作，拒绝来自 CLI 或外部进程的越权请求")
        }
    }

    public func dispatch(
        _ request: Request,
        peer: PeerIdentity?,
        emit: @escaping @Sendable (StreamFrame) -> Void
    ) {
        if case .exec(let execReq) = request {
            handleExec(execReq, peer: peer, emit: emit)
            return
        }
        let response = handleUnary(request, peer: peer)
        emit(.response(response))
    }

    public func handleUnary(_ request: Request, peer: PeerIdentity? = nil) -> Response {
        do {
            switch request {
            case .ping:
                return Response(ok: true, message: "ok", version: Ferret9Paths.version)

            case .status:
                let posture = SecurityPosture(
                    zeroResidentMemory: vault.isZeroResident,
                    coreDumpsDisabled: ProcessHardening.isCoreDumpDisabled(),
                    antiAttachEnabled: ProcessHardening.isAntiAttachEnabled,
                    hardenedRuntime: ProcessHardening.hasHardenedRuntime(),
                    keySealBackend: vault.keySealBackend
                )
                let st = DaemonStatus(
                    version: Ferret9Paths.version,
                    mode: mode,
                    vaultPath: vault.fileURL.path,
                    socketPath: socketPath,
                    credentialCount: (try? vault.count()) ?? 0,
                    pendingApprovalCount: approvalGate.pendingCount(),
                    customProviderCount: registry.customCount,
                    securityPosture: posture
                )
                return Response(ok: true, message: "ok", version: Ferret9Paths.version, status: st)

            case .list:
                let items = try vault.list()
                let msg = items.isEmpty ? "没有已纳管凭据" : "已纳管 \(items.count) 条"
                return Response(ok: true, message: msg, credentials: items)

            case .inspectText(let label, let b64):
                guard let data = Data(base64Encoded: b64) else { throw Ferret9Error.invalid("Base64 无效") }
                let (candidates, diag) = Importer.analyze(data: data, source: label, registry: registry)
                let report = InspectReport(
                    encoding: diag.encoding,
                    segmentCount: diag.segmentCount,
                    attempts: diag.attempts,
                    warnings: diag.warnings
                )
                if candidates.isEmpty {
                    let hints = diag.attempts.isEmpty ? "" : " 已尝试：\(diag.attempts.joined(separator: "、"))。"
                    return Response(ok: true, message: "没有识别出凭据。\(hints)", candidates: [], inspect: report)
                }
                let low = candidates.filter { $0.confidence == .low }.count
                var msg = "识别到 \(candidates.count) 条"
                if low > 0 { msg += "（\(low) 条低置信）" }
                return Response(ok: true, message: msg, candidates: candidates, inspect: report)

            case .addInline(let name, let label, let b64, let origin, let overrideName, let overrideKind, let overrideDetail, let approval, let tags):
                guard let data = Data(base64Encoded: b64) else { throw Ferret9Error.invalid("Base64 无效") }
                var prepared = try Importer.select(data, source: label, name: name, registry: registry)
                if let overrideName, !overrideName.isEmpty {
                    try EncryptedVault.validateName(overrideName)
                    prepared.name = overrideName
                }
                if let overrideKind, !overrideKind.isEmpty {
                    try EncryptedVault.validateKind(overrideKind)
                    prepared.kind = overrideKind
                }
                if let overrideDetail, !overrideDetail.isEmpty {
                    prepared.detail = overrideDetail
                }
                let recordedOrigin = (origin?.isEmpty == false) ? origin : (label.contains("/") ? label : nil)
                let stored = prepared.toStored(
                    source: recordedOrigin,
                    approval: approval ?? .never,
                    tags: tags ?? []
                )
                try vault.add(stored)
                audit.append(AuditEntry(
                    action: "add",
                    credential: stored.name,
                    kind: stored.kind,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已添加 \(stored.name)", credentials: try vault.list())

            case .update(let name, let detail, let clearDetail, let kind, let rename, let approval, let tags):
                if let newApproval = approval {
                    let current = try vault.record(name: name)
                    if newApproval.strictnessRank < current.approval.strictnessRank {
                        try requireTrustedGUI(
                            peer: peer,
                            credential: name,
                            action: "降低审批等级（\(current.approval.rawValue) → \(newApproval.rawValue)）"
                        )
                    }
                }
                try vault.update(
                    name: name,
                    detail: detail,
                    clearDetail: clearDetail ?? false,
                    kind: kind,
                    rename: rename,
                    approval: approval,
                    tags: tags
                )
                let shown = (rename?.isEmpty == false) ? rename! : name
                audit.append(AuditEntry(
                    action: "update",
                    credential: shown,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已更新 \(shown)", credentials: try vault.list())

            case .replaceInline(let name, let candidateName, let label, let b64, let origin):
                try requireTrustedGUI(peer: peer, credential: name, action: "替换凭据内容")
                guard let data = Data(base64Encoded: b64) else { throw Ferret9Error.invalid("Base64 无效") }
                let existing = try vault.record(name: name)
                let replacement = try selectReplacement(
                    data: data,
                    source: label,
                    targetName: name,
                    candidateName: candidateName,
                    existingKind: existing.kind
                )
                try vault.replace(name: name, with: replacement, origin: origin)
                audit.append(AuditEntry(
                    action: "replace",
                    credential: name,
                    kind: replacement.kind,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已替换 \(name)", credentials: try vault.list())

            case .delete(let name):
                try requireTrustedGUI(peer: peer, credential: name, action: "删除凭据")
                try vault.delete(name: name)
                audit.append(AuditEntry(
                    action: "delete",
                    credential: name,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已删除 \(name)", credentials: try vault.list())

            case .probePlan(let name):
                let item = try vault.record(name: name)
                let plan = ProbeEngine.describe(item)
                return Response(ok: true, message: plan.summary, probePlan: plan)

            case .test(let name):
                let item = try vault.record(name: name)
                let allSecrets = (try? vault.allSecrets()) ?? item.secrets
                let result = ProbeEngine.execute(item, allSecrets: allSecrets)
                audit.append(
                    AuditEntry(
                        action: "probe",
                        credential: item.name,
                        kind: item.kind,
                        command: result.commandDisplay,
                        reviewed: true,
                        writeOperation: false,
                        approvedByHuman: true,
                        blocked: result.blocked,
                        status: result.exitCode,
                        durationMs: result.durationMs,
                        peerPID: peer?.pid,
                        peerPath: peer?.executablePath,
                        outputPreview: result.output.isEmpty ? result.summary : result.output
                    ),
                    secrets: allSecrets
                )
                return Response(ok: result.ok, message: result.summary, probeResult: result)

            case .auditList(let limit, let credential, let session, let onlyWrites):
                let entries = audit.query(
                    limit: limit,
                    credential: credential,
                    session: session,
                    onlyWrites: onlyWrites ?? false
                )
                return Response(ok: true, message: "共 \(entries.count) 条审计记录", audits: entries)

            case .pendingApprovals:
                let list = approvalGate.pendingList()
                return Response(ok: true, message: "待审批 \(list.count) 条", approvals: list)

            case .resolveApproval(let id, let approve, let reason):
                if approve {
                    try requireTrustedGUI(peer: peer, credential: id, action: "批准待审批操作")
                }
                let ok = approvalGate.resolve(id: id, approve: approve, reason: reason)
                return Response(
                    ok: ok,
                    message: ok ? (approve ? "已批准 \(id)" : "已拒绝 \(id)") : "未找到审批单 \(id)",
                    approvals: approvalGate.pendingList()
                )

            case .migrateFromV1(let sourceDir, let overwrite, let dryRun):
                if overwrite && !dryRun {
                    try requireTrustedGUI(peer: peer, credential: "*", action: "覆盖导入历史凭据")
                }
                let expanded = (sourceDir as NSString).expandingTildeInPath
                let report = try V1Migrator.migrate(
                    from: URL(fileURLWithPath: expanded, isDirectory: true),
                    into: vault,
                    overwrite: overwrite,
                    dryRun: dryRun
                )
                audit.append(AuditEntry(
                    action: "migrate-v1",
                    credential: "*",
                    command: "imported=\(report.imported) skipped=\(report.skippedExisting) verified=\(report.verifiedFingerprints)",
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                let ok = report.failed.isEmpty
                let msg = "迁移完成：发现 \(report.totalFound) 条，导入 \(report.imported) 条，跳过 \(report.skippedExisting) 条，指纹核验 \(report.verifiedFingerprints) 条"
                return Response(ok: ok, message: msg, credentials: try vault.list(), migration: report)

            case .exportBackup(let passphrase):
                try requireTrustedGUI(peer: peer, credential: "*", action: "导出加密备份")
                let data = try VaultBackup.export(vault: vault, passphrase: passphrase)
                let count = (try? vault.count()) ?? 0
                audit.append(AuditEntry(
                    action: "backup-export",
                    credential: "*",
                    command: "exported \(count) credentials (PBKDF2+AES-256-GCM)",
                    approvedByHuman: true,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(
                    ok: true,
                    message: "已导出 \(count) 条加密凭据备份",
                    backupBase64: data.base64EncodedString()
                )

            case .importBackup(let backupBase64, let passphrase, let overwrite):
                try requireTrustedGUI(peer: peer, credential: "*", action: "导入加密备份")
                guard let data = Data(base64Encoded: backupBase64) else {
                    throw Ferret9Error.invalid("备份数据 Base64 无效")
                }
                let report = try VaultBackup.restore(data: data, passphrase: passphrase, into: vault, overwrite: overwrite)
                audit.append(AuditEntry(
                    action: "backup-import",
                    credential: "*",
                    command: "imported=\(report.imported) overwritten=\(report.overwritten) skipped=\(report.skippedExisting)",
                    approvedByHuman: true,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                let msg = "恢复完成：新增 \(report.imported) 条，覆盖 \(report.overwritten) 条，跳过 \(report.skippedExisting) 条"
                return Response(ok: true, message: msg, credentials: try vault.list(), backupImport: report)

            case .bleStatus:
                guard let bleManager else {
                    throw Ferret9Error.unavailable("当前服务未启用蓝牙人走自动锁模块")
                }
                return Response(ok: true, message: "ok", bleStatus: bleManager.status())

            case .bleScan(let duration):
                try requireTrustedGUI(peer: peer, credential: "ble", action: "扫描附近蓝牙设备")
                guard let bleManager else {
                    throw Ferret9Error.unavailable("当前服务未启用蓝牙人走自动锁模块")
                }
                bleScanTrigger?(duration ?? 15)
                return Response(ok: true, message: "正在扫描已配对与附近蓝牙设备…", bleStatus: bleManager.status())

            case .bleConfigure(let enabled, let lockTimeoutSeconds, let rssiThreshold, let adminAuthB64):
                try requireTrustedGUI(peer: peer, credential: "ble", action: "修改蓝牙人走自动锁设置")
                guard let bleManager else {
                    throw Ferret9Error.unavailable("当前服务未启用蓝牙人走自动锁模块")
                }
                let needsAdmin = bleManager.requiresAdminAuth(
                    forEnabled: enabled,
                    lockTimeoutSeconds: lockTimeoutSeconds,
                    rssiThreshold: rssiThreshold
                )
                if needsAdmin {
                    try adminAuthorizer(adminAuthB64)
                }
                let updated = try bleManager.configure(
                    enabled: enabled,
                    lockTimeoutSeconds: lockTimeoutSeconds,
                    rssiThreshold: rssiThreshold
                )
                audit.append(AuditEntry(
                    action: "ble-config",
                    credential: "ble",
                    command: "enabled=\(enabled.map(String.init) ?? "-") timeout=\(lockTimeoutSeconds.map(String.init) ?? "-") rssi=\(rssiThreshold.map(String.init) ?? "-") adminVerified=\(needsAdmin)",
                    approvedByHuman: true,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "蓝牙人走自动锁配置已更新", bleStatus: updated)

            case .bleBindDevice(let device):
                try requireTrustedGUI(peer: peer, credential: "ble", action: "绑定蓝牙设备")
                guard let bleManager else {
                    throw Ferret9Error.unavailable("当前服务未启用蓝牙人走自动锁模块")
                }
                let updated = try bleManager.bindDevice(device)
                audit.append(AuditEntry(
                    action: "ble-bind",
                    credential: "ble",
                    command: "device=\(device.name) id=\(device.id)",
                    approvedByHuman: true,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已绑定蓝牙设备 \(device.name)", bleStatus: updated)

            case .bleUnbindDevice(let deviceId, let adminAuthB64):
                try requireTrustedGUI(peer: peer, credential: "ble", action: "解绑蓝牙设备")
                guard let bleManager else {
                    throw Ferret9Error.unavailable("当前服务未启用蓝牙人走自动锁模块")
                }
                let needsAdmin = bleManager.requiresAdminAuthForUnbind(deviceId: deviceId)
                if needsAdmin {
                    try adminAuthorizer(adminAuthB64)
                }
                let updated = try bleManager.unbindDevice(deviceId: deviceId)
                audit.append(AuditEntry(
                    action: "ble-unbind",
                    credential: "ble",
                    command: "deviceId=\(deviceId) adminVerified=\(needsAdmin)",
                    approvedByHuman: true,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已解绑蓝牙设备", bleStatus: updated)

            case .bleManualUnlock(let adminAuthB64):
                try requireTrustedGUI(peer: peer, credential: "ble", action: "临时解除蓝牙人走自动锁")
                guard let bleManager else {
                    throw Ferret9Error.unavailable("当前服务未启用蓝牙人走自动锁模块")
                }
                try adminAuthorizer(adminAuthB64)
                let updated = bleManager.manualUnlock()
                audit.append(AuditEntry(
                    action: "ble-unlock",
                    credential: "ble",
                    command: "manual-unlock adminVerified=true",
                    approvedByHuman: true,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath
                ))
                return Response(ok: true, message: "已通过管理员验证临时解锁（5 分钟）", bleStatus: updated)

            case .exec:
                return Response(ok: false, message: "请使用流式接口执行命令")
            }
        } catch let err as Ferret9Error {
            return Response(ok: false, message: err.errorDescription ?? "错误")
        } catch {
            return Response(ok: false, message: error.localizedDescription)
        }
    }

    private func handleExec(
        _ req: ExecRequest,
        peer: PeerIdentity?,
        emit: @escaping @Sendable (StreamFrame) -> Void
    ) {
        if let bleManager {
            let lockState = bleManager.isProximityLocked()
            if lockState.locked {
                let reason = lockState.reason ?? "BLE 近场锁定中（请在 Ferret9.app 解锁或靠近 Mac）"
                emit(.stderr(Data((reason + "\n").utf8)))
                emit(.exit(status: 2, blocked: true, timedOut: false))
                audit.append(AuditEntry(
                    action: "ble-locked",
                    session: req.session,
                    credential: req.name,
                    command: req.command.joined(separator: " "),
                    blocked: true,
                    status: 2,
                    peerPID: peer?.pid,
                    peerPath: peer?.executablePath,
                    outputPreview: reason
                ))
                return
            }
        }

        let item: StoredCredential
        do {
            item = try vault.record(name: req.name)
        } catch let err as Ferret9Error {
            emit(.response(Response(ok: false, message: err.errorDescription ?? "未找到凭据")))
            return
        } catch {
            emit(.response(Response(ok: false, message: error.localizedDescription)))
            return
        }

        let allSecrets = (try? vault.allSecrets()) ?? item.secrets
        let outcome = BrokerExecutor.execute(
            item: item,
            request: req,
            allVaultSecrets: allSecrets,
            peer: peer,
            registry: registry,
            approvalGate: approvalGate,
            emit: emit
        )

        audit.append(
            AuditEntry(
                action: "exec",
                session: req.session,
                credential: item.name,
                kind: item.kind,
                command: req.command.joined(separator: " "),
                reviewed: req.reviewed,
                writeOperation: outcome.writeOperation,
                approvedByHuman: outcome.approvedByHuman,
                blocked: outcome.blocked,
                status: outcome.status,
                durationMs: outcome.durationMs,
                peerPID: peer?.pid,
                peerPath: peer?.executablePath,
                outputPreview: outcome.combinedOutput
            ),
            secrets: allSecrets
        )
    }

    private func selectReplacement(
        data: Data,
        source: String,
        targetName: String,
        candidateName: String?,
        existingKind: String
    ) throws -> PreparedCredential {
        let (items, _) = Importer.prepare(data: data, source: source, registry: registry)
        guard !items.isEmpty else {
            throw Ferret9Error.invalid("新内容中未识别出有效凭据")
        }
        if let wanted = candidateName, !wanted.isEmpty {
            if let hit = items.first(where: { $0.name == wanted }) { return hit }
            throw Ferret9Error.notFound(wanted)
        }
        if let exact = items.first(where: { $0.name == targetName }) { return exact }
        if items.count == 1 { return items[0] }
        let sameKind = items.filter { $0.kind == existingKind }
        if sameKind.count == 1 { return sameKind[0] }
        let names = items.map(\.name).joined(separator: "、")
        throw Ferret9Error.invalid("新文件包含多条候选（\(names)），请用 --candidate 指定")
    }
}
