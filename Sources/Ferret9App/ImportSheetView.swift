import AppKit
import Ferret9Core
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ImportSheetModel: ObservableObject {
    @Published var mode: Int = 0
    @Published var fileName: String = ""
    @Published var sourceDir: String = ""
    @Published var kindOverride: String = ""
    @Published var detailOverride: String = ""
    @Published var pastedText: String = NSPasteboard.general.string(forType: .string) ?? ""
    @Published var isDropTargeted: Bool = false
    @Published var validationError: String = ""
}

struct ImportSheetView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = ImportSheetModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("导入凭据")
                    .font(.title2.weight(.semibold))
                Spacer()
                Picker("", selection: $model.mode) {
                    Text("文件 / 拖拽").tag(0)
                    Text("粘贴正文").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }

            if model.mode == 0 {
                fileDropArea
            } else {
                pasteForm
            }

            if !model.validationError.isEmpty {
                Text(model.validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if model.mode == 1 {
                    Button("分析候选") { submitPaste() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private var fileDropArea: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(model.isDropTargeted ? .orange : .secondary)
            Text("拖入 kubeconfig、PEM 私钥、aliyun / aws / cloudflare / tcloud / feishu 配置文件")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("选择本地文件…") {
                pickLocalFile()
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 210)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(model.isDropTargeted ? Color.orange.opacity(0.08) : Color.secondary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                .foregroundStyle(model.isDropTargeted ? .orange : .secondary.opacity(0.4))
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $model.isDropTargeted) { providers in
            guard let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    handleSelectedFile(url)
                }
            }
            return true
        }
    }

    private var pasteForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("文件名 *").frame(width: 68, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("例如 config.yaml / id_ed25519", text: $model.fileName)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("来源目录").frame(width: 68, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("可选，例如 ~/.aliyun", text: $model.sourceDir)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("类型覆盖").frame(width: 68, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("留空自动识别", text: $model.kindOverride)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("说明").frame(width: 68, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("产品 / 环境 / 只读或读写", text: $model.detailOverride)
                        .textFieldStyle(.roundedBorder)
                }
            }
            Text("正文 *").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $model.pastedText)
                .font(.system(.caption, design: .monospaced))
                .frame(height: 150)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator, lineWidth: 1))
        }
    }

    private func pickLocalFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            handleSelectedFile(url)
        }
    }

    private func handleSelectedFile(_ url: URL) {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            model.validationError = "无法读取文件或文件为空：\(url.lastPathComponent)"
            return
        }
        state.inspectImport(data: data, label: url.lastPathComponent, originPath: url.path)
    }

    private func submitPaste() {
        let trimmedName = model.fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !model.pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            model.validationError = "文件名与正文不能为空"
            return
        }
        let dir = model.sourceDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let originPath: String? = dir.isEmpty ? nil : ((dir as NSString).expandingTildeInPath as NSString).appendingPathComponent(trimmedName)
        state.inspectImport(
            data: Data(model.pastedText.utf8),
            label: trimmedName,
            originPath: originPath,
            defaultKind: model.kindOverride.trimmingCharacters(in: .whitespacesAndNewlines),
            defaultDetail: model.detailOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
