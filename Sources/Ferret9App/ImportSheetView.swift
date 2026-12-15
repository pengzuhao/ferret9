import AppKit
import Ferret9Core
import SwiftUI
import UniformTypeIdentifiers

private struct QuickDirShortcut: Identifiable {
    let id: String
    let label: String
    let path: String

    static let defaults: [QuickDirShortcut] = [
        QuickDirShortcut(id: "kube", label: "~/.kube", path: "~/.kube"),
        QuickDirShortcut(id: "aws", label: "~/.aws", path: "~/.aws"),
        QuickDirShortcut(id: "aliyun", label: "~/.aliyun", path: "~/.aliyun"),
        QuickDirShortcut(id: "tccli", label: "~/.tccli", path: "~/.tccli"),
        QuickDirShortcut(id: "gh", label: "~/.config/gh", path: "~/.config/gh"),
        QuickDirShortcut(id: "glab", label: "~/.config/glab-cli", path: "~/.config/glab-cli"),
        QuickDirShortcut(id: "docker", label: "~/.docker", path: "~/.docker"),
        QuickDirShortcut(id: "ssh", label: "~/.ssh", path: "~/.ssh"),
        QuickDirShortcut(id: "home", label: "~ (如 .ossutilconfig / .pgpass / .my.cnf)", path: "~"),
    ]
}

@MainActor
private final class ImportSheetModel: ObservableObject {
    // 0: 文件/拖拽, 1: 按类型填写, 2: 粘贴正文
    @Published var mode: Int = 0

    // Tab 1: Structured form
    @Published var formKind: String = "aliyun"
    @Published var formName: String = ""
    @Published var formDetail: String = ""
    @Published var fieldAK: String = ""
    @Published var fieldSK: String = ""
    @Published var fieldRegion: String = ""
    @Published var fieldEndpoint: String = ""
    @Published var fieldProfile: String = "default"
    @Published var fieldToken: String = ""
    @Published var fieldHost: String = ""
    @Published var fieldPort: String = ""
    @Published var fieldUser: String = ""
    @Published var fieldDatabase: String = ""
    @Published var fieldURI: String = ""
    @Published var fieldPassword: String = ""
    @Published var fieldAppID: String = ""
    @Published var fieldAppSecret: String = ""
    @Published var fieldDocument: String = ""

    // Tab 2: Paste raw
    @Published var fileName: String = ""
    @Published var kindOverride: String = "" // "" means auto-detect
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
            HStack(spacing: 10) {
                Text(state.t("导入凭据", "Import Credential"))
                    .font(.title2.weight(.semibold))
                Button {
                    state.importFeedback = ""
                    state.selectedTab = .catalog
                    dismiss()
                } label: {
                    Label(state.t("打开完整目录与格式 ↗", "Catalog & Formats ↗"), systemImage: "book.pages")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Picker("", selection: $model.mode) {
                    Text(state.t("文件 / 拖拽", "File / Drop")).tag(0)
                    Text(state.t("按类型填写", "By Type")).tag(1)
                    Text(state.t("粘贴正文", "Paste Raw")).tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 285)
            }

            if model.mode == 0 {
                fileDropArea
            } else if model.mode == 1 {
                structuredForm
            } else {
                pasteForm
            }

            if !activeErrorText.isEmpty {
                Text(activeErrorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text(state.t("支持任意自定义文件名或路径；分析后在右侧抽屉核对名称与审批策略再入库", "Any custom filename/path works; review name & approval policy before saving"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(state.t("取消", "Cancel")) {
                    state.importFeedback = ""
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                if model.mode == 1 || model.mode == 2 {
                    Button(state.t("分析候选", "Inspect")) {
                        if model.mode == 1 {
                            submitStructuredForm()
                        } else {
                            submitPaste()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.isBusy)
                }
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear {
            state.importFeedback = ""
            if !state.pendingImportKind.isEmpty {
                model.formKind = state.pendingImportKind
                model.kindOverride = state.pendingImportKind
                model.mode = 1
                state.pendingImportKind = ""
            }
        }
        .onChange(of: model.mode) { _, _ in
            model.validationError = ""
            state.importFeedback = ""
        }
    }

    private var activeErrorText: String {
        if !model.validationError.isEmpty { return model.validationError }
        return state.importFeedback
    }

    // MARK: - Tab 0: File / Drop

    private var fileDropArea: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 10) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 34))
                    .foregroundStyle(model.isDropTargeted ? .orange : .secondary)
                Text("拖入或选择任意配置文件、PEM 私钥、.env、JSON、YAML、INI、.pgpass 或 .my.cnf")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                Button("选择本地文件（默认显示隐藏目录）…") {
                    pickLocalFile(initialDir: nil)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                Text("支持 6 大类 60 种常见凭据；没有本地文件可直接切到「按类型填写」")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 190)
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

            VStack(alignment: .leading, spacing: 6) {
                Text("常见官方目录快捷跳转（仅打开目录供您自行选择）：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(QuickDirShortcut.defaults) { item in
                            Button(item.label) {
                                pickLocalFile(initialDir: item.path)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 1: Structured Form by Kind (All 60 Kinds)

    private var structuredForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(state.t("凭据类型 *", "Kind *")).frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                    Picker("", selection: $model.formKind) {
                        ForEach(CredentialCategory.allCases) { cat in
                            Section(cat.title(isEnglish: state.isEnglish)) {
                                ForEach(CredentialCatalog.entries(in: cat)) { item in
                                    Text("\(item.title) (\(item.id))").tag(item.id)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("凭据名称").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("可选，如 prod-main（留空自动生成）", text: $model.formName)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("用途说明").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("建议填写产品 / 环境 / 只读或读写，供 Agent 精准匹配", text: $model.formDetail)
                        .textFieldStyle(.roundedBorder)
                }

                structuredKindRows
            }

            if let meta = CredentialCatalog.entry(for: model.formKind) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("默认路径：\(meta.officialPath)    关联命令：\(meta.cliBinary)")
                        .font(.caption.weight(.medium))
                    Text(meta.formatSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
            }
        }
    }

    @ViewBuilder
    private var structuredKindRows: some View {
        switch model.formKind {
        case "aliyun":
            GridRow {
                Text("AccessKey ID *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("LTAI...", text: $model.fieldAK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("AccessKey Secret *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("必填", text: $model.fieldSK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("Region").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("cn-hangzhou", text: $model.fieldRegion).textFieldStyle(.roundedBorder)
                    Text("Profile").foregroundStyle(.secondary)
                    TextField("default", text: $model.fieldProfile).textFieldStyle(.roundedBorder).frame(width: 110)
                }
            }

        case "ossutil":
            GridRow {
                Text("AccessKey ID *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("LTAI...", text: $model.fieldAK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("AccessKey Secret *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("必填", text: $model.fieldSK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("Region").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("如 cn-hangzhou", text: $model.fieldRegion).textFieldStyle(.roundedBorder)
                    Text("Endpoint").foregroundStyle(.secondary)
                    TextField("oss-cn-hangzhou.aliyuncs.com", text: $model.fieldEndpoint).textFieldStyle(.roundedBorder)
                }
            }

        case "aws":
            GridRow {
                Text("Access Key ID *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("AKIA...", text: $model.fieldAK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("Secret Key *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("必填", text: $model.fieldSK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("Profile").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("default", text: $model.fieldProfile).textFieldStyle(.roundedBorder)
            }

        case "tcloud":
            GridRow {
                Text("SecretId *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("AKID...", text: $model.fieldAK).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("SecretKey *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("必填", text: $model.fieldSK).textFieldStyle(.roundedBorder)
            }

        case "feishu":
            GridRow {
                Text("App ID *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("cli_...", text: $model.fieldAppID).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("App Secret *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("必填", text: $model.fieldAppSecret).textFieldStyle(.roundedBorder)
            }

        case "gitlab":
            GridRow {
                Text("GitLab Token *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("glpat-...", text: $model.fieldToken).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("GitLab Host").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("默认 gitlab.com（自建写私有域名）", text: $model.fieldHost).textFieldStyle(.roundedBorder)
            }

        case "docker-registry":
            GridRow {
                Text("Registry *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("registry.example.com", text: $model.fieldHost).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("用户名 / 密码 *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("Username", text: $model.fieldUser).textFieldStyle(.roundedBorder).frame(width: 150)
                    SecureField("Password / Token", text: $model.fieldPassword).textFieldStyle(.roundedBorder)
                }
            }

        case "postgres", "mysql", "redis":
            GridRow {
                Text("连接 URI").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("可选，如 \(model.formKind)://user:pass@host:port/db（填此项可忽略下方）", text: $model.fieldURI)
                    .textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("Host / Port").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("db.example.com", text: $model.fieldHost).textFieldStyle(.roundedBorder)
                    Text("Port").foregroundStyle(.secondary)
                    TextField(defaultPort(for: model.formKind), text: $model.fieldPort).textFieldStyle(.roundedBorder).frame(width: 72)
                }
            }
            GridRow {
                Text("User / DB").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("User", text: $model.fieldUser).textFieldStyle(.roundedBorder)
                    TextField("Database（可选）", text: $model.fieldDatabase).textFieldStyle(.roundedBorder)
                }
            }
            GridRow {
                Text("密码 *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField("若未填 URI 则必填", text: $model.fieldPassword).textFieldStyle(.roundedBorder)
            }

        case "mongodb":
            GridRow {
                Text("Mongo URI *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                TextField("mongodb://user:pass@host:27017/db?authSource=admin", text: $model.fieldURI)
                    .textFieldStyle(.roundedBorder)
            }

        case "kubeconfig", "private-key":
            GridRow {
                Text(model.formKind == "kubeconfig" ? "YAML 正文 *" : "PEM 私钥 *")
                    .frame(width: 96, alignment: .topTrailing)
                    .foregroundStyle(.secondary)
                TextEditor(text: $model.fieldDocument)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 140)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator, lineWidth: 1))
            }

        default:
            GridRow {
                Text("API Key / Token *").frame(width: 96, alignment: .trailing).foregroundStyle(.secondary)
                SecureField(tokenPlaceholder(for: model.formKind), text: $model.fieldToken)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    // MARK: - Tab 2: Raw Paste

    private var pasteForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text(state.t("凭据类型", "Kind")).frame(width: 76, alignment: .trailing).foregroundStyle(.secondary)
                    HStack {
                        Picker("", selection: $model.kindOverride) {
                            Text(state.t("自动识别（推荐）", "Auto-Detect (Recommended)")).tag("")
                            ForEach(CredentialCategory.allCases) { cat in
                                Section(cat.title(isEnglish: state.isEnglish)) {
                                    ForEach(CredentialCatalog.entries(in: cat)) { item in
                                        Text("\(item.title) (\(item.id))").tag(item.id)
                                    }
                                }
                            }
                        }
                        .labelsHidden()
                        if let meta = CredentialCatalog.entry(for: model.kindOverride) {
                            Button("填入示例模板") {
                                model.pastedText = meta.template
                                if model.fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    model.fileName = meta.defaultLabel
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                GridRow {
                    Text("标识名称").frame(width: 76, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("可选，任意命名（留空自动生成）", text: $model.fileName)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("用途说明").frame(width: 76, alignment: .trailing).foregroundStyle(.secondary)
                    TextField("可选：产品 / 环境 / 只读或读写", text: $model.detailOverride)
                        .textFieldStyle(.roundedBorder)
                }
            }

            if let meta = CredentialCatalog.entry(for: model.kindOverride) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("默认位置：\(meta.officialPath)    关联命令：\(meta.cliBinary)")
                        .font(.caption.weight(.medium))
                    Text("支持格式：\(meta.formatSummary)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
            } else {
                Text("支持 6 大类 60 种凭据的标准配置、URI、.env 或前缀 Token 自动识别；如选定具体类型，也可直接粘贴裸 Token。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
            }

            Text("正文 *").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $model.pastedText)
                .font(.system(.caption, design: .monospaced))
                .frame(height: 150)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator, lineWidth: 1))
        }
    }

    // MARK: - Helpers & Submit

    private func defaultPort(for kind: String) -> String {
        switch kind {
        case "postgres": return "5432"
        case "mysql": return "3306"
        default: return "6379"
        }
    }

    private func tokenPlaceholder(for kind: String) -> String {
        if let meta = CredentialCatalog.entry(for: kind), let p = meta.tokenPrefixes.first {
            return "\(p)...（也可填入完整 .env 里的 Key/Token）"
        }
        return "填入对应平台的 API Key / Token / 密钥"
    }

    private func pickLocalFile(initialDir: String?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let initialDir {
            let expanded = (initialDir as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            } else {
                panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            }
        }
        if panel.runModal() == .OK, let url = panel.url {
            handleSelectedFile(url)
        }
    }

    private func handleSelectedFile(_ url: URL) {
        model.validationError = ""
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            model.validationError = "无法读取文件或文件为空：\(url.lastPathComponent)"
            return
        }
        state.inspectImport(data: data, label: url.lastPathComponent, originPath: url.path)
    }

    private func submitPaste() {
        model.validationError = ""
        var text = model.pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            model.validationError = "正文不能为空"
            return
        }

        let isBareToken = !text.contains("\n") && !text.contains("=") && !text.contains(":") && !text.hasPrefix("{")
        if isBareToken && text.count >= 8 && !model.kindOverride.isEmpty {
            if model.kindOverride == "cloudflare" {
                text = "CLOUDFLARE_API_TOKEN=\(text)\n"
            } else if model.kindOverride == "github" {
                text = "GH_TOKEN=\(text)\n"
            } else if model.kindOverride == "gitlab" {
                text = "GITLAB_TOKEN=\(text)\n"
            } else if let meta = CredentialCatalog.entry(for: model.kindOverride), let key = meta.envKeys.first {
                text = "\(key)=\(text)\n"
            }
        }

        var label = model.fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty {
            label = CredentialCatalog.entry(for: model.kindOverride)?.defaultLabel ?? "clipboard.txt"
        }
        state.inspectImport(
            data: Data(text.utf8),
            label: label,
            originPath: nil,
            defaultName: model.fileName.trimmingCharacters(in: .whitespacesAndNewlines),
            defaultKind: model.kindOverride,
            defaultDetail: model.detailOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func submitStructuredForm() {
        model.validationError = ""
        let kind = model.formKind
        let customName = model.formName.trimmingCharacters(in: .whitespacesAndNewlines)
        let customDetail = model.formDetail.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = customName.isEmpty ? (CredentialCatalog.entry(for: kind)?.defaultLabel ?? kind) : customName

        let payloadText: String
        switch kind {
        case "aliyun":
            let ak = model.fieldAK.trimmingCharacters(in: .whitespacesAndNewlines)
            let sk = model.fieldSK.trimmingCharacters(in: .whitespacesAndNewlines)
            let region = model.fieldRegion.trimmingCharacters(in: .whitespacesAndNewlines)
            let profile = model.fieldProfile.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ak.isEmpty, !sk.isEmpty else {
                model.validationError = "AccessKey ID 与 AccessKey Secret 不能为空"
                return
            }
            let obj: [String: Any] = [
                "current": profile.isEmpty ? "default" : profile,
                "profiles": [[
                    "name": profile.isEmpty ? "default" : profile,
                    "mode": "AK",
                    "access_key_id": ak,
                    "access_key_secret": sk,
                    "region_id": region.isEmpty ? "cn-hangzhou" : region,
                ]],
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]),
                  let json = String(data: data, encoding: .utf8) else {
                model.validationError = "生成 JSON 失败"
                return
            }
            payloadText = json

        case "ossutil":
            let ak = model.fieldAK.trimmingCharacters(in: .whitespacesAndNewlines)
            let sk = model.fieldSK.trimmingCharacters(in: .whitespacesAndNewlines)
            let region = model.fieldRegion.trimmingCharacters(in: .whitespacesAndNewlines)
            let endpoint = model.fieldEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ak.isEmpty, !sk.isEmpty else {
                model.validationError = "AccessKey ID 与 AccessKey Secret 不能为空"
                return
            }
            var lines = ["[default]", "accessKeyID=\(ak)", "accessKeySecret=\(sk)"]
            if !region.isEmpty { lines.append("region=\(region)") }
            lines.append("endpoint=\(endpoint.isEmpty ? (region.isEmpty ? "oss-cn-hangzhou.aliyuncs.com" : "oss-\(region).aliyuncs.com") : endpoint)")
            payloadText = lines.joined(separator: "\n") + "\n"

        case "aws":
            let ak = model.fieldAK.trimmingCharacters(in: .whitespacesAndNewlines)
            let sk = model.fieldSK.trimmingCharacters(in: .whitespacesAndNewlines)
            let profile = model.fieldProfile.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ak.isEmpty, !sk.isEmpty else {
                model.validationError = "AWS Access Key ID 与 Secret Access Key 不能为空"
                return
            }
            let sec = profile.isEmpty ? "default" : profile
            payloadText = "[\(sec)]\naws_access_key_id = \(ak)\naws_secret_access_key = \(sk)\n"

        case "tcloud":
            let id = model.fieldAK.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = model.fieldSK.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, key.count >= 8 else {
                model.validationError = "腾讯云 SecretId 不能为空，SecretKey 长度需不少于 8 位"
                return
            }
            guard let data = try? JSONSerialization.data(withJSONObject: ["SecretId": id, "SecretKey": key]),
                  let json = String(data: data, encoding: .utf8) else {
                model.validationError = "生成 JSON 失败"
                return
            }
            payloadText = json

        case "feishu":
            let appID = model.fieldAppID.trimmingCharacters(in: .whitespacesAndNewlines)
            let appSecret = model.fieldAppSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appID.isEmpty, appSecret.count >= 8 else {
                model.validationError = "飞书 App ID 不能为空，App Secret 长度需不少于 8 位"
                return
            }
            guard let data = try? JSONSerialization.data(withJSONObject: ["app_id": appID, "app_secret": appSecret]),
                  let json = String(data: data, encoding: .utf8) else {
                model.validationError = "生成 JSON 失败"
                return
            }
            payloadText = json

        case "gitlab":
            let token = model.fieldToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let host = model.fieldHost.trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count >= 8 else {
                model.validationError = "GitLab Token 长度需不少于 8 位"
                return
            }
            var lines = ["GITLAB_TOKEN=\(token)"]
            if !host.isEmpty { lines.append("GITLAB_HOST=\(host)") }
            payloadText = lines.joined(separator: "\n") + "\n"

        case "docker-registry":
            let reg = model.fieldHost.trimmingCharacters(in: .whitespacesAndNewlines)
            let user = model.fieldUser.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = model.fieldPassword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reg.isEmpty, !user.isEmpty, !pass.isEmpty else {
                model.validationError = "Registry 地址、用户名与密码不能为空"
                return
            }
            payloadText = "DOCKER_REGISTRY=\(reg)\nDOCKER_USERNAME=\(user)\nDOCKER_PASSWORD=\(pass)\n"

        case "postgres", "mysql", "redis":
            let uri = model.fieldURI.trimmingCharacters(in: .whitespacesAndNewlines)
            if !uri.isEmpty {
                payloadText = uri + "\n"
            } else {
                let host = model.fieldHost.trimmingCharacters(in: .whitespacesAndNewlines)
                let port = model.fieldPort.trimmingCharacters(in: .whitespacesAndNewlines)
                let user = model.fieldUser.trimmingCharacters(in: .whitespacesAndNewlines)
                let db = model.fieldDatabase.trimmingCharacters(in: .whitespacesAndNewlines)
                let pass = model.fieldPassword.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !host.isEmpty, pass.count >= 4 else {
                    model.validationError = "请填写连接 URI，或同时填写 Host 与密码（不少于 4 位）"
                    return
                }
                let p = port.isEmpty ? defaultPort(for: kind) : port
                var lines: [String] = []
                if kind == "postgres" {
                    lines = ["PGHOST=\(host)", "PGPORT=\(p)", "PGPASSWORD=\(pass)"]
                    if !user.isEmpty { lines.append("PGUSER=\(user)") }
                    if !db.isEmpty { lines.append("PGDATABASE=\(db)") }
                } else if kind == "mysql" {
                    lines = ["MYSQL_HOST=\(host)", "MYSQL_PORT=\(p)", "MYSQL_PWD=\(pass)"]
                    if !user.isEmpty { lines.append("MYSQL_USER=\(user)") }
                    if !db.isEmpty { lines.append("MYSQL_DATABASE=\(db)") }
                } else {
                    lines = ["REDIS_HOST=\(host)", "REDIS_PORT=\(p)", "REDIS_PASSWORD=\(pass)"]
                    if !user.isEmpty { lines.append("REDIS_USER=\(user)") }
                }
                payloadText = lines.joined(separator: "\n") + "\n"
            }

        case "mongodb":
            let uri = model.fieldURI.trimmingCharacters(in: .whitespacesAndNewlines)
            guard uri.hasPrefix("mongodb") else {
                model.validationError = "请填写以 mongodb:// 或 mongodb+srv:// 开头的连接 URI"
                return
            }
            payloadText = uri + "\n"

        case "kubeconfig", "private-key":
            let doc = model.fieldDocument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !doc.isEmpty else {
                model.validationError = "正文不能为空"
                return
            }
            payloadText = doc + "\n"

        default:
            let token = model.fieldToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count >= 8 else {
                model.validationError = "API Key / Token 长度需不少于 8 位"
                return
            }
            if kind == "cloudflare" {
                payloadText = "CLOUDFLARE_API_TOKEN=\(token)\n"
            } else if kind == "github" {
                payloadText = "GH_TOKEN=\(token)\n"
            } else if let meta = CredentialCatalog.entry(for: kind), let key = meta.envKeys.first {
                payloadText = "\(key)=\(token)\n"
            } else {
                payloadText = "TOKEN=\(token)\n"
            }
        }

        state.inspectImport(
            data: Data(payloadText.utf8),
            label: label,
            originPath: nil,
            defaultName: customName,
            defaultKind: kind,
            defaultDetail: customDetail
        )
    }
}
