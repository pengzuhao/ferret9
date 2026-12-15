import AppKit
import Ferret9Core
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class DropTargetModel: ObservableObject {
    @Published var isTargeted: Bool = false
}

/// Option B main workspace: Linear / TablePlus full-width dense table with inline quick actions,
/// pending import candidate banner, drag-and-drop file support, and smooth slide-over inspector drawer.
struct VaultTableView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var dropModel = DropTargetModel()

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                // Pending import candidates bar (if user just dropped/selected/pasted a file)
                if !state.candidates.isEmpty {
                    pendingCandidatesBanner
                    Divider()
                }

                // Table Column Header
                tableHeader
                Divider()

                // Scrollable Full-Width Rows
                if state.filteredCredentials.isEmpty {
                    ContentUnavailableView(
                        state.credentials.isEmpty ? state.t("尚未纳管任何凭据", "No Credentials Yet") : state.t("没有匹配的凭据", "No Matching Credentials"),
                        systemImage: state.credentials.isEmpty ? "key.fill" : "magnifyingglass",
                        description: Text(state.credentials.isEmpty
                            ? state.t("点击顶栏 ✨「发现并导入本机已有凭据」、右上角「+ 导入凭据」，或直接拖入配置文件。", "Click ✨ Discover Local Credentials, + Import, or drop config files here.")
                            : state.t("尝试清空搜索词或切换类型筛选。", "Try clearing search or switching the kind filter."))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(state.filteredCredentials) { cred in
                                credentialRow(cred)
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if dropModel.isTargeted {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8]))
                        .foregroundStyle(.orange)
                        .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            Label("松开鼠标立即分析凭据文件", systemImage: "tray.and.arrow.down.fill")
                                .font(.headline)
                                .foregroundStyle(.orange)
                        }
                        .padding(12)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $dropModel.isTargeted) { providers in
                guard let first = providers.first else { return false }
                _ = first.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let data = try? Data(contentsOf: url), !data.isEmpty else { return }
                    Task { @MainActor in
                        state.inspectImport(data: data, label: url.lastPathComponent, originPath: url.path)
                    }
                }
                return true
            }

            if state.isDrawerOpen {
                Divider()
                InspectorDrawerView()
                    .frame(width: 390)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.16), value: state.isDrawerOpen)
    }

    private var pendingCandidatesBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("待入库候选（\(state.candidates.count) 条）— 点击条目可在右侧编辑名称、类型与说明", systemImage: "tray.and.arrow.down.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                Spacer()
                if state.candidates.count > 1 {
                    Button("全部入库") {
                        state.importCandidates(state.candidates)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    .disabled(state.isBusy)
                }
                Button("清空预览") {
                    state.discardCandidates()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(spacing: 4) {
                ForEach(state.candidates) { cand in
                    let draft = state.draft(for: cand)
                    let isSelected = (state.selection == .candidate(cand.name))
                    HStack(spacing: 10) {
                        KindPillView(kind: draft.kind, compact: true)
                        Text(draft.name)
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                        Text(draft.detail.isEmpty ? "（未填说明）" : draft.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("入库") {
                            state.importCandidates([cand])
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(state.isBusy)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(isSelected ? Color.orange.opacity(0.14) : Color(nsColor: .textBackgroundColor))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        state.selectCandidate(cand.name)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.06))
    }

    private var tableHeader: some View {
        HStack(spacing: 12) {
            sortableHeader(state.t("凭据名称", "Name"), field: .name)
                .frame(minWidth: 200, maxWidth: 280, alignment: .leading)
            sortableHeader(state.t("类型", "Kind"), field: .kind)
                .frame(width: 112, alignment: .leading)
            Text(state.t("说明", "Description"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(state.t("审批策略", "Approval"))
                .frame(width: 88, alignment: .leading)
            Text(state.t("快捷操作", "Actions"))
                .frame(width: 92, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))
    }

    private func sortableHeader(_ title: String, field: CredentialSortField) -> some View {
        let isActive = state.sortField == field
        let icon = isActive
            ? (state.sortAscending ? "chevron.up" : "chevron.down")
            : "chevron.up.chevron.down"
        return Button {
            state.toggleSort(field)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary.opacity(0.6))
            }
            .foregroundStyle(isActive ? .primary : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("点击按「\(title)」升降序排列")
    }

    private func credentialRow(_ cred: CredentialSummary) -> some View {
        let isSelected = (state.selection == .credential(cred.name) && state.isDrawerOpen)
        return HStack(spacing: 12) {
            Text(cred.name)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 200, maxWidth: 280, alignment: .leading)

            KindPillView(kind: cred.kind)
                .frame(width: 112, alignment: .leading)

            Text(cred.detail.isEmpty ? "—" : cred.detail)
                .font(.system(size: 13))
                .foregroundStyle(cred.detail.isEmpty ? .tertiary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            ApprovalPillView(policy: cred.approval, isEnglish: state.isEnglish)
                .frame(width: 88, alignment: .leading)

            HStack(spacing: 10) {
                Button(state.t("复制", "Copy")) {
                    state.copyCommand(for: cred.name, kind: cred.kind)
                }
                .buttonStyle(.link)
                .font(.system(size: 12))

                Button(state.t(cred.kind == "redis" || cred.kind == "ossutil" ? "校验" : "测试", "Test")) {
                    state.openProbeSheet(for: cred)
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
            }
            .frame(width: 92, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(isSelected ? Color.accentColor.opacity(0.11) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            state.selectCredential(cred.name)
        }
    }
}
