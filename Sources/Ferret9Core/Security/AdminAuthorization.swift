import Foundation
import Security

/// Holds an active macOS Security Services AuthorizationRef + its 32-byte external form.
/// The creator process must keep this grant alive until the target process (`ferret9d`)
/// finishes redeeming `externalFormBase64` via `AuthorizationCreateFromExternalForm`.
public final class AdminAuthGrant: @unchecked Sendable {
    private let lock = NSLock()
    private var authRef: AuthorizationRef?
    public let externalFormBase64: String

    init(authRef: AuthorizationRef, externalFormBase64: String) {
        self.authRef = authRef
        self.externalFormBase64 = externalFormBase64
    }

    public func release(destroyRights: Bool = false) {
        lock.lock()
        let ref = authRef
        authRef = nil
        lock.unlock()
        if let ref {
            AuthorizationFree(ref, destroyRights ? [.destroyRights] : [])
        }
    }

    deinit {
        release(destroyRights: false)
    }
}

/// Asymmetric macOS Administrator authorization helper.
/// Used ONLY when disabling, weakening, unbinding (while active), or overriding Bluetooth auto-lock;
/// enabling/scanning/binding intentionally requires no administrator prompt.
public enum AdminAuthorization {
    public static let adminRightName = "system.privilege.admin"

    /// Interactive GUI / client side: prompts the user for macOS Administrator credentials
    /// (Touch ID / password via SecurityAgent) and returns a pre-authorized external form grant.
    public static func requestAdminGrant(prompt: String) throws -> AdminAuthGrant {
        var authRef: AuthorizationRef?
        let createStatus = AuthorizationCreate(nil, nil, [], &authRef)
        guard createStatus == errAuthorizationSuccess, let auth = authRef else {
            throw Ferret9Error.refused("无法创建 macOS 授权会话（OSStatus=\(createStatus)）")
        }

        var transferSuccess = false
        defer {
            if !transferSuccess {
                AuthorizationFree(auth, [.destroyRights])
            }
        }

        let copyStatus: OSStatus = adminRightName.withCString { rightPtr in
            kAuthorizationEnvironmentPrompt.withCString { envNamePtr in
                let promptData = Data(prompt.utf8)
                return promptData.withUnsafeBytes { promptBytes in
                    var rightItem = AuthorizationItem(
                        name: rightPtr,
                        valueLength: 0,
                        value: nil,
                        flags: 0
                    )
                    var envItem = AuthorizationItem(
                        name: envNamePtr,
                        valueLength: promptData.count,
                        value: UnsafeMutableRawPointer(mutating: promptBytes.baseAddress),
                        flags: 0
                    )
                    return withUnsafeMutablePointer(to: &rightItem) { rightItemsPtr in
                        withUnsafeMutablePointer(to: &envItem) { envItemsPtr in
                            var rights = AuthorizationRights(count: 1, items: rightItemsPtr)
                            var env = AuthorizationEnvironment(count: 1, items: envItemsPtr)
                            let flags: AuthorizationFlags = [.interactionAllowed, .extendRights, .preAuthorize]
                            return AuthorizationCopyRights(auth, &rights, &env, flags, nil)
                        }
                    }
                }
            }
        }

        if copyStatus == errAuthorizationCanceled {
            throw Ferret9Error.refused("已取消 macOS 管理员权限验证")
        }
        guard copyStatus == errAuthorizationSuccess else {
            throw Ferret9Error.refused("macOS 管理员权限验证失败（OSStatus=\(copyStatus)）")
        }

        var extForm = AuthorizationExternalForm()
        let extStatus = AuthorizationMakeExternalForm(auth, &extForm)
        guard extStatus == errAuthorizationSuccess else {
            throw Ferret9Error.refused("无法导出 macOS 管理员授权凭据（OSStatus=\(extStatus)）")
        }

        let extData = withUnsafeBytes(of: &extForm) { Data($0) }
        transferSuccess = true
        return AdminAuthGrant(authRef: auth, externalFormBase64: extData.base64EncodedString())
    }

    /// Daemon / non-interactive verification side: validates an external authorization token
    /// for `"system.privilege.admin"` without ever showing UI, then destroys the right immediately.
    public static func verifyExternalForm(base64: String?) throws {
        guard let base64, !base64.isEmpty,
              let data = Data(base64Encoded: base64),
              data.count == MemoryLayout<AuthorizationExternalForm>.size else {
            throw Ferret9Error.refused("关闭或放宽蓝牙人走自动锁需要 macOS 管理员权限验证")
        }

        var extForm = AuthorizationExternalForm()
        _ = withUnsafeMutableBytes(of: &extForm) { dest in
            data.copyBytes(to: dest)
        }

        var authRef: AuthorizationRef?
        let createStatus = AuthorizationCreateFromExternalForm(&extForm, &authRef)
        guard createStatus == errAuthorizationSuccess, let auth = authRef else {
            throw Ferret9Error.refused("macOS 管理员权限令牌无效或已失效（OSStatus=\(createStatus)）")
        }
        defer {
            AuthorizationFree(auth, [.destroyRights])
        }

        let verifyStatus: OSStatus = adminRightName.withCString { rightPtr in
            var rightItem = AuthorizationItem(
                name: rightPtr,
                valueLength: 0,
                value: nil,
                flags: 0
            )
            return withUnsafeMutablePointer(to: &rightItem) { rightItemsPtr in
                var rights = AuthorizationRights(count: 1, items: rightItemsPtr)
                // Never pass .interactionAllowed in daemon: validation must remain headless.
                return AuthorizationCopyRights(auth, &rights, nil, [.extendRights], nil)
            }
        }

        guard verifyStatus == errAuthorizationSuccess else {
            throw Ferret9Error.refused("macOS 管理员权限令牌未获授权或已过期（OSStatus=\(verifyStatus)）")
        }
    }
}
