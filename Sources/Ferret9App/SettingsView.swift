import AppKit
import Ferret9Core
import SwiftUI
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable {
    case service = "服务与安全"
    case guardHooks = "AI Agent 防护"
    case backup = "加密备份与迁移"
    var id: String { rawValue }

    func title(isEnglish: Bool) -> String {
        switch self {
        case .service: return isEnglish ? "Service & Security" : "服务与安全"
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
}
