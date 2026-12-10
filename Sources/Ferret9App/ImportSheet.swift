import AppKit

struct PasteImportInput {
    var fileName: String
    var directory: String
    var detail: String
    var kind: String
    var content: String

    var originPath: String? {
        guard !directory.isEmpty else { return nil }
        let expanded = (directory as NSString).expandingTildeInPath
        return (expanded as NSString).appendingPathComponent(fileName)
    }
}

/// Proper Auto-Layout modal dialog for pasting multi-line credentials (kubeconfig, PEM, JSON, YAML)
/// with scrollable NSTextView and zero overlapping labels.
@MainActor
enum PasteImportDialog {
    static func present(initialClipboard: String) -> PasteImportInput? {
        let alert = NSAlert()
        alert.messageText = "粘贴导入"
        alert.informativeText = "支持粘贴 kubeconfig、PEM 私钥、JSON、YAML、INI 或 .env 内容。文件名必填；说明与类型可选。"

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 290))

        func makeRow(_ labelText: String, defaultValue: String, placeholder: String) -> (NSStackView, NSTextField) {
            let label = NSTextField(labelWithString: labelText)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.alignment = .right
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(equalToConstant: 74).isActive = true

            let field = NSTextField(string: defaultValue)
            field.placeholderString = placeholder
            field.translatesAutoresizingMaskIntoConstraints = false

            let row = NSStackView(views: [label, field])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            return (row, field)
        }

        let (nameRow, nameField) = makeRow("文件名 *", defaultValue: "", placeholder: "例如 config.yaml / id_ed25519")
        let (dirRow, dirField) = makeRow("来源目录", defaultValue: "", placeholder: "可选，例如 ~/.aliyun")
        let (kindRow, kindField) = makeRow("类型覆盖", defaultValue: "", placeholder: "可选，留空自动识别")
        let (descRow, descField) = makeRow("说明", defaultValue: "", placeholder: "可选，产品 / 环境 / 只读或可写")

        let bodyLabel = NSTextField(labelWithString: "正文 *")
        bodyLabel.font = .systemFont(ofSize: 12, weight: .medium)
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false

        let textView = NSTextView()
        textView.isEditable = true
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.string = initialClipboard
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = textView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 120).isActive = true

        let stack = NSStackView(views: [nameRow, dirRow, kindRow, descRow, bodyLabel, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            nameRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            dirRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            kindRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            descRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        alert.accessoryView = container
        alert.addButton(withTitle: "分析")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = nameField

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }

        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = dirField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = kindField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = descField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = textView.string

        guard !name.isEmpty, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return PasteImportInput(fileName: name, directory: dir, detail: detail, kind: kind, content: body)
    }
}
