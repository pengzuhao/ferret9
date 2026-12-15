import Ferret9Core
import SwiftUI

@MainActor
private final class OnboardingWizardModel: ObservableObject {
    @Published var step: Int = 0 // 0: 说明与授权, 1: 勾选确认清单, 2: 完成
    @Published var isScanning: Bool = false
    @Published var isImporting: Bool = false
    @Published var showTargetsDetail: Bool = false
    @Published var items: [OnboardingImportItem] = []
    @Published var importedCount: Int = 0
    @Published var failedMessages: [String] = []
}

struct OnboardingWizardView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = OnboardingWizardModel()

    private var selectedCount: Int {
        model.items.filter { $0.selected && !$0.alreadyImported }.count
    }

    private var alreadyImportedCount: Int {
        model.items.filter(\.alreadyImported).count
    }

    var body: some View {
        VStack(spacing: 0) {
            wizardHeader
            Divider()

            if model.step == 0 {
                overviewStep
            } else if model.step == 1 {
                selectionStep
            } else {
                doneStep
            }

            Divider()
            wizardFooter
        }
        .frame(width: 780, height: 600)
    }

    // MARK: - Header

    private var wizardHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "key.viewfinder")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.t("开箱引导 · 发现并安全导入本机凭据", "Onboarding · Discover & Import Local Credentials"))
                    .font(.headline)
                Text(state.t("全程透明可控：只读扫描，逐条勾选确认后才加密入库", "Transparent & under your control: read-only scan, confirm each item before encrypting"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            stepPills
            Picker("", selection: $state.language) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.shortLabel).tag(lang)
                }
            }
            .labelsHidden()
            .frame(width: 105)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var stepPills: some View {
        HStack(spacing: 6) {
            stepBadge(0, state.t("1. 说明", "1. Overview"))
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
            stepBadge(1, state.t("2. 勾选确认", "2. Select"))
            Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
            stepBadge(2, state.t("3. 完成", "3. Done"))
        }
    }

    private func stepBadge(_ idx: Int, _ label: String) -> some View {
        let active = model.step == idx
        let passed = model.step > idx
        return Text(label)
            .font(.system(size: 11, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? .orange : (passed ? .green : .secondary))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((active ? Color.orange : (passed ? Color.green : Color.secondary)).opacity(0.12), in: Capsule())
    }

    // MARK: - Step 0: Transparency & Consent

    private var overviewStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(state.t("在开始扫描之前，请先了解 Ferret9 将如何处理您的凭据：", "Before scanning, here is exactly how Ferret9 handles your credentials:"))
                    .font(.title3.weight(.semibold))

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    trustCard(
                        icon: "lock.shield.fill",
                        color: .green,
                        title: state.t("100% 本地加密副本", "100% Local Encrypted Copy"),
                        body: state.t("所有凭据仅以 AES-256-GCM 加密写入本机 ~/.ferret9/vault.f9v；零联网上传、零云同步、零遥测。", "Selected items are AES-256-GCM encrypted into local ~/.ferret9/vault.f9v only. Zero uploads, zero cloud sync, zero telemetry.")
                    )
                    trustCard(
                        icon: "doc.plaintext",
                        color: .blue,
                        title: state.t("原文件零修改、零删除", "Original Files Never Modified"),
                        body: state.t("扫描过程严格只读，绝不改动、移动或删除您原有的 ~/.kube、~/.aws、~/.ssh 等文件。", "Scanning is strictly read-only. Your existing ~/.kube, ~/.aws, ~/.ssh, and other files remain completely untouched.")
                    )
                    trustCard(
                        icon: "eye.slash.fill",
                        color: .purple,
                        title: state.t("清单不显示任何明文密钥", "No Plaintext Secrets Shown"),
                        body: state.t("扫描清单仅显示凭据名称、来源路径和安全指纹；执行时由 ferret9d 通过临时 0600 文件安全代发。", "The checklist shows only name, source path, and fingerprint. Execution injects secrets via ephemeral 0600 files inside ferret9d.")
                    )
                    trustCard(
                        icon: "checklist",
                        color: .orange,
                        title: state.t("由您勾选，绝不擅自入库", "You Check & Confirm Every Item"),
                        body: state.t("扫描后不会自动写入 Vault——您可以在下一步逐条勾选/取消勾选、改名，并为生产环境开启写审批。", "Nothing is imported automatically. Review, check/uncheck, rename, and set approval policies in the next step.")
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(
                            state.t("将只读检查以下 \(LocalCredentialScanner.standardTargets.count) 类常见标准位置（不含自定义私钥以外的 SSH 公钥）：", "Standard read-only paths to scan (\(LocalCredentialScanner.standardTargets.count) locations, excluding SSH *.pub):"),
                            systemImage: "folder.badge.questionmark"
                        )
                        .font(.callout.weight(.medium))
                        Spacer()
                        Button(model.showTargetsDetail ? state.t("收起路径明细", "Hide Paths") : state.t("查看全部路径", "Show All Paths")) {
                            model.showTargetsDetail.toggle()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if model.showTargetsDetail {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            ForEach(LocalCredentialScanner.standardTargets) { target in
                                HStack(spacing: 6) {
                                    KindPillView(kind: target.kindHint, compact: true)
                                    Text(target.displayPath)
                                        .font(.system(.caption, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    } else {
                        Text("~/.kube/*  ·  ~/.aws/credentials  ·  ~/.aliyun/config.json*  ·  ~/.tccli/*.credential  ·  ~/.config/gh/hosts.yml  ·  ~/.config/glab-cli/config.yml  ·  ~/.ssh/*  ·  ~/.ossutilconfig*  ·  ~/.docker/config.json  ·  ~/.pgpass  ·  ~/.my.cnf  ·  ~/.npmrc  ·  ~/.pypirc  ·  ~/.cargo/credentials.toml  ·  ~/.terraform.d/  ·  ~/.cache/huggingface/token  ·  ~/.sentryclirc  ·  ~/.vault-token")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(20)
        }
    }

    private func trustCard(icon: String, color: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(body)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
    }

    // MARK: - Step 1: Interactive Checklist

    private var selectionStep: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                    Text(state.t("正在只读扫描常见目录…", "Scanning standard paths (read-only)…"))
                        .font(.callout)
                } else {
                    Text(state.t(
                        "发现 \(model.items.count) 项（\(alreadyImportedCount) 项已在库中），已勾选 \(selectedCount) 项准备入库",
                        "Found \(model.items.count) (\(alreadyImportedCount) already in vault) · \(selectedCount) selected to import"
                    ))
                    .font(.callout.weight(.medium))
                }
                Spacer()
                Button(state.t("全选未导入", "Select All New")) {
                    for i in model.items.indices where !model.items[i].alreadyImported {
                        model.items[i].selected = true
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isScanning || model.items.isEmpty)

                Button(state.t("全不选", "Deselect All")) {
                    for i in model.items.indices {
                        model.items[i].selected = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isScanning || model.items.isEmpty)

                Button(state.t("重新扫描", "Rescan")) {
                    runScan()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isScanning)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            if model.isScanning {
                Spacer()
                ProgressView(state.t("只读扫描中，请稍候…", "Scanning read-only…"))
                Spacer()
            } else if model.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text(state.t("在常见标准目录下未检测到现有凭据", "No existing credentials detected in standard paths"))
                        .font(.headline)
                    Text(state.t(
                        "您可能把配置文件存放在自定义路径，或使用 Cloudflare / 飞书 / OpenAI 等无本地固定文件的云凭据。",
                        "Your files may live in custom locations, or you use cloud/AI tokens without fixed local dotfiles."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    HStack(spacing: 10) {
                        Button(state.t("打开「凭据目录与格式」", "Open Catalog & Formats")) {
                            state.selectedTab = .catalog
                            state.markOnboardingSeen()
                        }
                        .buttonStyle(.bordered)
                        Button(state.t("去手动导入 / 按类型填写", "Import Manually")) {
                            state.markOnboardingSeen()
                            state.openImport()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach($model.items) { $item in
                            checklistRow(item: $item)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func checklistRow(item: Binding<OnboardingImportItem>) -> some View {
        let val = item.wrappedValue
        return HStack(spacing: 10) {
            Toggle("", isOn: item.selected)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(val.alreadyImported || model.isImporting)

            KindPillView(kind: val.kind, compact: true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    TextField(state.t("名称", "Name"), text: item.name)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .disabled(val.alreadyImported || model.isImporting)
                    TextField(state.t("用途说明（建议填环境/读写）", "Description (env / read-write)"), text: item.detail)
                        .textFieldStyle(.roundedBorder)
                        .disabled(val.alreadyImported || model.isImporting)
                }
                HStack(spacing: 10) {
                    Label(val.sourceDisplayPath, systemImage: "doc.text")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text("fp:\(val.fingerprint.prefix(12))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if val.alreadyImported {
                Text(state.t("已在库中", "In Vault"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.12), in: Capsule())
            } else {
                Picker("", selection: item.approval) {
                    Text(state.t("自动放行", "Auto")).tag(ApprovalPolicy.never)
                    Text(state.t("写操作审批", "Writes")).tag(ApprovalPolicy.writes)
                    Text(state.t("每次审批", "Always")).tag(ApprovalPolicy.always)
                }
                .labelsHidden()
                .frame(width: 115)
                .disabled(model.isImporting)
            }
        }
        .padding(10)
        .background(
            val.alreadyImported
                ? Color.secondary.opacity(0.05)
                : (val.selected ? Color.orange.opacity(0.06) : Color(nsColor: .textBackgroundColor)),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(val.selected && !val.alreadyImported ? Color.orange.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 1)
        )
    }

    // MARK: - Step 2: Done

    private var doneStep: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: model.failedMessages.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(model.failedMessages.isEmpty ? .green : .orange)
            Text(state.t("已成功加密入库 \(model.importedCount) 项凭据", "Successfully imported \(model.importedCount) credential(s)"))
                .font(.title2.weight(.semibold))
            Text(state.t(
                "所有已导入凭据已加密保存在 ~/.ferret9/vault.f9v，源文件未被改动。建议接下来为 Cursor / Claude / Codex / Antigravity 启用防护 Hook，防止直接读取明文文件。",
                "All selected items are encrypted in ~/.ferret9/vault.f9v and source files remain untouched. Next, consider enabling Agent Guard hooks to block direct credential file reads."
            ))
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 520)

            if !model.failedMessages.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.t("部分条目导入失败：", "Some items failed:"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ForEach(model.failedMessages, id: \.self) { msg in
                        Text("• \(msg)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: 520)
            }

            HStack(spacing: 12) {
                Button(state.t("去启用 AI Agent 防护 Hook", "Enable Agent Guard Hooks")) {
                    state.markOnboardingSeen()
                    state.openSettingsSectionRaw = "guardHooks"
                    state.showSettingsSheet = true
                }
                .buttonStyle(.bordered)

                Button(state.t("进入凭据列表", "Open Credential Vault")) {
                    state.markOnboardingSeen()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer

    private var wizardFooter: some View {
        HStack(spacing: 10) {
            if model.step == 0 {
                Button(state.t("暂不导入", "Skip for Now")) {
                    state.markOnboardingSeen()
                    dismiss()
                }
                Button(state.t("手动导入 / 按类型填写", "Manual Import")) {
                    state.markOnboardingSeen()
                    state.openImport()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button(state.t("开始本地只读扫描 →", "Scan Standard Paths →")) {
                    model.step = 1
                    runScan()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .keyboardShortcut(.defaultAction)
            } else if model.step == 1 {
                Button(state.t("← 返回说明", "← Back")) {
                    model.step = 0
                }
                .disabled(model.isImporting)
                Text(state.t(
                    "确认后仅把已勾选的 \(selectedCount) 项加密复制到 Vault，不修改原文件",
                    "Only the \(selectedCount) checked item(s) will be encrypted into your Vault; originals untouched"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                Button(model.isImporting
                    ? state.t("正在加密入库…", "Importing…")
                    : state.t("确认导入已勾选的 \(selectedCount) 项", "Confirm & Import \(selectedCount) Selected")) {
                    confirmImport()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(model.isScanning || model.isImporting || selectedCount == 0)
            } else {
                Spacer()
                Button(state.t("完成", "Done")) {
                    state.markOnboardingSeen()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    // MARK: - Actions

    private func runScan() {
        model.isScanning = true
        let existingFps = Set(state.credentials.map(\.fingerprint))
        let existingNames = Set(state.credentials.map(\.name))
        Task {
            let discovered = await Task.detached(priority: .userInitiated) {
                LocalCredentialScanner.scan(
                    existingFingerprints: existingFps,
                    existingNames: existingNames
                )
            }.value
            model.items = discovered.map { d in
                OnboardingImportItem(
                    id: d.id,
                    originalName: d.name,
                    kind: d.kind,
                    fingerprint: d.fingerprint,
                    sourceDisplayPath: d.sourceDisplayPath,
                    absolutePath: d.absolutePath,
                    alreadyImported: d.alreadyImported,
                    selected: !d.alreadyImported,
                    name: d.name,
                    detail: d.detail,
                    approval: d.recommendedApproval
                )
            }
            model.isScanning = false
        }
    }

    private func confirmImport() {
        model.isImporting = true
        let snapshot = model.items
        Task {
            let res = await state.importDiscoveredItems(snapshot)
            model.importedCount = res.added
            model.failedMessages = res.failed
            model.isImporting = false
            model.step = 2
        }
    }
}
