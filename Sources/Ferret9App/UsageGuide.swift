import Ferret9Core
import Foundation

struct Usage {
    var command: String
    var open: String

    static func cliName(kind: String) -> String {
        switch kind {
        case "kubeconfig": return "kubectl"
        case "aliyun": return "aliyun"
        case "ossutil": return "ossutil"
        case "aws": return "aws"
        case "private-key": return "ssh"
        case "github": return "gh"
        case "tcloud": return "tccli"
        case "redis": return "redis-cli"
        case "cloudflare", "feishu": return "curl"
        default: return kind
        }
    }

    static func lookup(name: String, kind: String, path: String?) -> Usage {
        let shown = path.map { NSString(string: $0).abbreviatingWithTildeInPath } ?? ""
        switch kind {
        case "kubeconfig":
            return Usage(
                command: "ferret9 run \(name) -- kubectl get ns",
                open: "通过 ferret9 run 代发 kubectl，写操作请加 --reviewed。"
            )
        case "aliyun":
            return Usage(
                command: "ferret9 run \(name) -- aliyun ecs DescribeRegions",
                open: "通过 ferret9 run 代发 aliyun CLI，密钥不进参数。"
            )
        case "aws":
            return Usage(
                command: "ferret9 run \(name) -- aws sts get-caller-identity",
                open: "通过 ferret9 run 代发 aws CLI，走临时凭据文件。"
            )
        case "cloudflare":
            return Usage(
                command: "ferret9 run \(name) -- curl -sS https://api.cloudflare.com/client/v4/user/tokens/verify",
                open: "通过 ferret9 run 代发 curl，仅允许发往 *.cloudflare.com。"
            )
        case "feishu":
            return Usage(
                command: "ferret9 run \(name) -- curl -sS https://open.feishu.cn/open-apis/bot/v3/info",
                open: "通过 ferret9 run 自动换票后代发 curl，仅允许发往飞书官方域名。"
            )
        case "private-key":
            return Usage(
                command: "ferret9 run \(name) -- ssh -o BatchMode=yes user@host",
                open: "通过 ferret9 run 以 -i 临时文件方式代发 ssh / ssh-keygen。"
            )
        case "github":
            return Usage(
                command: "ferret9 run \(name) -- gh auth status",
                open: "通过 ferret9 run 注入 GH_TOKEN 代发 gh。"
            )
        case "tcloud":
            return Usage(
                command: "ferret9 run \(name) -- tccli tke DescribeClusters --region ap-guangzhou",
                open: "通过 ferret9 run 注入环境变量代发 tccli。"
            )
        case "ossutil":
            return Usage(
                command: "（ossutil 暂不支持代发）",
                open: shown.isEmpty ? "仅纳管记录，未启用代发。" : "原文件：\(shown)"
            )
        case "redis":
            return Usage(
                command: "（redis 暂不支持代发）",
                open: shown.isEmpty ? "仅纳管记录，未启用代发。" : "原文件：\(shown)"
            )
        default:
            return Usage(
                command: "ferret9 test \(name)",
                open: shown.isEmpty ? "无对应代发命令。" : "原文件：\(shown)"
            )
        }
    }

    static func staleMessage(for path: String?) -> String {
        guard let path, !path.isEmpty else { return "" }
        return FileManager.default.fileExists(atPath: path) ? "" : "原文件已不在该路径（库内副本仍可用）"
    }
}

struct ShownRow: Equatable {
    enum Value: Equatable {
        case credential(CredentialSummary)
        case candidate(ImportCandidate)
    }

    var value: Value
    var name: String
    var displayTitle: String
    var kind: String
    var pathText: String
    var command: String
    var openText: String
    var stale: String
    var origin: String?
    var detailText: String
    var rawDetail: String

    static func fromCandidate(_ item: ImportCandidate, originPath: String?) -> ShownRow {
        let usage = Usage.lookup(name: item.name, kind: item.kind, path: originPath)
        let displayPath = originPath.map { NSString(string: $0).abbreviatingWithTildeInPath } ?? "粘贴内容，没有原文件"
        return ShownRow(
            value: .candidate(item),
            name: item.name,
            displayTitle: "待入库 · \(item.name)",
            kind: item.kind,
            pathText: displayPath,
            command: usage.command,
            openText: usage.open,
            stale: "",
            origin: originPath,
            detailText: item.detail.isEmpty ? "（导入预览，尚未入库）" : item.detail,
            rawDetail: item.detail
        )
    }

    static func grouped(_ items: [CredentialSummary]) -> [ShownRow] {
        let kinds = Array(Set(items.map(\.kind))).sorted()
        var rows: [ShownRow] = []
        for kind in kinds {
            let group = items.filter { $0.kind == kind }.sorted { $0.name < $1.name }
            for item in group {
                let path = item.source ?? OriginLookup.locate(name: item.name, kind: item.kind)
                let usage = Usage.lookup(name: item.name, kind: item.kind, path: path)
                let display = path.map { NSString(string: $0).abbreviatingWithTildeInPath } ?? "未记录原始路径"
                rows.append(ShownRow(
                    value: .credential(item),
                    name: item.name,
                    displayTitle: item.name,
                    kind: item.kind,
                    pathText: display,
                    command: usage.command,
                    openText: usage.open,
                    stale: Usage.staleMessage(for: path),
                    origin: path,
                    detailText: item.detail.isEmpty ? "（无说明）" : item.detail,
                    rawDetail: item.detail
                ))
            }
        }
        return rows
    }
}
