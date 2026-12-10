import Foundation

public struct Broker: Sendable {
    public let store: Store
    public let authorize: @Sendable (String?, PeerIdentity?) -> Bool
    public let auditEvent: @Sendable (AuditLog.ServiceEvent) -> Void

    public init(
        store: Store,
        authorize: @escaping @Sendable (String?, PeerIdentity?) -> Bool = { _, _ in false },
        auditEvent: @escaping @Sendable (AuditLog.ServiceEvent) -> Void = { _ in }
    ) {
        self.store = store
        self.authorize = authorize
        self.auditEvent = auditEvent
    }

    public func handle(_ request: Request, peer: PeerIdentity? = nil) -> Response {
        do {
            switch request {
            case .ping:
                return Response(ok: true, message: "ok", version: Ferret9Paths.version)

            case .list:
                let items = try store.list()
                let msg = items.isEmpty ? "没有已纳管凭据" : "已纳管 \(items.count) 条"
                return Response(ok: true, message: msg, credentials: items)

            case .inspectText(let label, let b64):
                guard let data = Data(base64Encoded: b64) else {
                    throw Ferret9Error.invalid("Base64 无效")
                }
                return inspectData(data, source: label)

            case .addInline(let name, let label, let b64, let origin, let overrideName, let overrideKind, let overrideDetail, let auth):
                try requireAuth(auth, peer: peer, action: "add", credential: overrideName ?? name)
                guard let data = Data(base64Encoded: b64) else {
                    throw Ferret9Error.invalid("Base64 无效")
                }
                var item = try Importer.select(data, source: label, name: name)
                if let overrideName, !overrideName.isEmpty {
                    guard Store.accepts(overrideName, max: 80) else {
                        throw Ferret9Error.invalid("名称只能用字母、数字、. _ -，且不能包含 ..")
                    }
                    item.name = overrideName
                }
                if let overrideKind, !overrideKind.isEmpty {
                    guard Store.accepts(overrideKind, max: 40) else {
                        throw Ferret9Error.invalid("类型只能用字母、数字、. _ -")
                    }
                    item.kind = overrideKind
                }
                if let overrideDetail, !overrideDetail.isEmpty {
                    item.detail = overrideDetail
                }
                let recorded = (origin?.isEmpty == false) ? origin : (label.contains("/") ? label : nil)
                try store.add(item, source: recorded)
                recordAudit(action: "add", credential: item.name, peer: peer, allowed: true, reason: "ok")
                return Response(ok: true, message: "已添加 \(item.name)", credentials: try store.list())

            case .update(let name, let detail, let clearDetail, let kind, let rename, let auth):
                try requireAuth(auth, peer: peer, action: "update", credential: name)
                try store.update(
                    name: name,
                    detail: detail,
                    clearDetail: clearDetail ?? false,
                    kind: kind,
                    rename: rename,
                    item: nil
                )
                let shown = (rename?.isEmpty == false) ? rename! : name
                recordAudit(action: "update", credential: shown, peer: peer, allowed: true, reason: "ok")
                return Response(ok: true, message: "已更新 \(shown)", credentials: try store.list())

            case .updateInline(let name, let candidateName, let label, let b64, let origin, let auth):
                try requireAuth(auth, peer: peer, action: "replace", credential: name)
                guard let data = Data(base64Encoded: b64) else {
                    throw Ferret9Error.invalid("Base64 无效")
                }
                let existing = try store.record(name: name)
                let replacement = try selectReplacement(
                    data: data,
                    source: label,
                    targetName: name,
                    candidateName: candidateName,
                    existingKind: existing.kind
                )
                try store.update(
                    name: name,
                    detail: nil,
                    clearDetail: false,
                    kind: nil,
                    rename: nil,
                    item: replacement,
                    source: origin
                )
                recordAudit(action: "replace", credential: name, peer: peer, allowed: true, reason: "ok")
                return Response(ok: true, message: "已更新 \(name)", credentials: try store.list())

            case .delete(let name, let auth):
                try requireAuth(auth, peer: peer, action: "delete", credential: name)
                try store.delete(name: name)
                recordAudit(action: "delete", credential: name, peer: peer, allowed: true, reason: "ok")
                return Response(ok: true, message: "已删除 \(name)", credentials: try store.list())

            case .material(let name):
                let item = try store.record(name: name)
                let material = CredentialMaterial(
                    name: item.name,
                    kind: item.kind,
                    fields: item.fields,
                    secrets: item.secrets
                )
                recordAudit(action: "material", credential: name, peer: peer, allowed: true, reason: "ok")
                return Response(ok: true, message: "", material: material)

            case .test(let name):
                let item = try store.record(name: name)
                let result = Probe.run(item)
                if Fingerprint.containsSecret(result, secrets: try store.secrets()) {
                    return Response(ok: false, message: "输出已拦截")
                }
                return Response(ok: true, message: result)
            }
        } catch let e as Ferret9Error {
            return Response(ok: false, message: e.errorDescription ?? "错误")
        } catch {
            return Response(ok: false, message: error.localizedDescription)
        }
    }

    /// Selects a replacement credential even when the stored credential was previously renamed
    /// or the new file has a different filename.
    private func selectReplacement(
        data: Data,
        source: String,
        targetName: String,
        candidateName: String?,
        existingKind: String
    ) throws -> PreparedCredential {
        let (items, _) = Importer.prepare(data: data, source: source)
        guard !items.isEmpty else {
            throw Ferret9Error.invalid("新内容中未识别出有效凭据")
        }
        if let wanted = candidateName, !wanted.isEmpty {
            if let hit = items.first(where: { $0.name == wanted }) { return hit }
            throw Ferret9Error.notFound(wanted)
        }
        if let exact = items.first(where: { $0.name == targetName }) {
            return exact
        }
        if items.count == 1 {
            return items[0]
        }
        let sameKind = items.filter { $0.kind == existingKind }
        if sameKind.count == 1 {
            return sameKind[0]
        }
        let names = items.map(\.name).joined(separator: "、")
        throw Ferret9Error.invalid("新文件包含多条候选（\(names)），请用 --candidate 指定")
    }

    private func inspectData(_ data: Data, source: String) -> Response {
        let (candidates, diag) = Importer.analyze(data: data, source: source)
        let report = InspectReport(
            encoding: diag.encoding,
            segmentCount: diag.segmentCount,
            attempts: diag.attempts,
            warnings: diag.warnings
        )
        if candidates.isEmpty {
            let hints = diag.attempts.isEmpty ? "" : " 已尝试：\(diag.attempts.joined(separator: "、"))。"
            return Response(ok: true, message: "没有识别出凭据。\(hints)", candidates: [], inspect: report)
        }
        let low = candidates.filter { $0.confidence == .low }.count
        var msg = "识别到 \(candidates.count) 条"
        if low > 0 { msg += "（\(low) 条低置信）" }
        return Response(ok: true, message: msg, candidates: candidates, inspect: report)
    }

    private func requireAuth(_ auth: String?, peer: PeerIdentity?, action: String, credential: String) throws {
        guard authorize(auth, peer) else {
            recordAudit(action: action, credential: credential, peer: peer, allowed: false, reason: "missing-or-invalid-grant")
            throw Ferret9Error.refused("需要管理员授权")
        }
    }

    private func recordAudit(action: String, credential: String, peer: PeerIdentity?, allowed: Bool, reason: String) {
        auditEvent(AuditLog.ServiceEvent(
            action: action,
            credential: credential,
            peerUID: peer.map { UInt32($0.uid) },
            peerPID: peer.map { Int32($0.pid) },
            peerPath: peer?.executablePath,
            allowed: allowed,
            reason: reason
        ))
    }
}
