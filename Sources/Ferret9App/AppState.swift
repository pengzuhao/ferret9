import AppKit
import Ferret9Core
import Foundation
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case vault = "凭据列表"
    case audit = "审计日志"
    case catalog = "凭据目录与格式"
    var id: String { rawValue }
}

enum CredentialSortField: String, Equatable {
    case name
    case kind
}

enum SidebarSelection: Hashable {
    case candidate(String)
    case credential(String)
}

struct CandidateDraft: Equatable {
    var name: String
    var kind: String
    var detail: String
    var approval: ApprovalPolicy
}

struct ActiveImportSession {
    var label: String
    var originPath: String?
    var payload: Data
}

struct OnboardingImportItem: Identifiable, Equatable {
    let id: String
    let originalName: String
    let kind: String
    let fingerprint: String
    let sourceDisplayPath: String
    let absolutePath: String
    let alreadyImported: Bool
    var selected: Bool
    var name: String
    var detail: String
    var approval: ApprovalPolicy
}

@MainActor
final class AppState: ObservableObject {
    @Published var credentials: [CredentialSummary] = []
    @Published var candidates: [ImportCandidate] = []
    @Published var candidateDrafts: [String: CandidateDraft] = [:]
    @Published var audits: [AuditEntry] = []
    @Published var pendingApprovals: [PendingApproval] = []
    @Published var daemonStatus: DaemonStatus?

    @Published var selectedTab: AppTab = .vault
    @Published var selection: SidebarSelection?
    @Published var isDrawerOpen: Bool = true
    @Published var searchText: String = ""
    @Published var kindFilter: String = "all" // "all" | "protected" | specific kind
    @Published var sortField: CredentialSortField = .kind
    @Published var sortAscending: Bool = true
    @Published var auditWritesOnly: Bool = false
    @Published var auditSearchText: String = ""

    @Published var isBusy: Bool = false
    @Published var statusMessage: String = ""
    @Published var importFeedback: String = ""
    @Published var pendingImportKind: String = ""
    @Published var showImportSheet: Bool = false
    @Published var showSettingsSheet: Bool = false
    @Published var showOnboardingWizard: Bool = false
    @Published var openSettingsSectionRaw: String = ""
    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "ferret9.language")
        }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            UserDefaults.standard.set(hasCompletedOnboarding, forKey: "ferret9.onboardingDone")
        }
    }
    @Published var requireBiometricForApprovals: Bool = true
    @Published var agentGuards: [AgentGuardStatus] = []
    @Published var bleStatus: BLEProximityStatus?

    @Published var probeSheetCredential: CredentialSummary?
    @Published var activeProbePlan: ProbePlan?
    @Published var activeProbeResult: ProbeResult?
    @Published var isProbing: Bool = false
    @Published var probeError: String = ""
    @Published var lastProbeByCredential: [String: ProbeResult] = [:]

    var activeImport: ActiveImportSession?
    private var pollTask: Task<Void, Never>?

    init() {
        let savedLang = UserDefaults.standard.string(forKey: "ferret9.language") ?? "system"
        self.language = AppLanguage(rawValue: savedLang) ?? .system
        self.hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "ferret9.onboardingDone")
        startPollingApprovals()
    }

    var isEnglish: Bool { language.isEnglish }

    func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }

    func openOnboarding() {
        showOnboardingWizard = true
    }

    func markOnboardingSeen() {
        hasCompletedOnboarding = true
        showOnboardingWizard = false
    }

    deinit {
        pollTask?.cancel()
    }

    var availableKinds: [String] {
        Array(Set(credentials.map(\.kind))).sorted()
    }

    var protectedCount: Int {
        credentials.filter { $0.approval != .never }.count
    }

    var filteredCredentials: [CredentialSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = credentials.filter { item in
            let kindOK: Bool
            if kindFilter == "all" {
                kindOK = true
            } else if kindFilter == "protected" {
                kindOK = item.approval != .never
            } else {
                kindOK = item.kind == kindFilter
            }
            let queryOK = q.isEmpty
                || item.name.lowercased().contains(q)
                || item.kind.lowercased().contains(q)
                || item.detail.lowercased().contains(q)
                || item.fingerprint.lowercased().contains(q)
            return kindOK && queryOK
        }
        return matched.sorted { lhs, rhs in
            switch sortField {
            case .name:
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                return sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            case .kind:
                let lKind = ProviderStyle.forKind(lhs.kind).label
                let rKind = ProviderStyle.forKind(rhs.kind).label
                let cmp = lKind.localizedStandardCompare(rKind)
                if cmp != .orderedSame {
                    return sortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    func toggleSort(_ field: CredentialSortField) {
        if sortField == field {
            sortAscending.toggle()
        } else {
            sortField = field
            sortAscending = true
        }
    }

    var filteredAudits: [AuditEntry] {
        let q = auditSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return audits.filter { entry in
            let writeOK = !auditWritesOnly || entry.writeOperation
            let queryOK = q.isEmpty
                || entry.credential.lowercased().contains(q)
                || entry.command.lowercased().contains(q)
                || entry.session.lowercased().contains(q)
                || entry.action.lowercased().contains(q)
            return writeOK && queryOK
        }
    }

    func draft(for candidate: ImportCandidate) -> CandidateDraft {
        candidateDrafts[candidate.name] ?? CandidateDraft(
            name: candidate.name,
            kind: candidate.kind,
            detail: candidate.detail,
            approval: .never
        )
    }

    func updateDraft(for originalName: String, _ draft: CandidateDraft) {
        candidateDrafts[originalName] = draft
    }

    func selectCredential(_ name: String) {
        selection = .credential(name)
        isDrawerOpen = true
    }

    func selectCandidate(_ name: String) {
        selection = .candidate(name)
        isDrawerOpen = true
    }

    func copyCommand(for name: String, kind: String) {
        let cmd = ProviderRegistry.shared.exampleCommand(name: name, kind: kind)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        statusMessage = "已复制：\(cmd)"
    }

    func reloadAll() {
        runAction {
            async let statusRes = BrokerClient.callAsync(.status)
            async let listRes = BrokerClient.callAsync(.list)
            async let auditRes = BrokerClient.callAsync(.auditList(limit: 200, credential: nil, session: nil, onlyWrites: false))
            async let approvalRes = BrokerClient.callAsync(.pendingApprovals)

            let st = try await statusRes
            let list = try await listRes
            let aud = try await auditRes
            let app = try await approvalRes

            self.daemonStatus = st.status
            if list.ok {
                self.credentials = list.credentials
                if self.selection == nil, let first = list.credentials.first {
                    self.selection = .credential(first.name)
                }
            }
            if aud.ok { self.audits = aud.audits }
            if app.ok { self.pendingApprovals = app.approvals }
            self.statusMessage = list.message
            if self.daemonStatus != nil && self.credentials.isEmpty && !self.hasCompletedOnboarding
                && !self.showOnboardingWizard && !self.showImportSheet {
                self.showOnboardingWizard = true
            }
        }
    }

    func refreshAudits() {
        runAction {
            let res = try await BrokerClient.callAsync(.auditList(limit: 200, credential: nil, session: nil, onlyWrites: false))
            if res.ok {
                self.audits = res.audits
                self.statusMessage = res.message
            }
        }
    }

    func openImport(forKind kind: String = "") {
        pendingImportKind = kind
        importFeedback = ""
        showImportSheet = true
    }

    func importDiscoveredItems(_ selections: [OnboardingImportItem]) async -> (added: Int, failed: [String]) {
        var added = 0
        var failed: [String] = []
        var lastName: String?

        for item in selections where item.selected && !item.alreadyImported {
            let url = URL(fileURLWithPath: item.absolutePath)
            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                failed.append("\(item.name) (\(t("无法读取源文件", "Failed to read source file")))")
                continue
            }
            let cleanName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = cleanName.isEmpty ? item.originalName : cleanName
            let overrideName: String? = (finalName == item.originalName) ? nil : finalName
            let cleanDetail = item.detail.trimmingCharacters(in: .whitespacesAndNewlines)

            do {
                let res = try await BrokerClient.callAsync(.addInline(
                    name: item.originalName,
                    label: url.lastPathComponent,
                    contentBase64: data.base64EncodedString(),
                    origin: item.absolutePath,
                    overrideName: overrideName,
                    overrideKind: nil,
                    overrideDetail: cleanDetail.isEmpty ? nil : cleanDetail,
                    approval: item.approval,
                    tags: nil
                ))
                if res.ok {
                    added += 1
                    lastName = overrideName ?? item.originalName
                    self.credentials = res.credentials
                } else {
                    failed.append("\(finalName) (\(res.message))")
                }
            } catch {
                failed.append("\(finalName) (\(error.localizedDescription))")
            }
        }

        if let lastName {
            self.selectedTab = .vault
            self.selection = .credential(lastName)
        }
        self.hasCompletedOnboarding = true
        self.statusMessage = t(
            "已导入 \(added) 条\(failed.isEmpty ? "" : "，失败 \(failed.count) 条")",
            "Imported \(added)\(failed.isEmpty ? "" : ", \(failed.count) failed")"
        )
        return (added, failed)
    }

    func inspectImport(
        data: Data,
        label: String,
        originPath: String?,
        defaultName: String = "",
        defaultKind: String = "",
        defaultDetail: String = ""
    ) {
        importFeedback = ""
        activeImport = ActiveImportSession(label: label, originPath: originPath, payload: data)
        runAction {
            do {
                let res = try await BrokerClient.callAsync(.inspectText(label: label, contentBase64: data.base64EncodedString()))
                self.statusMessage = res.message
                if res.ok {
                    self.candidates = res.candidates
                    self.candidateDrafts = [:]
                    let useCustomName = res.candidates.count == 1 && !defaultName.isEmpty
                    for cand in res.candidates {
                        self.candidateDrafts[cand.name] = CandidateDraft(
                            name: useCustomName ? defaultName : cand.name,
                            kind: defaultKind.isEmpty ? cand.kind : defaultKind,
                            detail: defaultDetail.isEmpty ? cand.detail : defaultDetail,
                            approval: .never
                        )
                    }
                    if let first = res.candidates.first {
                        self.selectedTab = .vault
                        self.selection = .candidate(first.name)
                        self.isDrawerOpen = true
                        self.showImportSheet = false
                    } else {
                        self.importFeedback = "未识别到有效凭据，请核对下方格式说明，或切换到「按类型填写」直接录入。"
                    }
                } else {
                    self.importFeedback = res.message
                }
            } catch {
                self.importFeedback = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
                throw error
            }
        }
    }

    func importCandidates(_ targets: [ImportCandidate]) {
        guard let session = activeImport, !targets.isEmpty else { return }
        let draftsSnapshot = candidateDrafts
        runAction {
            var added = 0
            var failed: [String] = []
            var lastName: String?

            for item in targets {
                let draft = draftsSnapshot[item.name]
                let overrideName = (draft?.name.isEmpty == false && draft?.name != item.name) ? draft?.name : nil
                let overrideKind = (draft?.kind.isEmpty == false) ? draft?.kind : nil
                let overrideDetail = (draft?.detail.isEmpty == false) ? draft?.detail : nil

                let res = try await BrokerClient.callAsync(.addInline(
                    name: item.name,
                    label: session.label,
                    contentBase64: session.payload.base64EncodedString(),
                    origin: session.originPath,
                    overrideName: overrideName,
                    overrideKind: overrideKind,
                    overrideDetail: overrideDetail,
                    approval: draft?.approval ?? .never,
                    tags: nil
                ))
                if res.ok {
                    added += 1
                    lastName = overrideName ?? item.name
                    self.credentials = res.credentials
                    self.candidates.removeAll { $0.name == item.name }
                    self.candidateDrafts.removeValue(forKey: item.name)
                } else {
                    failed.append("\(item.name)（\(res.message)）")
                }
            }

            if self.candidates.isEmpty {
                self.activeImport = nil
            }
            if let nextCand = self.candidates.first {
                self.selection = .candidate(nextCand.name)
            } else if let lastName {
                self.selection = .credential(lastName)
            }
            self.statusMessage = failed.isEmpty
                ? "已入库 \(added) 条"
                : "入库 \(added) 条，失败 \(failed.count) 条：\(failed.joined(separator: "、"))"
        }
    }

    func discardCandidates() {
        candidates = []
        candidateDrafts = [:]
        activeImport = nil
        if case .candidate = selection {
            selection = credentials.first.map { .credential($0.name) }
        }
    }

    func saveCredential(originalName: String, newName: String, kind: String, detail: String, approval: ApprovalPolicy) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKind = kind.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            statusMessage = "名称不能为空"
            return
        }
        runAction {
            let res = try await BrokerClient.callAsync(.update(
                name: originalName,
                detail: trimmedDetail.isEmpty ? nil : trimmedDetail,
                clearDetail: trimmedDetail.isEmpty,
                kind: trimmedKind.isEmpty ? nil : trimmedKind,
                rename: trimmedName == originalName ? nil : trimmedName,
                approval: approval,
                tags: nil
            ))
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
                self.selection = .credential(trimmedName)
                if self.kindFilter != "all" && self.kindFilter != "protected" && !trimmedKind.isEmpty && trimmedKind != self.kindFilter {
                    self.kindFilter = "all"
                }
            }
        }
    }

    func replaceCredential(name: String, fileURL: URL) {
        guard let data = try? Data(contentsOf: fileURL) else {
            statusMessage = "无法读取文件 \(fileURL.lastPathComponent)"
            return
        }
        runAction {
            let res = try await BrokerClient.callAsync(.replaceInline(
                name: name,
                candidateName: nil,
                label: fileURL.lastPathComponent,
                contentBase64: data.base64EncodedString(),
                origin: fileURL.path
            ))
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
            }
        }
    }

    func deleteCredential(name: String) {
        runAction {
            let res = try await BrokerClient.callAsync(.delete(name: name))
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
                self.selection = self.credentials.first.map { .credential($0.name) }
            }
        }
    }

    func openProbeSheet(for credential: CredentialSummary) {
        probeSheetCredential = credential
        activeProbePlan = nil
        activeProbeResult = lastProbeByCredential[credential.name]
        probeError = ""
        isProbing = false

        Task { @MainActor in
            do {
                let res = try await BrokerClient.callAsync(.probePlan(name: credential.name), timeoutSeconds: 5)
                if res.ok, let plan = res.probePlan {
                    self.activeProbePlan = plan
                } else {
                    self.probeError = res.message
                }
            } catch {
                self.probeError = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    func closeProbeSheet() {
        probeSheetCredential = nil
        activeProbePlan = nil
        activeProbeResult = nil
        probeError = ""
        isProbing = false
    }

    func confirmAndRunProbe() {
        guard let cred = probeSheetCredential, !isProbing else { return }
        isProbing = true
        probeError = ""
        activeProbeResult = nil

        Task { @MainActor in
            do {
                if cred.approval == .always && self.requireBiometricForApprovals {
                    try await BiometricAuth.authenticate(reason: "验证身份以执行只读探测：\(cred.name)")
                }
                let res = try await BrokerClient.callAsync(.test(name: cred.name), timeoutSeconds: 30)
                if let result = res.probeResult {
                    self.activeProbeResult = result
                    self.lastProbeByCredential[cred.name] = result
                    self.statusMessage = "\(cred.name)：\(result.summary)（\(result.durationMs)ms）"
                } else {
                    self.probeError = res.message
                }
                if let audRes = try? await BrokerClient.callAsync(.auditList(limit: 200, credential: nil, session: nil, onlyWrites: false)), audRes.ok {
                    self.audits = audRes.audits
                }
            } catch {
                self.probeError = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
            }
            self.isProbing = false
        }
    }

    func resolveApproval(_ item: PendingApproval, approve: Bool) {
        runAction {
            if approve && self.requireBiometricForApprovals {
                try await BiometricAuth.authenticate(reason: "批准执行 \(item.credential): \(item.command)")
            }
            let res = try await BrokerClient.callAsync(.resolveApproval(
                id: item.id,
                approve: approve,
                reason: approve ? "通过 Touch ID / 本机验证批准" : "用户在 Ferret9 中拒绝"
            ))
            self.statusMessage = res.message
            if res.ok {
                self.pendingApprovals = res.approvals
            }
        }
    }

    func refreshAgentGuards() {
        agentGuards = AgentGuardInstaller.inspectAll()
    }

    func installOrRestartUserDaemon() async throws {
        let embeddedCLI = Bundle.main.resourceURL?.appendingPathComponent("bin/ferret9").path
        let cliPath: String
        if let embeddedCLI, FileManager.default.isExecutableFile(atPath: embeddedCLI) {
            cliPath = embeddedCLI
        } else {
            cliPath = AgentGuardInstaller.defaultFerret9Binary()
        }
        guard FileManager.default.isExecutableFile(atPath: cliPath) else {
            throw Ferret9Error.notFound("未找到 ferret9 CLI（期望位置：/usr/local/bin/ferret9）")
        }
        let outcome = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<BrokerExecutor.ProcessResult, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let res = try BrokerExecutor.runProcess(
                        binary: cliPath,
                        arguments: ["daemon", "install"],
                        cwd: nil,
                        env: ProcessInfo.processInfo.environment,
                        timeoutSeconds: 15
                    )
                    cont.resume(returning: res)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        if outcome.status != 0 {
            throw Ferret9Error.unavailable(outcome.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        reloadAll()
    }

    func exportEncryptedBackup(to url: URL, passphrase: String) async throws -> String {
        if requireBiometricForApprovals {
            try await BiometricAuth.authenticate(reason: "验证身份以导出加密凭据备份")
        }
        let res = try await BrokerClient.callAsync(.exportBackup(passphrase: passphrase), timeoutSeconds: 60)
        guard res.ok, let b64 = res.backupBase64, let data = Data(base64Encoded: b64) else {
            throw Ferret9Error.unavailable(res.message)
        }
        try SecureFile.writePrivateAtomic(data, to: url)
        statusMessage = res.message
        return "\(res.message) → \(url.lastPathComponent)"
    }

    func importEncryptedBackup(from url: URL, passphrase: String, overwrite: Bool) async throws -> String {
        let data = try Data(contentsOf: url)
        let res = try await BrokerClient.callAsync(
            .importBackup(backupBase64: data.base64EncodedString(), passphrase: passphrase, overwrite: overwrite),
            timeoutSeconds: 60
        )
        guard res.ok else {
            throw Ferret9Error.unavailable(res.message)
        }
        credentials = res.credentials
        if selection == nil, let first = credentials.first {
            selection = .credential(first.name)
        }
        statusMessage = res.message
        return res.message
    }

    func refreshBLEStatus() {
        Task { @MainActor in
            if let res = try? await BrokerClient.callAsync(.bleStatus, timeoutSeconds: 4), res.ok {
                self.bleStatus = res.bleStatus
            }
        }
    }

    func startBLEScan(durationSeconds: Int = 15) async throws -> String {
        let res = try await BrokerClient.callAsync(.bleScan(durationSeconds: durationSeconds), timeoutSeconds: 6)
        guard res.ok else { throw Ferret9Error.unavailable(res.message) }
        self.bleStatus = res.bleStatus
        return res.message
    }

    func updateBLEConfig(enabled: Bool?, lockTimeoutSeconds: Int?, rssiThreshold: Int?) async throws -> String {
        let current = bleStatus
        let currentlyEnabled = current?.enabled ?? false
        let currentTimeout = current?.lockTimeoutSeconds ?? 45
        let currentRSSI = current?.rssiThreshold ?? -75
        let needsAdmin = currentlyEnabled && (
            enabled == false
            || (lockTimeoutSeconds.map { $0 > currentTimeout } ?? false)
            || (rssiThreshold.map { $0 < currentRSSI } ?? false)
        )

        var grant: AdminAuthGrant?
        if needsAdmin {
            let prompt = enabled == false
                ? "验证 macOS 管理员权限以关闭蓝牙人走自动锁。"
                : "验证 macOS 管理员权限以放宽蓝牙人走自动锁阈值。"
            grant = try await Task.detached(priority: .userInitiated) {
                try AdminAuthorization.requestAdminGrant(prompt: prompt)
            }.value
        }
        defer { grant?.release() }

        let res = try await BrokerClient.callAsync(
            .bleConfigure(
                enabled: enabled,
                lockTimeoutSeconds: lockTimeoutSeconds,
                rssiThreshold: rssiThreshold,
                adminAuthExternalFormBase64: grant?.externalFormBase64
            ),
            timeoutSeconds: 8
        )
        guard res.ok else { throw Ferret9Error.unavailable(res.message) }
        self.bleStatus = res.bleStatus
        return res.message
    }

    func bindBLEDevice(_ device: BLEObservedDevice) async throws -> String {
        let res = try await BrokerClient.callAsync(.bleBindDevice(device: device), timeoutSeconds: 6)
        guard res.ok else { throw Ferret9Error.unavailable(res.message) }
        self.bleStatus = res.bleStatus
        return res.message
    }

    func unbindBLEDevice(_ deviceId: String) async throws -> String {
        var grant: AdminAuthGrant?
        if bleStatus?.enabled == true {
            grant = try await Task.detached(priority: .userInitiated) {
                try AdminAuthorization.requestAdminGrant(prompt: "验证 macOS 管理员权限以解绑蓝牙设备。")
            }.value
        }
        defer { grant?.release() }

        let res = try await BrokerClient.callAsync(
            .bleUnbindDevice(deviceId: deviceId, adminAuthExternalFormBase64: grant?.externalFormBase64),
            timeoutSeconds: 6
        )
        guard res.ok else { throw Ferret9Error.unavailable(res.message) }
        self.bleStatus = res.bleStatus
        return res.message
    }

    func unlockBLEManually() async throws -> String {
        let grant = try await Task.detached(priority: .userInitiated) {
            try AdminAuthorization.requestAdminGrant(prompt: "验证 macOS 管理员权限以临时解锁蓝牙人走自动锁。")
        }.value
        defer { grant.release() }

        let res = try await BrokerClient.callAsync(
            .bleManualUnlock(adminAuthExternalFormBase64: grant.externalFormBase64),
            timeoutSeconds: 6
        )
        guard res.ok else { throw Ferret9Error.unavailable(res.message) }
        self.bleStatus = res.bleStatus
        return res.message
    }

    private func startPollingApprovals() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self else { break }
                if let res = try? await BrokerClient.callAsync(.pendingApprovals, timeoutSeconds: 3), res.ok {
                    if self.pendingApprovals != res.approvals {
                        self.pendingApprovals = res.approvals
                    }
                }
            }
        }
    }

    private func runAction(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task { @MainActor in
            do {
                try await work()
            } catch {
                self.statusMessage = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
            }
            self.isBusy = false
        }
    }
}
