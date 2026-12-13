import Foundation

public struct ApprovalOutcome: Equatable, Sendable {
    public var approved: Bool
    public var reason: String

    public init(approved: Bool, reason: String) {
        self.approved = approved
        self.reason = reason
    }
}

/// Thread-safe coordinator for real-time Human-in-the-Loop approvals.
/// When an AI agent runs a protected command, the broker registers a pending approval
/// here and waits; Ferret9.app displays the pending approval + Touch ID prompt and resolves it.
public final class ApprovalGate: @unchecked Sendable {
    private final class Waiter {
        let info: PendingApproval
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: ApprovalOutcome?

        init(info: PendingApproval) {
            self.info = info
        }
    }

    private let lock = NSLock()
    private var waiters: [String: Waiter] = [:]

    public init() {}

    public func pendingList() -> [PendingApproval] {
        lock.lock()
        defer { lock.unlock() }
        return waiters.values.map(\.info).sorted { $0.createdAt < $1.createdAt }
    }

    public func pendingCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return waiters.count
    }

    public func requestApproval(
        credential: String,
        kind: String,
        command: String,
        cwd: String,
        session: String,
        writeOperation: Bool,
        peerPID: Int32?,
        peerPath: String?,
        timeoutSeconds: TimeInterval = 60,
        onCreated: ((PendingApproval) -> Void)? = nil
    ) -> ApprovalOutcome {
        let id = SecureFile.randomHex(bytes: 6)
        let now = Date()
        let info = PendingApproval(
            id: id,
            createdAt: Fingerprint.stamp(now),
            expiresAt: Fingerprint.stamp(now.addingTimeInterval(timeoutSeconds)),
            credential: credential,
            kind: kind,
            command: command,
            cwd: cwd,
            session: session,
            writeOperation: writeOperation,
            peerPID: peerPID,
            peerPath: peerPath
        )
        let waiter = Waiter(info: info)

        lock.lock()
        waiters[id] = waiter
        lock.unlock()

        onCreated?(info)

        let result = waiter.semaphore.wait(timeout: .now() + timeoutSeconds)

        lock.lock()
        let resolved = waiter.outcome
        waiters.removeValue(forKey: id)
        lock.unlock()

        if result == .timedOut {
            return ApprovalOutcome(approved: false, reason: "审批超时（\(Int(timeoutSeconds))s 内未确认）")
        }
        return resolved ?? ApprovalOutcome(approved: false, reason: "审批未通过")
    }

    @discardableResult
    public func resolve(id: String, approve: Bool, reason: String? = nil) -> Bool {
        lock.lock()
        guard let waiter = waiters[id] else {
            lock.unlock()
            return false
        }
        waiter.outcome = ApprovalOutcome(
            approved: approve,
            reason: reason ?? (approve ? "已人工批准" : "已人工拒绝")
        )
        lock.unlock()
        waiter.semaphore.signal()
        return true
    }
}
