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
        if let existing = loadFromKeychain() {
            return SymmetricKey(data: existing)
        }
        if let fallbackKeyFile, let data = try? Data(contentsOf: fallbackKeyFile), data.count == 32 {
            return SymmetricKey(data: data)
        }

        // Guard: if a vault file already exists alongside fallbackKeyFile, never silently mint a mismatched key!
        if let fallbackKeyFile {
            let vaultURL = fallbackKeyFile.deletingLastPathComponent().appendingPathComponent("vault.f9v")
            if FileManager.default.fileExists(atPath: vaultURL.path) {
                throw Ferret9Error.crypto("已有加密库存在，但无法从钥匙串读取主密钥（请检查钥匙串访问授权）")
            }
        }

        let newKeyData = SecureFile.randomBytes(count: 32)
        if saveToKeychain(newKeyData) {
            return SymmetricKey(data: newKeyData)
        }
        if let fallbackKeyFile {
            try SecureFile.writePrivateAtomic(newKeyData, to: fallbackKeyFile)
            return SymmetricKey(data: newKeyData)
        }
        throw Ferret9Error.crypto("无法在 macOS 钥匙串中保存主密钥")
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
