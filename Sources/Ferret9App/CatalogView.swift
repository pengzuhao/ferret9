import AppKit
import Ferret9Core
import SwiftUI

private enum CatalogSelection: Hashable {
    case all
    case category(CredentialCategory)
    case custom
}

@MainActor
private final class CatalogViewModel: ObservableObject {
    @Published var selectedSection: CatalogSelection = .all
    @Published var searchText: String = ""
    @Published var copiedKind: String = ""
}

struct CatalogView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var model = CatalogViewModel()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Left Category Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField(state.t("搜索工具、文件名、环境变量或岗位…", "Search tool, file path, env var, role…"), text: $model.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    sidebarRow(
                        sel: .all,
                        icon: "square.grid.2x2.fill",
                        title: state.t("全部凭据", "All Credentials"),
                        count: CredentialCatalog.all.count
                    )

                    Divider().padding(.vertical, 4)

                    ForEach(CredentialCategory.allCases) { cat in
                        sidebarRow(
                            sel: .category(cat),
                            icon: cat.icon,
                            title: cat.title(isEnglish: state.isEnglish),
                            count: CredentialCatalog.entries(in: cat).count
                        )
                    }

                    Divider().padding(.vertical, 4)

                    sidebarRow(
                        sel: .custom,
                        icon: "puzzlepiece.extension.fill",
                        title: state.t("自定义 Provider (YAML)", "Custom Providers (YAML)"),
                        count: state.daemonStatus?.customProviderCount ?? 0
                    )
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 240)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func sidebarRow(sel: CatalogSelection, icon: String, title: String, count: Int) -> some View {
        let active = model.selectedSection == sel
        return Button {
            model.selectedSection = sel
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? .orange : .secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(active ? Color.orange.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Cards Panel

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerSummary

                if model.selectedSection == .custom {
                    customProviderCard
                } else {
                    let items = filteredEntries
                    if items.isEmpty {
                        VStack(spacing: 8) {
                            Text("没有匹配的内置凭据类型")
                                .font(.headline)
                            Text("可尝试其他关键词，或在左侧查看「自定义 Provider (YAML)」自行扩展任意工具或内部 API。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(36)
                    } else {
                        ForEach(items) { entry in
                            entryCard(entry)
                        }
                    }

                    if model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        customProviderCard
                    }
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var headerSummary: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(sectionTitle)
                    .font(.title3.weight(.semibold))
                Text(state.t(
                    "文件名与存放路径完全开放——下列路径仅为业界默认位置参考；没有本地配置文件的工具可直接点「立即导入」按字段录入，或点右上角快速扫描本机常见目录。",
                    "Filenames and paths are never restricted. Standard defaults below are for quick reference—click Import Now for any format, or scan standard paths in one click."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                state.openOnboarding()
            } label: {
                Label(state.t("一键扫描本机已有凭据", "Discover Local Credentials"), systemImage: "sparkles")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var sectionTitle: String {
        let q = model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            return state.t("搜索结果（\(filteredEntries.count)）", "Search Results (\(filteredEntries.count))")
        }
        switch model.selectedSection {
        case .all:
            return state.t(
                "全部常见凭据目录（\(CredentialCatalog.all.count) 种 · 6 大类 × Top 10）",
                "All Supported Credentials (\(CredentialCatalog.all.count) · 6 Categories × Top 10)"
            )
        case .category(let cat):
            return "\(cat.title(isEnglish: state.isEnglish)) (Top \(CredentialCatalog.entries(in: cat).count))"
        case .custom:
            return state.t("开放扩展：声明式自定义 Provider（YAML）", "Extensible: Declarative Custom Providers (YAML)")
        }
    }

    private var filteredEntries: [CredentialCatalogEntry] {
        let base: [CredentialCatalogEntry]
        switch model.selectedSection {
        case .all:
            base = CredentialCatalog.all
        case .category(let cat):
            base = CredentialCatalog.entries(in: cat)
        case .custom:
            base = []
        }
        let q = model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return CredentialCatalog.all.filter { e in
            e.title.lowercased().contains(q)
                || e.id.lowercased().contains(q)
                || e.roles.lowercased().contains(q)
                || e.cliBinary.lowercased().contains(q)
                || e.officialPath.lowercased().contains(q)
                || e.formatSummary.lowercased().contains(q)
                || e.envKeys.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private func entryCard(_ entry: CredentialCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                KindPillView(kind: entry.id)
                Text(entry.id)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                tierBadge(entry.tier)
                Text(entry.roles)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1), in: Capsule())

                Spacer()

                Button(model.copiedKind == entry.id ? state.t("已复制示例", "Copied") : state.t("复制示例", "Copy Example")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.template, forType: .string)
                    model.copiedKind = entry.id
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    state.openImport(forKind: entry.id)
                } label: {
                    Text(state.t("立即导入 →", "Import →"))
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
            }

            HStack(spacing: 16) {
                Label("\(state.t("默认路径：", "Default Path: "))\(entry.officialPath)", systemImage: "folder")
                    .font(.caption.weight(.medium))
                Label("\(state.t("执行命令：", "CLI: "))\(entry.cliBinary)", systemImage: "terminal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(entry.formatSummary)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text(entry.template)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.07)))
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1))
    }

    private func tierBadge(_ tier: SupportTier) -> some View {
        let color: Color
        switch tier {
        case .nativeCLI: color = .green
        case .httpPreset: color = .blue
        case .envToken: color = .purple
        }
        return Text(tier.label(isEnglish: state.isEnglish))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.13), in: Capsule())
    }

    private var customProviderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("开放扩展：自定义 Provider (`~/.config/ferret9/providers/*.yaml`)", systemImage: "puzzlepiece.extension.fill")
                    .font(.headline)
                Spacer()
                Button(model.copiedKind == "__custom__" ? "已复制模板" : "复制 YAML 模板") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(CredentialCatalog.customProviderYAML, forType: .string)
                    model.copiedKind = "__custom__"
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Text("不满足于内置 60 种凭据？在 `~/.config/ferret9/providers/` 下放一个 YAML 文件即可零代码接入任意内部 API、私有 CLI 或第三方 SaaS（支持 allowed_hosts 目标域名白名单防外泄）。配置后在设置中重启 daemon 即可生效。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(CredentialCatalog.customProviderYAML)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.07)))
        }
        .padding(14)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.45), lineWidth: 1))
    }
}
