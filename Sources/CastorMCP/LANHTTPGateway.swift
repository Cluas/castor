import CastorProtocol
import Foundation
import Network
import os

public final class LANHTTPGateway: @unchecked Sendable {
    public typealias HealthProvider = @Sendable () async -> DaemonHealthResult?

    public let client: any CDPClientProtocol
    public let serverVersion: String
    private let healthProvider: HealthProvider

    private let listenerQueue = DispatchQueue(label: "dev.castor.lan.listener", qos: .userInitiated)
    private let connectionQueue = DispatchQueue(
        label: "dev.castor.lan.connections",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private struct RuntimeState: Sendable {
        var token: String
        var policy: MCPWorkspacePolicy
        var listener: NWListener?
        var listenerId: UUID?
        var running: Bool = false
        var listeningPort: UInt16?
        var bindMode: LANBindMode = .allInterfaces
        var advertiseBonjour: Bool = true
        var activeConnections: [UUID: NWConnection] = [:]
        var connectionTasks: [UUID: Task<Void, Never>] = [:]
        var sessions: [String: SessionEntry] = [:]
        var cancelledListenerIds: Set<UUID> = []
        var stopWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
    }

    private final class SessionEntry: @unchecked Sendable {
        let id: String
        let server: MCPServer
        let createdAt: Date
        var lastActiveAt: Date
        var sseConnections: [UUID: NWConnection] = [:]

        init(id: String, server: MCPServer) {
            self.id = id
            self.server = server
            let now = Date()
            self.createdAt = now
            self.lastActiveAt = now
        }
    }

    private struct HTTPRequest {
        var method: String
        var target: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    private let stateLock: OSAllocatedUnfairLock<RuntimeState>

    private static let maxHeaderBytes = 32 * 1024
    private static let maxBodyBytes = 10 * 1024 * 1024
    private static let maxSessions = 64
    private static let sessionIdleTTL: TimeInterval = 2 * 60 * 60

    public init(
        client: any CDPClientProtocol,
        serverVersion: String = CastorVersion.current,
        token: String,
        policy: MCPWorkspacePolicy,
        healthProvider: @escaping HealthProvider
    ) {
        self.client = client
        self.serverVersion = serverVersion
        self.healthProvider = healthProvider
        self.stateLock = OSAllocatedUnfairLock(initialState: RuntimeState(token: token, policy: policy))
    }

    deinit {
        _ = stopSync(cancelListener: true)
    }

    public var isRunning: Bool {
        stateLock.withLock { $0.running }
    }

    public var listeningPort: UInt16? {
        stateLock.withLock { $0.listeningPort }
    }

    public var activeSessionCount: Int {
        stateLock.withLock { $0.sessions.count }
    }

    public func updateRuntimePolicy(token: String, policy: MCPWorkspacePolicy) {
        stateLock.withLock { state in
            state.token = token
            state.policy = policy
        }
    }

    @discardableResult
    public func start(port: UInt16, bindMode: LANBindMode, advertiseBonjour: Bool) async throws -> UInt16 {
        await stop()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        let listener: NWListener
        if bindMode == .loopbackOnly {
            let nwPort: NWEndpoint.Port
            if port == 0 {
                nwPort = .any
            } else if let explicitPort = NWEndpoint.Port(rawValue: port) {
                nwPort = explicitPort
            } else {
                throw CastorError(code: .invalidArgs, message: "Invalid LAN port: \(port)")
            }
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
            listener = try NWListener(using: params)
        } else if port == 0 {
            listener = try NWListener(using: params)
        } else if let nwPort = NWEndpoint.Port(rawValue: port) {
            listener = try NWListener(using: params, on: nwPort)
        } else {
            throw CastorError(code: .invalidArgs, message: "Invalid LAN port: \(port)")
        }

        if advertiseBonjour && bindMode == .allInterfaces {
            let hostTitle = LANConfigStore.localHostname()?
                .replacingOccurrences(of: ".local", with: "")
                ?? "Castor"
            listener.service = NWListener.Service(name: hostTitle, type: "_castor._tcp")
        }

        let readyLock = OSAllocatedUnfairLock<CheckedContinuation<UInt16, Error>?>(initialState: nil)
        let settledLock = OSAllocatedUnfairLock(initialState: false)
        let listenerId = UUID()

        stateLock.withLock { state in
            state.listener = listener
            state.listenerId = listenerId
            state.bindMode = bindMode
            state.advertiseBonjour = advertiseBonjour
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }

        return try await withCheckedThrowingContinuation { continuation in
            readyLock.withLock { $0 = continuation }

            listener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    let actualPort = listener.port?.rawValue ?? port
                    self.stateLock.withLock { state in
                        state.running = true
                        state.listeningPort = actualPort
                    }
                    let cont = settledLock.withLock { done -> CheckedContinuation<UInt16, Error>? in
                        guard !done else { return nil }
                        done = true
                        return readyLock.withLock { c in
                            let tmp = c
                            c = nil
                            return tmp
                        }
                    }
                    cont?.resume(returning: actualPort)

                case .failed(let error):
                    self.stateLock.withLock { state in
                        if state.listenerId == listenerId {
                            state.running = false
                            state.listeningPort = nil
                        }
                    }
                    listener.cancel()
                    let cont = settledLock.withLock { done -> CheckedContinuation<UInt16, Error>? in
                        guard !done else { return nil }
                        done = true
                        return readyLock.withLock { c in
                            let tmp = c
                            c = nil
                            return tmp
                        }
                    }
                    cont?.resume(throwing: CastorError(
                        code: .internalError,
                        message: "LAN HTTP listener failed: \(error.localizedDescription)"
                    ))

                case .cancelled:
                    let waiters = self.stateLock.withLock { state -> [CheckedContinuation<Void, Never>] in
                        if state.listenerId == listenerId {
                            state.running = false
                            state.listeningPort = nil
                        }
                        state.cancelledListenerIds.insert(listenerId)
                        return state.stopWaiters.removeValue(forKey: listenerId) ?? []
                    }
                    for waiter in waiters {
                        waiter.resume()
                    }
                    let cont = settledLock.withLock { done -> CheckedContinuation<UInt16, Error>? in
                        guard !done else { return nil }
                        done = true
                        return readyLock.withLock { c in
                            let tmp = c
                            c = nil
                            return tmp
                        }
                    }
                    cont?.resume(throwing: CastorError(
                        code: .cancelled,
                        message: "LAN HTTP listener was cancelled before ready"
                    ))

                default:
                    break
                }
            }

            listener.start(queue: listenerQueue)
        }
    }

    public func stop() async {
        guard let (listener, listenerId) = stopSync(cancelListener: false) else {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyCancelled = stateLock.withLock { state -> Bool in
                if state.cancelledListenerIds.remove(listenerId) != nil {
                    return true
                }
                state.stopWaiters[listenerId, default: []].append(continuation)
                return false
            }
            if alreadyCancelled {
                continuation.resume()
                return
            }
            listener.cancel()
            listenerQueue.asyncAfter(deadline: .now() + .seconds(2)) { [weak self] in
                guard let self else { return }
                let waiters = self.stateLock.withLock { state -> [CheckedContinuation<Void, Never>] in
                    state.cancelledListenerIds.insert(listenerId)
                    return state.stopWaiters.removeValue(forKey: listenerId) ?? []
                }
                for waiter in waiters {
                    waiter.resume()
                }
            }
        }
        _ = stateLock.withLock { $0.cancelledListenerIds.remove(listenerId) }
    }

    @discardableResult
    private func stopSync(cancelListener: Bool) -> (NWListener, UUID)? {
        let snapshot = stateLock.withLock { state -> (NWListener?, UUID?, [NWConnection], [Task<Void, Never>], [SessionEntry]) in
            let l = state.listener
            let lid = state.listenerId
            state.listener = nil
            state.listenerId = nil
            state.running = false
            state.listeningPort = nil
            let conns = Array(state.activeConnections.values)
            state.activeConnections.removeAll()
            let tasks = Array(state.connectionTasks.values)
            state.connectionTasks.removeAll()
            let sess = Array(state.sessions.values)
            state.sessions.removeAll()
            return (l, lid, conns, tasks, sess)
        }

        for task in snapshot.3 {
            task.cancel()
        }
        for session in snapshot.4 {
            session.server.cancelAllWatchers()
            for sse in session.sseConnections.values {
                sse.cancel()
            }
            session.sseConnections.removeAll()
        }
        for conn in snapshot.2 {
            conn.cancel()
        }
        if cancelListener {
            snapshot.0?.cancel()
        }
        if let l = snapshot.0, let lid = snapshot.1 {
            return (l, lid)
        }
        return nil
    }

    // MARK: - Connection & HTTP/1.1 Framing

    private func handleNewConnection(_ connection: NWConnection) {
        let connId = UUID()
        stateLock.withLock { state in
            state.activeConnections[connId] = connection
        }

        connection.stateUpdateHandler = { [weak self] connState in
            switch connState {
            case .failed, .cancelled:
                self?.cleanupConnection(connId)
            default:
                break
            }
        }

        connection.start(queue: connectionQueue)
        readHTTPRequest(connection: connection, connId: connId, buffer: Data())
    }

    private func cleanupConnection(_ connId: UUID) {
        let taskToCancel = stateLock.withLock { state -> Task<Void, Never>? in
            state.activeConnections.removeValue(forKey: connId)
            let task = state.connectionTasks.removeValue(forKey: connId)
            for session in state.sessions.values {
                session.sseConnections.removeValue(forKey: connId)
            }
            return task
        }
        taskToCancel?.cancel()
    }

    private func readHTTPRequest(connection: NWConnection, connId: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var current = buffer
            if let data, !data.isEmpty {
                current.append(data)
            }

            if let headerEnd = current.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = current[..<headerEnd.lowerBound]
                guard headerData.count <= Self.maxHeaderBytes else {
                    self.sendHTTPResponse(
                        connection: connection,
                        status: "431 Request Header Fields Too Large",
                        contentType: "application/json; charset=utf-8",
                        body: Data("{\"error\":\"Request headers too large\"}".utf8)
                    )
                    return
                }
                let bodyStart = headerEnd.upperBound
                let remaining = Data(current[bodyStart...])
                guard let parsedHead = self.parseHTTPHead(Data(headerData)) else {
                    self.sendHTTPResponse(
                        connection: connection,
                        status: "400 Bad Request",
                        contentType: "application/json; charset=utf-8",
                        body: Data("{\"error\":\"Malformed HTTP request\"}".utf8)
                    )
                    return
                }

                let transferEncoding = parsedHead.headers["transfer-encoding"]?.lowercased() ?? ""
                if transferEncoding.contains("chunked") {
                    switch self.decodeChunkedBody(remaining) {
                    case .complete(let body):
                        let req = HTTPRequest(
                            method: parsedHead.method,
                            target: parsedHead.target,
                            path: parsedHead.path,
                            headers: parsedHead.headers,
                            body: body
                        )
                        Task { await self.routeRequest(req, connection: connection, connId: connId) }
                    case .incomplete:
                        if isComplete || error != nil {
                            self.sendHTTPResponse(
                                connection: connection,
                                status: "400 Bad Request",
                                contentType: "application/json; charset=utf-8",
                                body: Data("{\"error\":\"Incomplete chunked body\"}".utf8)
                            )
                        } else {
                            self.readHTTPRequest(connection: connection, connId: connId, buffer: current)
                        }
                    case .tooLarge:
                        self.sendHTTPResponse(
                            connection: connection,
                            status: "413 Payload Too Large",
                            contentType: "application/json; charset=utf-8",
                            body: Data("{\"error\":\"Payload too large\"}".utf8)
                        )
                    case .invalid:
                        self.sendHTTPResponse(
                            connection: connection,
                            status: "400 Bad Request",
                            contentType: "application/json; charset=utf-8",
                            body: Data("{\"error\":\"Invalid chunked transfer encoding\"}".utf8)
                        )
                    }
                    return
                }

                let contentLength: Int
                if let clRaw = parsedHead.headers["content-length"] {
                    guard let cl = Int(clRaw.trimmingCharacters(in: .whitespaces)), cl >= 0 else {
                        self.sendHTTPResponse(
                            connection: connection,
                            status: "400 Bad Request",
                            contentType: "application/json; charset=utf-8",
                            body: Data("{\"error\":\"Invalid Content-Length\"}".utf8)
                        )
                        return
                    }
                    guard cl <= Self.maxBodyBytes else {
                        self.sendHTTPResponse(
                            connection: connection,
                            status: "413 Payload Too Large",
                            contentType: "application/json; charset=utf-8",
                            body: Data("{\"error\":\"Payload too large\"}".utf8)
                        )
                        return
                    }
                    contentLength = cl
                } else {
                    contentLength = 0
                }

                if remaining.count >= contentLength {
                    let body = Data(remaining.prefix(contentLength))
                    let req = HTTPRequest(
                        method: parsedHead.method,
                        target: parsedHead.target,
                        path: parsedHead.path,
                        headers: parsedHead.headers,
                        body: body
                    )
                    Task { await self.routeRequest(req, connection: connection, connId: connId) }
                    return
                }
            } else if current.count > Self.maxHeaderBytes {
                self.sendHTTPResponse(
                    connection: connection,
                    status: "431 Request Header Fields Too Large",
                    contentType: "application/json; charset=utf-8",
                    body: Data("{\"error\":\"Request headers too large\"}".utf8)
                )
                return
            }

            if isComplete || error != nil {
                connection.cancel()
                self.cleanupConnection(connId)
            } else {
                self.readHTTPRequest(connection: connection, connId: connId, buffer: current)
            }
        }
    }

    private func parseHTTPHead(_ data: Data) -> (method: String, target: String, path: String, headers: [String: String])? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let path: String
        if let qIdx = target.firstIndex(of: "?") {
            path = String(target[..<qIdx])
        } else {
            path = target
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard !line.isEmpty, let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let existing = headers[key], !existing.isEmpty {
                headers[key] = existing + ", " + val
            } else {
                headers[key] = val
            }
        }

        return (method, target, path, headers)
    }

    private enum ChunkedDecodeResult {
        case complete(Data)
        case incomplete
        case tooLarge
        case invalid
    }

    private func decodeChunkedBody(_ data: Data) -> ChunkedDecodeResult {
        let crlf = Data("\r\n".utf8)
        var cursor = data.startIndex
        var result = Data()

        while true {
            guard let lineRange = data[cursor...].range(of: crlf) else {
                return .incomplete
            }
            guard let sizeLine = String(data: data[cursor..<lineRange.lowerBound], encoding: .utf8) else {
                return .invalid
            }
            let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !hexPart.isEmpty, let chunkSize = Int(hexPart, radix: 16), chunkSize >= 0 else {
                return .invalid
            }
            cursor = lineRange.upperBound

            if chunkSize == 0 {
                // Consume terminating CRLF or trailers + CRLF
                if data[cursor...].starts(with: crlf) {
                    return .complete(result)
                }
                if let endTrailers = data[cursor...].range(of: Data("\r\n\r\n".utf8)) {
                    _ = endTrailers
                    return .complete(result)
                }
                return .incomplete
            }

            if result.count + chunkSize > Self.maxBodyBytes {
                return .tooLarge
            }
            guard cursor + chunkSize + 2 <= data.endIndex else {
                return .incomplete
            }
            result.append(data[cursor..<(cursor + chunkSize)])
            let afterChunk = cursor + chunkSize
            guard data[afterChunk..<(afterChunk + 2)] == crlf else {
                return .invalid
            }
            cursor = afterChunk + 2
        }
    }

    // MARK: - Security Checks

    private func isOriginAllowed(_ headers: [String: String]) -> Bool {
        guard let originRaw = headers["origin"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !originRaw.isEmpty else {
            return true
        }
        guard let url = URL(string: originRaw), let host = url.host?.lowercased() else {
            return false
        }
        return host == "localhost"
            || host == "127.0.0.1"
            || host == "::1"
            || host == "[::1]"
            || host.hasSuffix(".local")
    }

    private func extractBearerToken(from headers: [String: String]) -> String? {
        guard let auth = headers["authorization"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !auth.isEmpty else {
            return nil
        }
        let prefix = "bearer "
        guard auth.lowercased().hasPrefix(prefix) else {
            return nil
        }
        let token = String(auth.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    private func isAuthorized(_ headers: [String: String]) -> Bool {
        let expected = stateLock.withLock { $0.token }
        guard !expected.isEmpty, let supplied = extractBearerToken(from: headers) else {
            return false
        }
        return LANConfigStore.constantTimeEqual(expected, supplied)
    }

    // MARK: - Request Routing

    private func routeRequest(_ req: HTTPRequest, connection: NWConnection, connId: UUID) async {
        guard isOriginAllowed(req.headers) else {
            sendJSONError(
                connection: connection,
                status: "403 Forbidden",
                message: "Origin is not allowed"
            )
            return
        }

        switch (req.method, req.path) {
        case ("GET", "/health"):
            await handleHealth(req: req, connection: connection)

        case ("OPTIONS", "/mcp"), ("OPTIONS", "/events"):
            var extra: [(String, String)] = [
                ("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS"),
                ("Access-Control-Allow-Headers", "Authorization, Content-Type, Accept, Mcp-Session-Id, Last-Event-ID"),
                ("Access-Control-Expose-Headers", "Mcp-Session-Id"),
            ]
            if let origin = req.headers["origin"] {
                extra.append(("Access-Control-Allow-Origin", origin))
            }
            sendHTTPResponse(
                connection: connection,
                status: "204 No Content",
                contentType: nil,
                extraHeaders: extra,
                body: Data()
            )

        case ("GET", "/events"):
            await handleEventsGet(req: req, connection: connection, connId: connId)

        case ("POST", "/mcp"):
            await handleMCPPost(req: req, connection: connection)

        case ("GET", "/mcp"):
            handleMCPGetSSE(req: req, connection: connection, connId: connId)

        case ("DELETE", "/mcp"):
            handleMCPDelete(req: req, connection: connection)

        case (_, "/mcp"):
            sendHTTPResponse(
                connection: connection,
                status: "405 Method Not Allowed",
                contentType: "application/json; charset=utf-8",
                extraHeaders: [("Allow", "GET, POST, DELETE, OPTIONS")],
                body: Data("{\"error\":\"Method not allowed\"}".utf8)
            )

        default:
            sendJSONError(connection: connection, status: "404 Not Found", message: "Not found")
        }
    }

    private func handleHealth(req: HTTPRequest, connection: NWConnection) async {
        if !isAuthorized(req.headers) {
            let payload: JSONValue = .object([
                "ok": .bool(true),
                "service": .string("castor"),
                "authRequired": .bool(true),
            ])
            let body = (try? CDPCodec.encoder.encode(payload)) ?? Data("{\"ok\":true}".utf8)
            sendHTTPResponse(
                connection: connection,
                status: "200 OK",
                contentType: "application/json; charset=utf-8",
                body: body
            )
            return
        }

        let health = await healthProvider()
        let policy = stateLock.withLock { $0.policy }
        var obj: [String: JSONValue] = [
            "ok": .bool(true),
            "service": .string("castor"),
            "version": .string(serverVersion),
            "allowedWorkspaces": .array((policy.allowedFolders ?? []).map { .string($0) }),
        ]
        if let def = policy.defaultWorkspaceDir {
            obj["defaultWorkspace"] = .string(def)
        }
        if let health {
            obj["tccTrusted"] = .bool(health.tccTrusted)
            obj["geminiRunning"] = .bool(health.geminiRunning)
            obj["activeTaskCount"] = .int(Int64(health.activeTaskCount))
            obj["idleSlotCount"] = .int(Int64(health.idleSlotCount))
        }
        let body = (try? CDPCodec.encoder.encode(JSONValue.object(obj))) ?? Data("{\"ok\":true}".utf8)
        sendHTTPResponse(
            connection: connection,
            status: "200 OK",
            contentType: "application/json; charset=utf-8",
            body: body
        )
    }

    private func handleEventsGet(req: HTTPRequest, connection: NWConnection, connId: UUID) async {
        guard isAuthorized(req.headers) else {
            sendUnauthorized(connection: connection)
            return
        }

        let query = Self.parseQueryParams(from: req.target)
        let taskId = query["task_id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTaskId = (taskId?.isEmpty == false) ? taskId : nil
        let afterEventId = query["after_event"].flatMap(Int64.init) ?? 0
        let once = query["once"] == "1" || query["once"]?.lowercased() == "true"
        let timeoutSec = query["timeout"].flatMap(Double.init).flatMap { ($0.isFinite && $0 > 0) ? $0 : nil } ?? 300.0
        let acceptSSE = req.headers["accept"]?.lowercased().contains("text/event-stream") ?? false

        let triggers: Set<TaskWaitTrigger>
        if let rawOn = query["on"], !rawOn.isEmpty {
            do {
                triggers = try TaskWaitTrigger.parseCSV(rawOn)
            } catch let castorErr as CastorError {
                sendJSONError(connection: connection, status: "400 Bad Request", message: castorErr.message)
                return
            } catch {
                sendJSONError(connection: connection, status: "400 Bad Request", message: error.localizedDescription)
                return
            }
        } else {
            triggers = TaskWaitTrigger.defaultSet
        }

        if let tid = resolvedTaskId {
            do {
                let detail: TaskDetailResult = try await client.callTyped(
                    method: "task.get",
                    params: TaskGetParams(taskId: tid),
                    timeoutSec: 15.0
                )
                let policy = stateLock.withLock { $0.policy }
                if let allowed = policy.allowedFolders,
                   !LANConfigStore.isPathAllowed(detail.task.projectDir, allowedFolders: allowed) {
                    sendJSONError(connection: connection, status: "404 Not Found", message: "Task not found in allowed LAN folders")
                    return
                }
            } catch let err as CastorError where err.code == .notFound {
                sendJSONError(connection: connection, status: "404 Not Found", message: err.message)
                return
            } catch {
                sendJSONError(connection: connection, status: "500 Internal Server Error", message: error.localizedDescription)
                return
            }
        }

        if once {
            guard let tid = resolvedTaskId else {
                sendJSONError(connection: connection, status: "400 Bad Request", message: "once=1 requires task_id query parameter")
                return
            }
            do {
                let result = try await TaskWaiter.waitLocal(
                    client: client,
                    taskId: tid,
                    afterEventId: afterEventId,
                    triggers: triggers,
                    timeoutSec: timeoutSec
                )
                let encoded = try CDPCodec.encoder.encode(result)
                var extra: [(String, String)] = []
                if let origin = req.headers["origin"] {
                    extra.append(("Access-Control-Allow-Origin", origin))
                }
                if acceptSSE {
                    let jsonText = String(data: encoded, encoding: .utf8) ?? "{}"
                    let ssePayload = Data("id: \(result.eventId)\nevent: wakeup\ndata: \(jsonText)\n\n".utf8)
                    sendHTTPResponse(
                        connection: connection,
                        status: "200 OK",
                        contentType: "text/event-stream; charset=utf-8",
                        extraHeaders: extra,
                        body: ssePayload
                    )
                } else {
                    sendHTTPResponse(
                        connection: connection,
                        status: "200 OK",
                        contentType: "application/json; charset=utf-8",
                        extraHeaders: extra,
                        body: encoded
                    )
                }
            } catch let err as CastorError where err.code == .notFound {
                sendJSONError(connection: connection, status: "404 Not Found", message: err.message)
            } catch {
                sendJSONError(connection: connection, status: "500 Internal Server Error", message: error.localizedDescription)
            }
            return
        }

        // Continuous SSE event stream
        var header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-cache, no-transform\r\nConnection: keep-alive\r\n"
        if let origin = req.headers["origin"] {
            header += "Access-Control-Allow-Origin: \(origin)\r\n"
        }
        header += "\r\n: connected\n\n"

        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil {
                connection.cancel()
                self?.cleanupConnection(connId)
            }
        })
        drainSSEUntilClosed(connection: connection, connId: connId)

        let streamTask = Task { [weak self] in
            guard let self else { return }
            if let tid = resolvedTaskId,
               let detail: TaskDetailResult = try? await self.client.callTyped(
                   method: "task.get",
                   params: TaskGetParams(taskId: tid),
                   timeoutSec: 15.0
               ) {
                for ev in detail.events where (ev.id ?? 0) > afterEventId {
                    if TaskWaiter.matchReason(for: ev, triggers: triggers) != nil,
                       let data = try? CDPCodec.encoder.encode(ev),
                       let text = String(data: data, encoding: .utf8) {
                        let line = "id: \(ev.id ?? 0)\nevent: \(ev.eventType)\ndata: \(text)\n\n"
                        connection.send(content: Data(line.utf8), completion: .contentProcessed { _ in })
                    }
                }
            }

            do {
                try await self.client.subscribe(taskId: resolvedTaskId) { [weak self] ev in
                    guard let self else { return }
                    if let evId = ev.payload["event_id"]?.intValue, evId <= afterEventId {
                        return
                    }
                    guard TaskWaiter.matchesLiveCDPEvent(ev, triggers: triggers) else { return }
                    let policy = self.stateLock.withLock { $0.policy }
                    if let allowed = policy.allowedFolders, let tid = ev.taskId {
                        if let detail: TaskDetailResult = try? await self.client.callTyped(
                            method: "task.get",
                            params: TaskGetParams(taskId: tid),
                            timeoutSec: 5.0
                        ), !LANConfigStore.isPathAllowed(detail.task.projectDir, allowedFolders: allowed) {
                            return
                        }
                    }
                    if let data = try? CDPCodec.encoder.encode(ev),
                       let text = String(data: data, encoding: .utf8) {
                        let idLine = ev.payload["event_id"]?.intValue.map { "id: \($0)\n" } ?? ""
                        let frame = "\(idLine)event: \(ev.event)\ndata: \(text)\n\n"
                        connection.send(content: Data(frame.utf8), completion: .contentProcessed { [weak self] sendErr in
                            if sendErr != nil {
                                connection.cancel()
                                self?.cleanupConnection(connId)
                            }
                        })
                    }
                }
            } catch {
                // Socket closed or daemon shutting down
            }
        }
        stateLock.withLock { state in
            state.connectionTasks[connId] = streamTask
        }
    }

    private static func parseQueryParams(from target: String) -> [String: String] {
        guard let comps = URLComponents(string: "http://localhost" + target) else { return [:] }
        var dict: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            dict[item.name] = item.value ?? ""
        }
        return dict
    }

    private func handleMCPPost(req: HTTPRequest, connection: NWConnection) async {
        guard isAuthorized(req.headers) else {
            sendUnauthorized(connection: connection)
            return
        }

        guard let decoded = try? CDPCodec.decoder.decode(JSONValue.self, from: req.body) else {
            sendHTTPResponse(
                connection: connection,
                status: "400 Bad Request",
                contentType: "application/json; charset=utf-8",
                body: Data("{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32700,\"message\":\"Parse error: invalid JSON\"}}".utf8)
            )
            return
        }

        let sessionIdHeader = req.headers["mcp-session-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let messages: [JSONValue]
        let isBatch: Bool
        switch decoded {
        case .array(let arr):
            guard !arr.isEmpty else {
                sendHTTPResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    contentType: "application/json; charset=utf-8",
                    body: Data("{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32600,\"message\":\"Invalid Request: empty batch\"}}".utf8)
                )
                return
            }
            messages = arr
            isBatch = true
        case .object:
            messages = [decoded]
            isBatch = false
        default:
            sendHTTPResponse(
                connection: connection,
                status: "400 Bad Request",
                contentType: "application/json; charset=utf-8",
                body: Data("{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32600,\"message\":\"Invalid Request\"}}".utf8)
            )
            return
        }

        let sessionEntry: SessionEntry
        var createdSessionId: String?

        if let sid = sessionIdHeader, !sid.isEmpty {
            guard let existing = lookupSession(sid) else {
                sendJSONError(connection: connection, status: "404 Not Found", message: "Unknown or expired Mcp-Session-Id")
                return
            }
            sessionEntry = existing
        } else if !isBatch, messages.first?["method"]?.stringValue == "initialize" {
            let entry = createSession()
            sessionEntry = entry
            createdSessionId = entry.id
        } else {
            // Stateless fallback per Streamable HTTP 2025/2026 spec
            sessionEntry = SessionEntry(id: "stateless", server: makeMCPServer(sessionId: nil))
        }

        var responses: [JSONValue] = []
        responses.reserveCapacity(messages.count)
        for msg in messages {
            if let resp = await sessionEntry.server.handleRequestMessage(msg) {
                responses.append(resp)
            }
        }

        var extraHeaders: [(String, String)] = []
        if let createdSessionId {
            extraHeaders.append(("Mcp-Session-Id", createdSessionId))
        }
        if let origin = req.headers["origin"] {
            extraHeaders.append(("Access-Control-Allow-Origin", origin))
            extraHeaders.append(("Access-Control-Expose-Headers", "Mcp-Session-Id"))
        }

        if responses.isEmpty {
            sendHTTPResponse(
                connection: connection,
                status: "202 Accepted",
                contentType: nil,
                extraHeaders: extraHeaders,
                body: Data()
            )
            return
        }

        let payloadValue: JSONValue = isBatch ? .array(responses) : responses[0]
        guard let body = try? CDPCodec.encoder.encode(payloadValue) else {
            sendJSONError(connection: connection, status: "500 Internal Server Error", message: "Failed to encode JSON-RPC response")
            return
        }

        sendHTTPResponse(
            connection: connection,
            status: "200 OK",
            contentType: "application/json; charset=utf-8",
            extraHeaders: extraHeaders,
            body: body
        )
    }

    private func handleMCPGetSSE(req: HTTPRequest, connection: NWConnection, connId: UUID) {
        guard isAuthorized(req.headers) else {
            sendUnauthorized(connection: connection)
            return
        }

        let accept = req.headers["accept"]?.lowercased() ?? ""
        guard accept.contains("text/event-stream") else {
            sendHTTPResponse(
                connection: connection,
                status: "405 Method Not Allowed",
                contentType: "application/json; charset=utf-8",
                extraHeaders: [("Allow", "POST, DELETE, OPTIONS")],
                body: Data("{\"error\":\"GET /mcp requires Accept: text/event-stream\"}".utf8)
            )
            return
        }

        guard let sid = req.headers["mcp-session-id"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sid.isEmpty else {
            sendJSONError(connection: connection, status: "400 Bad Request", message: "Missing Mcp-Session-Id header")
            return
        }

        let registered = stateLock.withLock { state -> Bool in
            guard let session = state.sessions[sid] else { return false }
            session.lastActiveAt = Date()
            session.sseConnections[connId] = connection
            return true
        }
        guard registered else {
            sendJSONError(connection: connection, status: "404 Not Found", message: "Unknown or expired Mcp-Session-Id")
            return
        }

        var header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-cache, no-transform\r\nConnection: keep-alive\r\n"
        if let origin = req.headers["origin"] {
            header += "Access-Control-Allow-Origin: \(origin)\r\n"
        }
        header += "\r\n: connected\n\n"

        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            if error != nil {
                connection.cancel()
                self?.cleanupConnection(connId)
            }
        })
        drainSSEUntilClosed(connection: connection, connId: connId)
    }

    private func drainSSEUntilClosed(connection: NWConnection, connId: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            if isComplete || error != nil {
                connection.cancel()
                self?.cleanupConnection(connId)
            } else {
                self?.drainSSEUntilClosed(connection: connection, connId: connId)
            }
        }
    }

    private func handleMCPDelete(req: HTTPRequest, connection: NWConnection) {
        guard isAuthorized(req.headers) else {
            sendUnauthorized(connection: connection)
            return
        }
        guard let sid = req.headers["mcp-session-id"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sid.isEmpty else {
            sendJSONError(connection: connection, status: "400 Bad Request", message: "Missing Mcp-Session-Id header")
            return
        }

        let removed = stateLock.withLock { state -> SessionEntry? in
            state.sessions.removeValue(forKey: sid)
        }
        guard let removed else {
            sendJSONError(connection: connection, status: "404 Not Found", message: "Unknown or expired Mcp-Session-Id")
            return
        }

        removed.server.cancelAllWatchers()
        for sse in removed.sseConnections.values {
            sse.cancel()
        }
        removed.sseConnections.removeAll()

        sendHTTPResponse(
            connection: connection,
            status: "204 No Content",
            contentType: nil,
            body: Data()
        )
    }

    // MARK: - Session Management

    private func makeMCPServer(sessionId: String?) -> MCPServer {
        let policyProvider: @Sendable () -> MCPWorkspacePolicy = { [weak self] in
            self?.stateLock.withLock { $0.policy } ?? MCPWorkspacePolicy()
        }
        let sink: (@Sendable (JSONValue) -> Void)?
        if let sessionId {
            sink = { [weak self] notification in
                self?.broadcastNotification(notification, sessionId: sessionId)
            }
        } else {
            sink = { _ in }
        }
        return MCPServer(
            client: client,
            serverVersion: serverVersion,
            policyProvider: policyProvider,
            notificationSink: sink
        )
    }

    private func createSession() -> SessionEntry {
        let sid = UUID().uuidString.lowercased()
        let entry = SessionEntry(id: sid, server: makeMCPServer(sessionId: sid))

        let evicted = stateLock.withLock { state -> [SessionEntry] in
            let now = Date()
            var expired: [SessionEntry] = []
            for (key, existing) in state.sessions {
                if now.timeIntervalSince(existing.lastActiveAt) > Self.sessionIdleTTL {
                    expired.append(existing)
                    state.sessions.removeValue(forKey: key)
                }
            }
            if state.sessions.count >= Self.maxSessions {
                let oldest = state.sessions.values.sorted { $0.lastActiveAt < $1.lastActiveAt }
                let overflow = state.sessions.count - Self.maxSessions + 1
                for item in oldest.prefix(overflow) {
                    expired.append(item)
                    state.sessions.removeValue(forKey: item.id)
                }
            }
            state.sessions[sid] = entry
            return expired
        }

        for item in evicted {
            item.server.cancelAllWatchers()
            for sse in item.sseConnections.values {
                sse.cancel()
            }
        }
        return entry
    }

    private func lookupSession(_ sid: String) -> SessionEntry? {
        stateLock.withLock { state in
            guard let entry = state.sessions[sid] else { return nil }
            entry.lastActiveAt = Date()
            return entry
        }
    }

    private func broadcastNotification(_ notification: JSONValue, sessionId: String) {
        guard let data = try? CDPCodec.encoder.encode(notification),
              let jsonText = String(data: data, encoding: .utf8) else {
            return
        }
        let connections = stateLock.withLock { state -> [(UUID, NWConnection)] in
            guard let session = state.sessions[sessionId] else { return [] }
            return Array(session.sseConnections)
        }
        guard !connections.isEmpty else { return }

        let eventBytes = Data("event: message\ndata: \(jsonText)\n\n".utf8)
        for (connId, conn) in connections {
            conn.send(content: eventBytes, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    conn.cancel()
                    self?.cleanupConnection(connId)
                }
            })
        }
    }

    // MARK: - HTTP Response Helpers

    private func sendUnauthorized(connection: NWConnection) {
        sendHTTPResponse(
            connection: connection,
            status: "401 Unauthorized",
            contentType: "application/json; charset=utf-8",
            extraHeaders: [("WWW-Authenticate", "Bearer realm=\"castor\"")],
            body: Data("{\"error\":\"Unauthorized: invalid or missing Bearer token\"}".utf8)
        )
    }

    private func sendJSONError(connection: NWConnection, status: String, message: String) {
        let payload: JSONValue = .object(["error": .string(message)])
        let body = (try? CDPCodec.encoder.encode(payload)) ?? Data("{\"error\":\"Error\"}".utf8)
        sendHTTPResponse(
            connection: connection,
            status: status,
            contentType: "application/json; charset=utf-8",
            body: body
        )
    }

    private func sendHTTPResponse(
        connection: NWConnection,
        status: String,
        contentType: String?,
        extraHeaders: [(String, String)] = [],
        body: Data
    ) {
        var header = "HTTP/1.1 \(status)\r\n"
        if let contentType {
            header += "Content-Type: \(contentType)\r\n"
        }
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "\r\n"

        var responseData = Data(header.utf8)
        responseData.append(body)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
