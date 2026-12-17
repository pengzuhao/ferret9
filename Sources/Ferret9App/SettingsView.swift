import AppKit
import Ferret9Core
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable {
    case service = "服务与安全"
    case totpAuth = "动态码二次认证"
    case guardHooks = "AI Agent 防护"
    case backup = "加密备份与迁移"
    var id: String { rawValue }

    func title(isEnglish: Bool) -> String {
        switch self {
        case .service: return isEnglish ? "Service & Security" : "服务与安全"
        case .totpAuth: return isEnglish ? "TOTP 2FA Lock" : "动态码二次认证"
        case .guardHooks: return isEnglish ? "AI Agent Guard" : "AI Agent 防护"
        case .backup: return isEnglish ? "Encrypted Backup" : "加密备份与迁移"
        }
    }
}

@MainActor
final class SettingsSheetModel: ObservableObject {
    @Published var section: SettingsSection = .service
    @Published var exportPassphrase: String = ""
    @Published var exportConfirm: String = ""
    @Published var importPassphrase: String = ""
    @Published var importOverwrite: Bool = false
    @Published var feedback: String = ""
    @Published var feedbackIsError: Bool = false
    @Published var isWorking: Bool = false

    // TOTP 2FA form state
    @Published var selectedLeaseDays: Int = 7
    @Published var customLeaseHoursText: String = "168"
    @Published var useCustomHours: Bool = false
    @Published var setupVerifyCode: String = ""
    @Published var leaseVerifyCode: String = ""
    @Published var disableVerifyCode: String = ""
}

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var model = SettingsSheetModel()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            HStack(spacing: 6) {
                ForEach(SettingsSection.allCases) { tab in
                    let active = model.section == tab
                    Button {
                        model.section = tab
                        model.feedback = ""
                        if tab == .totpAuth {
                            state.refreshTOTPStatus()
                            syncTOTPLeaseDraft()
                        }
                    } label: {
                        Text(tab.title(isEnglish: state.isEnglish))
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .primary : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(active ? Color(nsColor: .textBackgroundColor) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .shadow(color: active ? Color.black.opacity(0.06) : .clear, radius: 1, y: 1)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch model.section {
                    case .service:
                        serviceSection
                    case .totpAuth:
                        totpAuthSection
                    case .guardHooks:
                        guardSection
                    case .backup:
                        backupSection
                    }

                    if !model.feedback.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: model.feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(model.feedbackIsError ? .orange : .green)
                            Text(model.feedback)
                                .font(.caption)
                                .foregroundStyle(model.feedbackIsError ? .orange : .primary)
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            (model.feedbackIsError ? Color.orange : Color.green).opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                    }
                }
                .padding(18)
            }

            Divider()
            HStack {
                Text(state.t("100% 本地运行 · 零遥测 · 零第三方依赖", "100% Local · Zero Telemetry · Zero External Dependencies"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(state.t("完成", "Done")) {
                    state.showSettingsSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 640, height: 520)
        .onAppear {
            if state.openSettingsSectionRaw == "guardHooks" {
                model.section = .guardHooks
                state.openSettingsSectionRaw = ""
            }
            state.refreshAgentGuards()
            state.refreshTOTPStatus()
            syncTOTPLeaseDraft()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.t("Ferret9 设置", "Ferret9 Settings"))
                    .font(.headline)
                Text(state.t("管理界面语言、后台代发服务、AI Agent 防护 Hook 与跨机加密备份", "Manage language, daemon service, Agent Guard hooks, and encrypted backups"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                state.showSettingsSheet = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - Section 1: Service & Security

    private var serviceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: state.t("界面语言与开箱引导 / Language & Onboarding", "Language & Onboarding")) {
                HStack(spacing: 12) {
                    Text(state.t("界面语言", "UI Language"))
                        .font(.system(size: 13))
                    Picker("", selection: $state.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)

                    Spacer()

                    Button {
                        state.showSettingsSheet = false
                        state.openOnboarding()
                    } label: {
                        Label(state.t("重新扫描并导入本机凭据…", "Re-open Discovery Wizard…"), systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                }
            }

            settingsCard(title: state.t("后台代发服务（ferret9d）", "Daemon Service (ferret9d)")) {
                if let st = state.daemonStatus {
                    infoRow("状态", "在线 · v\(st.version)（\(st.mode.rawValue) 模式）", tint: .green)
                    infoRow("Vault", st.vaultPath)
                    infoRow("Socket", st.socketPath)
                    infoRow("统计", "已纳管 \(st.credentialCount) 条凭据 · 自定义 Provider \(st.customProviderCount) 个")
                } else {
                    infoRow("状态", "离线（点击下方一键安装并启动用户态服务）", tint: .orange)
                    infoRow("默认目录", Ferret9Paths.userRoot.path)
                }

                HStack(spacing: 10) {
                    Button {
                        runSettingsTask {
                            try await state.installOrRestartUserDaemon()
                            return "用户态后台服务已启动并就绪"
                        }
                    } label: {
                        Label(state.daemonStatus == nil ? state.t("一键启动服务（免 sudo）", "Start Service (No sudo)") : state.t("重启用户态服务", "Restart User Service"), systemImage: "bolt.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(model.isWorking)

                    Button {
                        let dir = Ferret9Paths.customProvidersDir
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    } label: {
                        Label(state.t("自定义 Provider 目录", "Custom Providers Folder"), systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }

            settingsCard(title: state.t("安全与审批边界", "Security & Approval Firewall")) {
                Toggle(state.t("批准操作、高敏探活与导出备份时要求 Touch ID / 本机身份验证", "Require Touch ID / local authentication for approvals, probes & backups"), isOn: $state.requireBiometricForApprovals)
                    .font(.system(size: 13))

                Divider()
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(.green)
                    Text("Daemon 进程鉴权已开启：批准待审批命令、删除/替换凭据、降低审批等级与导出加密备份仅允许在 Ferret9.app 内执行，自动拒绝 CLI 或 AI Agent 的越权请求并记录 auth-denied 审计。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Section 2: Agent Guard

    private var guardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.t("原生 Swift PreToolUse 防护（~3ms，无需 Python）", "Native Swift PreToolUse Guard (~3ms, Zero Python)"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(state.t("拦截 AI Agent 直读 ~/.ferret9 / ~/.kube / ~/.aws / ~/.ssh 等凭据文件及危险管理子命令", "Blocks AI agents from reading credential dotfiles or bypassing ferret9"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(state.t("一键启用全部已检测", "Install All Detected")) {
                    runSettingsTask {
                        let updated = try AgentGuardInstaller.installDetected()
                        state.refreshAgentGuards()
                        if updated.isEmpty {
                            return "未检测到已安装的 AI Agent 配置目录，可对下方任意工具单独点击启用"
                        }
                        return "已为 \(updated.count) 个工具启用原生 Swift Guard（重启对应工具生效）"
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(model.isWorking)
            }

            VStack(spacing: 0) {
                ForEach(Array(state.agentGuards.enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                if item.detected {
                                    Text("已检测")
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.blue.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.blue)
                                }
                            }
                            Text(item.configPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        hookStateBadge(item.state)

                        if item.state == .nativeSwift {
                            Button("卸载") {
                                runSettingsTask {
                                    _ = try AgentGuardInstaller.uninstall(agent: item.id)
                                    state.refreshAgentGuards()
                                    return "已卸载 \(item.displayName) 的 Ferret9 Guard Hook"
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.isWorking)
                        } else {
                            Button(item.state == .legacyPython ? "升级原生" : "启用") {
                                runSettingsTask {
                                    _ = try AgentGuardInstaller.install(agent: item.id)
                                    state.refreshAgentGuards()
                                    return "已为 \(item.displayName) 启用原生 Swift Guard（重启工具后生效）"
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(item.state == .legacyPython ? .orange : .accentColor)
                            .disabled(model.isWorking)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    if idx + 1 < state.agentGuards.count {
                        Divider().padding(.leading, 12)
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
            )
        }
    }

    // MARK: - Section 3: Encrypted Backup & Restore

    private var backupSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "导出加密备份（.f9b）") {
                Text("使用 PBKDF2-HMAC-SHA256（600,000 次迭代）+ AES-256-GCM 打包所有凭据，适合换机或离线冷备。口令不会保存，忘记后无法恢复。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                SecureField("设置备份口令（至少 8 位）", text: $model.exportPassphrase)
                    .textFieldStyle(.roundedBorder)
                SecureField("再次输入确认口令", text: $model.exportConfirm)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Button {
                        exportEncryptedBackup()
                    } label: {
                        Label("导出加密备份…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(model.isWorking || model.exportPassphrase.count < 8 || model.exportPassphrase != model.exportConfirm)

                    if !model.exportConfirm.isEmpty && model.exportPassphrase != model.exportConfirm {
                        Text("两次口令不一致")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            settingsCard(title: "从加密备份恢复") {
                Text("选择另一台 Mac 导出的 `.f9b` 文件并输入对应口令，将凭据无损导入当前加密库。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                SecureField("输入备份口令", text: $model.importPassphrase)
                    .textFieldStyle(.roundedBorder)

                Toggle("覆盖当前库中已存在的同名凭据", isOn: $model.importOverwrite)
                    .font(.caption)

                Button {
                    importEncryptedBackup()
                } label: {
                    Label("选择 .f9b 备份文件并恢复…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .disabled(model.isWorking || model.importPassphrase.isEmpty)
            }
        }
    }

    // MARK: - Helpers

    private func exportEncryptedBackup() {
        let panel = NSSavePanel()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        panel.nameFieldStringValue = "ferret9-backup-\(formatter.string(from: Date())).f9b"
        panel.canCreateDirectories = true
        panel.title = "保存 Ferret9 加密备份"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let pass = model.exportPassphrase
        runSettingsTask {
            let msg = try await state.exportEncryptedBackup(to: url, passphrase: pass)
            model.exportPassphrase = ""
            model.exportConfirm = ""
            return msg
        }
    }

    private func importEncryptedBackup() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "选择 Ferret9 加密备份（.f9b）"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let pass = model.importPassphrase
        let overwrite = model.importOverwrite
        runSettingsTask {
            let msg = try await state.importEncryptedBackup(from: url, passphrase: pass, overwrite: overwrite)
            model.importPassphrase = ""
            return msg
        }
    }

    private func runSettingsTask(_ work: @escaping @MainActor () async throws -> String) {
        guard !model.isWorking else { return }
        model.isWorking = true
        model.feedback = ""
        model.feedbackIsError = false
        Task { @MainActor in
            do {
                let msg = try await work()
                model.feedback = msg
                model.feedbackIsError = false
            } catch {
                model.feedback = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
                model.feedbackIsError = true
            }
            model.isWorking = false
        }
    }

    private func hookStateBadge(_ hookState: AgentHookState) -> some View {
        let color: Color = {
            switch hookState {
            case .nativeSwift: return .green
            case .legacyPython: return .orange
            case .notInstalled: return .secondary
            }
        }()
        return Text(hookState.displayName)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .foregroundStyle(color)
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
        )
    }

    private func infoRow(_ label: String, _ value: String, tint: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
            Text(value)
                .font(.system(size: 12, design: tint == nil ? .monospaced : .default))
                .foregroundStyle(tint ?? .primary)
                .textSelection(.enabled)
        }
    }

    // MARK: - Section 2: TOTP Two-Factor Authentication

    private var totpAuthSection: some View {
        let ts = state.totpStatus
        let isEnabled = ts?.enabled ?? false
        let isLocked = ts?.locked ?? false
        let currentLeaseSeconds = ts?.leaseDurationSeconds ?? TOTPManager.defaultLeaseSeconds

        return VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: state.t("动态码二次认证（TOTP / RFC 6238）", "Dynamic Code 2FA (TOTP / RFC 6238)")) {
                let bannerColor: Color = !isEnabled ? .secondary : (isLocked ? .orange : .green)
                let bannerTitle: String = {
                    if !isEnabled {
                        return state.t(
                            "未开启（开启后关机重启必验证，锁屏与注销在有效期内免重复验证）",
                            "Disabled (enforces 2FA on reboot; survives lock & logout within lease)"
                        )
                    }
                    if isLocked {
                        return state.t(
                            "已锁定 · \(ts?.lockReason.displayNameZH ?? "")",
                            "Locked · \(ts?.lockReason.displayNameEN ?? "")"
                        )
                    }
                    let remText = formatRemainingDuration(ts?.remainingSeconds ?? 0)
                    return state.t(
                        "保护中 · 已解锁（剩余 \(remText) · 开机会话 \(ts?.bootSessionShort ?? "-")）",
                        "Active · Unlocked (\(remText) left · boot \(ts?.bootSessionShort ?? "-"))"
                    )
                }()

                HStack(spacing: 10) {
                    Circle()
                        .fill(bannerColor)
                        .frame(width: 8, height: 8)
                    Text(bannerTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isEnabled ? bannerColor : .secondary)
                        .lineLimit(2)
                    Spacer()
                    if isEnabled && !isLocked {
                        Button {
                            runSettingsTask {
                                try await state.lockTOTPNow()
                            }
                        } label: {
                            Label(state.t("立即锁定", "Lock Now"), systemImage: "lock.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(10)
                .background(bannerColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                Text(state.t(
                    "兼容 Apple 密码、1Password、Google Authenticator 等所有标准验证器，100% 离线验证。未通过动态码验证前，所有 ferret9 CLI 命令与凭据查看均会被彻底拒绝。",
                    "Works offline with Apple Passwords, 1Password, Google Authenticator, etc. Blocks all ferret9 CLI commands and vault access until verified."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if !isEnabled {
                if let setup = state.pendingTOTPSetup {
                    totpSetupFlowCard(setup)
                } else {
                    settingsCard(title: state.t("启用动态码二次认证", "Enable TOTP 2FA")) {
                        leasePickerRow(currentSeconds: currentLeaseSeconds)

                        Button {
                            let secs = desiredLeaseSeconds()
                            runSettingsTask {
                                _ = try await state.beginTOTPSetup(leaseDurationSeconds: secs)
                                return state.t(
                                    "请用手机验证器扫描下方二维码，保存应急恢复码，并输入当前 6 位动态码完成绑定。",
                                    "Scan the QR code below, save your recovery codes, and enter a 6-digit code to finish setup."
                                )
                            }
                        } label: {
                            Label(state.t("生成绑定二维码并开启", "Generate QR Code & Setup"), systemImage: "qrcode")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .disabled(model.isWorking)
                    }
                }
            } else {
                // Validity customization card
                settingsCard(title: state.t("认证有效期设置（默认 7 天）", "Session Validity Duration (Default 7 Days)")) {
                    leasePickerRow(currentSeconds: currentLeaseSeconds)

                    let targetSecs = desiredLeaseSeconds()
                    let isLengthening = targetSecs > currentLeaseSeconds

                    if isLengthening {
                        Text(state.t(
                            "延长有效期属于降低保护强度，需要输入当前 6 位动态码确认；缩短有效期免验证立即生效。",
                            "Lengthening validity requires a live 6-digit TOTP code; shortening takes effect immediately."
                        ))
                        .font(.caption)
                        .foregroundStyle(.orange)

                        TextField(state.t("输入 6 位动态码以延长有效期", "Enter 6-digit code to lengthen"), text: $model.leaseVerifyCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(width: 240)
                    }

                    HStack(spacing: 10) {
                        Button(state.t("保存有效期", "Save Validity")) {
                            let secs = targetSecs
                            let code = isLengthening ? model.leaseVerifyCode : nil
                            runSettingsTask {
                                let msg = try await state.updateTOTPLease(seconds: secs, code: code)
                                model.leaseVerifyCode = ""
                                return msg
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .disabled(
                            model.isWorking
                            || targetSecs == currentLeaseSeconds
                            || (isLengthening && model.leaseVerifyCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        )

                        if let remRecovery = ts?.recoveryCodesRemaining {
                            Spacer()
                            Text(state.t("剩余应急恢复码：\(remRecovery) 组", "Recovery codes left: \(remRecovery)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Disable 2FA card (requires live TOTP / recovery code)
                settingsCard(title: state.t("关闭二次认证（需先验证动态码）", "Disable 2FA (Code Required)")) {
                    Text(state.t(
                        "为防止他人或自动化脚本擅自关闭保护，关闭二次认证前必须输入当前有效的 6 位动态码或应急恢复码。",
                        "To prevent unauthorized tampering, disabling 2FA requires a valid 6-digit TOTP code or recovery code."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        TextField(state.t("输入 6 位动态码或恢复码", "6-digit code or recovery code"), text: $model.disableVerifyCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(width: 240)

                        Button(role: .destructive) {
                            let code = model.disableVerifyCode
                            runSettingsTask {
                                let msg = try await state.disableTOTP(code: code)
                                model.disableVerifyCode = ""
                                return msg
                            }
                        } label: {
                            Label(state.t("验证并关闭二次认证", "Verify & Disable 2FA"), systemImage: "lock.open")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isWorking || model.disableVerifyCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private func totpSetupFlowCard(_ setup: TOTPSetupChallenge) -> some View {
        settingsCard(title: state.t("扫码绑定并验证（未验证前不会锁定）", "Scan QR & Confirm Setup")) {
            HStack(alignment: .top, spacing: 16) {
                QRCodeImageView(content: setup.otpauthURI, size: 150)

                VStack(alignment: .leading, spacing: 8) {
                    Text(state.t("1. 用手机验证器扫描左侧二维码", "1. Scan this QR code with your authenticator app"))
                        .font(.system(size: 12, weight: .semibold))
                    Text(state.t("账号：\(setup.account)", "Account: \(setup.account)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Text(setup.secretBase32)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
                        Button(state.t("复制密钥", "Copy Key")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(setup.secretBase32, forType: .string)
                            model.feedback = state.t("已复制手动绑定密钥", "Copied manual setup key")
                            model.feedbackIsError = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Divider()

                    Text(state.t("2. 妥善保存 8 组一次性应急恢复码（仅展示一次）", "2. Save these 8 one-time recovery codes (shown once)"))
                        .font(.system(size: 12, weight: .semibold))

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                        ForEach(setup.recoveryCodes, id: \.self) { code in
                            Text(code)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    .padding(8)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 6))

                    Button(state.t("复制全部恢复码", "Copy All Recovery Codes")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(setup.recoveryCodes.joined(separator: "\n"), forType: .string)
                        model.feedback = state.t("已复制 8 组应急恢复码，请立即存到安全处", "Copied all 8 recovery codes")
                        model.feedbackIsError = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider()

            HStack(spacing: 10) {
                TextField(state.t("3. 输入手机上的 6 位动态码", "3. Enter 6-digit code"), text: $model.setupVerifyCode)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14, design: .monospaced))
                    .frame(width: 220)

                Button {
                    let code = model.setupVerifyCode
                    runSettingsTask {
                        let msg = try await state.confirmTOTPSetup(code: code)
                        model.setupVerifyCode = ""
                        return msg
                    }
                } label: {
                    Text(state.t("验证并正式开启", "Verify & Enable"))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(model.isWorking || model.setupVerifyCode.filter(\.isNumber).count != 6)

                Button(state.t("取消", "Cancel")) {
                    Task { @MainActor in
                        await state.cancelTOTPSetup()
                        model.setupVerifyCode = ""
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func leasePickerRow(currentSeconds: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(state.t("认证有效期", "Validity"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 68, alignment: .trailing)

                Picker("", selection: $model.selectedLeaseDays) {
                    Text(state.t("1 天", "1 day")).tag(1)
                    Text(state.t("3 天", "3 days")).tag(3)
                    Text(state.t("7 天（默认）", "7 days (Default)")).tag(7)
                    Text(state.t("14 天", "14 days")).tag(14)
                    Text(state.t("30 天", "30 days")).tag(30)
                    Text(state.t("自定义小时", "Custom hours")).tag(0)
                }
                .labelsHidden()
                .frame(width: 148)
                .onChange(of: model.selectedLeaseDays) { _, next in
                    model.useCustomHours = (next == 0)
                    if next > 0 {
                        model.customLeaseHoursText = "\(next * 24)"
                    }
                }

                if model.useCustomHours {
                    TextField("1 - 2160", text: $model.customLeaseHoursText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 84)
                    Text(state.t("小时（1~2160）", "hours (1-2160)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
        }
    }

    private func desiredLeaseSeconds() -> Int {
        if model.useCustomHours {
            let hrs = max(1, min(90 * 24, Int(model.customLeaseHoursText.trimmingCharacters(in: .whitespaces)) ?? 168))
            return hrs * 3_600
        }
        return max(1, model.selectedLeaseDays) * 86_400
    }

    private func syncTOTPLeaseDraft() {
        let secs = state.totpStatus?.leaseDurationSeconds ?? TOTPManager.defaultLeaseSeconds
        let presetDays = [1, 3, 7, 14, 30]
        if secs % 86_400 == 0, presetDays.contains(secs / 86_400) {
            model.selectedLeaseDays = secs / 86_400
            model.useCustomHours = false
            model.customLeaseHoursText = "\(secs / 3_600)"
        } else {
            model.selectedLeaseDays = 0
            model.useCustomHours = true
            model.customLeaseHoursText = "\(max(1, secs / 3_600))"
        }
    }

    private func formatRemainingDuration(_ seconds: Int) -> String {
        if seconds <= 60 { return state.t("< 1 分钟", "< 1m") }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let mins = (seconds % 3_600) / 60
        if days > 0 {
            return state.t("\(days) 天 \(hours) 小时", "\(days)d \(hours)h")
        }
        if hours > 0 {
            return state.t("\(hours) 小时 \(mins) 分钟", "\(hours)h \(mins)m")
        }
        return state.t("\(mins) 分钟", "\(mins)m")
    }
}
