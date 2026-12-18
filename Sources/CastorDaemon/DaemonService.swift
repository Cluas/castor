import CastorProtocol
import Foundation
import os

public final class DaemonService: @unchecked Sendable {
    public static let version = CastorVersion.current

    public let socketURL: URL
    public let scheduler: SlotScheduler
    public let supervisor: TaskSupervisor

    private let store: any CastorStoring
    private let ax: any AXDriving
    private let daemonVersion: String
    private let startedAt: Date
    private var server: UnixSocketServer?

    private struct CachedModelEntry: Sendable {
        var models: [String]
        var currentModel: String?
        var fetchedAt: Date
    }

    private struct ModelCacheState: Sendable {
        var byAccount: [String: CachedModelEntry] = [:]
    }

    private static let fallbackModels: [String] = ["Pro", "Thinking", "Fast"]
    private static let modelCacheTTL: TimeInterval = 300
    private let modelCacheLock = OSAllocatedUnfairLock(initialState: ModelCacheState())

    private struct LifecycleState: Sendable {
        var started = false
        var stopped = false
        var stopContinuations: [CheckedContinuation<Void, Never>] = []
    }
    private let lifecycleLock = OSAllocatedUnfairLock(initialState: LifecycleState())

    public init(
        store: any CastorStoring,
        ax: any AXDriving,
        socketURL: URL = CastorPaths.socketPath(),
        supervisorConfig: TaskSupervisorConfig = TaskSupervisorConfig(),
        daemonVersion: String = DaemonService.version
    ) {
        self.store = store
        self.ax = ax
        self.socketURL = socketURL
        self.daemonVersion = daemonVersion
        self.startedAt = Date()
        let scheduler = SlotScheduler(
            store: store,
            ax: ax,
            defaultReserveDurationSec: supervisorConfig.reserveDurationSec
        )
        self.scheduler = scheduler
        self.supervisor = TaskSupervisor(
            store: store,
            ax: ax,
            scheduler: scheduler,
            config: supervisorConfig
        )
    }

    public func start() async throws {
        let shouldStart = lifecycleLock.withLock { state -> Bool in
            if state.started && !state.stopped { return false }
            state.started = true
            state.stopped = false
            return true
        }
        guard shouldStart else { return }

        await supervisor.start()

        let socketServer = UnixSocketServer(socketURL: socketURL) { [weak self] request in
            guard let self else {
                return .response(CDPResponse(
                    id: request.id,
                    error: CastorError(code: .daemonUnavailable, message: "Daemon is shutting down")
                ))
            }
            return await self.handleRequest(request)
        }
        self.server = socketServer
        do {
            try socketServer.start()
        } catch {
            await supervisor.stop()
            lifecycleLock.withLock { state in
                state.started = false
                state.stopped = true
            }
            throw error
        }
    }

    public func stop() async {
        let continuations: [CheckedContinuation<Void, Never>] = lifecycleLock.withLock { state in
            if state.stopped { return [] }
            state.stopped = true
            let conts = state.stopContinuations
            state.stopContinuations.removeAll()
            return conts
        }

        if let server {
            await server.stop()
            self.server = nil
        }
        await supervisor.stop()

        for cont in continuations {
            cont.resume()
        }
    }

    public func waitUntilStopped() async {
        let alreadyStopped = lifecycleLock.withLock { $0.stopped }
        if alreadyStopped { return }

        await withCheckedContinuation { continuation in
            let resumeNow = lifecycleLock.withLock { state -> Bool in
                if state.stopped { return true }
                state.stopContinuations.append(continuation)
                return false
            }
            if resumeNow {
                continuation.resume()
            }
        }
    }

    // MARK: - CDP/1 RPC Dispatcher (All 12 Methods)

    public func handleRequest(_ request: CDPRequest) async -> ServerResponseAction {
        do {
            switch request.method {
            case "daemon.health":
                let health = try await handleDaemonHealth()
                return .response(try okResponse(id: request.id, value: health))

            case "mount.resolve":
                let params = try decodeRequiredParams(MountResolveParams.self, from: request.params)
                let trimmed = params.dir.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw CastorError(code: .invalidArgs, message: "dir must not be empty")
                }
                let result = try await ax.resolveMount(targetDir: trimmed)
                return .response(try okResponse(id: request.id, value: result))

            case "models.list":
                let params = try decodeOptionalParams(ModelListParams.self, from: request.params)
                let result = await handleModelsList(refresh: params?.refresh ?? false)
                return .response(try okResponse(id: request.id, value: result))

            case "pool.status":
                let result = try await scheduler.status()
                return .response(try okResponse(id: request.id, value: result))

            case "pool.prepare":
                let params = try decodePoolPrepareParams(request.params)
                let result = try await scheduler.preparePool(dir: params.dir, count: params.count)
                return .response(try okResponse(id: request.id, value: result))

            case "pool.prune":
                let params = try decodePoolPruneParams(request.params)
                let result = try await scheduler.prunePool(params: params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.submit":
                let params = try decodeRequiredParams(TaskSubmitParams.self, from: request.params)
                let result = try await supervisor.submit(params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.followup":
                let params = try decodeRequiredParams(TaskFollowupParams.self, from: request.params)
                let result = try await supervisor.followup(params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.steer":
                let params = try decodeRequiredParams(TaskSteerParams.self, from: request.params)
                let result = try await supervisor.steer(params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.cancel":
                let params = try decodeRequiredParams(TaskCancelParams.self, from: request.params)
                let result = try await supervisor.cancel(params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.get":
                let params = try decodeRequiredParams(TaskGetParams.self, from: request.params)
                let result = try await supervisor.get(params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.list":
                let params = try decodeTaskListParams(request.params)
                let result = try await supervisor.list(params)
                return .response(try okResponse(id: request.id, value: result))

            case "task.subscribe":
                let params = try decodeTaskSubscribeParams(request.params)
                let stream = await supervisor.subscribe(taskId: params.taskId)
                let initial = CDPResponse(
                    id: request.id,
                    result: .object(["subscribed": .bool(true)])
                )
                return .subscribe(initialResponse: initial, stream: stream)

            default:
                throw CastorError(
                    code: .invalidArgs,
                    message: "Unknown CDP/1 method: \(request.method)"
                )
            }
        } catch let castorErr as CastorError {
            return .response(CDPResponse(id: request.id, error: castorErr))
        } catch let decodeErr as DecodingError {
            return .response(CDPResponse(
                id: request.id,
                error: CastorError(
                    code: .invalidArgs,
                    message: "Invalid params for \(request.method): \(decodeErr.localizedDescription)"
                )
            ))
        } catch {
            return .response(CDPResponse(
                id: request.id,
                error: CastorError(code: .internalError, message: error.localizedDescription)
            ))
        }
    }

    private func handleDaemonHealth() async throws -> DaemonHealthResult {
        let sys = await ax.systemState()
        let activeCount = await supervisor.activeTaskCount()
        let alias = sys.activeUserAlias ?? "default"
        let slots = (try? await store.listSlots(accountAlias: alias)) ?? []
        let idleCount = slots.filter { $0.status == .idle }.count

        return DaemonHealthResult(
            daemonVersion: daemonVersion,
            pid: ProcessInfo.processInfo.processIdentifier,
            uptimeSec: Date().timeIntervalSince(startedAt),
            tccTrusted: sys.tccTrusted,
            geminiInstalled: sys.geminiInstalled,
            geminiRunning: sys.geminiRunning,
            screenLocked: sys.screenLocked,
            displayAsleep: sys.displayAsleep,
            activeUserAlias: sys.activeUserAlias,
            connectedFolders: sys.connectedFolders,
            activeTaskCount: activeCount,
            idleSlotCount: idleCount
        )
    }

    private func handleModelsList(refresh: Bool) async -> ModelListResult {
        let sys = await ax.systemState()
        let accountKey = sys.activeUserAlias ?? "default"

        if !refresh, let cached = cachedModels(for: accountKey, allowExpired: false) {
            return ModelListResult(models: cached.models, currentModel: cached.currentModel, source: "live")
        }

        let activeCount = await supervisor.activeTaskCount()
        if activeCount > 0 {
            if let stale = cachedModels(for: accountKey, allowExpired: true) {
                return ModelListResult(models: stale.models, currentModel: stale.currentModel, source: "live")
            }
            let current = (sys.tccTrusted && sys.geminiRunning) ? ((try? await ax.readModel()) ?? nil) : nil
            return ModelListResult(
                models: Self.mergeFallbackModels(current: current),
                currentModel: current,
                source: "fallback"
            )
        }

        if sys.tccTrusted && sys.geminiRunning && !sys.screenLocked && !sys.displayAsleep {
            if let live = try? await ax.listModels() {
                let normalized = Self.dedupeModels(live.models)
                if !normalized.isEmpty {
                    let entry = CachedModelEntry(models: normalized, currentModel: live.currentModel, fetchedAt: Date())
                    modelCacheLock.withLock { state in
                        state.byAccount[accountKey] = entry
                    }
                    return ModelListResult(models: normalized, currentModel: live.currentModel, source: "live")
                }
            }
        }

        if let stale = cachedModels(for: accountKey, allowExpired: true) {
            return ModelListResult(models: stale.models, currentModel: stale.currentModel, source: "live")
        }

        let current = (sys.tccTrusted && sys.geminiRunning) ? ((try? await ax.readModel()) ?? nil) : nil
        return ModelListResult(
            models: Self.mergeFallbackModels(current: current),
            currentModel: current,
            source: "fallback"
        )
    }

    private func cachedModels(for accountKey: String, allowExpired: Bool) -> CachedModelEntry? {
        let now = Date()
        return modelCacheLock.withLock { state in
            guard let entry = state.byAccount[accountKey], !entry.models.isEmpty else {
                return nil
            }
            if allowExpired || now.timeIntervalSince(entry.fetchedAt) < Self.modelCacheTTL {
                return entry
            }
            return nil
        }
    }

    private static func dedupeModels(_ models: [String]) -> [String] {
        var result: [String] = []
        var seenLower = Set<String>()
        for raw in models {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seenLower.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func mergeFallbackModels(current: String?) -> [String] {
        var combined: [String] = []
        if let current = current?.trimmingCharacters(in: .whitespacesAndNewlines), !current.isEmpty {
            combined.append(current)
        }
        combined.append(contentsOf: fallbackModels)
        return dedupeModels(combined)
    }

    private func decodeOptionalParams<T: Decodable>(_ type: T.Type, from raw: JSONValue?) throws -> T? {
        guard let raw, raw != .null else { return nil }
        return try raw.decode(T.self)
    }

    private func okResponse<T: Encodable>(id: String, value: T) throws -> CDPResponse {
        CDPResponse(id: id, result: try JSONValue.encodeToValue(value))
    }

    private func decodeRequiredParams<T: Decodable>(_ type: T.Type, from params: JSONValue?) throws -> T {
        guard let params else {
            throw CastorError(code: .invalidArgs, message: "Missing required params")
        }
        return try params.decode(type)
    }

    private func decodePoolPrepareParams(_ params: JSONValue?) throws -> PoolPrepareParams {
        guard let params else {
            throw CastorError(code: .invalidArgs, message: "Missing required params")
        }
        if let decoded = try? params.decode(PoolPrepareParams.self) {
            return decoded
        }
        guard let obj = params.objectValue, let dir = obj["dir"]?.stringValue else {
            throw CastorError(code: .invalidArgs, message: "pool.prepare requires dir")
        }
        let count = obj["count"]?.intValue.map(Int.init) ?? 1
        return PoolPrepareParams(dir: dir, count: count)
    }

    private func decodePoolPruneParams(_ params: JSONValue?) throws -> PoolPruneParams {
        guard let params, params != .null else {
            return PoolPruneParams()
        }
        if let decoded = try? params.decode(PoolPruneParams.self) {
            return decoded
        }
        guard let obj = params.objectValue else {
            throw CastorError(code: .invalidArgs, message: "pool.prune params must be a JSON object")
        }
        let keepPerMount = obj["keepPerMount"]?.intValue.map(Int.init) ?? 3
        let dryRun = obj["dryRun"]?.boolValue ?? true
        let convIds = obj["convIds"]?.arrayValue?.compactMap(\.stringValue)
        return PoolPruneParams(keepPerMount: keepPerMount, dryRun: dryRun, convIds: convIds)
    }

    private func decodeTaskListParams(_ params: JSONValue?) throws -> TaskListParams {
        guard let params, params != .null else {
            return TaskListParams()
        }
        if let decoded = try? params.decode(TaskListParams.self) {
            return decoded
        }
        guard let obj = params.objectValue else {
            throw CastorError(code: .invalidArgs, message: "task.list params must be a JSON object")
        }
        let includeFinished = obj["includeFinished"]?.boolValue ?? false
        let limit = obj["limit"]?.intValue.map(Int.init) ?? 50
        return TaskListParams(includeFinished: includeFinished, limit: limit)
    }

    private func decodeTaskSubscribeParams(_ params: JSONValue?) throws -> TaskSubscribeParams {
        guard let params, params != .null else {
            return TaskSubscribeParams()
        }
        if let decoded = try? params.decode(TaskSubscribeParams.self) {
            return decoded
        }
        guard let obj = params.objectValue else {
            throw CastorError(code: .invalidArgs, message: "task.subscribe params must be a JSON object")
        }
        return TaskSubscribeParams(taskId: obj["taskId"]?.stringValue)
    }
}
