import CastorMCP
import CastorProtocol
import Foundation

public final class InProcessCDPClient: CDPClientProtocol, @unchecked Sendable {
    private weak var daemon: DaemonService?

    public init(daemon: DaemonService) {
        self.daemon = daemon
    }

    public func call(method: String, params: JSONValue? = nil, timeoutSec: Double = 30.0) async throws -> CDPResponse {
        _ = timeoutSec
        guard let daemon else {
            throw CastorError(code: .daemonUnavailable, message: "Daemon is unavailable")
        }
        let req = CDPRequest(id: UUID().uuidString, method: method, params: params)
        let action = await daemon.handleRequest(req)
        switch action {
        case .response(let response):
            return response
        case .subscribe(let initialResponse, _):
            return initialResponse
        }
    }

    public func subscribe(taskId: String? = nil, onEvent: @escaping @Sendable (CDPEvent) async -> Void) async throws {
        guard let daemon else {
            throw CastorError(code: .daemonUnavailable, message: "Daemon is unavailable")
        }
        let params: JSONValue? = taskId.map { .object(["taskId": .string($0)]) }
        let req = CDPRequest(id: UUID().uuidString, method: "task.subscribe", params: params)
        let action = await daemon.handleRequest(req)
        switch action {
        case .response(let response):
            if let err = response.error {
                throw err
            }
        case .subscribe(let initialResponse, let stream):
            if let err = initialResponse.error {
                throw err
            }
            for await event in stream {
                if Task.isCancelled { break }
                await onEvent(event)
            }
        }
    }
}
