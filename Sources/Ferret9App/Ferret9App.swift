import AppKit
import Ferret9Core
import SwiftUI

struct MainContentView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()
            ApprovalBannerView()

            if state.selectedTab == .vault {
                VaultTableView()
            } else {
                AuditTimelineView()
            }

            Divider()
            footerBar
        }
        .sheet(isPresented: $state.showImportSheet) {
            ImportSheetView()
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
                tabButton(.vault, label: "凭据列表 (\(state.credentials.count))")
                tabButton(.audit, label: "审计日志")
            }
            .padding(3)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            // Center: Search + Type Filter (shown in Vault mode)
            if state.selectedTab == .vault {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("搜索名称、类型、说明或指纹…", text: $state.searchText)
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
                .frame(maxWidth: 340)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 1)
                )

                Picker("筛选类型", selection: $state.kindFilter) {
                    Text("全部类型").tag("all")
                    if state.protectedCount > 0 {
                        Text("仅需审批 (\(state.protectedCount))").tag("protected")
                    }
                    Divider()
                    ForEach(state.availableKinds, id: \.self) { kind in
                        Text(ProviderStyle.forKind(kind).label).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 128)
            }

            Spacer()

            // Right: Busy indicator, Refresh, Drawer Toggle, Import
            if state.isBusy {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                state.reloadAll()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .help("刷新 (⌘R)")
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
                .help(state.isDrawerOpen ? "收起右侧详情抽屉 (⌘\\)" : "展开右侧详情抽屉 (⌘\\)")
                .keyboardShortcut("\\", modifiers: .command)
            }

            Button {
                state.showImportSheet = true
            } label: {
                Label("导入凭据", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .keyboardShortcut("i", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func tabButton(_ tab: AppTab, label: String) -> some View {
        let active = state.selectedTab == tab
        return Button {
            state.selectedTab = tab
        } label: {
            Text(label)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? Color(nsColor: .textBackgroundColor) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .shadow(color: active ? Color.black.opacity(0.06) : .clear, radius: 1, y: 1)
        }
        .buttonStyle(.plain)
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
                }
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                    Text("未连接 ferret9d（运行 ferret9 daemon install 启动服务）")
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
                if let st = state.daemonStatus {
                    Text("Ferret9 v\(st.version) · 已纳管 \(st.credentialCount) 条")
                } else {
                    Text("Ferret9 · 未连接后台服务")
                }
                if !state.pendingApprovals.isEmpty {
                    Divider()
                    Text("待审批（\(state.pendingApprovals.count)）")
                    ForEach(state.pendingApprovals) { item in
                        Button("Touch ID 批准：\(item.credential) — \(item.command)") {
                            state.resolveApproval(item, approve: true)
                        }
                        Button("拒绝：\(item.credential)") {
                            state.resolveApproval(item, approve: false)
                        }
                    }
                }
                Divider()
                Button("打开主窗口") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first?.makeKeyAndOrderFront(nil)
                }
                Button("退出 Ferret9") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        } label: {
            if !state.pendingApprovals.isEmpty {
                Image(systemName: "hand.raised.fill")
            } else {
                Image(systemName: "key.viewfinder")
            }
        }
    }
}
