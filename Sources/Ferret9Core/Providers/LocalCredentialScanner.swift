import Foundation

public struct DiscoveredCredential: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: String
    public let detail: String
    public let fingerprint: String
    public let sourceDisplayPath: String
    public let absolutePath: String
    public let alreadyImported: Bool
    public let recommendedApproval: ApprovalPolicy

    public init(
        id: String,
        name: String,
        kind: String,
        detail: String,
        fingerprint: String,
        sourceDisplayPath: String,
        absolutePath: String,
        alreadyImported: Bool,
        recommendedApproval: ApprovalPolicy
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.detail = detail
        self.fingerprint = fingerprint
        self.sourceDisplayPath = sourceDisplayPath
        self.absolutePath = absolutePath
        self.alreadyImported = alreadyImported
        self.recommendedApproval = recommendedApproval
    }
}

public struct ScanTargetInfo: Identifiable, Sendable {
    public let id: String
    public let displayPath: String
    public let kindHint: String
}

/// Read-only local scanner for standard developer / DevOps credential files under `$HOME`.
/// Never modifies source files, never returns plaintext secrets, and never imports automatically.
public enum LocalCredentialScanner {
    public static let standardTargets: [ScanTargetInfo] = [
        ScanTargetInfo(id: "kube", displayPath: "~/.kube/*", kindHint: "kubeconfig"),
        ScanTargetInfo(id: "aws", displayPath: "~/.aws/credentials", kindHint: "aws"),
        ScanTargetInfo(id: "aliyun", displayPath: "~/.aliyun/config.json*", kindHint: "aliyun"),
        ScanTargetInfo(id: "tccli", displayPath: "~/.tccli/*.credential", kindHint: "tcloud"),
        ScanTargetInfo(id: "gh", displayPath: "~/.config/gh/hosts.yml", kindHint: "github"),
        ScanTargetInfo(id: "glab", displayPath: "~/.config/glab-cli/config.yml", kindHint: "gitlab"),
        ScanTargetInfo(id: "ssh", displayPath: "~/.ssh/* (私钥)", kindHint: "private-key"),
        ScanTargetInfo(id: "oss", displayPath: "~/.ossutilconfig*", kindHint: "ossutil"),
        ScanTargetInfo(id: "docker", displayPath: "~/.docker/config.json", kindHint: "docker-registry"),
        ScanTargetInfo(id: "pgpass", displayPath: "~/.pgpass", kindHint: "postgres"),
        ScanTargetInfo(id: "mycnf", displayPath: "~/.my.cnf", kindHint: "mysql"),
        ScanTargetInfo(id: "npm", displayPath: "~/.npmrc", kindHint: "npm"),
        ScanTargetInfo(id: "pypi", displayPath: "~/.pypirc", kindHint: "pypi"),
        ScanTargetInfo(id: "cargo", displayPath: "~/.cargo/credentials.toml", kindHint: "cargo"),
        ScanTargetInfo(id: "tf", displayPath: "~/.terraform.d/credentials.tfrc.json", kindHint: "terraform"),
        ScanTargetInfo(id: "hf", displayPath: "~/.cache/huggingface/token", kindHint: "huggingface"),
        ScanTargetInfo(id: "sentry", displayPath: "~/.sentryclirc", kindHint: "sentry"),
        ScanTargetInfo(id: "vault", displayPath: "~/.vault-token", kindHint: "vault"),
    ]

    private static let writeProtectedKinds: Set<String> = [
        "kubeconfig", "aws", "aliyun", "tcloud", "ossutil",
        "private-key", "postgres", "mysql", "mongodb", "docker-registry",
    ]

    private static let maxScanFileBytes = 512 * 1024

    public static func scan(
        home: String = NSHomeDirectory(),
        existingFingerprints: Set<String> = [],
        existingNames: Set<String> = [],
        registry: ProviderRegistry = .shared
    ) -> [DiscoveredCredential] {
        let fm = FileManager.default
        let normHome = URL(fileURLWithPath: home).standardizedFileURL.path
        let homePrefix = normHome.hasSuffix("/") ? normHome : normHome + "/"

        var candidateFiles: [URL] = []

        func addFile(_ relPath: String) {
            let url = URL(fileURLWithPath: normHome).appendingPathComponent(relPath)
            if fm.fileExists(atPath: url.path) {
                candidateFiles.append(url)
            }
        }

        func addDirFiles(_ relDir: String, filter: (String) -> Bool = { _ in true }) {
            let dir = URL(fileURLWithPath: normHome).appendingPathComponent(relDir, isDirectory: true)
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for name in names.sorted() where filter(name) {
                candidateFiles.append(dir.appendingPathComponent(name))
            }
        }

        addDirFiles(".kube") { name in
            name != ".DS_Store" && name != "cache" && name != "http-cache" && !name.hasSuffix(".lock")
        }
        addFile(".aws/credentials")
        addDirFiles(".aliyun") { name in name.hasPrefix("config.json") }
        addDirFiles(".tccli") { name in name.hasSuffix(".credential") }
        addFile(".config/gh/hosts.yml")
        addFile(".config/glab-cli/config.yml")
        addDirFiles(".ssh") { name in
            !name.hasSuffix(".pub")
                && name != "config"
                && !name.hasPrefix("known_hosts")
                && !name.hasPrefix("authorized_keys")
                && name != ".DS_Store"
                && !name.hasPrefix("agent.")
        }
        addDirFiles(".") { name in
            name.hasPrefix(".ossutilconfig") && !name.hasSuffix(".bak")
        }
        addFile(".docker/config.json")
        addFile(".pgpass")
        addFile(".my.cnf")
        addFile(".npmrc")
        addFile(".pypirc")
        addFile(".cargo/credentials.toml")
        addFile(".terraform.d/credentials.tfrc.json")
        addFile(".cache/huggingface/token")
        addFile(".sentryclirc")
        addFile(".vault-token")

        var seenFilePaths = Set<String>()
        var seenFingerprints = Set<String>()
        var results: [DiscoveredCredential] = []

        for url in candidateFiles {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            let resolvedPath = resolved.path
            guard resolvedPath.hasPrefix(homePrefix), seenFilePaths.insert(resolvedPath).inserted else { continue }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedPath, isDirectory: &isDir), !isDir.boolValue else { continue }
            if let attrs = try? fm.attributesOfItem(atPath: resolvedPath),
               let size = attrs[.size] as? NSNumber, size.intValue <= 0 || size.intValue > maxScanFileBytes {
                continue
            }
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { continue }

            let displayPath: String
            let stdPath = url.standardizedFileURL.path
            if stdPath.hasPrefix(homePrefix) {
                displayPath = "~/" + String(stdPath.dropFirst(homePrefix.count))
            } else {
                displayPath = stdPath
            }

            let (items, _) = Importer.prepare(data: data, source: url.lastPathComponent, registry: registry)
            for item in items {
                guard seenFingerprints.insert(item.fingerprint).inserted else { continue }
                let imported = existingFingerprints.contains(item.fingerprint) || existingNames.contains(item.name)
                let recommended: ApprovalPolicy = writeProtectedKinds.contains(item.kind) ? .writes : .never
                results.append(DiscoveredCredential(
                    id: "\(url.path)::\(item.name)",
                    name: item.name,
                    kind: item.kind,
                    detail: item.detail,
                    fingerprint: item.fingerprint,
                    sourceDisplayPath: displayPath,
                    absolutePath: url.path,
                    alreadyImported: imported,
                    recommendedApproval: recommended
                ))
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.alreadyImported != rhs.alreadyImported {
                return !lhs.alreadyImported && rhs.alreadyImported
            }
            if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
            return lhs.name < rhs.name
        }
    }
}
