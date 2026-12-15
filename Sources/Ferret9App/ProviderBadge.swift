import Ferret9Core
import SwiftUI

struct ProviderStyle {
    let label: String
    let short: String
    let color: Color

    static func forKind(_ kind: String) -> ProviderStyle {
        switch kind.lowercased() {
        case "kubeconfig":  return ProviderStyle(label: "Kubernetes", short: "K8S", color: .blue)
        case "aliyun":      return ProviderStyle(label: "Aliyun", short: "ALI", color: .orange)
        case "aws":         return ProviderStyle(label: "AWS", short: "AWS", color: .yellow)
        case "cloudflare":  return ProviderStyle(label: "Cloudflare", short: "CF", color: Color(red: 0.96, green: 0.56, blue: 0.12))
        case "tcloud":      return ProviderStyle(label: "TCloud", short: "TC", color: .cyan)
        case "github":      return ProviderStyle(label: "GitHub", short: "GH", color: .purple)
        case "private-key": return ProviderStyle(label: "SSH Key", short: "SSH", color: .green)
        case "feishu":      return ProviderStyle(label: "Feishu", short: "FS", color: .teal)
        case "ossutil":     return ProviderStyle(label: "OSS", short: "OSS", color: .indigo)
        case "redis":       return ProviderStyle(label: "Redis", short: "RDS", color: .red)
        case "postgres":    return ProviderStyle(label: "PostgreSQL", short: "PG", color: .blue)
        case "mysql":       return ProviderStyle(label: "MySQL", short: "SQL", color: .teal)
        case "mongodb":     return ProviderStyle(label: "MongoDB", short: "MGO", color: .green)
        case "gitlab":      return ProviderStyle(label: "GitLab", short: "GL", color: .orange)
        case "docker-registry": return ProviderStyle(label: "Docker", short: "DKR", color: .blue)
        default:
            if let entry = CredentialCatalog.entry(for: kind) {
                let col: Color
                switch entry.category {
                case .cloud: col = .orange
                case .devtools: col = .purple
                case .database: col = .blue
                case .ai: col = .pink
                case .observability: col = .teal
                case .saas: col = .indigo
                }
                return ProviderStyle(label: entry.title, short: entry.shortBadge, color: col)
            }
            return ProviderStyle(label: kind, short: String(kind.prefix(3)).uppercased(), color: .secondary)
        }
    }
}

struct KindPillView: View {
    let kind: String
    var compact: Bool = false

    private var style: ProviderStyle { ProviderStyle.forKind(kind) }

    var body: some View {
        if compact {
            Text(style.short)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(style.color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(style.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(style.color)
                    .frame(width: 6, height: 6)
                Text(style.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(style.color)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(style.color.opacity(0.13), in: Capsule())
        }
    }
}

struct ApprovalPillView: View {
    let policy: ApprovalPolicy
    var isEnglish: Bool = false

    var body: some View {
        switch policy {
        case .never:
            Text(L("自动放行", "Auto", en: isEnglish))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .writes:
            Text(L("写操作审批", "Writes", en: isEnglish))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.14), in: Capsule())
        case .always:
            Text(L("每次审批", "Always", en: isEnglish))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.red.opacity(0.14), in: Capsule())
        }
    }
}
