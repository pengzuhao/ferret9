import Darwin
import Foundation

public enum Client {
    public static func call(
        _ request: Request,
        socketPath: String = Ferret9Paths.socket,
        timeoutSeconds: Int = 35
    ) throws -> Response {
        let fd = try LocalSocket.connect(socketPath, timeoutSeconds: timeoutSeconds)
        defer { Darwin.close(fd) }
        try LocalSocket.send(fd, Wire.encode(request))
        return try Wire.decode(Response.self, from: LocalSocket.receive(fd))
    }

    public static func callAsync(
        _ request: Request,
        socketPath: String = Ferret9Paths.socket,
        timeoutSeconds: Int = 35
    ) async throws -> Response {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let response = try call(request, socketPath: socketPath, timeoutSeconds: timeoutSeconds)
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
