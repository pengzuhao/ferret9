import Darwin
import Foundation
import Security

/// Memory wiping helpers using C11 Annex K `memset_s` so the compiler cannot optimize away zeroization.
public enum SecureMemory {
    public static func zeroize(_ data: inout Data) {
        if !data.isEmpty {
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress, raw.count > 0 {
                    _ = Darwin.memset_s(base, raw.count, 0, raw.count)
                }
            }
        }
        data = Data()
    }

    public static func withZeroized<T>(_ data: inout Data, _ body: (Data) throws -> T) rethrows -> T {
        defer { zeroize(&data) }
        return try body(data)
    }
}

/// Single-host OS process hardening for `ferret9d`:
/// - `RLIMIT_CORE = 0` prevents core dumps containing decrypted heap pages.
/// - `PT_DENY_ATTACH` blocks debugger / `task_for_pid` attachment by same-UID processes.
/// - Hardened Runtime (`CS_RUNTIME`) inspection confirms SIP/AMFI protection against DYLD injection.
public enum ProcessHardening {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var antiAttachApplied = false

    private typealias PtraceFn = @convention(c) (CInt, pid_t, UnsafeMutableRawPointer?, CInt) -> CInt
    private static let ptDenyAttach: CInt = 31

    public static var isAntiAttachEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return antiAttachApplied
    }

    @discardableResult
    public static func disableCoreDumps() -> Bool {
        var limit = rlimit(rlim_cur: 0, rlim_max: 0)
        return Darwin.setrlimit(RLIMIT_CORE, &limit) == 0
    }

    public static func isCoreDumpDisabled() -> Bool {
        var limit = rlimit(rlim_cur: 0, rlim_max: 0)
        guard Darwin.getrlimit(RLIMIT_CORE, &limit) == 0 else { return false }
        return limit.rlim_cur == 0 && limit.rlim_max == 0
    }

    @discardableResult
    public static func denyDebuggerAttach() -> Bool {
        if ProcessInfo.processInfo.environment["FERRET9_ALLOW_DEBUG"] == "1" {
            return false
        }
        // RTLD_DEFAULT on macOS is (void *)-2.
        guard let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2),
              let sym = Darwin.dlsym(rtldDefault, "ptrace") else {
            return false
        }
        let ptraceFn = unsafeBitCast(sym, to: PtraceFn.self)
        let rc = ptraceFn(ptDenyAttach, 0, nil, 0)
        let ok = (rc == 0)
        lock.lock()
        if ok { antiAttachApplied = true }
        lock.unlock()
        return ok
    }

    public static func hasHardenedRuntime() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let flags = info[kSecCodeInfoFlags as String] as? UInt32 else {
            return false
        }
        // CS_RUNTIME = 0x10000
        return (flags & 0x10000) != 0
    }

    @discardableResult
    public static func hardenDaemonProcess() -> (coreDumpsDisabled: Bool, antiAttachEnabled: Bool) {
        let coreOK = disableCoreDumps()
        let attachOK = denyDebuggerAttach()
        return (coreOK, attachOK)
    }
}
