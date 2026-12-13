import AppKit
import Ferret9Core
import Foundation

@MainActor
final class MainWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let window: NSWindow
    let viewModel = VaultViewModel()

    private let sidebar = NSTableView()
    private let listPanel = DynamicCardView(fillColor: .controlBackgroundColor)
    private let inspectorPanel = DynamicCardView(fillColor: .windowBackgroundColor)

    private let statusLabel = NSTextField(labelWithString: "已纳管 0 条")
    private let pageLabel = NSTextField(labelWithString: "1 / 1")
    private let searchField = NSSearchField()
    private let filterRow = NSStackView()

    private let nameField = NSTextField(string: "")
    private let kindField = NSTextField(string: "")
    private let detailEditor = NSTextView()
    private let pathField = FittingTextView()
    private let commandField = FittingTextView()
    private let staleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let busyIndicator = NSProgressIndicator()

    private var importAllButton: NSButton!
    private var saveButton: NSButton!
    private var replaceButton: NSButton!
    private var deleteButton: NSButton!
    private var testButton: NSButton!
    private var revealButton: NSButton!
    private var copyButton: NSButton!

    private var shown: [ShownRow] = []
    private var page = 0
    private var pageSize = 12
    private var editingCandidateKey: String?

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        buildUI()
        bindViewModel()
    }

    func showAndReload() {
        bringForward()
        viewModel.reload()
    }

    func bringForward() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func bindViewModel() {
        viewModel.onChange = { [weak self] selectName in
            self?.syncUI(selectName: selectName)
        }
        viewModel.onBusyChange = { [weak self] in
            self?.updateBusyState()
        }
    }

    private func buildUI() {
        window.title = "Ferret9"
        window.minSize = NSSize(width: 960, height: 560)
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.center()

        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        // Top toolbar
        let importBtn = primaryButton("导入", #selector(openImportMenu))
        let refreshBtn = NSButton(title: "刷新", target: self, action: #selector(refreshList))
        refreshBtn.bezelStyle = .rounded

        searchField.placeholderString = "搜索名称、类型或说明…"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.widthAnchor.constraint(equalToConstant: 220).isActive = true

        busyIndicator.style = .spinning
        busyIndicator.controlSize = .small
        busyIndicator.isDisplayedWhenStopped = false
        busyIndicator.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let barSpacer = NSView()
        barSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let bar = NSStackView(views: [importBtn, refreshBtn, searchField, barSpacer, busyIndicator, statusLabel])
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.alignment = .centerY
        bar.translatesAutoresizingMaskIntoConstraints = false

        // Left list panel
        listPanel.translatesAutoresizingMaskIntoConstraints = false
        let listHead = NSTextField(labelWithString: "已纳管配置")
        listHead.font = .systemFont(ofSize: 13, weight: .semibold)
        listHead.translatesAutoresizingMaskIntoConstraints = false

        filterRow.orientation = .horizontal
        filterRow.spacing = 6
        filterRow.alignment = .centerY
        filterRow.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.headerView = NSTableHeaderView()
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.rowHeight = 32
        sidebar.intercellSpacing = NSSize(width: 0, height: 0)
        sidebar.allowsEmptySelection = false
        sidebar.usesAlternatingRowBackgroundColors = true
        sidebar.gridStyleMask = [.solidHorizontalGridLineMask]
        sidebar.backgroundColor = .clear
        sidebar.doubleAction = #selector(importSelectedCandidate)
        sidebar.target = self

        for (id, title, width) in [("name", "名称", 220), ("kind", "类型", 90), ("desc", "说明", 240)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = CGFloat(width)
            column.minWidth = id == "kind" ? 72 : 140
            column.resizingMask = id == "desc" ? .autoresizingMask : .userResizingMask
            sidebar.addTableColumn(column)
        }
        sidebar.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        scroll.documentView = sidebar

        let prev = NSButton(title: "上一页", target: self, action: #selector(prevPage))
        prev.bezelStyle = .rounded
        prev.controlSize = .small
        let next = NSButton(title: "下一页", target: self, action: #selector(nextPage))
        next.bezelStyle = .rounded
        next.controlSize = .small
        pageLabel.font = .systemFont(ofSize: 11, weight: .medium)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.alignment = .center
        pageLabel.widthAnchor.constraint(equalToConstant: 56).isActive = true

        let pager = NSStackView(views: [prev, pageLabel, next])
        pager.orientation = .horizontal
        pager.spacing = 8
        pager.alignment = .centerY
        pager.translatesAutoresizingMaskIntoConstraints = false

        let pagerHost = NSView()
        pagerHost.translatesAutoresizingMaskIntoConstraints = false
        pagerHost.addSubview(pager)

        listPanel.addSubview(listHead)
        listPanel.addSubview(filterRow)
        listPanel.addSubview(scroll)
        listPanel.addSubview(pagerHost)

        // Right inspector panel
        inspectorPanel.translatesAutoresizingMaskIntoConstraints = false
        let inspHead = NSTextField(labelWithString: "详情")
        inspHead.font = .systemFont(ofSize: 13, weight: .semibold)
        inspHead.translatesAutoresizingMaskIntoConstraints = false

        configurePlainEditable(nameField)
        configurePlainEditable(kindField)
        configureWrapReadOnly(pathField)
        configureWrapReadOnly(commandField)

        detailEditor.isEditable = true
        detailEditor.isRichText = false
        detailEditor.font = .systemFont(ofSize: 13)
        detailEditor.textContainerInset = NSSize(width: 2, height: 4)
        detailEditor.drawsBackground = false

        let detailScroll = NSScrollView()
        detailScroll.hasVerticalScroller = true
        detailScroll.borderType = .noBorder
        detailScroll.drawsBackground = false
        detailScroll.documentView = detailEditor
        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.heightAnchor.constraint(equalToConstant: 52).isActive = true

        revealButton = linkButton("显示", #selector(revealInFinder))
        copyButton = linkButton("复制", #selector(copyCommand))
        testButton = linkButton("测试", #selector(testSelected))

        let cmdActions = NSStackView(views: [copyButton, testButton])
        cmdActions.orientation = .horizontal
        cmdActions.spacing = 8
        cmdActions.setContentHuggingPriority(.required, for: .horizontal)

        let groupA = makeCardGroup([
            makeFieldRow("名称", nameField),
            makeFieldRow("类型", kindField),
            makeFieldRow("说明", detailScroll, height: 60),
        ])
        let groupB = makeCardGroup([
            makeFieldRow("路径", pathField, trailing: revealButton, height: nil),
            makeFieldRow("命令", commandField, trailing: cmdActions, height: nil),
        ])

        staleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        staleLabel.textColor = .systemOrange
        staleLabel.maximumNumberOfLines = 2
        staleLabel.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.maximumNumberOfLines = 3
        messageLabel.alignment = .center
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        importAllButton = primaryButton("全部入库", #selector(importAllCandidates))
        saveButton = primaryButton("保存更改", #selector(saveCurrent))
        replaceButton = NSButton(title: "替换凭据文件…", target: self, action: #selector(replaceSelected))
        replaceButton.bezelStyle = .rounded
        deleteButton = textDangerButton("从列表中移除…", #selector(confirmDeleteSelected))

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .vertical)

        let foot = NSStackView(views: [importAllButton, saveButton, replaceButton, deleteButton, messageLabel])
        foot.orientation = .vertical
        foot.spacing = 8
        foot.alignment = .centerX
        foot.translatesAutoresizingMaskIntoConstraints = false

        let column = NSStackView(views: [inspHead, groupA, groupB, staleLabel, spacer, foot])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        inspectorPanel.addSubview(column)

        let split = NSStackView(views: [listPanel, inspectorPanel])
        split.orientation = .horizontal
        split.spacing = 16
        split.alignment = .height
        split.distribution = .fill
        split.translatesAutoresizingMaskIntoConstraints = false
        listPanel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        inspectorPanel.widthAnchor.constraint(equalToConstant: 390).isActive = true

        root.addSubview(bar)
        root.addSubview(split)
        window.contentView = root

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidResize),
            name: NSWindow.didResizeNotification,
            object: window
        )

        let pad: CGFloat = 16
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),

            split.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: pad),
            split.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -pad),
            split.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 14),
            split.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -pad),

            listHead.leadingAnchor.constraint(equalTo: listPanel.leadingAnchor, constant: 14),
            listHead.topAnchor.constraint(equalTo: listPanel.topAnchor, constant: 12),

            filterRow.leadingAnchor.constraint(equalTo: listPanel.leadingAnchor, constant: 14),
            filterRow.trailingAnchor.constraint(equalTo: listPanel.trailingAnchor, constant: -14),
            filterRow.topAnchor.constraint(equalTo: listHead.bottomAnchor, constant: 8),
            filterRow.heightAnchor.constraint(equalToConstant: 24),

            scroll.leadingAnchor.constraint(equalTo: listPanel.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: listPanel.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: filterRow.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: pagerHost.topAnchor, constant: -12),

            pagerHost.leadingAnchor.constraint(equalTo: listPanel.leadingAnchor, constant: 10),
            pagerHost.trailingAnchor.constraint(equalTo: listPanel.trailingAnchor, constant: -10),
            pagerHost.bottomAnchor.constraint(equalTo: listPanel.bottomAnchor, constant: -8),
            pagerHost.heightAnchor.constraint(equalToConstant: 28),
            pager.centerXAnchor.constraint(equalTo: pagerHost.centerXAnchor),
            pager.centerYAnchor.constraint(equalTo: pagerHost.centerYAnchor),

            column.leadingAnchor.constraint(equalTo: inspectorPanel.leadingAnchor, constant: 14),
            column.trailingAnchor.constraint(equalTo: inspectorPanel.trailingAnchor, constant: -14),
            column.topAnchor.constraint(equalTo: inspectorPanel.topAnchor, constant: 14),
            column.bottomAnchor.constraint(equalTo: inspectorPanel.bottomAnchor, constant: -14),

            groupA.widthAnchor.constraint(equalTo: column.widthAnchor),
            groupB.widthAnchor.constraint(equalTo: column.widthAnchor),
            staleLabel.widthAnchor.constraint(equalTo: column.widthAnchor),
            foot.widthAnchor.constraint(equalTo: column.widthAnchor),
            importAllButton.widthAnchor.constraint(equalTo: foot.widthAnchor),
            saveButton.widthAnchor.constraint(equalTo: foot.widthAnchor),
            replaceButton.widthAnchor.constraint(equalTo: foot.widthAnchor),
        ])
    }

    // MARK: - Sync & Pagination

    private func updateBusyState() {
        if viewModel.isBusy {
            busyIndicator.startAnimation(nil)
        } else {
            busyIndicator.stopAnimation(nil)
        }
        messageLabel.stringValue = viewModel.statusMessage
        let hasRow = currentRow() != nil
        let isCandidate: Bool
        if let row = currentRow(), case .candidate = row.value { isCandidate = true } else { isCandidate = false }
        saveButton.isEnabled = hasRow && !viewModel.isBusy
        importAllButton.isEnabled = !viewModel.candidates.isEmpty && !viewModel.isBusy
        replaceButton.isEnabled = hasRow && !isCandidate && !viewModel.isBusy
        deleteButton.isEnabled = hasRow && !isCandidate && !viewModel.isBusy
        testButton.isEnabled = hasRow && !isCandidate && !viewModel.isBusy
    }

    private func captureCurrentCandidateDraft() {
        guard let key = editingCandidateKey,
              viewModel.candidates.contains(where: { $0.name == key }) else { return }
        let draft = VaultViewModel.CandidateDraft(
            name: nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kindField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            detail: detailEditor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        viewModel.candidateDrafts[key] = draft
    }

    private func syncUI(selectName: String?) {
        editingCandidateKey = nil
        updateBusyState()

        let keep = selectName ?? currentRow()?.name
        shown = viewModel.displayedRows
        sidebar.reloadData()
        fitPageSize()
        updatePagerAndFilters()

        if let keep, let idx = shown.firstIndex(where: { $0.name == keep }) {
            selectShown(at: idx)
        } else if !shown.isEmpty {
            selectShown(at: 0)
        }
        refreshInspector()
    }

    private func pageCount() -> Int {
        max(1, Int(ceil(Double(shown.count) / Double(max(pageSize, 1)))))
    }

    private func fitPageSize() {
        let header: CGFloat = max(sidebar.headerView?.frame.height ?? 0, 23)
        let usable = sidebar.enclosingScrollView?.contentSize.height ?? 0
        let pitch = sidebar.rowHeight + sidebar.intercellSpacing.height
        let fitted = max(1, Int(floor(max(0, usable - header) / pitch)))
        if fitted != pageSize {
            pageSize = fitted
            page = min(page, pageCount() - 1)
            sidebar.reloadData()
        } else {
            page = min(page, pageCount() - 1)
        }
    }

    private func updatePagerAndFilters() {
        pageLabel.stringValue = "\(page + 1) / \(pageCount())"
        if !viewModel.candidates.isEmpty {
            statusLabel.stringValue = "已纳管 \(viewModel.credentials.count) 条 · 待入库 \(viewModel.candidates.count) 条"
        } else {
            statusLabel.stringValue = "已纳管 \(viewModel.credentials.count) 条"
        }
        importAllButton.isHidden = viewModel.candidates.count <= 1
        importAllButton.isEnabled = !viewModel.isBusy

        let kinds = viewModel.availableKinds
        if !viewModel.kindFilter.isEmpty && !kinds.contains(viewModel.kindFilter) {
            viewModel.kindFilter = ""
        }
        for view in filterRow.arrangedSubviews {
            filterRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard kinds.count > 1 else { return }
        for label in ["全部"] + kinds {
            let btn = NSButton(title: label, target: self, action: #selector(selectKindFilter(_:)))
            btn.bezelStyle = .recessed
            btn.setButtonType(.pushOnPushOff)
            btn.controlSize = .small
            btn.font = .systemFont(ofSize: 11)
            let active = (label == "全部" && viewModel.kindFilter.isEmpty) || label == viewModel.kindFilter
            btn.state = active ? .on : .off
            filterRow.addArrangedSubview(btn)
        }
    }

    private func shownIndex(for row: Int) -> Int { page * pageSize + row }

    private func selectShown(at index: Int) {
        guard shown.indices.contains(index) else { return }
        let size = max(pageSize, 1)
        let targetPage = index / size
        if targetPage != page {
            page = targetPage
            sidebar.reloadData()
            updatePagerAndFilters()
        }
        sidebar.selectRowIndexes(IndexSet(integer: index - page * size), byExtendingSelection: false)
    }

    private func currentRow() -> ShownRow? {
        guard sidebar.selectedRow >= 0 else { return nil }
        let idx = shownIndex(for: sidebar.selectedRow)
        guard shown.indices.contains(idx) else { return nil }
        return shown[idx]
    }

    private func refreshInspector() {
        guard let row = currentRow() else {
            editingCandidateKey = nil
            window.title = "Ferret9"
            nameField.stringValue = ""
            kindField.stringValue = ""
            detailEditor.string = ""
            pathField.string = ""
            commandField.string = ""
            staleLabel.stringValue = ""
            saveButton.isEnabled = false
            replaceButton.isHidden = true
            deleteButton.isHidden = true
            testButton.isEnabled = false
            copyButton.isEnabled = false
            revealButton.isEnabled = false
            return
        }

        window.title = "Ferret9 — \(row.displayTitle)"
        nameField.stringValue = row.name
        kindField.stringValue = row.kind
        detailEditor.string = row.rawDetail
        pathField.string = row.pathText
        commandField.string = row.command
        staleLabel.stringValue = row.stale

        let isCandidate: Bool
        if case .candidate(let cand) = row.value {
            isCandidate = true
            editingCandidateKey = cand.name
        } else {
            isCandidate = false
            editingCandidateKey = nil
        }

        saveButton.title = isCandidate ? "入库此条" : "保存更改"
        saveButton.isEnabled = !viewModel.isBusy
        replaceButton.isHidden = isCandidate
        replaceButton.isEnabled = !viewModel.isBusy
        deleteButton.isHidden = isCandidate
        deleteButton.isEnabled = !viewModel.isBusy
        testButton.isEnabled = !isCandidate && !viewModel.isBusy
        copyButton.isEnabled = !row.command.isEmpty
        revealButton.isEnabled = row.origin != nil
    }

    // MARK: - Actions

    @objc private func refreshList() {
        viewModel.reload(keepSelection: currentRow()?.name)
    }

    @objc private func openImportMenu() {
        let alert = NSAlert()
        alert.messageText = "导入凭据"
        alert.informativeText = "选择本地文件或粘贴文本；解析后可在列表中核对并入库。"
        alert.addButton(withTitle: "选择文件")
        alert.addButton(withTitle: "粘贴内容")
        alert.addButton(withTitle: "取消")
        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn {
            importFromFile()
        } else if choice == .alertSecondButtonReturn {
            importFromPaste()
        }
    }

    private func importFromFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        viewModel.inspectData(data, label: url.lastPathComponent, originPath: url.path)
    }

    private func importFromPaste() {
        let clip = NSPasteboard.general.string(forType: .string) ?? ""
        guard let input = PasteImportDialog.present(initialClipboard: clip) else { return }
        viewModel.inspectData(
            Data(input.content.utf8),
            label: input.fileName,
            originPath: input.originPath,
            defaultDetail: input.detail,
            defaultKind: input.kind
        )
    }

    @objc private func importSelectedCandidate() {
        window.makeFirstResponder(nil)
        captureCurrentCandidateDraft()
        guard let row = currentRow(), case .candidate(let item) = row.value else { return }
        viewModel.importCandidates([item])
    }

    @objc private func importAllCandidates() {
        window.makeFirstResponder(nil)
        captureCurrentCandidateDraft()
        viewModel.importCandidates(viewModel.candidates)
    }

    @objc private func saveCurrent() {
        window.makeFirstResponder(nil)
        captureCurrentCandidateDraft()
        guard let row = currentRow() else { return }
        let newName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = kindField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = detailEditor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else {
            messageLabel.stringValue = "名称不能为空"
            return
        }
        switch row.value {
        case .candidate(let item):
            viewModel.importCandidates([item], overrides: (name: newName, kind: kind, detail: detail))
        case .credential(let item):
            viewModel.updateCredential(name: item.name, newName: newName, kind: kind, detail: detail)
        }
    }

    @objc private func replaceSelected() {
        guard let row = currentRow(), case .credential(let item) = row.value else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        viewModel.replaceCredential(name: item.name, fileURL: url, data: data)
    }

    @objc private func confirmDeleteSelected() {
        guard let row = currentRow(), case .credential(let item) = row.value else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确认移除「\(item.name)」？"
        alert.informativeText = "仅删除 Ferret9 凭据库中的记录，不会删除家目录里的源文件。"
        alert.addButton(withTitle: "移除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        viewModel.deleteCredential(name: item.name)
    }

    @objc private func testSelected() {
        guard let row = currentRow(), case .credential(let item) = row.value else { return }
        viewModel.testCredential(name: item.name)
    }

    @objc private func copyCommand() {
        guard let row = currentRow(), !row.command.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.command, forType: .string)
        messageLabel.stringValue = "已复制命令"
    }

    @objc private func revealInFinder() {
        guard let row = currentRow(), let path = row.origin else {
            messageLabel.stringValue = "没有记录原始路径"
            return
        }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            messageLabel.stringValue = "原路径已不存在"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func prevPage() {
        page = max(0, page - 1)
        sidebar.reloadData()
        updatePagerAndFilters()
    }

    @objc private func nextPage() {
        page = min(pageCount() - 1, page + 1)
        sidebar.reloadData()
        updatePagerAndFilters()
    }

    @objc private func selectKindFilter(_ sender: NSButton) {
        viewModel.kindFilter = sender.title == "全部" ? "" : sender.title
        page = 0
        syncUI(selectName: nil)
    }

    @objc private func windowDidResize() {
        fitPageSize()
        updatePagerAndFilters()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSSearchField) === searchField else { return }
        viewModel.searchQuery = searchField.stringValue
        page = 0
        syncUI(selectName: nil)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        let start = page * pageSize
        return max(0, min(pageSize, shown.count - start))
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { sidebar.rowHeight }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let index = shownIndex(for: row)
        guard shown.indices.contains(index) else { return nil }
        let item = shown[index]
        let id = tableColumn?.identifier.rawValue ?? "name"
        let value: String
        switch id {
        case "kind": value = item.kind
        case "desc": value = item.detailText
        default: value = item.displayTitle
        }

        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: value)
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingTail
        text.font = (id == "name" || id == "desc")
            ? .systemFont(ofSize: id == "desc" ? 11 : 13)
            : .monospacedSystemFont(ofSize: 11, weight: .regular)
        cell.addSubview(text)
        cell.textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        captureCurrentCandidateDraft()
        refreshInspector()
    }

    // MARK: - UI Helpers

    private func configurePlainEditable(_ field: NSTextField) {
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.lineBreakMode = .byTruncatingTail
        field.isEditable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func configureWrapReadOnly(_ field: FittingTextView) {
        field.isEditable = false
        field.isSelectable = true
        field.isRichText = false
        field.drawsBackground = false
        field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        field.textContainerInset = NSSize(width: 0, height: 1)
        field.textContainer?.widthTracksTextView = false
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func makeFieldRow(_ title: String, _ control: NSView, trailing: NSView? = nil, height: CGFloat? = 36) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.widthAnchor.constraint(equalToConstant: 40).isActive = true
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)

        var views: [NSView] = [label, control]
        if let trailing {
            trailing.setContentHuggingPriority(.required, for: .horizontal)
            trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
            views.append(trailing)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        if let height {
            row.alignment = .centerY
            row.heightAnchor.constraint(equalToConstant: height).isActive = true
        } else {
            row.alignment = .top
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        }
        return row
    }

    private func makeCardGroup(_ rows: [NSView]) -> NSView {
        let box = DynamicCardView(fillColor: .textBackgroundColor)
        box.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -4),
        ])

        for (i, row) in rows.enumerated() {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if i < rows.count - 1 {
                let line = NSBox()
                line.boxType = .separator
                line.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(line)
                line.heightAnchor.constraint(equalToConstant: 1).isActive = true
                line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
        return box
    }

    private func primaryButton(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.bezelColor = NSColor(red: 0.91, green: 0.54, blue: 0.16, alpha: 1)
        b.contentTintColor = .white
        return b
    }

    private func linkButton(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .inline
        b.isBordered = false
        b.contentTintColor = .linkColor
        b.font = .systemFont(ofSize: 12)
        return b
    }

    private func textDangerButton(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .inline
        b.isBordered = false
        b.contentTintColor = .systemRed
        b.font = .systemFont(ofSize: 12, weight: .medium)
        return b
    }
}
