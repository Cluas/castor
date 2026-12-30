import Foundation
import CastorProtocol

public struct MCPWorkspacePolicy: Sendable, Equatable {
    public var allowedFolders: [String]?
    public var defaultWorkspaceDir: String?

    public init(allowedFolders: [String]? = nil, defaultWorkspaceDir: String? = nil) {
        self.allowedFolders = allowedFolders
        self.defaultWorkspaceDir = defaultWorkspaceDir
    }
}

public final class MCPServer: @unchecked Sendable {
    public static let supportedProtocolVersions = [
        "2024-11-05",
        "2025-11-25",
        "2026-07-28",
    ]

    public let client: any CDPClientProtocol
    public let serverVersion: String

    private let input: FileHandle
    private let output: FileHandle
    private let policyProvider: (@Sendable () -> MCPWorkspacePolicy)?
    private let notificationSink: (@Sendable (JSONValue) -> Void)?
    private let outputLock = NSLock()
    private let stateLock = NSLock()

    private var negotiatedProtocolVersion: String = "2024-11-05"
    private var clientSupportsElicitation: Bool = false
    private var mcpTasks: [String: MCPTaskMeta] = [:]
    private var backgroundWatchers: [String: Task<Void, Never>] = [:]

    private struct MCPTaskMeta: Sendable {
        var taskId: String
        var ttlMs: Int64
        var pollIntervalMs: Int64
        var createdAt: Date
        var lastUpdatedAt: Date
        var lastMCPStatus: String
        var progressToken: JSONValue?
        var protocolVersion: String
    }

    private struct RPCError: Error, Sendable {
        let code: Int
        let message: String
        let data: JSONValue?

        init(_ code: Int, _ message: String, data: JSONValue? = nil) {
            self.code = code
            self.message = message
            self.data = data
        }
    }

    public init(
        client: any CDPClientProtocol,
        input: FileHandle = .standardInput,
        output: FileHandle = .standardOutput,
        serverVersion: String = CastorVersion.current,
        policyProvider: (@Sendable () -> MCPWorkspacePolicy)? = nil,
        notificationSink: (@Sendable (JSONValue) -> Void)? = nil
    ) {
        self.client = client
        self.input = input
        self.output = output
        self.serverVersion = serverVersion
        self.policyProvider = policyProvider
        self.notificationSink = notificationSink
    }

    public func run() async {
        let lines = AsyncStream<Data> { continuation in
            let queue = DispatchQueue(label: "dev.castor.mcp.stdin-reader")
            queue.async {
                var buffer = Data()
                let fd = self.input.fileDescriptor
                var chunk = [UInt8](repeating: 0, count: 4096)

                while true {
                    let n = Darwin.read(fd, &chunk, chunk.count)
                    if n > 0 {
                        buffer.append(contentsOf: chunk[0..<n])
                        while let nl = buffer.firstIndex(of: 0x0A) {
                            let line = Data(buffer[..<nl])
                            buffer.removeSubrange(...nl)
                            if !line.isEmpty {
                                continuation.yield(line)
                            }
                        }
                    } else if n == 0 {
                        if !buffer.isEmpty {
                            continuation.yield(buffer)
                        }
                        break
                    } else {
                        if errno == EINTR { continue }
                        break
                    }
                }
                continuation.finish()
            }
        }

        await withTaskGroup(of: Void.self) { group in
            for await line in lines {
                if Self.isInitializeLine(line) {
                    await self.handleLine(line)
                } else {
                    group.addTask {
                        await self.handleLine(line)
                    }
                }
            }
            await group.waitForAll()
        }

        cancelAllWatchers()
    }

    private static func isInitializeLine(_ line: Data) -> Bool {
        guard let msg = try? CDPCodec.decoder.decode(JSONValue.self, from: line),
              msg["method"]?.stringValue == "initialize" else {
            return false
        }
        return true
    }

    public func cancelAllWatchers() {
        let watchers = stateLock.withLock { () -> [Task<Void, Never>] in
            let all = Array(backgroundWatchers.values)
            backgroundWatchers.removeAll()
            return all
        }
        for w in watchers {
            w.cancel()
        }
    }

    public func handleLine(_ lineData: Data) async {
        let trimmed = String(data: lineData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { return }

        guard let rawData = trimmed.data(using: .utf8),
              let message = try? CDPCodec.decoder.decode(JSONValue.self, from: rawData) else {
            sendError(id: .null, code: -32700, message: "Parse error: invalid JSON")
            return
        }

        if let response = await handleRequestMessage(message) {
            writeJSONLine(response)
        }
    }

    /// Processes one decoded JSON-RPC 2.0 request/notification object.
    /// Returns `nil` for notifications (no `id`), or the JSON-RPC response payload.
    public func handleRequestMessage(_ message: JSONValue) async -> JSONValue? {
        guard let obj = message.objectValue else {
            return makeErrorResponse(id: .null, code: -32600, message: "Invalid Request: expected JSON object")
        }

        let id = obj["id"]
        guard let method = obj["method"]?.stringValue, !method.isEmpty else {
            if let id {
                return makeErrorResponse(id: id, code: -32600, message: "Invalid Request: missing 'method'")
            }
            return nil
        }

        let params = obj["params"]
        if id == nil {
            // Notifications never receive a JSON-RPC response.
            return nil
        }

        let requestId = id!
        do {
            let result = try await dispatchMethod(method: method, params: params)
            return makeResultResponse(id: requestId, result: result)
        } catch let rpcErr as RPCError {
            return makeErrorResponse(id: requestId, code: rpcErr.code, message: rpcErr.message, data: rpcErr.data)
        } catch let castorErr as CastorError {
            let errData = try? JSONValue.encodeToValue(castorErr)
            return makeErrorResponse(
                id: requestId,
                code: -32000,
                message: "\(castorErr.code.rawValue): \(castorErr.message)",
                data: errData
            )
        } catch {
            return makeErrorResponse(id: requestId, code: -32603, message: "Internal error: \(error.localizedDescription)")
        }
    }

    // MARK: - Method Routing

    private func dispatchMethod(method: String, params: JSONValue?) async throws -> JSONValue {
        let era = effectiveProtocolVersion(for: method, params: params)

        switch method {
        case "initialize":
            return try handleInitialize(params: params)

        case "ping":
            var payload: [String: JSONValue] = [:]
            attachServerInfoMetaIfNeeded(&payload, era: era)
            return .object(payload)

        case "server/discover":
            return handleServerDiscover()

        case "tools/list":
            var payload: [String: JSONValue] = [
                "tools": .array(toolDefinitions()),
            ]
            attachServerInfoMetaIfNeeded(&payload, era: era)
            return .object(payload)

        case "tools/call":
            return try await handleToolsCall(params: params, era: era)

        case "tasks/get":
            return try await handleTasksGet(params: params, era: era)

        case "tasks/result":
            return try await handleTasksResult(params: params, era: era)

        case "tasks/list":
            return try await handleTasksList(params: params, era: era)

        case "tasks/cancel":
            return try await handleTasksCancel(params: params, era: era)

        case "tasks/update":
            return try await handleTasksUpdate(params: params, era: era)

        default:
            throw RPCError(-32601, "Method not found: \(method)")
        }
    }

    // MARK: - Protocol Negotiation & Discovery

    private func effectiveProtocolVersion(for method: String, params: JSONValue?) -> String {
        if method == "server/discover" {
            return "2026-07-28"
        }
        if let metaVer = params?["_meta"]?["io.modelcontextprotocol/protocolVersion"]?.stringValue,
           Self.supportedProtocolVersions.contains(metaVer) {
            return metaVer
        }
        return stateLock.withLock { negotiatedProtocolVersion }
    }

    private func serverInfoJSON() -> JSONValue {
        .object([
            "name": .string("castor"),
            "version": .string(serverVersion),
        ])
    }

    private func attachServerInfoMetaIfNeeded(_ dict: inout [String: JSONValue], era: String) {
        guard era == "2026-07-28" else { return }
        var meta = dict["_meta"]?.objectValue ?? [:]
        meta["io.modelcontextprotocol/serverInfo"] = serverInfoJSON()
        dict["_meta"] = .object(meta)
    }

    private func capabilitiesJSON(for era: String) -> JSONValue {
        let tasksCap: JSONValue = .object([
            "list": .object([:]),
            "cancel": .object([:]),
            "requests": .object([
                "tools": .object([
                    "call": .object([:]),
                ]),
            ]),
        ])

        var caps: [String: JSONValue] = [
            "tools": .object(["listChanged": .bool(false)]),
        ]

        if era == "2025-11-25" {
            caps["tasks"] = tasksCap
        } else if era == "2026-07-28" {
            caps["tasks"] = tasksCap
            caps["extensions"] = .object([
                "io.modelcontextprotocol/tasks": .object([
                    "list": .object([:]),
                    "cancel": .object([:]),
                    "update": .object([:]),
                    "requests": .object([
                        "tools": .object([
                            "call": .object([:]),
                        ]),
                    ]),
                ]),
            ])
        }

        return .object(caps)
    }

    private func handleInitialize(params: JSONValue?) throws -> JSONValue {
        if let params, params.objectValue == nil {
            throw RPCError(-32602, "Invalid params: expected object for initialize")
        }
        let requested = params?["protocolVersion"]?.stringValue
        let chosen: String
        if let requested, Self.supportedProtocolVersions.contains(requested) {
            chosen = requested
        } else {
            chosen = "2025-11-25"
        }
        let supportsElicitation = (params?["capabilities"]?["elicitation"]?.objectValue != nil)

        stateLock.withLock {
            negotiatedProtocolVersion = chosen
            clientSupportsElicitation = supportsElicitation
        }

        var response: [String: JSONValue] = [
            "protocolVersion": .string(chosen),
            "capabilities": capabilitiesJSON(for: chosen),
            "serverInfo": serverInfoJSON(),
        ]
        attachServerInfoMetaIfNeeded(&response, era: chosen)
        return .object(response)
    }

    private func handleServerDiscover() -> JSONValue {
        let era = "2026-07-28"
        return .object([
            "protocolVersion": .string(era),
            "serverInfo": serverInfoJSON(),
            "capabilities": capabilitiesJSON(for: era),
            "tools": .array(toolDefinitions()),
            "_meta": .object([
                "io.modelcontextprotocol/serverInfo": serverInfoJSON(),
                "io.modelcontextprotocol/protocolVersion": .string(era),
            ]),
        ])
    }

    // MARK: - Tool Schemas

    private func currentPolicy() -> MCPWorkspacePolicy {
        policyProvider?() ?? MCPWorkspacePolicy()
    }

    private func toolDefinitions() -> [JSONValue] {
        let policy = currentPolicy()
        let allowed = policy.allowedFolders
        let defaultDir = policy.defaultWorkspaceDir?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDefaultDir = (defaultDir?.isEmpty == false)

        let workspaceHint: String = {
            var parts: [String] = []
            if let allowed {
                if allowed.isEmpty {
                    parts.append("No host folders are currently allowed for LAN access.")
                } else {
                    parts.append("Allowed host directories: \(allowed.joined(separator: ", ")).")
                }
            }
            if let defaultDir, !defaultDir.isEmpty {
                parts.append("Omit `dir` to use default workspace `\(defaultDir)`.")
            }
            return parts.isEmpty ? "" : " " + parts.joined(separator: " ")
        }()

        let dispatchRequired: [JSONValue] = hasDefaultDir ? [.string("brief")] : [.string("dir"), .string("brief")]
        let followupRequired: [JSONValue] = hasDefaultDir
            ? [.string("conv_id"), .string("text")]
            : [.string("conv_id"), .string("dir"), .string("text")]

        return [
            .object([
                "name": .string("dispatch"),
                "description": .string("Dispatch a new task to Gemini.app Task mode via Castor daemon (CTP/1)." + workspaceHint),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "dir": .object(["type": .string("string"), "description": .string(hasDefaultDir ? "Target host project directory path (optional; defaults to \(defaultDir!))." : "Target project directory path.")]),
                        "brief": .object(["type": .string("string"), "description": .string("Full task specification written to brief.md.")]),
                        "model": .object(["type": .string("string"), "description": .string("Optional model name override.")]),
                        "conv_title": .object(["type": .string("string"), "description": .string("Optional conversation title.")]),
                        "background": .object(["type": .string("boolean"), "description": .string("If true, return immediately after submission.")]),
                        "timeout": .object(["type": .string("number"), "description": .string("Task timeout in seconds (> 0).")]),
                        "timeout_min": .object(["type": .string("number"), "description": .string("Task timeout in minutes (> 0).")]),
                        "wait_seconds": .object(["type": .string("number"), "description": .string("Max seconds to wait synchronously (> 0).")]),
                        "allow_folder_menu": .object(["type": .string("boolean"), "description": .string("Allow creating a new conversation via folder menu.")]),
                        "ephemeral": .object(["type": .string("boolean"), "description": .string("If true, automatically retire and delete the Gemini.app conversation after task completion.")]),
                        "account": .object(["type": .string("string"), "description": .string("Optional target Gemini account alias/nickname or 'auto' (default adaptive routing & failover).")]),
                    ]),
                    "required": .array(dispatchRequired),
                ]),
            ]),
            .object([
                "name": .string("followup"),
                "description": .string("Send a follow-up task to an existing Gemini.app conversation." + workspaceHint),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "conv_id": .object(["type": .string("string"), "description": .string("Existing Gemini conversation ID.")]),
                        "dir": .object(["type": .string("string"), "description": .string(hasDefaultDir ? "Target host project directory path (optional; defaults to \(defaultDir!))." : "Target project directory path.")]),
                        "text": .object(["type": .string("string"), "description": .string("Follow-up instructions.")]),
                        "model": .object(["type": .string("string"), "description": .string("Optional model name override.")]),
                        "background": .object(["type": .string("boolean"), "description": .string("If true, return immediately after submission.")]),
                        "timeout": .object(["type": .string("number"), "description": .string("Task timeout in seconds (> 0).")]),
                        "timeout_min": .object(["type": .string("number"), "description": .string("Task timeout in minutes (> 0).")]),
                        "wait_seconds": .object(["type": .string("number"), "description": .string("Max seconds to wait synchronously (> 0).")]),
                    ]),
                    "required": .array(followupRequired),
                ]),
            ]),
            .object([
                "name": .string("steer"),
                "description": .string("Send a mid-task steering instruction or answer to an active task."),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "task_id": .object(["type": .string("string"), "description": .string("Active task ID.")]),
                        "text": .object(["type": .string("string"), "description": .string("Steering instruction or answer text.")]),
                    ]),
                    "required": .array([.string("task_id"), .string("text")]),
                ]),
            ]),
            .object([
                "name": .string("cancel"),
                "description": .string("Cancel a running or queued Castor task."),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "task_id": .object(["type": .string("string"), "description": .string("Task ID to cancel.")]),
                    ]),
                    "required": .array([.string("task_id")]),
                ]),
            ]),
            .object([
                "name": .string("status"),
                "description": .string("Get status of a specific task (by task_id) or list tasks."),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "task_id": .object(["type": .string("string"), "description": .string("Optional task ID to inspect.")]),
                        "include_finished": .object(["type": .string("boolean"), "description": .string("Include terminal tasks when listing.")]),
                        "limit": .object(["type": .string("integer"), "description": .string("Max tasks to list (> 0).")]),
                    ]),
                ]),
            ]),
            .object([
                "name": .string("pool_status"),
                "description": .string("Inspect the Gemini.app conversation slot pool and signed-in multi-account status."),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([:]),
                ]),
            ]),
            .object([
                "name": .string("switch_account"),
                "description": .string("Safely switch Gemini.app to another signed-in Google account (by alias like 'user2' or custom nickname). Waits cleanly for active tasks to drain by default instead of interrupting execution."),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account": .object(["type": .string("string"), "description": .string("Target account alias (e.g. 'user2') or custom nickname.")]),
                        "wait_for_idle": .object(["type": .string("boolean"), "description": .string("If true (default), queue safe drain switch when active account has running tasks.")]),
                    ]),
                    "required": .array([.string("account")]),
                ]),
            ]),
            .object([
                "name": .string("respond"),
                "description": .string("Answer a pending Gemini confirmation card reported by status(task_id) (for example folder access or a tool confirmation). Show the question to the user first; pass choice='allow', 'deny', or the exact card button label. Permanent 'always' folder approvals require Castor Console, CLI `castor respond --choice always`, or MCP elicitation."),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "task_id": .object(["type": .string("string"), "description": .string("Task ID waiting for confirmation.")]),
                        "choice": .object(["type": .string("string"), "description": .string("allow, deny, or an explicit button label from pending_confirmation.options.")]),
                        "confirmation_id": .object(["type": .string("string"), "description": .string("Optional pending_confirmation.id guard to avoid answering a different prompt.")]),
                    ]),
                    "required": .array([.string("task_id"), .string("choice")]),
                ]),
            ]),
        ]
    }

    // MARK: - tools/call

    private func handleToolsCall(params: JSONValue?, era: String) async throws -> JSONValue {
        guard let paramsObj = params?.objectValue else {
            throw RPCError(-32602, "Invalid params: expected object for tools/call")
        }
        guard let toolName = paramsObj["name"]?.stringValue, !toolName.isEmpty else {
            throw RPCError(-32602, "Invalid params: missing or empty tool 'name'")
        }

        let arguments: [String: JSONValue]
        if let rawArgs = paramsObj["arguments"] {
            guard let dict = rawArgs.objectValue else {
                throw RPCError(-32602, "Invalid params: 'arguments' must be an object")
            }
            arguments = dict
        } else {
            arguments = [:]
        }

        let meta = paramsObj["_meta"]?.objectValue
        let progressToken = meta?["progressToken"]
        let taskRequestParam = paramsObj["task"] ?? meta?["io.modelcontextprotocol/tasks"]
        let isMCPTaskCall = taskRequestParam != nil

        switch toolName {
        case "dispatch":
            return try await handleToolDispatch(
                arguments: arguments,
                progressToken: progressToken,
                taskParam: isMCPTaskCall ? taskRequestParam : nil,
                era: era
            )
        case "followup":
            return try await handleToolFollowup(
                arguments: arguments,
                progressToken: progressToken,
                taskParam: isMCPTaskCall ? taskRequestParam : nil,
                era: era
            )
        case "steer":
            return try await handleToolSteer(arguments: arguments, era: era)
        case "cancel":
            return try await handleToolCancel(arguments: arguments, era: era)
        case "status":
            return try await handleToolStatus(arguments: arguments, era: era)
        case "pool_status":
            return try await handleToolPoolStatus(arguments: arguments, era: era)
        case "switch_account":
            return try await handleToolSwitchAccount(arguments: arguments, era: era)
        case "respond":
            return try await handleToolRespond(arguments: arguments, era: era)
        default:
            throw RPCError(-32602, "Invalid params: unknown tool '\(toolName)'")
        }
    }

    // MARK: - Individual Tool Handlers

    private func resolveToolDir(arguments: [String: JSONValue], policy: MCPWorkspacePolicy) throws -> String {
        if let explicit = try optionalNonEmptyString(arguments, key: "dir") {
            return explicit
        }
        if let def = policy.defaultWorkspaceDir?.trimmingCharacters(in: .whitespacesAndNewlines), !def.isEmpty {
            return def
        }
        throw RPCError(-32602, "Invalid params: missing required string 'dir'")
    }

    private func validateDirectoryPolicy(_ dir: String, policy: MCPWorkspacePolicy) -> CastorError? {
        guard let allowed = policy.allowedFolders else { return nil }
        if allowed.isEmpty {
            return CastorError(
                code: .unmountedDir,
                message: "No LAN workspaces are enabled on the Castor host.",
                remediation: "Open Castor on the host Mac → Integrations → LAN Access and allow at least one folder."
            )
        }
        if !LANConfigStore.isPathAllowed(dir, allowedFolders: allowed) {
            return CastorError(
                code: .unmountedDir,
                message: "Directory '\(dir)' is not in the allowed LAN workspace list.",
                remediation: "Allowed host folders: \(allowed.joined(separator: ", "))"
            )
        }
        return nil
    }

    private func ensureTaskAccessibleInPolicy(_ taskId: String) async throws -> CastorError? {
        let policy = currentPolicy()
        guard let allowed = policy.allowedFolders else { return nil }
        let detail: TaskDetailResult = try await client.callTyped(
            method: "task.get",
            params: TaskGetParams(taskId: taskId),
            timeoutSec: 15.0
        )
        if !LANConfigStore.isPathAllowed(detail.task.projectDir, allowedFolders: allowed) {
            return CastorError(code: .notFound, message: "Task \(taskId) is not accessible in LAN scope.")
        }
        return nil
    }

    private func handleToolDispatch(
        arguments: [String: JSONValue],
        progressToken: JSONValue?,
        taskParam: JSONValue?,
        era: String
    ) async throws -> JSONValue {
        let policy = currentPolicy()
        let dir = try resolveToolDir(arguments: arguments, policy: policy)
        let brief: String
        if arguments["brief"] != nil {
            brief = try requireNonEmptyString(arguments, key: "brief")
        } else if arguments["prompt"] != nil {
            brief = try requireNonEmptyString(arguments, key: "prompt")
        } else {
            throw RPCError(-32602, "Invalid params: missing required string 'brief'")
        }

        if let policyErr = validateDirectoryPolicy(dir, policy: policy) {
            return makeToolErrorResult(policyErr, era: era)
        }

        let model = try optionalNonEmptyString(arguments, key: "model")
        let convTitle = try optionalNonEmptyString(arguments, key: "conv_title")
        let background = try optionalBool(arguments, key: "background") ?? false
        let allowFolderMenu = try optionalBool(arguments, key: "allow_folder_menu")
        let ephemeral = try optionalBool(arguments, key: "ephemeral")
        let account = try optionalNonEmptyString(arguments, key: "account")

        let timeoutSec = try parseTimeoutSeconds(arguments: arguments)
        let waitSec = try optionalPositiveNumber(arguments, key: "wait_seconds")

        let submitParams = TaskSubmitParams(
            dir: dir,
            briefText: brief,
            model: model,
            timeoutSec: timeoutSec,
            convTitle: convTitle,
            allowFolderMenu: allowFolderMenu,
            ephemeral: ephemeral,
            account: account
        )

        do {
            let submitRes: TaskSubmitResult = try await client.callTyped(
                method: "task.submit",
                params: submitParams,
                timeoutSec: 60.0
            )
            let task = submitRes.task

            if let taskParam {
                return createMCPTaskResult(
                    task: task,
                    taskParam: taskParam,
                    progressToken: progressToken,
                    era: era
                )
            }

            if background {
                return makeToolSuccessResult(
                    text: "Dispatched task \(task.taskId) (phase: \(task.phase.rawValue))\nTip: run `castor wait \(task.taskId) --after-event 0 --json` in background to wake automatically on progress, needs_attention, or completion without timers or polling.",
                    structured: try JSONValue.encodeToValue(submitRes),
                    era: era
                )
            }

            let effectiveWait = waitSec ?? timeoutSec ?? task.timeoutSec
            let detail = try await waitForTaskCompletion(
                taskId: task.taskId,
                waitSec: effectiveWait,
                progressToken: progressToken
            )
            return formatTaskDetailToolResult(detail, era: era)
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolFollowup(
        arguments: [String: JSONValue],
        progressToken: JSONValue?,
        taskParam: JSONValue?,
        era: String
    ) async throws -> JSONValue {
        let policy = currentPolicy()
        let convId = try requireNonEmptyString(arguments, key: "conv_id")
        let dir = try resolveToolDir(arguments: arguments, policy: policy)
        let text = try requireNonEmptyString(arguments, key: "text")
        if let policyErr = validateDirectoryPolicy(dir, policy: policy) {
            return makeToolErrorResult(policyErr, era: era)
        }
        let model = try optionalNonEmptyString(arguments, key: "model")
        let background = try optionalBool(arguments, key: "background") ?? false
        let timeoutSec = try parseTimeoutSeconds(arguments: arguments)
        let waitSec = try optionalPositiveNumber(arguments, key: "wait_seconds")

        let followupParams = TaskFollowupParams(
            convId: convId,
            dir: dir,
            text: text,
            model: model,
            timeoutSec: timeoutSec
        )

        do {
            let submitRes: TaskSubmitResult = try await client.callTyped(
                method: "task.followup",
                params: followupParams,
                timeoutSec: 60.0
            )
            let task = submitRes.task

            if let taskParam {
                return createMCPTaskResult(
                    task: task,
                    taskParam: taskParam,
                    progressToken: progressToken,
                    era: era
                )
            }

            if background {
                return makeToolSuccessResult(
                    text: "Follow-up task \(task.taskId) dispatched to conversation \(convId) (phase: \(task.phase.rawValue))\nTip: run `castor wait \(task.taskId) --after-event 0 --json` in background to wake automatically on progress, needs_attention, or completion without timers or polling.",
                    structured: try JSONValue.encodeToValue(submitRes),
                    era: era
                )
            }

            let effectiveWait = waitSec ?? timeoutSec ?? task.timeoutSec
            let detail = try await waitForTaskCompletion(
                taskId: task.taskId,
                waitSec: effectiveWait,
                progressToken: progressToken
            )
            return formatTaskDetailToolResult(detail, era: era)
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolSteer(arguments: [String: JSONValue], era: String) async throws -> JSONValue {
        let taskId = try requireNonEmptyString(arguments, key: "task_id")
        let text = try requireNonEmptyString(arguments, key: "text")

        do {
            if let policyErr = try await ensureTaskAccessibleInPolicy(taskId) {
                return makeToolErrorResult(policyErr, era: era)
            }
            let res: TaskSubmitResult = try await client.callTyped(
                method: "task.steer",
                params: TaskSteerParams(taskId: taskId, text: text),
                timeoutSec: 30.0
            )
            return makeToolSuccessResult(
                text: "Steered task \(res.task.taskId) (phase: \(res.task.phase.rawValue))",
                structured: try JSONValue.encodeToValue(res),
                era: era
            )
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolCancel(arguments: [String: JSONValue], era: String) async throws -> JSONValue {
        let taskId = try requireNonEmptyString(arguments, key: "task_id")

        do {
            if let policyErr = try await ensureTaskAccessibleInPolicy(taskId) {
                return makeToolErrorResult(policyErr, era: era)
            }
            let res: TaskSubmitResult = try await client.callTyped(
                method: "task.cancel",
                params: TaskCancelParams(taskId: taskId),
                timeoutSec: 30.0
            )
            return makeToolSuccessResult(
                text: "Cancelled task \(res.task.taskId) (phase: \(res.task.phase.rawValue))",
                structured: try JSONValue.encodeToValue(res),
                era: era
            )
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolStatus(arguments: [String: JSONValue], era: String) async throws -> JSONValue {
        let taskId = try optionalNonEmptyString(arguments, key: "task_id")
        let includeFinished = try optionalBool(arguments, key: "include_finished") ?? false
        let limit = try optionalPositiveInt(arguments, key: "limit") ?? 50

        do {
            let policy = currentPolicy()
            if let taskId {
                let detail: TaskDetailResult = try await client.callTyped(
                    method: "task.get",
                    params: TaskGetParams(taskId: taskId),
                    timeoutSec: 15.0
                )
                if let allowed = policy.allowedFolders,
                   !LANConfigStore.isPathAllowed(detail.task.projectDir, allowedFolders: allowed) {
                    return makeToolErrorResult(
                        CastorError(code: .notFound, message: "Task \(taskId) is not accessible in LAN scope."),
                        era: era
                    )
                }
                return formatTaskDetailToolResult(detail, era: era)
            } else {
                let list: TaskListResult = try await client.callTyped(
                    method: "task.list",
                    params: TaskListParams(includeFinished: includeFinished, limit: limit),
                    timeoutSec: 15.0
                )
                let visibleTasks: [TaskRecord]
                if let allowed = policy.allowedFolders {
                    visibleTasks = list.tasks.filter { LANConfigStore.isPathAllowed($0.projectDir, allowedFolders: allowed) }
                } else {
                    visibleTasks = list.tasks
                }
                let filteredList = TaskListResult(tasks: visibleTasks)
                let summaryLines = visibleTasks.map { t in
                    "- \(t.taskId) [\(t.phase.rawValue)] dir=\(t.projectDir)\(t.convId.map { " conv=\($0)" } ?? "")"
                }
                let text = summaryLines.isEmpty ? "No tasks." : summaryLines.joined(separator: "\n")
                return makeToolSuccessResult(
                    text: text,
                    structured: try JSONValue.encodeToValue(filteredList),
                    era: era
                )
            }
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolPoolStatus(arguments: [String: JSONValue], era: String) async throws -> JSONValue {
        _ = arguments
        do {
            let policy = currentPolicy()
            let status: PoolStatusResult = try await client.callTyped(
                method: "pool.status",
                timeoutSec: 15.0
            )
            let visibleSlots: [SlotRecord]
            if let allowed = policy.allowedFolders {
                visibleSlots = status.slots.filter { LANConfigStore.isPathAllowed($0.mountDir, allowedFolders: allowed) }
            } else {
                visibleSlots = status.slots
            }
            let filteredStatus = PoolStatusResult(
                accountAlias: status.accountAlias,
                slots: visibleSlots,
                accounts: status.accounts,
                pendingAccountSwitch: status.pendingAccountSwitch
            )
            let lines = visibleSlots.map { slot in
                "- \(slot.convId) [\(slot.status.rawValue)] mount=\(slot.mountDir) turns=\(slot.turns)"
            }
            var text = lines.isEmpty
                ? "Pool (\(status.accountAlias)): 0 slots."
                : "Pool (\(status.accountAlias)):\n" + lines.joined(separator: "\n")
            if let accounts = status.accounts, !accounts.isEmpty {
                let acctLines = accounts.map { a in
                    let folders = a.authorizedFolders.isEmpty ? "none" : a.authorizedFolders.joined(separator: ", ")
                    let cd = a.cooldownReason.map { " cooldown=\"\($0)\"" } ?? ""
                    return "- \(a.nickname) (\(a.alias)) [\(a.status)] active=\(a.activeTaskCount) slots=\(a.idleSlotCount)\(cd) folders=[\(folders)]"
                }
                text += "\nAccounts:\n" + acctLines.joined(separator: "\n")
            }
            if let pending = status.pendingAccountSwitch {
                text += "\nPending switch: \(pending.fromAlias) -> \(pending.targetAlias) (\(pending.reason))"
            }
            if let allowed = policy.allowedFolders {
                text += "\nAllowed LAN workspaces: \(allowed.isEmpty ? "(none)" : allowed.joined(separator: ", "))"
                if let def = policy.defaultWorkspaceDir, !def.isEmpty {
                    text += "\nDefault LAN workspace: \(def)"
                }
            }
            return makeToolSuccessResult(
                text: text,
                structured: try JSONValue.encodeToValue(filteredStatus),
                era: era
            )
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolSwitchAccount(arguments: [String: JSONValue], era: String) async throws -> JSONValue {
        let account = try requireNonEmptyString(arguments, key: "account")
        let waitForIdle = try optionalBool(arguments, key: "wait_for_idle") ?? true
        do {
            let res: AccountSwitchResult = try await client.callTyped(
                method: "account.switch",
                params: AccountSwitchParams(account: account, waitForIdle: waitForIdle, reason: "MCP switch_account"),
                timeoutSec: 30.0
            )
            return makeToolSuccessResult(
                text: res.message,
                structured: try JSONValue.encodeToValue(res),
                era: era
            )
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    private func handleToolRespond(arguments: [String: JSONValue], era: String) async throws -> JSONValue {
        let taskId = try requireNonEmptyString(arguments, key: "task_id")
        let choice = try requireNonEmptyString(arguments, key: "choice")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let confirmationId = try optionalNonEmptyString(arguments, key: "confirmation_id")

        if choice == "always" {
            return makeToolErrorResult(
                CastorError(
                    code: .invalidArgs,
                    message: "\"always\" permanently trusts folders and requires user confirmation via Castor Console, `castor respond --task-id \(taskId) --choice always`, or an MCP elicitation prompt. Use choice=\"allow\" for a one-time grant."
                ),
                era: era
            )
        }

        do {
            if let policyErr = try await ensureTaskAccessibleInPolicy(taskId) {
                return makeToolErrorResult(policyErr, era: era)
            }
            let res: TaskRespondResult = try await client.callTyped(
                method: "task.respond",
                params: TaskRespondParams(
                    taskId: taskId,
                    choice: choice,
                    confirmationId: confirmationId,
                    source: "mcp"
                ),
                timeoutSec: 30.0
            )
            return makeToolSuccessResult(
                text: res.message,
                structured: try JSONValue.encodeToValue(res),
                era: era
            )
        } catch let castorErr as CastorError {
            return makeToolErrorResult(castorErr, era: era)
        }
    }

    // MARK: - MCP Tasks (2025-11-25 & 2026-07-28)

    private func createMCPTaskResult(
        task: TaskRecord,
        taskParam: JSONValue,
        progressToken: JSONValue?,
        era: String
    ) -> JSONValue {
        let ttlMs = taskParam["ttl"]?.intValue ?? 3_600_000
        let pollIntervalMs: Int64 = 2000
        let mcpStatus = Self.mapPhaseToMCPTaskStatus(task.phase)

        let meta = MCPTaskMeta(
            taskId: task.taskId,
            ttlMs: ttlMs,
            pollIntervalMs: pollIntervalMs,
            createdAt: task.createdAt,
            lastUpdatedAt: task.updatedAt,
            lastMCPStatus: mcpStatus,
            progressToken: progressToken,
            protocolVersion: era
        )

        stateLock.withLock {
            mcpTasks[task.taskId] = meta
        }

        startTaskWatcher(taskId: task.taskId, progressToken: progressToken)

        let taskObj = makeMCPTaskJSON(task: task, meta: meta)
        var result: [String: JSONValue] = [
            "task": taskObj,
        ]
        if era == "2026-07-28" {
            result["resultType"] = .string("task")
        }
        attachServerInfoMetaIfNeeded(&result, era: era)
        return .object(result)
    }

    private func startTaskWatcher(taskId: String, progressToken: JSONValue?) {
        let watcher = Task { [weak self] in
            guard let self else { return }
            let progressCounter = LockedCounter()
            do {
                try await self.client.subscribe(taskId: taskId) { event in
                    self.handleSubscribedEvent(
                        taskId: taskId,
                        event: event,
                        progressToken: progressToken,
                        progressCounter: progressCounter
                    )
                }
            } catch {
                // Subscription ended or failed; status remains queryable via tasks/get.
            }
            self.stateLock.withLock {
                _ = self.backgroundWatchers.removeValue(forKey: taskId)
            }
        }

        stateLock.withLock {
            backgroundWatchers[taskId]?.cancel()
            backgroundWatchers[taskId] = watcher
        }
    }

    private func handleSubscribedEvent(
        taskId: String,
        event: CDPEvent,
        progressToken: JSONValue?,
        progressCounter: LockedCounter
    ) {
        if event.event == "task.progress" || event.event == "progress" {
            if let token = progressToken {
                emitProgressNotification(token: token, payload: event.payload, counter: progressCounter)
            }
            if event.payload["type"]?.stringValue == "blocked" || event.payload["needs_attention"]?.boolValue == true {
                let statusMessage = event.payload["message"]?.stringValue ?? "Input required"
                let meta = stateLock.withLock { () -> MCPTaskMeta? in
                    var m = mcpTasks[taskId]
                    m?.lastMCPStatus = "input_required"
                    m?.lastUpdatedAt = Date()
                    if let updated = m {
                        mcpTasks[taskId] = updated
                    }
                    return m
                }
                if let meta {
                    let iso = ISO8601DateFormatter()
                    let params: JSONValue = .object([
                        "taskId": .string(taskId),
                        "status": .string("input_required"),
                        "statusMessage": .string(statusMessage),
                        "createdAt": .string(iso.string(from: meta.createdAt)),
                        "lastUpdatedAt": .string(iso.string(from: meta.lastUpdatedAt)),
                        "ttl": .int(meta.ttlMs),
                        "pollInterval": .int(meta.pollIntervalMs),
                    ])
                    sendNotification(method: "notifications/tasks/status", params: params)
                }
            }
            return
        }

        if let phaseStr = event.payload["phase"]?.stringValue,
           let phase = TaskPhase(rawValue: phaseStr) {
            let newStatus = Self.mapPhaseToMCPTaskStatus(phase)
            let statusMessage = event.payload["message"]?.stringValue
                ?? event.payload["summary"]?.stringValue
                ?? phase.rawValue

            let (changed, updatedMeta) = stateLock.withLock { () -> (Bool, MCPTaskMeta?) in
                var meta = mcpTasks[taskId]
                let didChange = (meta?.lastMCPStatus != newStatus)
                meta?.lastMCPStatus = newStatus
                meta?.lastUpdatedAt = Date()
                if let updated = meta {
                    mcpTasks[taskId] = updated
                }
                return (didChange, meta)
            }

            if changed, let meta = updatedMeta {
                let iso = ISO8601DateFormatter()
                let params: JSONValue = .object([
                    "taskId": .string(taskId),
                    "status": .string(newStatus),
                    "statusMessage": .string(statusMessage),
                    "createdAt": .string(iso.string(from: meta.createdAt)),
                    "lastUpdatedAt": .string(iso.string(from: meta.lastUpdatedAt)),
                    "ttl": .int(meta.ttlMs),
                    "pollInterval": .int(meta.pollIntervalMs),
                ])
                sendNotification(method: "notifications/tasks/status", params: params)
            }
        }
    }

    private func handleTasksGet(params: JSONValue?, era: String) async throws -> JSONValue {
        guard let obj = params?.objectValue else {
            throw RPCError(-32602, "Invalid params: expected object for tasks/get")
        }
        let taskId = try requireNonEmptyString(obj, key: "taskId")
        let detail: TaskDetailResult = try await client.callTyped(
            method: "task.get",
            params: TaskGetParams(taskId: taskId),
            timeoutSec: 15.0
        )
        if let allowed = currentPolicy().allowedFolders,
           !LANConfigStore.isPathAllowed(detail.task.projectDir, allowedFolders: allowed) {
            throw RPCError(-32000, "Task \(taskId) is not accessible in LAN scope")
        }

        let meta = stateLock.withLock { mcpTasks[taskId] }
        let reqSupportsElicitation = (params?["_meta"]?["clientCapabilities"]?["elicitation"]?.objectValue != nil)
            || stateLock.withLock { clientSupportsElicitation }

        var taskDict = makeMCPTaskDict(task: detail.task, meta: meta)
        if !detail.task.phase.isTerminal, let pending = detail.pendingConfirmation {
            if reqSupportsElicitation {
                taskDict["status"] = .string("input_required")
                taskDict["statusMessage"] = .string("Gemini confirmation required: \(pending.title)")
                taskDict["inputRequests"] = .object([
                    Self.inputRequestKey(taskId: taskId, pending: pending): Self.makeElicitationRequest(pending: pending),
                ])
            } else {
                taskDict["statusMessage"] = .string(
                    "Gemini confirmation required: \(pending.title). Ask the user and call respond(task_id=\"\(taskId)\", choice=...) with one of: \(pending.options.joined(separator: ", "))."
                )
            }
        }
        attachServerInfoMetaIfNeeded(&taskDict, era: era)
        return .object(taskDict)
    }

    private func handleTasksResult(params: JSONValue?, era: String) async throws -> JSONValue {
        guard let obj = params?.objectValue else {
            throw RPCError(-32602, "Invalid params: expected object for tasks/result")
        }
        let taskId = try requireNonEmptyString(obj, key: "taskId")
        let progressToken = obj["_meta"]?["progressToken"]
        if let policyErr = try await ensureTaskAccessibleInPolicy(taskId) {
            throw RPCError(-32000, policyErr.message)
        }

        let detail = try await waitForTaskCompletion(
            taskId: taskId,
            waitSec: 900.0,
            progressToken: progressToken
        )

        var resultObj = formatTaskDetailToolResultDict(detail, era: era)
        var meta = resultObj["_meta"]?.objectValue ?? [:]
        meta["io.modelcontextprotocol/related-task"] = .object(["taskId": .string(taskId)])
        resultObj["_meta"] = .object(meta)
        if era == "2026-07-28" {
            resultObj["resultType"] = .string("tool")
        }
        attachServerInfoMetaIfNeeded(&resultObj, era: era)
        return .object(resultObj)
    }

    private func handleTasksList(params: JSONValue?, era: String) async throws -> JSONValue {
        if let params, params.objectValue == nil {
            throw RPCError(-32602, "Invalid params: expected object for tasks/list")
        }
        let list: TaskListResult = try await client.callTyped(
            method: "task.list",
            params: TaskListParams(includeFinished: true, limit: 50),
            timeoutSec: 15.0
        )
        let allowed = currentPolicy().allowedFolders
        let visibleTasks = allowed.map { folders in
            list.tasks.filter { LANConfigStore.isPathAllowed($0.projectDir, allowedFolders: folders) }
        } ?? list.tasks
        let metas = stateLock.withLock { mcpTasks }

        let taskObjs = visibleTasks.map { makeMCPTaskJSON(task: $0, meta: metas[$0.taskId]) }
        var payload: [String: JSONValue] = [
            "tasks": .array(taskObjs),
        ]
        attachServerInfoMetaIfNeeded(&payload, era: era)
        return .object(payload)
    }

    private func handleTasksCancel(params: JSONValue?, era: String) async throws -> JSONValue {
        guard let obj = params?.objectValue else {
            throw RPCError(-32602, "Invalid params: expected object for tasks/cancel")
        }
        let taskId = try requireNonEmptyString(obj, key: "taskId")
        if let policyErr = try await ensureTaskAccessibleInPolicy(taskId) {
            throw RPCError(-32000, policyErr.message)
        }
        let res: TaskSubmitResult = try await client.callTyped(
            method: "task.cancel",
            params: TaskCancelParams(taskId: taskId),
            timeoutSec: 30.0
        )

        let meta = stateLock.withLock { mcpTasks[taskId] }

        var taskDict = makeMCPTaskDict(task: res.task, meta: meta)
        attachServerInfoMetaIfNeeded(&taskDict, era: era)
        return .object(taskDict)
    }

    private func handleTasksUpdate(params: JSONValue?, era: String) async throws -> JSONValue {
        guard let obj = params?.objectValue else {
            throw RPCError(-32602, "Invalid params: expected object for tasks/update")
        }
        let taskId = try requireNonEmptyString(obj, key: "taskId")
        if let policyErr = try await ensureTaskAccessibleInPolicy(taskId) {
            throw RPCError(-32000, policyErr.message)
        }

        if let responses = obj["inputResponses"]?.objectValue {
            let detail: TaskDetailResult = try await client.callTyped(
                method: "task.get",
                params: TaskGetParams(taskId: taskId),
                timeoutSec: 15.0
            )
            if let pending = detail.pendingConfirmation,
               let respObj = responses[Self.inputRequestKey(taskId: taskId, pending: pending)]?.objectValue {
                let action = respObj["action"]?.stringValue ?? ""
                var chosen: String? = nil
                if action == "accept" {
                    let content = respObj["content"]?.objectValue ?? [:]
                    chosen = content["choice"]?.stringValue
                        ?? content.values.compactMap(\.stringValue).first
                } else if action == "decline", pending.options.contains("deny") {
                    chosen = "deny"
                }
                if let chosen, !chosen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let _: TaskRespondResult = try await client.callTyped(
                        method: "task.respond",
                        params: TaskRespondParams(
                            taskId: taskId,
                            choice: chosen,
                            confirmationId: pending.id,
                            source: "mcp-elicitation"
                        ),
                        timeoutSec: 30.0
                    )
                }
            }
            let updatedDetail: TaskDetailResult = try await client.callTyped(
                method: "task.get",
                params: TaskGetParams(taskId: taskId),
                timeoutSec: 15.0
            )
            let meta = stateLock.withLock { mcpTasks[taskId] }
            var taskDict = makeMCPTaskDict(task: updatedDetail.task, meta: meta)
            attachServerInfoMetaIfNeeded(&taskDict, era: era)
            return .object(taskDict)
        }

        let text: String
        if obj["input"] != nil {
            text = try requireNonEmptyString(obj, key: "input")
        } else if obj["message"] != nil {
            text = try requireNonEmptyString(obj, key: "message")
        } else if obj["text"] != nil {
            text = try requireNonEmptyString(obj, key: "text")
        } else {
            throw RPCError(-32602, "Invalid params: missing required string 'input' (or 'message'/'text')")
        }

        let res: TaskSubmitResult = try await client.callTyped(
            method: "task.steer",
            params: TaskSteerParams(taskId: taskId, text: text),
            timeoutSec: 30.0
        )

        let meta = stateLock.withLock { mcpTasks[taskId] }

        var taskDict = makeMCPTaskDict(task: res.task, meta: meta)
        attachServerInfoMetaIfNeeded(&taskDict, era: era)
        return .object(taskDict)
    }

    // MARK: - Task Waiting & Progress Bridging

    private func waitForTaskCompletion(
        taskId: String,
        waitSec: Double,
        progressToken: JSONValue?
    ) async throws -> TaskDetailResult {
        let initial: TaskDetailResult = try await client.callTyped(
            method: "task.get",
            params: TaskGetParams(taskId: taskId),
            timeoutSec: 15.0
        )
        if initial.task.phase.isTerminal {
            return initial
        }

        let deadline = Date().addingTimeInterval(max(0.05, waitSec))
        let progressCounter = LockedCounter()
        let subBox = LockedTaskBox()

        await withTaskGroup(of: Void.self) { group in
            let subTask = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.client.subscribe(taskId: taskId) { event in
                        if event.event == "task.progress" || event.event == "progress" {
                            if let token = progressToken {
                                self.emitProgressNotification(token: token, payload: event.payload, counter: progressCounter)
                            }
                            return
                        }
                        if let phaseStr = event.payload["phase"]?.stringValue,
                           let phase = TaskPhase(rawValue: phaseStr),
                           phase.isTerminal {
                            subBox.cancel()
                        }
                    }
                } catch {
                    // Fall through to task.get
                }
            }
            subBox.set(subTask)

            group.addTask {
                await subTask.value
            }
            group.addTask {
                let remaining = max(0.01, deadline.timeIntervalSinceNow)
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                subBox.cancel()
            }

            _ = await group.next()
            group.cancelAll()
            subBox.cancel()
        }

        return try await client.callTyped(
            method: "task.get",
            params: TaskGetParams(taskId: taskId),
            timeoutSec: 15.0
        )
    }

    private func emitProgressNotification(
        token: JSONValue,
        payload: JSONValue,
        counter: LockedCounter
    ) {
        var params: [String: JSONValue] = [
            "progressToken": token,
        ]
        if let pct = payload["pct"]?.doubleValue ?? payload["progress"]?.doubleValue {
            params["progress"] = .double(pct)
            params["total"] = .double(payload["total"]?.doubleValue ?? 100.0)
        } else {
            params["progress"] = .int(counter.next())
        }
        if let msg = payload["message"]?.stringValue ?? payload["step"]?.stringValue {
            params["message"] = .string(msg)
        }
        sendNotification(method: "notifications/progress", params: .object(params))
    }

    // MARK: - Formatting Helpers

    public static func mapPhaseToMCPTaskStatus(_ phase: TaskPhase) -> String {
        switch phase {
        case .queued, .leasing, .dispatching, .running, .verifying:
            return "working"
        case .needsAttention, .blocked:
            return "input_required"
        case .done, .partial:
            return "completed"
        case .failed, .timeout, .lost:
            return "failed"
        case .cancelled:
            return "cancelled"
        }
    }

    private func makeMCPTaskDict(task: TaskRecord, meta: MCPTaskMeta?) -> [String: JSONValue] {
        let iso = ISO8601DateFormatter()
        let status = Self.mapPhaseToMCPTaskStatus(task.phase)
        let statusMessage = task.summary ?? task.error?.message ?? task.phase.rawValue
        return [
            "taskId": .string(task.taskId),
            "status": .string(status),
            "statusMessage": .string(statusMessage),
            "createdAt": .string(iso.string(from: meta?.createdAt ?? task.createdAt)),
            "lastUpdatedAt": .string(iso.string(from: task.updatedAt)),
            "ttl": .int(meta?.ttlMs ?? 3_600_000),
            "pollInterval": .int(meta?.pollIntervalMs ?? 2000),
        ]
    }

    private func makeMCPTaskJSON(task: TaskRecord, meta: MCPTaskMeta?) -> JSONValue {
        .object(makeMCPTaskDict(task: task, meta: meta))
    }

    private func formatTaskDetailToolResultDict(_ detail: TaskDetailResult, era: String) -> [String: JSONValue] {
        let task = detail.task
        let isError = [.failed, .timeout, .lost].contains(task.phase)
        var textParts: [String] = []
        let end = task.finishedAt ?? Date()
        let elapsedSec = max(0, Int(end.timeIntervalSince(task.createdAt).rounded()))
        textParts.append("Task \(task.taskId) [\(task.phase.rawValue)] (\(elapsedSec)s)")
        if let convId = task.convId {
            textParts.append("Conversation: \(convId)")
        }
        if let summary = task.summary, !summary.isEmpty {
            textParts.append("Summary: \(summary)")
        }
        if let err = task.error {
            textParts.append("Error (\(err.code.rawValue)): \(err.message)")
            if let rem = err.remediation {
                textParts.append("Remediation: \(rem)")
            }
        }
        if let pending = detail.pendingConfirmation, !task.phase.isTerminal {
            textParts.append("Pending confirmation [\(pending.id)]: \(pending.title)")
            if !pending.body.isEmpty {
                textParts.append("Details: \(pending.body)")
            }
            if !pending.paths.isEmpty {
                let resolvedSummary = pending.names.map { name in
                    let p = pending.paths[name] ?? ""
                    return "\(name) -> \(p.isEmpty ? "(resolves after allow)" : p)"
                }.joined(separator: ", ")
                textParts.append("Folders: \(resolvedSummary)")
            }
            textParts.append(
                "Options: \(pending.options.joined(separator: ", ")) — answer via respond(task_id=\"\(task.taskId)\", choice=...) or Castor Console."
            )
        }
        if !task.phase.isTerminal && !detail.events.isEmpty {
            let latestId = detail.events.compactMap(\.id).max() ?? 0
            textParts.append("Latest event_id: \(latestId)")
            let recent = detail.events
                .filter { $0.eventType.lowercased() != "ctp.heartbeat" }
                .suffix(5)
            if !recent.isEmpty {
                textParts.append("Recent events:")
                for ev in recent {
                    textParts.append("- [\(ev.eventType)] \(ev.message)")
                }
            }
        }
        if let resultText = detail.resultText, !resultText.isEmpty {
            textParts.append("\n\(resultText)")
        }

        var result: [String: JSONValue] = [
            "content": .array([
                .object([
                    "type": .string("text"),
                    "text": .string(textParts.joined(separator: "\n")),
                ]),
            ]),
            "isError": .bool(isError),
        ]
        if let structured = try? JSONValue.encodeToValue(detail) {
            result["structuredContent"] = structured
        }
        attachServerInfoMetaIfNeeded(&result, era: era)
        return result
    }

    private static func inputRequestKey(taskId: String, pending: PendingConfirmation) -> String {
        "\(taskId)-\(pending.id)"
    }

    private static func makeElicitationRequest(pending: PendingConfirmation) -> JSONValue {
        let choiceLabels: [String: String] = [
            "allow": "Allow once",
            "always": "Always allow matching folder",
            "deny": "Deny / Cancel",
        ]
        var lines = ["Gemini confirmation required: \(pending.title)"]
        if !pending.body.isEmpty {
            lines.append(pending.body)
        }
        for name in pending.names {
            let resolved = pending.paths[name] ?? ""
            lines.append("- \(name): \(resolved.isEmpty ? "full path resolves after allow" : resolved)")
        }
        let optionDesc = pending.options
            .map { "\($0) = \(choiceLabels[$0] ?? $0)" }
            .joined(separator: "; ")

        return .object([
            "method": .string("elicitation/create"),
            "params": .object([
                "mode": .string("form"),
                "message": .string(lines.joined(separator: "\n")),
                "requestedSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "choice": .object([
                            "type": .string("string"),
                            "title": .string("Decision"),
                            "description": .string(optionDesc),
                            "enum": .array(pending.options.map { .string($0) }),
                        ]),
                    ]),
                    "required": .array([.string("choice")]),
                ]),
            ]),
        ])
    }

    private func formatTaskDetailToolResult(_ detail: TaskDetailResult, era: String) -> JSONValue {
        .object(formatTaskDetailToolResultDict(detail, era: era))
    }

    private func makeToolSuccessResult(text: String, structured: JSONValue?, era: String) -> JSONValue {
        var result: [String: JSONValue] = [
            "content": .array([
                .object([
                    "type": .string("text"),
                    "text": .string(text),
                ]),
            ]),
            "isError": .bool(false),
        ]
        if let structured {
            result["structuredContent"] = structured
        }
        attachServerInfoMetaIfNeeded(&result, era: era)
        return .object(result)
    }

    private func makeToolErrorResult(_ error: CastorError, era: String) -> JSONValue {
        var text = "\(error.code.rawValue): \(error.message)"
        if let rem = error.remediation {
            text += "\nRemediation: \(rem)"
        }
        var result: [String: JSONValue] = [
            "content": .array([
                .object([
                    "type": .string("text"),
                    "text": .string(text),
                ]),
            ]),
            "isError": .bool(true),
        ]
        if let structured = try? JSONValue.encodeToValue(error) {
            result["structuredContent"] = structured
        }
        attachServerInfoMetaIfNeeded(&result, era: era)
        return .object(result)
    }

    // MARK: - Strict -32602 Argument Validators

    private func requireNonEmptyString(_ dict: [String: JSONValue], key: String) throws -> String {
        guard let val = dict[key] else {
            throw RPCError(-32602, "Invalid params: missing required string '\(key)'")
        }
        guard let str = val.stringValue, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RPCError(-32602, "Invalid params: '\(key)' must be a non-empty string")
        }
        return str
    }

    private func optionalNonEmptyString(_ dict: [String: JSONValue], key: String) throws -> String? {
        guard let val = dict[key] else { return nil }
        if case .null = val { return nil }
        guard let str = val.stringValue, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RPCError(-32602, "Invalid params: '\(key)' must be a non-empty string")
        }
        return str
    }

    private func optionalBool(_ dict: [String: JSONValue], key: String) throws -> Bool? {
        guard let val = dict[key] else { return nil }
        if case .null = val { return nil }
        guard let b = val.boolValue else {
            throw RPCError(-32602, "Invalid params: '\(key)' must be a boolean")
        }
        return b
    }

    private func optionalPositiveNumber(_ dict: [String: JSONValue], key: String) throws -> Double? {
        guard let val = dict[key] else { return nil }
        if case .null = val { return nil }
        guard let num = val.doubleValue, num.isFinite, num > 0 else {
            throw RPCError(-32602, "Invalid params: '\(key)' must be a positive number (> 0)")
        }
        return num
    }

    private func optionalPositiveInt(_ dict: [String: JSONValue], key: String) throws -> Int? {
        guard let val = dict[key] else { return nil }
        if case .null = val { return nil }
        switch val {
        case .int(let i) where i > 0:
            return Int(i)
        default:
            throw RPCError(-32602, "Invalid params: '\(key)' must be a positive integer (> 0)")
        }
    }

    private func parseTimeoutSeconds(arguments: [String: JSONValue]) throws -> Double? {
        let timeoutSec = try optionalPositiveNumber(arguments, key: "timeout")
        let timeoutMin = try optionalPositiveNumber(arguments, key: "timeout_min")
        if let timeoutSec {
            return timeoutSec
        }
        if let timeoutMin {
            return timeoutMin * 60.0
        }
        return nil
    }

    // MARK: - JSON-RPC Output

    private func makeResultResponse(id: JSONValue, result: JSONValue) -> JSONValue {
        .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "result": result,
        ])
    }

    private func makeErrorResponse(id: JSONValue, code: Int, message: String, data: JSONValue? = nil) -> JSONValue {
        var errObj: [String: JSONValue] = [
            "code": .int(Int64(code)),
            "message": .string(message),
        ]
        if let data {
            errObj["data"] = data
        }
        return .object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object(errObj),
        ])
    }

    private func sendError(id: JSONValue, code: Int, message: String, data: JSONValue? = nil) {
        writeJSONLine(makeErrorResponse(id: id, code: code, message: message, data: data))
    }

    private func sendNotification(method: String, params: JSONValue) {
        let payload: JSONValue = .object([
            "jsonrpc": .string("2.0"),
            "method": .string(method),
            "params": params,
        ])
        if let notificationSink {
            notificationSink(payload)
        } else {
            writeJSONLine(payload)
        }
    }

    private func writeJSONLine(_ value: JSONValue) {
        guard var data = try? CDPCodec.encoder.encode(value) else { return }
        data.append(0x0A)
        outputLock.lock()
        defer { outputLock.unlock() }
        let fd = output.fileDescriptor
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0

    func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

private final class LockedTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func set(_ t: Task<Void, Never>) {
        lock.lock()
        task = t
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let t = task
        lock.unlock()
        t?.cancel()
    }
}
