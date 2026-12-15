import AppKit
import Ferret9Core
import SwiftUI

/// Linear / Apple System Settings style slide-over inspector drawer.
/// Uses borderless grouped hairline cards and a floating dirty Save Bar pinned at the bottom.
struct InspectorDrawerView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            // Drawer top mini-header with close button
            HStack {
                Text(drawerTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        state.isDrawerOpen = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("收起详情抽屉 (⌘\\)")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            switch state.selection {
            case .candidate(let name):
                if let cand = state.candidates.first(where: { $0.name == name }) {
                    CandidateDrawerContent(candidate: cand)
                } else {
                    emptyInspector
                }
            case .credential(let name):
                if let cred = state.credentials.first(where: { $0.name == name }) {
                    CredentialDrawerContent(credential: cred)
                } else {
                    emptyInspector
                }
            case nil:
                emptyInspector
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var drawerTitle: String {
        switch state.selection {
        case .candidate: return state.t("待入库预览", "Pending Import")
        case .credential: return state.t("凭据详情", "Credential Details")
        case nil: return state.t("详情", "Details")
        }
    }

    private var emptyInspector: some View {
        ContentUnavailableView(
            state.t("未选择凭据", "No Selection"),
            systemImage: "key.fill",
            description: Text(state.t("点击左侧表格任意一行查看或编辑详情。", "Select any row on the left to inspect or edit."))
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Candidate Inspector Content

private struct CandidateDrawerContent: View {
    @EnvironmentObject private var state: AppState
    let candidate: ImportCandidate

    private var draftBinding: Binding<CandidateDraft> {
        Binding(
            get: { state.draft(for: candidate) },
            set: { state.updateDraft(for: candidate.name, $0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            KindPillView(kind: draftBinding.wrappedValue.kind)
                            Text("置信度 · \(candidate.confidence.rawValue)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(draftBinding.wrappedValue.name)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Text("SHA-256 指纹 \(candidate.fingerprint)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    settingsCard {
                        inlineFieldRow("名称") {
                            TextField("凭据名称", text: draftBinding.name)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13, design: .monospaced))
                        }
                        Divider()
                        inlineFieldRow("类型") {
                            TextField("类型", text: draftBinding.kind)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13, design: .monospaced))
                        }
                        Divider()
                        inlineFieldRow("审批") {
                            Picker("", selection: draftBinding.approval) {
                                ForEach(ApprovalPolicy.allCases, id: \.self) { p in
                                    Text(p.displayName).tag(p)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                        }
                        Divider()
                        inlineMultilineRow("说明", text: draftBinding.detail, placeholder: "填写产品、环境、只读或读写…")
                    }

                    settingsCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("来源")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(state.activeImport?.originPath.map { NSString(string: $0).abbreviatingWithTildeInPath } ?? candidate.source)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                }
                .padding(16)
            }

            Divider()

            // Pinned Import Action Bar
            HStack(spacing: 8) {
                Button("取消") {
                    state.discardCandidates()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Spacer()

                if state.candidates.count > 1 {
                    Button("全部入库 (\(state.candidates.count))") {
                        state.importCandidates(state.candidates)
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.isBusy)
                }

                Button("入库此条") {
                    state.importCandidates([candidate])
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(state.isBusy)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))
        }
    }
}

// MARK: - Credential Inspector Content

@MainActor
private final class CredentialEditorModel: ObservableObject {
    @Published var name: String = ""
    @Published var kind: String = ""
    @Published var detail: String = ""
    @Published var approval: ApprovalPolicy = .never
    @Published var confirmDelete: Bool = false

    func load(from cred: CredentialSummary) {
        name = cred.name
        kind = cred.kind
        detail = cred.detail
        approval = cred.approval
    }
}

private struct CredentialDrawerContent: View {
    @EnvironmentObject private var state: AppState
    let credential: CredentialSummary

    @StateObject private var editor = CredentialEditorModel()

    private var isDirty: Bool {
        editor.name.trimmingCharacters(in: .whitespacesAndNewlines) != credential.name
            || editor.kind.trimmingCharacters(in: .whitespacesAndNewlines) != credential.kind
            || editor.detail.trimmingCharacters(in: .whitespacesAndNewlines) != credential.detail
            || editor.approval != credential.approval
    }

    private var resolvedSource: String? {
        credential.source ?? OriginLookup.locate(name: credential.name, kind: credential.kind)
    }

    private var exampleCommand: String {
        ProviderRegistry.shared.exampleCommand(name: credential.name, kind: credential.kind)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header with badges + quick actions
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            KindPillView(kind: credential.kind)
                            ApprovalPillView(policy: credential.approval, isEnglish: state.isEnglish)
                            Spacer()
                        }

                        Text(credential.name)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)

                        Text("\(state.t("SHA-256 指纹", "SHA-256")) \(credential.fingerprint)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Button {
                                state.copyCommand(for: credential.name, kind: credential.kind)
                            } label: {
                                Label(state.t("复制命令", "Copy Command"), systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)

                            Button {
                                state.openProbeSheet(for: credential)
                            } label: {
                                Label(state.t(credential.kind == "redis" || credential.kind == "ossutil" ? "校验字段" : "测试连通…", "Test / Verify…"), systemImage: "bolt.horizontal")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Spacer()
                        }
                        .padding(.top, 2)

                        if let last = state.lastProbeByCredential[credential.name] {
                            Button {
                                state.openProbeSheet(for: credential)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: last.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(last.ok ? .green : .red)
                                    Text("\(last.summary) · \(last.durationMs)ms")
                                        .lineLimit(1)
                                    Spacer()
                                    Text("查看")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.caption)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background((last.ok ? Color.green : Color.red).opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Card 1: Apple System Settings borderless inline fields
                    settingsCard {
                        inlineFieldRow(state.t("名称", "Name")) {
                            TextField(state.t("凭据名称", "Name"), text: $editor.name)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13, design: .monospaced))
                        }
                        Divider()
                        inlineFieldRow(state.t("类型", "Kind")) {
                            TextField(state.t("类型", "Kind"), text: $editor.kind)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13, design: .monospaced))
                        }
                        Divider()
                        inlineFieldRow(state.t("审批", "Policy")) {
                            Picker("", selection: $editor.approval) {
                                ForEach(ApprovalPolicy.allCases, id: \.self) { p in
                                    Text(p.displayName).tag(p)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                        }
                        Divider()
                        inlineMultilineRow(state.t("说明", "Detail"), text: $editor.detail, placeholder: state.t("填写产品、环境、只读或读写…", "Product, environment, read-only or write…"))
                    }

                    // Card 2: Broker command & source path
                    settingsCard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(state.t("代发命令（密钥不进参数）", "Broker Command (zero secrets in argv)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(state.t("复制", "Copy")) {
                                    state.copyCommand(for: credential.name, kind: credential.kind)
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                            Text(exampleCommand)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)

                        Divider()

                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("来源路径")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(resolvedSource.map { NSString(string: $0).abbreviatingWithTildeInPath } ?? "未记录原始路径")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(resolvedSource == nil ? .secondary : .primary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if let path = resolvedSource, FileManager.default.fileExists(atPath: path) {
                                Button("Finder 显示") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }

                    if let path = resolvedSource, !FileManager.default.fileExists(atPath: path) {
                        Label("原文件已不在该路径（加密库内副本仍可正常代发）", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    // Secondary actions
                    HStack {
                        Button(state.t("替换凭据文件…", "Replace File…")) {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            if panel.runModal() == .OK, let url = panel.url {
                                state.replaceCredential(name: credential.name, fileURL: url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(state.isBusy)

                        Spacer()

                        Button(state.t("从加密库移除…", "Remove from Vault…"), role: .destructive) {
                            editor.confirmDelete = true
                        }
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                        .disabled(state.isBusy)
                    }
                    .padding(.top, 2)
                }
                .padding(16)
            }

            // Floating Dirty Save Bar (only appears when user actually modifies fields!)
            if isDirty {
                Divider()
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                        Text(state.t("有未保存更改", "Unsaved Changes"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Button(state.t("放弃", "Discard")) {
                        editor.load(from: credential)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(state.t("保存更改", "Save Changes")) {
                        state.saveCredential(
                            originalName: credential.name,
                            newName: editor.name,
                            kind: editor.kind,
                            detail: editor.detail,
                            approval: editor.approval
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    .disabled(state.isBusy)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Color(nsColor: .controlBackgroundColor))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.16), value: isDirty)
        .onAppear { editor.load(from: credential) }
        .onChange(of: credential) { editor.load(from: credential) }
        .confirmationDialog("确认移除「\(credential.name)」？", isPresented: $editor.confirmDelete) {
            Button("确认移除", role: .destructive) {
                state.deleteCredential(name: credential.name)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除 Ferret9 加密库中的记录，不会删除家目录中的源文件。")
        }
    }
}

// MARK: - Apple System Settings Card Primitives

private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 0) {
        content()
    }
    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    .overlay(
        RoundedRectangle(cornerRadius: 10)
            .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 1)
    )
}

private func inlineFieldRow<Content: View>(_ label: String, @ViewBuilder field: () -> Content) -> some View {
    HStack(spacing: 10) {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 44, alignment: .leading)
        field()
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
}

private func inlineMultilineRow(_ label: String, text: Binding<String>, placeholder: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 44, alignment: .leading)
            .padding(.top, 3)

        ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
                    .padding(.leading, 4)
                    .allowsHitTesting(false)
            }
            TextEditor(text: text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 54, maxHeight: 86)
        }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
}
