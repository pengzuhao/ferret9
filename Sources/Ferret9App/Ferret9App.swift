import AppKit
import Ferret9Core
import SwiftUI

struct MainContentView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            if state.totpStatus?.locked == true {
                TOTPLockView()
            } else {
                topControlBar
                Divider()
                ApprovalBannerView()
                onboardingBanner

                if state.selectedTab == .vault {
                    VaultTableView()
                } else if state.selectedTab == .audit {
                    AuditTimelineView()
                } else {
                    CatalogView()
                }
            }

            Divider()
            footerBar
        }
        .sheet(isPresented: $state.showImportSheet) {
            ImportSheetView()
                .environmentObject(state)
        }
        .sheet(isPresented: $state.showSettingsSheet) {
            SettingsView()
                .environmentObject(state)
        }
        .sheet(isPresented: $state.showOnboardingWizard) {
            OnboardingWizardView()
                .environmentObject(state)
        }
        .sheet(item: $state.probeSheetCredential) { cred in
            ProbeSheetView(credential: cred)
                .environmentObject(state)
        }
        .onAppear {
            state.reloadAll()
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 12) {
            // Left: View switcher tabs
            HStack(spacing: 4) {
                tabButton(.vault, icon: "key.fill", label: "\(state.t("凭据列表", "Vault")) (\(state.credentials.count))")
                tabButton(.audit, icon: "clock.arrow.circlepath", label: state.t("审计日志", "Audit Log"))
                tabButton(.catalog, icon: "book.pages.fill", label: "\(state.t("凭据目录与格式", "Catalog & Formats")) (\(CredentialCatalog.all.count))", highlight: true)
            }
            .padding(3)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            // Center: Search + Type Filter (shown in Vault mode)
            if state.selectedTab == .vault {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(state.t("搜索名称、类型、说明或指纹…", "Search name, kind, detail, fingerprint…"), text: $state.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                    if !state.searchText.isEmpty {
                        Button {
                            state.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: 320)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 1)
                )

                Picker(state.t("筛选类型", "Filter"), selection: $state.kindFilter) {
                    Text(state.t("全部类型", "All Kinds")).tag("all")
                    if state.protectedCount > 0 {
                        Text("\(state.t("仅需审批", "Protected")) (\(state.protectedCount))").tag("protected")
                    }
                    Divider()
                    ForEach(state.availableKinds, id: \.self) { kind in
                        Text(ProviderStyle.forKind(kind).label).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 124)
            }

            Spacer()

            // Right: Busy indicator, Language, Discover, Refresh, Drawer Toggle, Settings, Import
            if state.isBusy {
                ProgressView()
                    .controlSize(.small)
            }

            Menu {
                ForEach(AppLanguage.allCases) { lang in
                    Button {
                        state.language = lang
                    } label: {
                        HStack {
                            Text(lang.label)
                            if state.language == lang {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label(state.language.shortLabel, systemImage: "globe")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(state.t("切换界面语言", "Switch UI Language"))

            Button {
                state.openOnboarding()
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .help(state.t("发现并导入本机已有凭据", "Discover & Import Local Credentials"))

            Button {
                state.reloadAll()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .help(state.t("刷新 (⌘R)", "Refresh (⌘R)"))
            .keyboardShortcut("r", modifiers: .command)

            if state.selectedTab == .vault {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        state.isDrawerOpen.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help(state.isDrawerOpen ? state.t("收起右侧详情抽屉 (⌘\\)", "Hide Inspector (⌘\\)") : state.t("展开右侧详情抽屉 (⌘\\)", "Show Inspector (⌘\\)"))
                .keyboardShortcut("\\", modifiers: .command)
            }

            if state.totpStatus?.enabled == true && state.totpStatus?.locked == false {
                Button {
                    Task { @MainActor in
                        _ = try? await state.lockTOTPNow()
                    }
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help(state.t("立即锁定 Ferret9", "Lock Ferret9 Now"))
            }

            Button {
                state.showSettingsSheet = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .help(state.t("设置、AI Agent Guard 与加密备份 (⌘,)", "Settings, Agent Guard & Backup (⌘,)"))
            .keyboardShortcut(",", modifiers: .command)

            Button {
                state.openImport()
            } label: {
                Label(state.t("导入凭据", "Import"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .keyboardShortcut("i", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func tabButton(_ tab: AppTab, icon: String, label: String, highlight: Bool = false) -> some View {
        let active = state.selectedTab == tab
        return Button {
            state.selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? (highlight ? .orange : .primary) : (highlight ? .orange : .secondary))
                Text(label)
                    .font(.system(size: 12, weight: active ? .semibold : (highlight ? .medium : .regular)))
                    .foregroundStyle(active ? .primary : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? Color(nsColor: .textBackgroundColor) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .shadow(color: active ? Color.black.opacity(0.06) : .clear, radius: 1, y: 1)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var onboardingBanner: some View {
        if state.daemonStatus == nil && !state.isBusy {
            HStack(spacing: 12) {
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.t("后台代发服务（ferret9d）尚未运行", "Daemon (ferret9d) is not running"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(state.t("启动用户态服务（免 sudo）后，即可使用加密凭据库、Touch ID 审批与 CLI 代发。", "Start the zero-sudo user daemon to unlock the encrypted vault, Touch ID approvals, and CLI broker."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(state.t("一键启动服务", "Start Service")) {
                    Task { @MainActor in
                        do {
                            try await state.installOrRestartUserDaemon()
                            state.statusMessage = state.t("用户态服务已启动", "User daemon started")
                        } catch {
                            state.statusMessage = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.orange.opacity(0.08))
            Divider()
        } else if state.daemonStatus != nil && state.credentials.isEmpty && !state.isBusy {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.t("欢迎使用 Ferret9 — 零泄露凭据代发器", "Welcome to Ferret9 — Zero-Leak Credential Broker"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(state.t("一键只读扫描本机已有配置文件，勾选确认后加密导入 Vault。", "Safely discover existing local credentials (read-only) and check which ones to import."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(state.t("查看凭据目录与格式", "Browse Catalog")) {
                    state.selectedTab = .catalog
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(state.t("配置 Agent 防护", "Agent Guard")) {
                    state.openSettingsSectionRaw = "guardHooks"
                    state.showSettingsSheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button(state.t("一键发现并导入本机凭据", "Guided Discovery & Import")) {
                    state.openOnboarding()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.blue.opacity(0.06))
            Divider()
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            if let st = state.daemonStatus {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text("ferret9d v\(st.version) · \(st.mode.rawValue) · AES-256-GCM")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let ts = state.totpStatus, ts.enabled {
                        Text(ts.locked
                             ? state.t("· 2FA 已锁定", "· 2FA Locked")
                             : state.t("· 2FA 保护中", "· 2FA Active"))
                            .font(.caption)
                            .foregroundStyle(ts.locked ? .orange : .green)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                    Text(state.t("未连接 ferret9d（运行 ferret9 daemon install 启动服务）", "ferret9d disconnected (run `ferret9 daemon install`)"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer()

            if !state.statusMessage.isEmpty {
                Text(state.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }
}

@main
struct Ferret9App: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("Ferret9") {
            MainContentView()
                .environmentObject(state)
                .frame(minWidth: 980, minHeight: 580)
        }
        .defaultSize(width: 1180, height: 700)

        MenuBarExtra {
            VStack(alignment: .leading) {
                if state.totpStatus?.locked == true {
                    Text(state.t("Ferret9 · 已锁定（需动态码解锁）", "Ferret9 · Locked (2FA required)"))
                } else if let st = state.daemonStatus {
                    Text("Ferret9 v\(st.version) · \(state.t("已纳管 \(st.credentialCount) 条", "\(st.credentialCount) credentials"))")
                } else {
                    Text(state.t("Ferret9 · 未连接后台服务", "Ferret9 · Daemon offline"))
                }
                if !state.pendingApprovals.isEmpty {
                    Divider()
                    Text("\(state.t("待审批", "Pending")) (\(state.pendingApprovals.count))")
                    ForEach(state.pendingApprovals) { item in
                        Button("\(state.t("Touch ID 批准", "Approve (Touch ID)")): \(item.credential) — \(item.command)") {
                            state.resolveApproval(item, approve: true)
                        }
                        Button("\(state.t("拒绝", "Deny")): \(item.credential)") {
                            state.resolveApproval(item, approve: false)
                        }
                    }
                }
                Divider()
                if state.totpStatus?.enabled == true && state.totpStatus?.locked == false {
                    Button(state.t("立即锁定 Ferret9", "Lock Ferret9 Now")) {
                        Task { @MainActor in
                            _ = try? await state.lockTOTPNow()
                        }
                    }
                }
                Button(state.t("打开主窗口", "Open Window")) {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first?.makeKeyAndOrderFront(nil)
                }
                Button(state.t("退出 Ferret9", "Quit Ferret9")) {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        } label: {
            if state.totpStatus?.locked == true {
                Image(systemName: "lock.fill")
            } else if !state.pendingApprovals.isEmpty {
                Image(systemName: "hand.raised.fill")
            } else {
                Image(systemName: "key.viewfinder")
            }
        }
    }
}
