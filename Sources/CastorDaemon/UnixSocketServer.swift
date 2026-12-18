import CastorProtocol
import Darwin
import Dispatch
import Foundation
import os

public enum ServerResponseAction: Sendable {
    case response(CDPResponse)
    case subscribe(initialResponse: CDPResponse, stream: AsyncStream<CDPEvent>)
}

public final class UnixSocketServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (CDPRequest) async -> ServerResponseAction

    public let socketURL: URL
    private let handler: RequestHandler

    private let acceptQueue = DispatchQueue(label: "dev.castor.socket.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(
        label: "dev.castor.socket.clients",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private struct State: Sendable {
        var started = false
        var stopped = false
        var listenFd: Int32 = -1
        var clientFds: Set<Int32> = []
        var stopContinuations: [CheckedContinuation<Void, Never>] = []
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: State())

    public init(socketURL: URL = CastorPaths.socketPath(), handler: @escaping RequestHandler) {
        self.socketURL = socketURL
        self.handler = handler
    }

    deinit {
        stopSync()
    }

    public func start() throws {
        let alreadyStarted = stateLock.withLock { state -> Bool in
            if state.started && !state.stopped { return true }
            return false
        }
        if alreadyStarted { return }

        let parentDir = socketURL.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(
                at: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)
        }

        let path = socketURL.path
        let pathBytes = Array(path.utf8CString)
        var addr = sockaddr_un()
        let maxSunPath = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxSunPath else {
            throw CastorError(
                code: .invalidArgs,
                message: "Unix socket path exceeds \(maxSunPath - 1) bytes: \(path)"
            )
        }

        // Remove stale socket file if present
        if fm.fileExists(atPath: path) {
            Darwin.unlink(path)
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw CastorError(
                code: .internalError,
                message: "socket(AF_UNIX) failed: \(String(cString: strerror(errno)))"
            )
        }

        Self.disableSigPipe(fd: fd)

        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxSunPath) { dst in
                for i in 0..<pathBytes.count {
                    dst[i] = pathBytes[i]
                }
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let errStr = String(cString: strerror(errno))
            Darwin.close(fd)
            throw CastorError(code: .internalError, message: "bind(\(path)) failed: \(errStr)")
        }

        // Restrict socket permissions strictly to owner (0600)
        if Darwin.chmod(path, mode_t(0o600)) != 0 {
            let errStr = String(cString: strerror(errno))
            Darwin.close(fd)
            Darwin.unlink(path)
            throw CastorError(code: .internalError, message: "chmod 0600 \(path) failed: \(errStr)")
        }

        guard Darwin.listen(fd, 128) == 0 else {
            let errStr = String(cString: strerror(errno))
            Darwin.close(fd)
            Darwin.unlink(path)
            throw CastorError(code: .internalError, message: "listen(\(path)) failed: \(errStr)")
        }

        stateLock.withLock { state in
            state.started = true
            state.stopped = false
            state.listenFd = fd
        }

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFd: fd)
        }
    }

    public func stop() async {
        stopSync()
    }

    public func waitUntilStopped() async {
        let alreadyStopped = stateLock.withLock { $0.stopped }
        if alreadyStopped { return }

        await withCheckedContinuation { continuation in
            let shouldResumeImmediately: Bool = stateLock.withLock { state in
                if state.stopped {
                    return true
                }
                state.stopContinuations.append(continuation)
                return false
            }
            if shouldResumeImmediately {
                continuation.resume()
            }
        }
    }

    private func stopSync() {
        let (listenFd, clientFds, continuations): (Int32, [Int32], [CheckedContinuation<Void, Never>]) =
            stateLock.withLock { state in
                if state.stopped {
                    return (-1, [], [])
                }
                state.stopped = true
                let lfd = state.listenFd
                state.listenFd = -1
                let cfds = Array(state.clientFds)
                state.clientFds.removeAll()
                let conts = state.stopContinuations
                state.stopContinuations.removeAll()
                return (lfd, cfds, conts)
            }

        if listenFd >= 0 {
            Darwin.shutdown(listenFd, SHUT_RDWR)
            Darwin.close(listenFd)
        }

        for cfd in clientFds {
            Darwin.shutdown(cfd, SHUT_RDWR)
        }

        if FileManager.default.fileExists(atPath: socketURL.path) {
            Darwin.unlink(socketURL.path)
        }

        for cont in continuations {
            cont.resume()
        }
    }

    private func acceptLoop(listenFd: Int32) {
        while true {
            let isStopped = stateLock.withLock { $0.stopped }
            if isStopped { break }

            var pfd = pollfd(fd: listenFd, events: Int16(POLLIN), revents: 0)
            let pollRes = Darwin.poll(&pfd, 1, 200)
            if pollRes == 0 {
                continue
            }
            if pollRes < 0 {
                if errno == EINTR { continue }
                break
            }
            if (pfd.revents & Int16(POLLNVAL | POLLERR | POLLHUP)) != 0 {
                break
            }

            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.accept(listenFd, saPtr, &clientLen)
                }
            }

            if clientFd < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                break
            }

            Self.disableSigPipe(fd: clientFd)

            let registered: Bool = stateLock.withLock { state in
                if state.stopped { return false }
                state.clientFds.insert(clientFd)
                return true
            }
            if !registered {
                Darwin.close(clientFd)
                break
            }

            clientQueue.async { [weak self] in
                self?.handleClientConnection(clientFd: clientFd)
            }
        }
    }

    private func handleClientConnection(clientFd: Int32) {
        defer {
            _ = stateLock.withLock { state in
                state.clientFds.remove(clientFd)
            }
            Darwin.close(clientFd)
        }

        var readBuffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            if stateLock.withLock({ $0.stopped }) { break }

            let n = Darwin.read(clientFd, &chunk, chunk.count)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 {
                // Client closed write end; process any remaining buffered non-empty line
                if !readBuffer.isEmpty {
                    let trimmed = readBuffer
                    readBuffer.removeAll(keepingCapacity: false)
                    _ = processLineSync(trimmed, clientFd: clientFd)
                }
                break
            }

            readBuffer.append(contentsOf: chunk[0..<n])

            var enteredStreaming = false
            while let nlIdx = readBuffer.firstIndex(of: 0x0A) {
                let lineData = Data(readBuffer[readBuffer.startIndex..<nlIdx])
                readBuffer.removeSubrange(readBuffer.startIndex...nlIdx)

                if lineData.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) {
                    continue
                }

                let keepGoing = processLineSync(lineData, clientFd: clientFd)
                if !keepGoing {
                    enteredStreaming = true
                    break
                }
            }
            if enteredStreaming {
                break
            }
        }
    }

    /// Returns `true` to continue reading normal RPC requests on this connection,
    /// or `false` if the connection entered streaming (and finished) or failed to write.
    private func processLineSync(_ lineData: Data, clientFd: Int32) -> Bool {
        let frame: CDPFrame
        do {
            frame = try CDPFrame.decode(line: lineData)
        } catch {
            let errResp = CDPResponse(
                id: "",
                error: CastorError(
                    code: .invalidArgs,
                    message: "Malformed CDP/1 frame: \(error.localizedDescription)"
                )
            )
            if let encoded = try? CDPFrame.response(errResp).encodeLine() {
                _ = Self.writeAll(fd: clientFd, data: encoded)
            }
            return true
        }

        guard case .request(let request) = frame else {
            let errResp = CDPResponse(
                id: "",
                error: CastorError(code: .invalidArgs, message: "Expected CDP/1 request frame")
            )
            if let encoded = try? CDPFrame.response(errResp).encodeLine() {
                _ = Self.writeAll(fd: clientFd, data: encoded)
            }
            return true
        }

        let action = runAsyncBlocking { [handler] in
            await handler(request)
        }

        switch action {
        case .response(let response):
            guard let encoded = try? CDPFrame.response(response).encodeLine() else {
                return false
            }
            return Self.writeAll(fd: clientFd, data: encoded)

        case .subscribe(let initialResponse, let stream):
            guard let initBytes = try? CDPFrame.response(initialResponse).encodeLine(),
                  Self.writeAll(fd: clientFd, data: initBytes) else {
                return false
            }
            streamEventsBlocking(clientFd: clientFd, stream: stream)
            return false
        }
    }

    private func streamEventsBlocking(clientFd: Int32, stream: AsyncStream<CDPEvent>) {
        let sem = DispatchSemaphore(value: 0)
        let cancelSem = DispatchSemaphore(value: 0)

        let streamTask = Task { [weak self] in
            defer { sem.signal() }
            for await event in stream {
                if Task.isCancelled { break }
                if self?.stateLock.withLock({ $0.stopped }) == true { break }
                guard let encoded = try? CDPFrame.event(event).encodeLine() else {
                    continue
                }
                if !Self.writeAll(fd: clientFd, data: encoded) {
                    break
                }
            }
        }

        // Monitor client socket for peer disconnect/EOF on a serial queue so we cancel
        // streamTask immediately and synchronize teardown via cancelSem before clientFd closes.
        let watcherQueue = DispatchQueue(label: "dev.castor.socket.sub-disconnect.\(clientFd)", qos: .utility)
        let disconnectWatcher = DispatchSource.makeReadSource(fileDescriptor: clientFd, queue: watcherQueue)
        disconnectWatcher.setEventHandler {
            var byte: UInt8 = 0
            let peek = Darwin.recv(clientFd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
            if peek == 0 || (peek < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
                streamTask.cancel()
            } else if peek > 0 {
                // Consume any unexpected data from subscribed client
                _ = Darwin.recv(clientFd, &byte, 1, MSG_DONTWAIT)
            }
        }
        disconnectWatcher.setCancelHandler {
            cancelSem.signal()
        }
        disconnectWatcher.resume()

        sem.wait()
        streamTask.cancel()
        disconnectWatcher.cancel()
        cancelSem.wait()
    }

    private func runAsyncBlocking<T: Sendable>(_ operation: @escaping @Sendable () async -> T) -> T {
        let box = OSAllocatedUnfairLock<T?>(initialState: nil)
        let sem = DispatchSemaphore(value: 0)
        Task {
            let value = await operation()
            box.withLock { $0 = value }
            sem.signal()
        }
        sem.wait()
        return box.withLock { $0! }
    }

    private static func disableSigPipe(fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var offset = 0
            while offset < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: offset), rawBuf.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 {
                    return false
                }
                offset += n
            }
            return true
        }
    }
}
