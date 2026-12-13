import AppKit
import Ferret9Core
import SwiftUI

/// Explicit confirmation & live result sheet for credential connectivity probes.
/// Never fires silently: always displays the exact read-only command/endpoint first,
/// requires user confirmation (and Touch ID if policy == .always), and renders
/// structured redacted output right inside the sheet.
struct ProbeSheetView: View {
    @EnvironmentObject private var state: AppState
    let credential: CredentialSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("凭据连通性探测")
                            .font(.title3.weight(.semibold))
                        KindPillView(kind: credential.kind)
                        if let plan = state.activeProbePlan {
                            modeBadge(plan.mode)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(credential.name)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text("指纹 \(credential.fingerprint)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    state.closeProbeSheet()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }

            // Probe Plan Preview Card (what will be executed)
            if let plan = state.activeProbePlan {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("目标端点")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 60, alignment: .leading)
                        Text(plan.target)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("将执行的只读命令 / 接口")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(plan.commandDisplay)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "shield.checkered")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 1)
                        Text("\(plan.summary) 全程只读、不改任何资源，且输出自动脱敏并记入审计日志。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 1)
                )
            } else if state.probeError.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载探测计划…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 90)
            }

            // Live Running / Result Panel
            if state.isProbing {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在执行只读探测，请稍候…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            } else if let result = state.activeProbeResult {
                resultCard(result)
            } else if !state.probeError.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(state.probeError)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }

            // Action Footer
            HStack(spacing: 10) {
                Button("关闭") {
                    state.closeProbeSheet()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                if let result = state.activeProbeResult, !result.output.isEmpty {
                    Button("复制输出") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result.output, forType: .string)
                        state.statusMessage = "已复制探测输出"
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    state.confirmAndRunProbe()
                } label: {
                    Label(confirmButtonTitle, systemImage: confirmButtonIcon)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(state.isProbing || state.activeProbePlan == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 580)
    }

    private var confirmButtonTitle: String {
        if state.activeProbeResult != nil {
            return "重新探测"
        }
        if credential.approval == .always {
            return "Touch ID 确认并探测"
        }
        if state.activeProbePlan?.mode == .remoteReadOnly {
            return "确认执行只读探测"
        }
        return "执行本地校验"
    }

    private var confirmButtonIcon: String {
        if credential.approval == .always { return "touchid" }
        return state.activeProbeResult == nil ? "play.fill" : "arrow.clockwise"
    }

    private func modeBadge(_ mode: ProbeMode) -> some View {
        let color: Color = switch mode {
        case .remoteReadOnly: .orange
        case .localOnly: .green
        case .fieldCheckOnly: .secondary
        }
        return Text(mode.badgeTitle)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func resultCard(_ result: ProbeResult) -> some View {
        let accent: Color = result.ok ? .green : .red
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(accent)
                Text(result.summary)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
                Text("exit \(result.exitCode) · \(result.durationMs)ms")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            if !result.output.isEmpty {
                ScrollView {
                    Text(result.output)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(minHeight: 72, maxHeight: 190)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
                )
            }
        }
        .padding(12)
        .background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(accent.opacity(0.32), lineWidth: 1)
        )
    }
}
