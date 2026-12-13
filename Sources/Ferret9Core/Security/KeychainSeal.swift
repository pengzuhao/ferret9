import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Abstraction for retrieving or creating the 256-bit AES-GCM vault master key.
public protocol MasterKeyProvider: Sendable {
    func loadOrCreateKey() throws -> SymmetricKey
}

/// Stores the 256-bit master key in macOS Keychain (with automatic fallback to an isolated
/// 0600 keyfile inside the vault directory for headless/system-daemon/sandboxed runs).
public struct KeychainMasterKeyProvider: MasterKeyProvider {
    public let service: String
    public let account: String
    public let fallbackKeyFile: URL?

    public init(
        service: String = "com.ferret9.vault.master-key",
        account: String = "default",
        fallbackKeyFile: URL? = nil
    ) {
        self.service = service
        self.account = account
        self.fallbackKeyFile = fallbackKeyFile
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        // 1. Prefer isolated 0600 keyfile if already provisioned (immune to ad-hoc CDHash changes across local rebuilds).
        if let fallbackKeyFile, let data = try? Data(contentsOf: fallbackKeyFile), data.count == 32 {
            return SymmetricKey(data: data)
        }

        // 2. Try macOS Keychain (works seamlessly for Team-ID-signed builds and same-CDHash binaries).
        if let existing = loadFromKeychain() {
            // For unsigned/ad-hoc local builds, mirror into 0600 fallbackKeyFile so future rebuilds won't lose access.
            if !Self.hasStableTeamSignature(), let fallbackKeyFile {
                try? SecureFile.writePrivateAtomic(existing, to: fallbackKeyFile)
            }
            return SymmetricKey(data: existing)
        }

        // 3. Guard: if an encrypted vault already exists on disk, NEVER silently mint a mismatched key!
        if let fallbackKeyFile {
            let vaultURL = fallbackKeyFile.deletingLastPathComponent().appendingPathComponent("vault.f9v")
            if FileManager.default.fileExists(atPath: vaultURL.path) {
                throw Ferret9Error.crypto("已有加密库存在，但无法读取主密钥（重编译未签名二进制会导致 macOS 钥匙串拒绝后台访问；请按恢复指南导出主密钥或从 /var/db/ferret9 重新迁移）")
            }
        }

        let newKeyData = SecureFile.randomBytes(count: 32)
        // Only store exclusively in Keychain when binary has a stable Apple Developer Team ID;
        // otherwise store in 0600 fallbackKeyFile so local/Homebrew upgrades survive CDHash changes.
        if Self.hasStableTeamSignature(), saveToKeychain(newKeyData) {
            return SymmetricKey(data: newKeyData)
        }
        if let fallbackKeyFile {
            try SecureFile.writePrivateAtomic(newKeyData, to: fallbackKeyFile)
            return SymmetricKey(data: newKeyData)
        }
        if saveToKeychain(newKeyData) {
            return SymmetricKey(data: newKeyData)
        }
        throw Ferret9Error.crypto("无法保存加密库主密钥")
    }

    public static func hasStableTeamSignature() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty else { return false }
        return true
    }

    private func loadFromKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return data
    }

    private func saveToKeychain(_ keyData: Data) -> Bool {
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: keyData,
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }
}

/// Static key provider for deterministic unit testing.
public struct InMemoryKeyProvider: MasterKeyProvider {
    private let keyData: Data

    public init(keyData: Data = SecureFile.randomBytes(count: 32)) {
        self.keyData = keyData
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        SymmetricKey(data: keyData)
    }
}

/// Native macOS Touch ID / Device Owner authentication helper (zero `osascript` dialogs!).
public enum BiometricAuth {
    public static func authenticate(reason: String) async throws {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            throw Ferret9Error.refused(authError?.localizedDescription ?? "当前环境不支持本机身份验证")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: Ferret9Error.refused(error?.localizedDescription ?? "身份验证已取消"))
                }
            }
        }
    }
}
