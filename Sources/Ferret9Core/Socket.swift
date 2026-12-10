import Darwin
import Foundation

public enum LocalSocket {
    public static let maxPayloadBytes = 16_000_000

    public static func configure(_ fd: Int32, timeoutSeconds: Int = 30) {
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        if timeoutSeconds > 0 {
            var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
            let tvSize = socklen_t(MemoryLayout<timeval>.size)
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, tvSize)
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, tvSize)
        }
    }

    public static func connect(_ path: String, timeoutSeconds: Int = 30) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw Ferret9Error.unavailable("socket 创建失败：\(String(cString: strerror(errno)))")
        }
        configure(fd, timeoutSeconds: timeoutSeconds)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            throw Ferret9Error.invalid("socket 路径过长")
        }
        _ = path.withCString { strncpy(&addr.sun_path.0, $0, MemoryLayout.size(ofValue: addr.sun_path) - 1) }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, size) }
        }
        guard result == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw Ferret9Error.unavailable("无法连接服务（\(path)）：\(reason)")
        }
        return fd
    }

    public static func listen(_ path: String, mode: mode_t = 0o666) throws -> Int32 {
        _ = unlink(path)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw Ferret9Error.unavailable("socket 创建失败：\(String(cString: strerror(errno)))")
        }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            throw Ferret9Error.invalid("socket 路径过长")
        }
        _ = path.withCString { strncpy(&addr.sun_path.0, $0, MemoryLayout.size(ofValue: addr.sun_path) - 1) }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, size) }
        }
        guard bound == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw Ferret9Error.unavailable("bind \(path) 失败：\(reason)")
        }
        guard Darwin.listen(fd, 64) == 0 else {
            let reason = String(cString: strerror(errno))
            Darwin.close(fd)
            throw Ferret9Error.unavailable("listen 失败：\(reason)")
        }
        _ = chmod(path, mode)
        return fd
    }

    public static func send(_ fd: Int32, _ data: Data) throws {
        guard data.count <= maxPayloadBytes else {
            throw Ferret9Error.invalid("消息体过大")
        }
        var length = UInt32(data.count).bigEndian
        var payload = Data(bytes: &length, count: 4)
        payload.append(data)
        try payload.withUnsafeBytes { try writeAll(fd, $0) }
    }

    public static func receive(_ fd: Int32) throws -> Data {
        var lenBuf = [UInt8](repeating: 0, count: 4)
        try readAll(fd, &lenBuf, 4)
        let length = Int(UInt32(bigEndian: lenBuf.withUnsafeBytes { $0.load(as: UInt32.self) }))
        guard length > 0, length <= maxPayloadBytes else {
            throw Ferret9Error.invalid("消息长度非法（\(length)）")
        }
        var body = [UInt8](repeating: 0, count: length)
        try readAll(fd, &body, length)
        return Data(body)
    }

    private static func writeAll(_ fd: Int32, _ buffer: UnsafeRawBufferPointer) throws {
        guard let base = buffer.baseAddress else { return }
        var sent = 0
        while sent < buffer.count {
            let n = Darwin.write(fd, base.advanced(by: sent), buffer.count - sent)
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    throw Ferret9Error.timeout("socket 写入超时")
                }
                throw Ferret9Error.unavailable("socket 写入失败：\(String(cString: strerror(errno)))")
            }
            if n == 0 {
                throw Ferret9Error.unavailable("对端已关闭连接")
            }
            sent += n
        }
    }

    private static func readAll(_ fd: Int32, _ buf: inout [UInt8], _ count: Int) throws {
        var got = 0
        while got < count {
            let n = Darwin.read(fd, &buf[got], count - got)
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    throw Ferret9Error.timeout("socket 读取超时")
                }
                throw Ferret9Error.unavailable("socket 读取失败：\(String(cString: strerror(errno)))")
            }
            if n == 0 {
                throw Ferret9Error.unavailable("对端提前关闭连接")
            }
            got += n
        }
    }
}
