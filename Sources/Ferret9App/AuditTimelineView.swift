import Ferret9Core
import SwiftUI

struct AuditTimelineView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(state.t("搜索凭据、命令或会话 ID…", "Search credential, command, or session…"), text: $state.auditSearchText)
                    .textFieldStyle(.plain)
                Toggle(state.t("仅看写操作", "Writes Only"), isOn: $state.auditWritesOnly)
                    .toggleStyle(.checkbox)
                Button(state.t("刷新", "Refresh")) { state.refreshAudits() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            if state.filteredAudits.isEmpty {
                ContentUnavailableView(state.t("暂无审计记录", "No Audit Entries"), systemImage: "clock.arrow.circlepath")
            } else {
                List(state.filteredAudits) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            statusBadge(entry)
                            Text(entry.credential)
                                .font(.body.weight(.semibold))
                            if !entry.kind.isEmpty {
                                Text(entry.kind)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            if entry.writeOperation {
                                Text(entry.approvedByHuman ? state.t("写 · 已审批", "Write · Approved") : state.t("写操作", "Write"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(entry.approvedByHuman ? .green : .orange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background((entry.approvedByHuman ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                            }
                            if entry.blocked {
                                Text(state.t("已拦截", "Blocked"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.red.opacity(0.14), in: Capsule())
                            }
                            Spacer()
                            if entry.durationMs > 0 {
                                Text("\(entry.durationMs)ms")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text(entry.time)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        if !entry.command.isEmpty {
                            Text(entry.command)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        if !entry.outputPreview.isEmpty {
                            Text(entry.outputPreview)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .onAppear { state.refreshAudits() }
    }

    @ViewBuilder
    private func statusBadge(_ entry: AuditEntry) -> some View {
        let ok = entry.status == 0 && !entry.blocked
        Circle()
            .fill(ok ? Color.green : Color.red)
            .frame(width: 8, height: 8)
    }
}
