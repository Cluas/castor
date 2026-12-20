import Foundation
import Darwin
import CastorProtocol

public protocol CDPClientProtocol: Sendable {
    func call(method: String, params: JSONValue?, timeoutSec: Double) async throws -> CDPResponse
    func subscribe(taskId: String?, onEvent: @escaping @Sendable (CDPEvent) async -> Void) async throws
}

public extension CDPClientProtocol {
    func call(method: String, params: JSONValue? = nil, timeoutSec: Double = 30.0) async throws -> CDPResponse {
        try await call(method: method, params: params, timeoutSec: timeoutSec)
    }

    func callTyped<P: Encodable, R: Decodable>(
        method: String,
        params: P,
        responseType: R.Type = R.self,
        timeoutSec: Double = 30.0
    ) async throws -> R {
        let encodedParams = try JSONValue.encodeToValue(params)
        let response = try await call(method: method, params: encodedParams, timeoutSec: timeoutSec)
        if let err = response.error {
            throw err
        }
        guard let result = response.result else {
            throw CastorError(
                code: .internalError,
                message: "Empty result returned for CDP method '\(method)'"
            )
        }
        return try result.decode(R.self)
    }

    func callTyped<R: Decodable>(
        method: String,
        responseType: R.Type = R.self,
        timeoutSec: Double = 30.0
    ) async throws -> R {
        let response = try await call(method: method, params: nil, timeoutSec: timeoutSec)
        if let err = response.error {
            throw err
        }
        guard let result = response.result else {
            throw CastorError(
                code: .internalError,
                message: "Empty result returned for CDP method '\(method)'"
            )
        }
        return try result.decode(R.self)
    }
}

public final class UnixSocketClient: CDPClientProtocol, @unchecked Sendable {
    public let socketURL: URL
    private let ioQueue: DispatchQueue

    public init(socketURL: URL = CastorPaths.socketPath()) {
        self.socketURL = socketURL
        self.ioQueue = DispatchQueue(label: "dev.castor.unix-socket-client", attributes: .concurrent)
    }

    public func call(method: String, params: JSONValue? = nil, timeoutSec: Double = 30.0) async throws -> CDPResponse {
        let requestId = UUID().uuidString
        let request = CDPRequest(id: requestId, method: method, params: params)
        let frameData = try CDPFrame.request(request).encodeLine()
        let path = socketURL.path
        let clampedTimeout = max(0.1, timeoutSec)

        return try await withCheckedThrowingContinuation { continuation in
            ioQueue.async {
                do {
                    let fd = try Self.connectSocket(path: path, timeoutSec: clampedTimeout)
                    defer { Darwin.close(fd) }

                    try Self.writeAll(fd: fd, data: frameData)
                    let lineData = try Self.readLine(fd: fd, timeoutSec: clampedTimeout)
                    let frame = try CDPFrame.decode(line: lineData)
                    switch frame {
                    case .response(let response):
                        continuation.resume(returning: response)
                    case .event(let ev):
                        continuation.resume(throwing: CastorError(
                            code: .internalError,
                            message: "Unexpected event frame '\(ev.event)' in response to '\(method)'"
                        ))
                    case .request(let req):
                        continuation.resume(throwing: CastorError(
                            code: .internalError,
                            message: "Unexpected request frame '\(req.method)' in response to '\(method)'"
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func subscribe(taskId: String? = nil, onEvent: @escaping @Sendable (CDPEvent) async -> Void) async throws {
        let requestId = UUID().uuidString
        let params = try JSONValue.encodeToValue(TaskSubscribeParams(taskId: taskId))
        let request = CDPRequest(id: requestId, method: "task.subscribe", params: params)
        let frameData = try CDPFrame.request(request).encodeLine()
        let path = socketURL.path

        let fd = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
            ioQueue.async {
                do {
                    let fd = try Self.connectSocket(path: path, timeoutSec: 15.0)
                    do {
                        try Self.writeAll(fd: fd, data: frameData)
                        let lineData = try Self.readLine(fd: fd, timeoutSec: 15.0)
                        let frame = try CDPFrame.decode(line: lineData)
                        switch frame {
                        case .response(let response):
                            if let err = response.error {
                                Darwin.close(fd)
                                continuation.resume(throwing: err)
                                return
                            }
                            continuation.resume(returning: fd)
                        default:
                            Darwin.close(fd)
                            continuation.resume(throwing: CastorError(
                                code: .internalError,
                                message: "Expected response frame for task.subscribe"
                            ))
                        }
                    } catch {
                        Darwin.close(fd)
                        continuation.resume(throwing: error)
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        let state = SubscriptionState(fd: fd)
        let stream = AsyncThrowingStream<CDPEvent, Error> { streamContinuation in
            ioQueue.async {
                defer {
                    state.closeIfNeeded()
                    streamContinuation.finish()
                }
                var buffer = Data()
                var chunk = [UInt8](repeating: 0, count: 4096)

                while !state.isCancelled {
                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let pollResult = Darwin.poll(&pfd, 1, 1000)
                    if state.isCancelled {
                        return
                    }
                    if pollResult == 0 {
                        continue
                    }
                    if pollResult < 0 {
                        if errno == EINTR { continue }
                        if !state.isCancelled {
                            streamContinuation.finish(throwing: CastorError(
                                code: .daemonUnavailable,
                                message: "Daemon subscription poll error (errno=\(errno))",
                                retryable: true,
                                remediation: "Check daemon status with `castor doctor` or restart with `castor install-daemon`."
                            ))
                        }
                        return
                    }

                    let n = Darwin.read(fd, &chunk, chunk.count)
                    if n == 0 {
                        return
                    }
                    if n < 0 {
                        if errno == EINTR { continue }
                        if !state.isCancelled {
                            streamContinuation.finish(throwing: CastorError(
                                code: .daemonUnavailable,
                                message: "Daemon subscription read error (errno=\(errno))",
                                retryable: true,
                                remediation: "Check daemon status with `castor doctor`."
                            ))
                        }
                        return
                    }

                    buffer.append(contentsOf: chunk[0..<n])
                    while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                        let lineData = Data(buffer[..<newlineIndex])
                        buffer.removeSubrange(...newlineIndex)
                        if lineData.isEmpty { continue }
                        if let frame = try? CDPFrame.decode(line: lineData),
                           case .event(let event) = frame {
                            streamContinuation.yield(event)
                        }
                    }
                }
            }
        }

        try await withTaskCancellationHandler {
            for try await event in stream {
                if Task.isCancelled { break }
                await onEvent(event)
            }
        } onCancel: {
            state.cancel()
        }
    }

    // MARK: - Low-level POSIX Helpers

    private static func connectSocket(path: String, timeoutSec: Double) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw CastorError(
                code: .daemonUnavailable,
                message: "Failed to create Unix socket (errno=\(errno))",
                retryable: true,
                remediation: "Start the daemon with `castor install-daemon` or `castor daemon`."
            )
        }

        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = makeTimeval(timeoutSec)
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count < maxLen else {
            Darwin.close(fd)
            throw CastorError(
                code: .invalidArgs,
                message: "Unix socket path exceeds \(maxLen - 1) bytes: \(path)"
            )
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            rawBuf.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, b) in pathBytes.enumerated() {
                rawBuf[i] = b
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }

        if connectRes != 0 {
            let err = errno
            Darwin.close(fd)
            throw CastorError(
                code: .daemonUnavailable,
                message: "Cannot connect to Castor daemon at \(path) (errno=\(err): \(String(cString: strerror(err))))",
                retryable: true,
                remediation: "Start the daemon with `castor install-daemon` (recommended LaunchAgent) or `castor daemon`."
            )
        }

        return fd
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let n = Darwin.write(fd, basePtr.advanced(by: totalWritten), rawBuffer.count - totalWritten)
                if n > 0 {
                    totalWritten += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    let err = errno
                    throw CastorError(
                        code: err == EAGAIN || err == EWOULDBLOCK ? .timeout : .daemonUnavailable,
                        message: "Failed writing to Castor daemon socket (errno=\(err))",
                        retryable: true,
                        remediation: "Verify the daemon is running via `castor doctor` or restart with `castor install-daemon`."
                    )
                }
            }
        }
    }

    private static func readLine(fd: Int32, timeoutSec: Double) throws -> Data {
        var buffer = Data()
        var byte: UInt8 = 0
        let deadline = Date().addingTimeInterval(timeoutSec)

        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw CastorError(
                    code: .timeout,
                    message: "Timed out waiting for response from Castor daemon",
                    retryable: true
                )
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollMs = Int32(max(1, min(remaining * 1000.0, 500.0)))
            let pollRes = Darwin.poll(&pfd, 1, pollMs)
            if pollRes == 0 {
                continue
            }
            if pollRes < 0 {
                if errno == EINTR { continue }
                throw CastorError(
                    code: .daemonUnavailable,
                    message: "Poll error reading from Castor daemon (errno=\(errno))",
                    retryable: true
                )
            }

            let n = Darwin.read(fd, &byte, 1)
            if n == 1 {
                if byte == 0x0A {
                    return buffer
                }
                buffer.append(byte)
            } else if n == 0 {
                if !buffer.isEmpty {
                    return buffer
                }
                throw CastorError(
                    code: .daemonUnavailable,
                    message: "Castor daemon closed connection unexpectedly",
                    retryable: true,
                    remediation: "Check daemon logs or restart with `castor install-daemon`."
                )
            } else {
                if errno == EINTR { continue }
                let err = errno
                throw CastorError(
                    code: err == EAGAIN || err == EWOULDBLOCK ? .timeout : .daemonUnavailable,
                    message: "Error reading from Castor daemon (errno=\(err))",
                    retryable: true
                )
            }
        }
    }

    private static func makeTimeval(_ seconds: Double) -> timeval {
        let clamped = max(0.1, seconds)
        let sec = Int(clamped)
        let usec = Int32((clamped - Double(sec)) * 1_000_000)
        return timeval(tv_sec: sec, tv_usec: usec)
    }
}

private final class SubscriptionState: @unchecked Sendable {
    private let lock = NSLock()
    private let fd: Int32
    private var cancelled = false
    private var closed = false

    init(fd: Int32) {
        self.fd = fd
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let shouldShutdown = !closed
        lock.unlock()
        if shouldShutdown {
            _ = Darwin.shutdown(fd, SHUT_RDWR)
        }
    }

    func closeIfNeeded() {
        lock.lock()
        let shouldClose = !closed
        closed = true
        lock.unlock()
        if shouldClose {
            Darwin.close(fd)
        }
    }
}
