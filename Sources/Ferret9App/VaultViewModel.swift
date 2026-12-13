import Ferret9Core
import Foundation

/// MainActor state manager performing all socket RPCs and Grant prompts asynchronously
/// off the main thread so the UI never freezes.
@MainActor
final class VaultViewModel {
    struct ImportSession {
        var label: String
        var originPath: String?
        var payload: Data
        var defaultDetail: String
        var defaultKind: String
    }

    struct CandidateDraft {
        var name: String
        var kind: String
        var detail: String
    }

    var credentials: [CredentialSummary] = []
    var candidates: [ImportCandidate] = []
    var candidateDrafts: [String: CandidateDraft] = [:]
    var activeImport: ImportSession?
    var kindFilter: String = ""
    var searchQuery: String = ""
    var statusMessage: String = ""
    var isBusy: Bool = false

    /// Called when data changes and the full list + inspector should be refreshed.
    var onChange: ((String?) -> Void)?
    /// Called when only busy state or status message changes (preserves unsaved edits in inspector).
    var onBusyChange: (() -> Void)?

    var displayedRows: [ShownRow] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = credentials.filter { item in
            let kindOK = kindFilter.isEmpty || item.kind == kindFilter
            let queryOK = query.isEmpty
                || item.name.lowercased().contains(query)
                || item.kind.lowercased().contains(query)
                || item.detail.lowercased().contains(query)
            return kindOK && queryOK
        }
        let pending = candidates.map { item -> ShownRow in
            var adjusted = item
            if let sess = activeImport {
                if !sess.defaultKind.isEmpty { adjusted.kind = sess.defaultKind }
                if !sess.defaultDetail.isEmpty { adjusted.detail = sess.defaultDetail }
            }
            if let draft = candidateDrafts[item.name] {
                if !draft.name.isEmpty { adjusted.name = draft.name }
                if !draft.kind.isEmpty { adjusted.kind = draft.kind }
                adjusted.detail = draft.detail
            }
            var row = ShownRow.fromCandidate(adjusted, originPath: activeImport?.originPath)
            // Keep original candidate identity inside `row.value` while displaying edited draft values.
            row.value = .candidate(item)
            return row
        }
        return pending + ShownRow.grouped(pool)
    }

    var availableKinds: [String] {
        Array(Set(credentials.map(\.kind))).sorted()
    }

    func reload(keepSelection: String? = nil) {
        runTask(keepSelection: keepSelection) {
            let res = try await Client.callAsync(.list)
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
                self.candidates = []
                self.candidateDrafts = [:]
                self.activeImport = nil
            }
            return keepSelection
        }
    }

    func inspectData(_ data: Data, label: String, originPath: String?, defaultDetail: String = "", defaultKind: String = "") {
        activeImport = ImportSession(
            label: label,
            originPath: originPath,
            payload: data,
            defaultDetail: defaultDetail,
            defaultKind: defaultKind
        )
        candidateDrafts = [:]
        runTask(keepSelection: nil) {
            let res = try await Client.callAsync(.inspectText(label: label, contentBase64: data.base64EncodedString()))
            self.statusMessage = res.message
            if res.ok {
                self.candidates = res.candidates
                return res.candidates.first?.name
            }
            return nil
        }
    }

    func importCandidates(_ targets: [ImportCandidate], overrides: (name: String?, kind: String?, detail: String?)? = nil) {
        guard let session = activeImport, !targets.isEmpty else {
            statusMessage = "没有待入库的条目"
            onBusyChange?()
            return
        }
        let draftsSnapshot = candidateDrafts
        runTask(keepSelection: nil) {
            let token = try await self.issueGrantAsync(uses: targets.count)
            var added = 0
            var failed: [String] = []
            var lastAddedName: String?

            for item in targets {
                let draft = draftsSnapshot[item.name]
                let chosenName = (overrides?.name?.isEmpty == false ? overrides?.name : nil)
                    ?? (draft?.name.isEmpty == false ? draft?.name : nil)
                let effectiveName = (chosenName == item.name) ? nil : chosenName

                let effectiveKind = (overrides?.kind?.isEmpty == false ? overrides?.kind : nil)
                    ?? (draft?.kind.isEmpty == false ? draft?.kind : nil)
                    ?? (session.defaultKind.isEmpty ? nil : session.defaultKind)

                let effectiveDetail = (overrides?.detail?.isEmpty == false ? overrides?.detail : nil)
                    ?? (draft?.detail.isEmpty == false ? draft?.detail : nil)
                    ?? (session.defaultDetail.isEmpty ? nil : session.defaultDetail)

                let req = Request.addInline(
                    name: item.name,
                    label: session.label,
                    contentBase64: session.payload.base64EncodedString(),
                    origin: session.originPath,
                    overrideName: effectiveName,
                    overrideKind: effectiveKind,
                    overrideDetail: effectiveDetail,
                    authorization: token
                )
                let res = try await Client.callAsync(req)
                if res.ok {
                    added += 1
                    lastAddedName = effectiveName ?? item.name
                    self.credentials = res.credentials
                    // Only remove the imported candidate — keep remaining candidates intact!
                    self.candidates.removeAll { $0.name == item.name }
                    self.candidateDrafts.removeValue(forKey: item.name)
                } else if res.message.hasPrefix("已存在") {
                    self.candidates.removeAll { $0.name == item.name }
                    self.candidateDrafts.removeValue(forKey: item.name)
                    failed.append("\(item.name)（已存在）")
                } else {
                    failed.append("\(item.name)（\(res.message)）")
                }
            }

            if self.candidates.isEmpty {
                self.activeImport = nil
                self.candidateDrafts = [:]
            }
            if failed.isEmpty {
                self.statusMessage = "已入库 \(added) 条"
            } else {
                self.statusMessage = "入库 \(added) 条，失败 \(failed.count) 条：\(failed.joined(separator: "、"))"
            }
            return self.candidates.first?.name ?? lastAddedName
        }
    }

    func updateCredential(name: String, newName: String, kind: String, detail: String) {
        runTask(keepSelection: newName) {
            let token = try await self.issueGrantAsync(uses: 1)
            let req = Request.update(
                name: name,
                detail: detail.isEmpty ? nil : detail,
                clearDetail: detail.isEmpty,
                kind: kind.isEmpty ? nil : kind,
                rename: newName == name ? nil : newName,
                authorization: token
            )
            let res = try await Client.callAsync(req)
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
                if !self.kindFilter.isEmpty && !kind.isEmpty && kind != self.kindFilter {
                    self.kindFilter = ""
                }
            }
            return res.ok ? newName : name
        }
    }

    func replaceCredential(name: String, fileURL: URL, data: Data) {
        runTask(keepSelection: name) {
            let token = try await self.issueGrantAsync(uses: 1)
            let req = Request.updateInline(
                name: name,
                candidateName: nil,
                label: fileURL.lastPathComponent,
                contentBase64: data.base64EncodedString(),
                origin: fileURL.path,
                authorization: token
            )
            let res = try await Client.callAsync(req)
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
            }
            return name
        }
    }

    func deleteCredential(name: String) {
        runTask(keepSelection: nil) {
            let token = try await self.issueGrantAsync(uses: 1)
            let res = try await Client.callAsync(.delete(name: name, authorization: token))
            self.statusMessage = res.message
            if res.ok {
                self.credentials = res.credentials
            }
            return nil
        }
    }

    func testCredential(name: String) {
        runTask(keepSelection: name) {
            self.statusMessage = "正在探测 \(name)…"
            self.onBusyChange?()
            let res = try await Client.callAsync(.test(name: name))
            self.statusMessage = res.message
            return name
        }
    }

    private func issueGrantAsync(uses: Int) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let token = try Grant.issue(uses: uses)
                    continuation.resume(returning: token)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runTask(keepSelection: String?, work: @escaping @MainActor () async throws -> String?) {
        guard !isBusy else { return }
        isBusy = true
        onBusyChange?()
        Task { @MainActor in
            var targetSelection = keepSelection
            var shouldReloadUI = false
            do {
                targetSelection = try await work()
                shouldReloadUI = true
            } catch {
                self.statusMessage = (error as? Ferret9Error)?.errorDescription ?? error.localizedDescription
                shouldReloadUI = false
            }
            // Clear isBusy BEFORE notifying UI so buttons re-enable and spinner stops!
            self.isBusy = false
            if shouldReloadUI {
                self.onChange?(targetSelection)
            } else {
                self.onBusyChange?()
            }
        }
    }
}
