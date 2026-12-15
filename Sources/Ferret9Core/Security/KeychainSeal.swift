import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Abstraction for retrieving or creating the 256-bit AES-GCM vault master key.
public protocol MasterKeyProvider: Sendable {
    func loadOrCreateKey() throws -> SymmetricKey
    var sealBackendName: String { get }
}

public extension MasterKeyProvider {
    var sealBackendName: String { "custom" }
}

/// Hardware-backed key sealing using Apple Silicon Secure Enclave (`ECIES` P-256 + AES-GCM).
/// Falls back cleanly (`nil`) when running on Macs without Secure Enclave, unsigned local binaries, or CI VMs.
public enum SecureEnclaveSeal {
    private static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM

    public static func seal(_ plaintextKey: Data, tag: String) -> Data? {
        guard let privateKey = loadOrCreatePrivateKey(tag: tag),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              SecKeyIsAlgorithmSupported(publicKey, .encrypt, algorithm) else {
            return nil
        }
        var err: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(publicKey, algorithm, plaintextKey as CFData, &err) as Data? else {
            return nil
        }
        return cipher
    }

    public static func unseal(_ ciphertext: Data, tag: String) -> Data? {
        guard let privateKey = findPrivateKey(tag: tag),
              SecKeyIsAlgorithmSupported(privateKey, .decrypt, algorithm) else {
            return nil
        }
        var err: Unmanaged<CFError>?
        guard let plain = SecKeyCreateDecryptedData(privateKey, algorithm, ciphertext as CFData, &err) as Data? else {
            return nil
        }
        return plain
    }

    private static func findPrivateKey(tag: String) -> SecKey? {
        let tagData = Data(tag.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag as String: tagData,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecReturnRef as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private static func loadOrCreatePrivateKey(tag: String) -> SecKey? {
        if let existing = findPrivateKey(tag: tag) {
            return existing
        }
        var accessErr: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            [.privateKeyUsage],
            &accessErr
        ) else {
            return nil
        }
        let tagData = Data(tag.utf8)
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tagData,
                kSecAttrAccessControl as String: access,
            ],
        ]
        var keyErr: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attrs as CFDictionary, &keyErr)
    }
}

/// 3-tier master key provider protecting the 256-bit AES-GCM vault master key:
/// 1. Apple Silicon Secure Enclave wrapped blob (`.master.key.se`), hardware-bound.
/// 2. macOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) for Team-ID-signed builds.
/// 3. Isolated `0600` keyfile fallback inside `~/.ferret9/` for zero-sudo local/unsigned builds.
public struct KeychainMasterKeyProvider: MasterKeyProvider {
    public let service: String
    public let account: String
    public let fallbackKeyFile: URL?
    public let secureEnclaveBlobFile: URL?

    public init(
        service: String = "com.ferret9.vault.master-key",
        account: String = "default",
        fallbackKeyFile: URL? = nil,
        secureEnclaveBlobFile: URL? = nil
    ) {
        self.service = service
        self.account = account
        self.fallbackKeyFile = fallbackKeyFile
        if let secureEnclaveBlobFile {
            self.secureEnclaveBlobFile = secureEnclaveBlobFile
        } else if let fallbackKeyFile {
            self.secureEnclaveBlobFile = fallbackKeyFile
                .deletingLastPathComponent()
                .appendingPathComponent(fallbackKeyFile.lastPathComponent + ".se")
        } else {
            self.secureEnclaveBlobFile = nil
        }
    }

    private var secureEnclaveTag: String {
        "com.ferret9.se.vault-wrap.\(account)"
    }

    public var sealBackendName: String {
        if let seFile = secureEnclaveBlobFile, FileManager.default.fileExists(atPath: seFile.path) {
            return "secure-enclave"
        }
        if let fallbackKeyFile, FileManager.default.fileExists(atPath: fallbackKeyFile.path) {
            return "keyfile-0600"
        }
        if Self.hasStableTeamSignature() {
            return "keychain"
        }
        return "keyfile-0600"
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        // 1. Hardware-wrapped Secure Enclave blob (if provisioned).
        if let seFile = secureEnclaveBlobFile,
           let cipher = try? Data(contentsOf: seFile), !cipher.isEmpty,
           var raw = SecureEnclaveSeal.unseal(cipher, tag: secureEnclaveTag), raw.count == 32 {
            defer { SecureMemory.zeroize(&raw) }
            return SymmetricKey(data: raw)
        }

        // 2. Isolated 0600 keyfile (survives ad-hoc CDHash changes across local rebuilds).
        if let fallbackKeyFile,
           var data = try? Data(contentsOf: fallbackKeyFile), data.count == 32 {
            defer { SecureMemory.zeroize(&data) }
            return SymmetricKey(data: data)
        }

        // 3. macOS Keychain (works seamlessly for Team-ID-signed builds and same-CDHash binaries).
        if var existing = loadFromKeychain() {
            defer { SecureMemory.zeroize(&existing) }
            if !Self.hasStableTeamSignature(), let fallbackKeyFile {
                try? SecureFile.writePrivateAtomic(existing, to: fallbackKeyFile)
            }
            return SymmetricKey(data: existing)
        }

        // 4. Guard: if an encrypted vault already exists on disk, NEVER silently mint a mismatched key!
        if let fallbackKeyFile {
            let vaultURL = fallbackKeyFile.deletingLastPathComponent().appendingPathComponent("vault.f9v")
            if FileManager.default.fileExists(atPath: vaultURL.path) {
                throw Ferret9Error.crypto("已有加密库存在，但无法读取主密钥（重编译未签名二进制会导致 macOS 钥匙串拒绝后台访问；请按恢复指南导出主密钥或从 /var/db/ferret9 重新迁移）")
            }
        }

        // 5. Mint a fresh 256-bit key and seal using the strongest available tier.
        var newKeyData = SecureFile.randomBytes(count: 32)
        defer { SecureMemory.zeroize(&newKeyData) }

        let preferHardware = Self.hasStableTeamSignature() || ProcessInfo.processInfo.environment["FERRET9_SECURE_ENCLAVE"] == "1"
        if preferHardware,
           let seFile = secureEnclaveBlobFile,
           let sealedBlob = SecureEnclaveSeal.seal(newKeyData, tag: secureEnclaveTag) {
            try SecureFile.writePrivateAtomic(sealedBlob, to: seFile)
            return SymmetricKey(data: newKeyData)
        }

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
    public var sealBackendName: String { "in-memory" }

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
