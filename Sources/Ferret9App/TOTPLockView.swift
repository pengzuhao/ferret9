import AppKit
import CoreImage
import Ferret9Core
import SwiftUI

/// Renders a crisp, offline QR code image using macOS built-in `CoreImage` (`CIQRCodeGenerator`).
struct QRCodeImageView: View {
    let content: String
    let size: CGFloat

    var body: some View {
        if let nsImage = Self.makeQRImage(from: content, targetSize: size) {
            Image(nsImage: nsImage)
                .interpolation(.none)
                .resizable()
                .frame(width: size, height: size)
                .padding(10)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                )
        } else {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
                .frame(width: size, height: size)
                .overlay(Text("QR").foregroundStyle(.secondary))
        }
    }

    private static func makeQRImage(from text: String, targetSize: CGFloat) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1.0, (targetSize * 2.0) / max(1.0, output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: targetSize, height: targetSize))
    }
}

@MainActor
final class TOTPLockModel: ObservableObject {
    @Published var code: String = ""
    @Published var errorMessage: String = ""
    @Published var isSubmitting: Bool = false
}

/// Full-window lock overlay shown whenever TOTP 2FA is enabled and currently locked
/// (e.g. after macOS reboot, lease expiry, or manual lock). Blocks all vault viewing and CLI execution.
struct TOTPLockView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var model = TOTPLockModel()

    var body: some View {
        let ts = state.totpStatus
        let reasonText = state.isEnglish
            ? (ts?.lockReason.displayNameEN ?? "2FA verification required")
            : (ts?.lockReason.displayNameZH ?? "需要完成动态码二次认证")
        let leaseDays = max(1, (ts?.leaseDurationSeconds ?? TOTPManager.defaultLeaseSeconds) / 86_400)
        let leaseHours = max(1, (ts?.leaseDurationSeconds ?? TOTPManager.defaultLeaseSeconds) / 3_600)
        let leaseLabel = ((ts?.leaseDurationSeconds ?? 0) % 86_400 == 0)
            ? state.t("\(leaseDays) 天", "\(leaseDays) days")
            : state.t("\(leaseHours) 小时", "\(leaseHours) hours")

        VStack(spacing: 18) {
            Spacer()

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.14))
                        .frame(width: 64, height: 64)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.orange)
                }

                VStack(spacing: 6) {
                    Text(state.t("Ferret9 已锁定", "Ferret9 is Locked"))
                        .font(.system(size: 20, weight: .semibold))
                    Text(reasonText)
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                    Text(state.t(
                        "未通过动态码二次认证前，所有 ferret9 CLI 命令与凭据访问均会被拒绝。验证通过后本次开机内有效 \(leaseLabel)（锁屏与注销免重复验证，关机重启后需重新认证）。",
                        "All ferret9 CLI commands and vault access are blocked until verified. Valid for \(leaseLabel) within this boot session (survives lock & logout; re-required after reboot)."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 10) {
                    TextField(
                        state.t("输入 6 位动态码或应急恢复码", "Enter 6-digit code or recovery code"),
                        text: $model.code
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 16, weight: .medium, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 280)
                    .onSubmit {
                        submitUnlock()
                    }

                    Button {
                        submitUnlock()
                    } label: {
                        HStack(spacing: 6) {
                            if model.isSubmitting {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(state.t("验证并解锁", "Verify & Unlock"))
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .frame(width: 256)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)
                    .disabled(model.isSubmitting || model.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let lockout = ts?.lockoutRemainingSeconds, lockout > 0 {
                    Text(state.t("错误次数过多，请等待 \(lockout) 秒后重试", "Too many failed attempts. Wait \(lockout)s."))
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if !model.errorMessage.isEmpty {
                    Text(model.errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Divider()
                    .padding(.top, 4)

                HStack(spacing: 12) {
                    Button(state.t("刷新状态", "Refresh")) {
                        state.reloadAll()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Text(state.t("也可在终端运行 ferret9 unlock 解锁", "Or run `ferret9 unlock` in an interactive terminal"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(28)
            .frame(maxWidth: 440)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.06), radius: 14, y: 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func submitUnlock() {
        let trimmed = model.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !model.isSubmitting else { return }
        model.isSubmitting = true
        model.errorMessage = ""

        Task { @MainActor in
            do {
                _ = try await state.unlockTOTP(code: trimmed)
                model.code = ""
                model.errorMessage = ""
            } catch {
                model.errorMessage = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
            }
            model.isSubmitting = false
        }
    }
}
