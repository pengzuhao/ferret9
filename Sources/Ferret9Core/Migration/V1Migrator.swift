import Foundation

public struct MigrationReport: Codable, Equatable, Sendable {
    public var sourceDirectory: String
    public var totalFound: Int
    public var imported: Int
    public var skippedExisting: Int
    public var failed: [String]
    public var verifiedFingerprints: Int

    public init(
        sourceDirectory: String,
        totalFound: Int,
        imported: Int,
        skippedExisting: Int,
        failed: [String],
        verifiedFingerprints: Int
    ) {
        self.sourceDirectory = sourceDirectory
        self.totalFound = totalFound
        self.imported = imported
        self.skippedExisting = skippedExisting
        self.failed = failed
        self.verifiedFingerprints = verifiedFingerprints
    }
}

/// Lossless, read-only migrator from Ferret9 v0.x/v1 plain JSON directory (`/var/db/ferret9/*.json`)
/// into Ferret9 v2 AES-256-GCM encrypted vault (`vault.f9v`). Never modifies or deletes v1 files.
public enum V1Migrator {
    private struct LegacyRecord: Decodable {
        var name: String
        var kind: String
        var detail: String
        var fingerprint: String
        var added: String
        var source: String?
        var payload: Data
        var secrets: [String]
    }

    public static func migrate(
        from sourceDir: URL,
        into vault: EncryptedVault,
        overwrite: Bool = false,
        dryRun: Bool = false
    ) throws -> MigrationReport {
        guard FileManager.default.fileExists(atPath: sourceDir.path) else {
            throw Ferret9Error.notFound("v1 数据目录 \(sourceDir.path)")
        }

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: sourceDir,
                includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            throw Ferret9Error.refused("无法读取 \(sourceDir.path)（如为 _ferret9 0700 目录，请使用提供的迁移脚本以 sudo 导出后导入）：\(error.localizedDescription)")
        }

        let decoder = JSONDecoder()
        let existingNames = Set((try? vault.list().map(\.name)) ?? [])

        var imported = 0
        var skipped = 0
        var failed: [String] = []
        var expectedFingerprints: [String: String] = [:]

        for file in entries {
            do {
                let data = try Data(contentsOf: file)
                let legacy = try decoder.decode(LegacyRecord.self, from: data)
                let fields = (try? JSONSerialization.jsonObject(with: legacy.payload)) as? [String: String] ?? [:]

                var enrichedSecrets = Set(legacy.secrets.filter { $0.count >= 6 })
                // Upgrade v1 kubeconfig & PEM records that previously had empty `secrets`!
                if legacy.kind == "kubeconfig", let doc = fields["document"] {
                    for line in TextParser.lines(doc) {
                        let t = line.trimmingCharacters(in: .whitespaces)
                        for key in ["token:", "password:", "client-key-data:"] where t.hasPrefix(key) {
                            let val = TextParser.cleanValue(String(t.dropFirst(key.count)))
                            if val.count >= 8 { enrichedSecrets.insert(val) }
                        }
                    }
                } else if legacy.kind == "private-key", let doc = fields["document"] {
                    for line in TextParser.lines(doc) {
                        let t = line.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty && !t.hasPrefix("-----") && t.count >= 16 {
                            enrichedSecrets.insert(t)
                            if enrichedSecrets.count >= 6 { break }
                        }
                    }
                }

                let stored = StoredCredential(
                    name: legacy.name,
                    kind: legacy.kind,
                    detail: legacy.detail,
                    fingerprint: legacy.fingerprint,
                    added: legacy.added,
                    source: legacy.source,
                    approval: .never,
                    tags: [],
                    fields: fields,
                    secrets: Array(enrichedSecrets)
                )

                if existingNames.contains(stored.name) && !overwrite {
                    skipped += 1
                    expectedFingerprints[stored.name] = stored.fingerprint
                    continue
                }

                if !dryRun {
                    if overwrite {
                        try vault.upsert(stored)
                    } else {
                        try vault.add(stored)
                    }
                }
                imported += 1
                expectedFingerprints[stored.name] = stored.fingerprint
            } catch {
                failed.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }

        // Verify fingerprint parity after migration!
        var verified = 0
        if !dryRun {
            let summaries = (try? vault.list()) ?? []
            let map = Dictionary(uniqueKeysWithValues: summaries.map { ($0.name, $0.fingerprint) })
            for (name, fp) in expectedFingerprints where map[name] == fp {
                verified += 1
            }
        }

        return MigrationReport(
            sourceDirectory: sourceDir.path,
            totalFound: entries.count,
            imported: imported,
            skippedExisting: skipped,
            failed: failed,
            verifiedFingerprints: verified
        )
    }
}
