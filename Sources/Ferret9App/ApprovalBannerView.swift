import Ferret9Core
import SwiftUI

struct ApprovalBannerView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        if !state.pendingApprovals.isEmpty {
            VStack(spacing: 8) {
                ForEach(state.pendingApprovals) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "hand.raised.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(state.t("等待人工审批", "Approval Required"))
                                    .font(.headline)
                                Text(item.credential)
                                    .font(.caption.monospaced().weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.orange.opacity(0.18), in: Capsule())
                                if item.writeOperation {
                                    Text(state.t("写操作", "Write"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.red)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.red.opacity(0.12), in: Capsule())
                                }
                            }
                            Text(item.command)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .lineLimit(3)
                            if !item.cwd.isEmpty {
                                Text("\(state.t("目录：", "Dir: "))\(item.cwd)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Button(state.t("拒绝", "Deny"), role: .destructive) {
                                state.resolveApproval(item, approve: false)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                state.resolveApproval(item, approve: true)
                            } label: {
                                Label(state.t("批准", "Approve"), systemImage: "touchid")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                        }
                        .disabled(state.isBusy)
                    }
                    .padding(12)
                    .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.orange.opacity(0.35), lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }
}
