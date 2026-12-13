import Darwin
import Foundation

public struct PeerIdentity: Equatable, Sendable {
    public var uid: uid_t
    public var gid: gid_t
    public var pid: pid_t
    public var executablePath: String?

    public init(uid: uid_t, gid: gid_t, pid: pid_t, executablePath: String? = nil) {
        self.uid = uid
        self.gid = gid
        self.pid = pid
        self.executablePath = executablePath
    }

    public static func inspect(fd: Int32) -> PeerIdentity? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else { return nil }

        var pid: pid_t = 0
        var pidLen = socklen_t(MemoryLayout<pid_t>.size)
        _ = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &pidLen)

        let path = pid > 0 ? executablePath(for: pid) : nil
        return PeerIdentity(uid: uid, gid: gid, pid: pid, executablePath: path)
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = buffer.withUnsafeMutableBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return 0 }
            return proc_pidpath(pid, base, UInt32(buf.count))
        }
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }
}
