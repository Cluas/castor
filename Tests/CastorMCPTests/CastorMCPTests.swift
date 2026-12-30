import Foundation
import Darwin
import Testing
@testable import CastorDaemon
@testable import CastorMCP
@testable import CastorStore
import CastorProtocol

// MARK: - Mock CDP Client

private actor MockCDPClient: CDPClientProtocol {
    var tasks: [String: TaskRecord] = [:]
    var resultTexts: [String: String] = [:]
    var slots: [SlotRecord] = []
    var pendingConfirmations: [String: PendingConfirmation] = [:]
    var respondCalls: [(taskId: String, choice: String, confirmationId: String?, source: String?)] = []
    var steeredInputs: [(taskId: String, text: String)] = []
    var cancelledTaskIds: [String] = []
    var scriptedEvents: [String: [CDPEvent]] = [:]
    var eventDelayNs: UInt64 = 15_000_000 // 15ms
    var completeOnEvent: Bool = true
    var nextTaskCounter: Int = 0

    func setScriptedEvents(taskId: String, events: [CDPEvent], delayNs: UInt64 = 15_000_000) {
        scriptedEvents[taskId] = events
        eventDelayNs = delayNs
    }

    func seedTask(_ record: TaskRecord, resultText: String? = nil) {
        tasks[record.taskId] = record
        if let resultText {
            resultTexts[record.taskId] = resultText
        }
    }

    func seedSlots(_ newSlots: [SlotRecord]) {
        slots = newSlots
    }

    func seedPendingConfirmation(taskId: String, confirmation: PendingConfirmation) {
        pendingConfirmations[taskId] = confirmation
    }

    func call(method: String, params: JSONValue?, timeoutSec: Double) async throws -> CDPResponse {
        _ = timeoutSec
        switch method {
        case "task.submit":
            guard let p = try params?.decode(TaskSubmitParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            nextTaskCounter += 1
            let tid = "task-\(nextTaskCounter)"
            let record = TaskRecord(
                taskId: tid,
                nonce: "nonce-\(nextTaskCounter)",
                accountAlias: "test@example.com",
                projectDir: p.dir,
                mountDir: p.dir,
                convId: "conv-\(nextTaskCounter)",
                convTitle: p.convTitle,
                model: p.model,
                phase: .running,
                briefText: p.briefText,
                resultPath: "\(p.dir)/.castor/tasks/\(tid)/result.md",
                mailboxDir: "\(p.dir)/.castor/tasks/\(tid)",
                timeoutSec: p.timeoutSec ?? 900
            )
            tasks[tid] = record
            resultTexts[tid] = "Completed result for \(tid)"
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(TaskSubmitResult(task: record)))

        case "task.followup":
            guard let p = try params?.decode(TaskFollowupParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            nextTaskCounter += 1
            let tid = "task-fu-\(nextTaskCounter)"
            let record = TaskRecord(
                taskId: tid,
                nonce: "nonce-fu-\(nextTaskCounter)",
                accountAlias: "test@example.com",
                projectDir: p.dir,
                mountDir: p.dir,
                convId: p.convId,
                model: p.model,
                phase: .running,
                briefText: p.text,
                resultPath: "\(p.dir)/.castor/tasks/\(tid)/result.md",
                mailboxDir: "\(p.dir)/.castor/tasks/\(tid)",
                timeoutSec: p.timeoutSec ?? 900
            )
            tasks[tid] = record
            resultTexts[tid] = "Follow-up result for \(tid)"
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(TaskSubmitResult(task: record)))

        case "task.steer":
            guard let p = try params?.decode(TaskSteerParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            guard var record = tasks[p.taskId] else {
                return CDPResponse(id: "1", error: CastorError(code: .notFound, message: "Task not found"))
            }
            steeredInputs.append((taskId: p.taskId, text: p.text))
            record.phase = .running
            record.summary = "Steered: \(p.text)"
            record.updatedAt = Date()
            tasks[p.taskId] = record
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(TaskSubmitResult(task: record)))

        case "task.cancel":
            guard let p = try params?.decode(TaskCancelParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            guard var record = tasks[p.taskId] else {
                return CDPResponse(id: "1", error: CastorError(code: .notFound, message: "Task not found"))
            }
            cancelledTaskIds.append(p.taskId)
            record.phase = .cancelled
            record.summary = "Cancelled by caller"
            record.updatedAt = Date()
            tasks[p.taskId] = record
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(TaskSubmitResult(task: record)))

        case "task.get":
            guard let p = try params?.decode(TaskGetParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            guard let record = tasks[p.taskId] else {
                return CDPResponse(id: "1", error: CastorError(code: .notFound, message: "Task not found"))
            }
            let detail = TaskDetailResult(
                task: record,
                resultText: resultTexts[p.taskId],
                pendingConfirmation: pendingConfirmations[p.taskId]
            )
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(detail))

        case "task.respond":
            guard let p = try params?.decode(TaskRespondParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            guard let pending = pendingConfirmations[p.taskId] else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "No pending confirmation"))
            }
            respondCalls.append((taskId: p.taskId, choice: p.choice, confirmationId: p.confirmationId, source: p.source))
            pendingConfirmations[p.taskId] = nil
            if var rec = tasks[p.taskId] {
                rec.phase = .running
                tasks[p.taskId] = rec
            }
            let res = TaskRespondResult(
                taskId: p.taskId,
                choice: p.choice,
                button: p.choice == "deny" ? "Cancel" : "Allow",
                title: pending.title,
                answered: true,
                message: "Answered \(pending.title) with \(p.choice)"
            )
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(res))

        case "task.list":
            let all = Array(tasks.values).sorted { $0.taskId < $1.taskId }
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(TaskListResult(tasks: all)))

        case "pool.status":
            let accts = [
                AccountInfo(
                    alias: "user1",
                    nickname: "Personal",
                    isActive: true,
                    status: "active",
                    authorizedFolders: ["/tmp/repo"],
                    activeTaskCount: 0,
                    idleSlotCount: slots.count,
                    menuMapped: true
                ),
            ]
            let res = PoolStatusResult(accountAlias: "user1", slots: slots, accounts: accts)
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(res))

        case "account.switch":
            guard let p = try params?.decode(AccountSwitchParams.self) else {
                return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "bad params"))
            }
            let res = AccountSwitchResult(
                switched: true,
                queued: false,
                fromAlias: "user1",
                targetAlias: p.account,
                targetNickname: p.account,
                message: "Switched to \(p.account)"
            )
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(res))

        default:
            return CDPResponse(id: "1", error: CastorError(code: .invalidArgs, message: "Unknown method \(method)"))
        }
    }

    func subscribe(taskId: String?, onEvent: @escaping @Sendable (CDPEvent) async -> Void) async throws {
        let tid = taskId ?? ""
        let events: [CDPEvent]
        if let scripted = scriptedEvents[tid] {
            events = scripted
        } else if let scriptedAny = scriptedEvents["*"] {
            events = scriptedAny
        } else {
            events = [
                CDPEvent(event: "task.progress", taskId: tid, payload: .object(["pct": .int(50), "message": .string("Working")])),
                CDPEvent(event: "task.status", taskId: tid, payload: .object(["phase": .string("done"), "summary": .string("All done")])),
            ]
        }

        for ev in events {
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: eventDelayNs)
            if Task.isCancelled { return }

            if completeOnEvent,
               let phaseStr = ev.payload["phase"]?.stringValue,
               let phase = TaskPhase(rawValue: phaseStr),
               var rec = tasks[tid] {
                rec.phase = phase
                if let summary = ev.payload["summary"]?.stringValue {
                    rec.summary = summary
                }
                rec.updatedAt = Date()
                tasks[tid] = rec
            }
            await onEvent(ev)
        }
    }
}

// MARK: - Pipe Test Harness

private final class MCPTestHarness: @unchecked Sendable {
    let clientToServer = Pipe()
    let serverToClient = Pipe()
    let server: MCPServer

    init(client: any CDPClientProtocol) {
        self.server = MCPServer(
            client: client,
            input: clientToServer.fileHandleForReading,
            output: serverToClient.fileHandleForWriting,
            serverVersion: "0.1.0-test"
        )
    }

    func send(_ obj: JSONValue) throws {
        var data = try CDPCodec.encoder.encode(obj)
        data.append(0x0A)
        clientToServer.fileHandleForWriting.write(data)
    }

    func sendAndHandle(_ obj: JSONValue) async throws -> [JSONValue] {
        let data = try CDPCodec.encoder.encode(obj)
        await server.handleLine(data)
        return readAvailableMessages()
    }

    func closeInput() {
        try? clientToServer.fileHandleForWriting.close()
    }

    func readAvailableMessages(timeoutSec: Double = 0.2) -> [JSONValue] {
        let fd = serverToClient.fileHandleForReading.fileDescriptor
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeoutSec)

        while Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let res = Darwin.poll(&pfd, 1, 20)
            if res > 0 {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(contentsOf: chunk[0..<n])
                } else {
                    break
                }
            } else if !buffer.isEmpty {
                break
            }
        }

        return buffer
            .split(separator: 0x0A)
            .compactMap { try? CDPCodec.decoder.decode(JSONValue.self, from: Data($0)) }
    }

    func readAllUntilEOF() -> [JSONValue] {
        try? serverToClient.fileHandleForWriting.close()
        let data = serverToClient.fileHandleForReading.readDataToEndOfFile()
        return data
            .split(separator: 0x0A)
            .compactMap { try? CDPCodec.decoder.decode(JSONValue.self, from: Data($0)) }
    }
}

// MARK: - MCP Validation & 3-Era Conformance Tests

@Suite("CastorMCP Server Tests")
struct CastorMCPServerTests {
    @Test("Strict -32602 validation rejects missing/invalid args and non-positive timeouts")
    func strictValidation32602() async throws {
        let client = MockCDPClient()
        let harness = MCPTestHarness(client: client)

        let badRequests: [(String, JSONValue)] = [
            ("missing dir", .object([
                "jsonrpc": .string("2.0"), "id": .int(1), "method": .string("tools/call"),
                "params": .object(["name": .string("dispatch"), "arguments": .object(["brief": .string("hi")])]),
            ])),
            ("empty brief", .object([
                "jsonrpc": .string("2.0"), "id": .int(2), "method": .string("tools/call"),
                "params": .object(["name": .string("dispatch"), "arguments": .object(["dir": .string("/tmp"), "brief": .string("   ")])]),
            ])),
            ("zero timeout", .object([
                "jsonrpc": .string("2.0"), "id": .int(3), "method": .string("tools/call"),
                "params": .object(["name": .string("dispatch"), "arguments": .object(["dir": .string("/tmp"), "brief": .string("go"), "timeout": .int(0)])]),
            ])),
            ("negative timeout_min", .object([
                "jsonrpc": .string("2.0"), "id": .int(4), "method": .string("tools/call"),
                "params": .object(["name": .string("dispatch"), "arguments": .object(["dir": .string("/tmp"), "brief": .string("go"), "timeout_min": .double(-1.5)])]),
            ])),
            ("negative wait_seconds", .object([
                "jsonrpc": .string("2.0"), "id": .int(5), "method": .string("tools/call"),
                "params": .object(["name": .string("dispatch"), "arguments": .object(["dir": .string("/tmp"), "brief": .string("go"), "wait_seconds": .int(-10)])]),
            ])),
            ("unknown tool", .object([
                "jsonrpc": .string("2.0"), "id": .int(6), "method": .string("tools/call"),
                "params": .object(["name": .string("nonexistent_tool"), "arguments": .object([:])]),
            ])),
            ("invalid status limit", .object([
                "jsonrpc": .string("2.0"), "id": .int(7), "method": .string("tools/call"),
                "params": .object(["name": .string("status"), "arguments": .object(["limit": .int(0)])]),
            ])),
            ("tasks/get missing taskId", .object([
                "jsonrpc": .string("2.0"), "id": .int(8), "method": .string("tasks/get"),
                "params": .object([:]),
            ])),
            ("tasks/update missing input", .object([
                "jsonrpc": .string("2.0"), "id": .int(9), "method": .string("tasks/update"),
                "params": .object(["taskId": .string("task-1")]),
            ])),
        ]

        for (label, req) in badRequests {
            let responses = try await harness.sendAndHandle(req)
            let resp = try #require(responses.first, "Expected response for \(label)")
            let code = resp["error"]?["code"]?.intValue
            #expect(code == -32602, "Expected -32602 for \(label), got \(String(describing: resp))")
        }
    }

    @Test("2024-11-05 handshake, tools/list, background & sync dispatch, and progress bridging")
    func era2024StandardAndProgress() async throws {
        let client = MockCDPClient()
        let harness = MCPTestHarness(client: client)

        // initialize
        let initResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(1),
            "method": .string("initialize"),
            "params": .object(["protocolVersion": .string("2024-11-05")]),
        ]))
        let initResp = try #require(initResps.first)
        #expect(initResp["result"]?["protocolVersion"]?.stringValue == "2024-11-05")
        #expect(initResp["result"]?["serverInfo"]?["name"]?.stringValue == "castor")

        // tools/list
        let listResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(2),
            "method": .string("tools/list"),
        ]))
        let tools = try #require(listResps.first?["result"]?["tools"]?.arrayValue)
        let toolNames = Set(tools.compactMap { $0["name"]?.stringValue })
        #expect(toolNames == Set(["dispatch", "followup", "steer", "cancel", "status", "pool_status", "switch_account", "respond"]))
        let dispatchTool = try #require(tools.first { $0["name"]?.stringValue == "dispatch" })
        #expect(dispatchTool["inputSchema"]?["properties"]?["ephemeral"]?["type"]?.stringValue == "boolean")
        #expect(dispatchTool["inputSchema"]?["properties"]?["account"]?["type"]?.stringValue == "string")

        // background dispatch
        let bgResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(3),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("dispatch"),
                "arguments": .object([
                    "dir": .string("/tmp/repo"),
                    "brief": .string("Background job"),
                    "background": .bool(true),
                ]),
            ]),
        ]))
        let bgResp = try #require(bgResps.first)
        #expect(bgResp["result"]?["isError"]?.boolValue == false)
        #expect(bgResp["result"]?["structuredContent"]?["task"]?["taskId"]?.stringValue == "task-1")

        // sync dispatch with progressToken
        let syncResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(4),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("dispatch"),
                "arguments": .object([
                    "dir": .string("/tmp/repo"),
                    "brief": .string("Sync job with progress"),
                    "wait_seconds": .int(5),
                ]),
                "_meta": .object([
                    "progressToken": .string("prog-42"),
                ]),
            ]),
        ]))

        let progressNotif = syncResps.first { $0["method"]?.stringValue == "notifications/progress" }
        #expect(progressNotif != nil)
        #expect(progressNotif?["params"]?["progressToken"]?.stringValue == "prog-42")
        #expect(progressNotif?["params"]?["progress"]?.doubleValue == 50.0)
        #expect(progressNotif?["params"]?["message"]?.stringValue == "Working")

        let finalResp = try #require(syncResps.first { $0["id"]?.intValue == 4 })
        #expect(finalResp["result"]?["isError"]?.boolValue == false)
        #expect(finalResp["result"]?["structuredContent"]?["task"]?["phase"]?.stringValue == "done")
    }

    @Test("Concurrent worker handling: ping and status are not blocked by slow sync dispatch")
    func concurrentNonBlocking() async throws {
        let client = MockCDPClient()
        await client.setScriptedEvents(
            taskId: "task-1",
            events: [
                CDPEvent(event: "task.status", taskId: "task-1", payload: .object(["phase": .string("done"), "summary": .string("Slow done")])),
            ],
            delayNs: 250_000_000 // 250ms
        )

        let harness = MCPTestHarness(client: client)
        let serverTask = Task { await harness.server.run() }

        // Fire slow sync dispatch, then immediately fire ping and status
        try harness.send(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(10),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("dispatch"),
                "arguments": .object(["dir": .string("/tmp/repo"), "brief": .string("Slow task")]),
            ]),
        ]))
        try harness.send(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(11),
            "method": .string("ping"),
        ]))
        try harness.send(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(12),
            "method": .string("tools/call"),
            "params": .object(["name": .string("status"), "arguments": .object([:])]),
        ]))
        harness.closeInput()

        await serverTask.value
        let messages = harness.readAllUntilEOF()
        let idsInOrder = messages.compactMap { $0["id"]?.intValue }

        #expect(idsInOrder.contains(10))
        #expect(idsInOrder.contains(11))
        #expect(idsInOrder.contains(12))
        let pingIdx = try #require(idsInOrder.firstIndex(of: 11))
        let slowIdx = try #require(idsInOrder.firstIndex(of: 10))
        #expect(pingIdx < slowIdx, "ping (id=11) must complete before slow sync dispatch (id=10); order=\(idsInOrder)")
    }

    @Test("2025-11-25 MCP Tasks: CreateTaskResult, notifications/tasks/status, tasks/get, tasks/result")
    func era2025MCPTasks() async throws {
        let client = MockCDPClient()
        await client.setScriptedEvents(
            taskId: "task-1",
            events: [
                CDPEvent(event: "task.status", taskId: "task-1", payload: .object(["phase": .string("done"), "summary": .string("Finished 2025 task")])),
            ],
            delayNs: 40_000_000
        )
        let harness = MCPTestHarness(client: client)

        let initResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(1),
            "method": .string("initialize"),
            "params": .object(["protocolVersion": .string("2025-11-25")]),
        ]))
        let caps = initResps.first?["result"]?["capabilities"]
        #expect(caps?["tasks"]?["requests"]?["tools"]?["call"] != nil)

        let createResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(2),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("dispatch"),
                "arguments": .object(["dir": .string("/tmp/repo"), "brief": .string("2025 task")]),
                "task": .object(["ttl": .int(60000)]),
            ]),
        ]))
        let createResp = try #require(createResps.first { $0["id"]?.intValue == 2 })
        let taskId = try #require(createResp["result"]?["task"]?["taskId"]?.stringValue)
        #expect(taskId == "task-1")
        #expect(createResp["result"]?["task"]?["status"]?.stringValue == "working")

        // Wait briefly for background watcher to emit notifications/tasks/status
        try await Task.sleep(nanoseconds: 120_000_000)
        var allMsgs = createResps + harness.readAvailableMessages(timeoutSec: 0.15)
        var statusNotif = allMsgs.first { $0["method"]?.stringValue == "notifications/tasks/status" }
        if statusNotif == nil {
            allMsgs += harness.readAvailableMessages(timeoutSec: 0.30)
            statusNotif = allMsgs.first { $0["method"]?.stringValue == "notifications/tasks/status" }
        }
        #expect(statusNotif?["params"]?["taskId"]?.stringValue == "task-1")
        #expect(statusNotif?["params"]?["status"]?.stringValue == "completed")

        // tasks/get
        let getResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(3),
            "method": .string("tasks/get"),
            "params": .object(["taskId": .string(taskId)]),
        ]))
        #expect(getResps.first?["result"]?["status"]?.stringValue == "completed")

        // tasks/result
        let resultResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(4),
            "method": .string("tasks/result"),
            "params": .object(["taskId": .string(taskId)]),
        ]))
        let taskResult = try #require(resultResps.first)
        #expect(taskResult["result"]?["isError"]?.boolValue == false)
        #expect(taskResult["result"]?["_meta"]?["io.modelcontextprotocol/related-task"]?["taskId"]?.stringValue == taskId)
    }

    @Test("2026-07-28 stateless server/discover, io.modelcontextprotocol/tasks, tasks/update, tasks/cancel")
    func era2026StatelessTasks() async throws {
        let client = MockCDPClient()
        await client.setScriptedEvents(taskId: "task-1", events: [], delayNs: 500_000_000)
        let harness = MCPTestHarness(client: client)

        // Stateless server/discover without prior initialize
        let discResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(1),
            "method": .string("server/discover"),
        ]))
        let disc = try #require(discResps.first?["result"])
        #expect(disc["protocolVersion"]?.stringValue == "2026-07-28")
        #expect(disc["capabilities"]?["extensions"]?["io.modelcontextprotocol/tasks"] != nil)
        #expect(disc["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"]?.stringValue == "castor")
        #expect(disc["_meta"]?["io.modelcontextprotocol/protocolVersion"]?.stringValue == "2026-07-28")

        // Stateless tools/call with 2026-07-28 protocolVersion meta + task
        let createResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(2),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("dispatch"),
                "arguments": .object(["dir": .string("/tmp/repo"), "brief": .string("2026 stateless task")]),
                "task": .object([:]),
                "_meta": .object([
                    "io.modelcontextprotocol/protocolVersion": .string("2026-07-28"),
                ]),
            ]),
        ]))
        let createResult = try #require(createResps.first { $0["id"]?.intValue == 2 }?["result"])
        #expect(createResult["resultType"]?.stringValue == "task")
        #expect(createResult["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"]?.stringValue == "castor")
        let taskId = try #require(createResult["task"]?["taskId"]?.stringValue)

        // tasks/update -> task.steer
        let updateResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(3),
            "method": .string("tasks/update"),
            "params": .object([
                "taskId": .string(taskId),
                "input": .string("Use Swift Testing instead of XCTest"),
                "_meta": .object(["io.modelcontextprotocol/protocolVersion": .string("2026-07-28")]),
            ]),
        ]))
        let updateResult = try #require(updateResps.first?["result"])
        #expect(updateResult["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"]?.stringValue == "castor")
        let steered = await client.steeredInputs
        #expect(steered.count == 1)
        #expect(steered.first?.text == "Use Swift Testing instead of XCTest")

        // tasks/cancel
        let cancelResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(4),
            "method": .string("tasks/cancel"),
            "params": .object([
                "taskId": .string(taskId),
                "_meta": .object(["io.modelcontextprotocol/protocolVersion": .string("2026-07-28")]),
            ]),
        ]))
        let cancelResult = try #require(cancelResps.first?["result"])
        #expect(cancelResult["status"]?.stringValue == "cancelled")
        #expect(cancelResult["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"]?.stringValue == "castor")
    }

    @Test("steer, cancel, and pool_status tool calls")
    func steerCancelPoolStatus() async throws {
        let client = MockCDPClient()
        await client.seedTask(TaskRecord(
            taskId: "t-99",
            nonce: "n-99",
            accountAlias: "test@example.com",
            projectDir: "/tmp/proj",
            mountDir: "/tmp/proj",
            convId: "conv-99",
            phase: .running,
            briefText: "work",
            resultPath: "/tmp/proj/result.md",
            mailboxDir: "/tmp/proj"
        ))
        await client.seedSlots([
            SlotRecord(accountAlias: "test@example.com", convId: "conv-99", mountDir: "/tmp/proj", status: .busy, busyTaskId: "t-99", turns: 2),
            SlotRecord(accountAlias: "test@example.com", convId: "conv-100", mountDir: "/tmp/proj", status: .idle, turns: 0),
        ])

        let harness = MCPTestHarness(client: client)

        let steerResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"), "id": .int(1), "method": .string("tools/call"),
            "params": .object(["name": .string("steer"), "arguments": .object(["task_id": .string("t-99"), "text": .string("keep going")])]),
        ]))
        #expect(steerResps.first?["result"]?["isError"]?.boolValue == false)

        let cancelResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"), "id": .int(2), "method": .string("tools/call"),
            "params": .object(["name": .string("cancel"), "arguments": .object(["task_id": .string("t-99")])]),
        ]))
        #expect(cancelResps.first?["result"]?["structuredContent"]?["task"]?["phase"]?.stringValue == "cancelled")

        let poolResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"), "id": .int(3), "method": .string("tools/call"),
            "params": .object(["name": .string("pool_status"), "arguments": .object([:])]),
        ]))
        let slots = poolResps.first?["result"]?["structuredContent"]?["slots"]?.arrayValue
        #expect(slots?.count == 2)
        let poolAccts = poolResps.first?["result"]?["structuredContent"]?["accounts"]?.arrayValue
        #expect(poolAccts?.count == 1)

        let switchResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"), "id": .int(4), "method": .string("tools/call"),
            "params": .object(["name": .string("switch_account"), "arguments": .object(["account": .string("Work")])]),
        ]))
        #expect(switchResps.first?["result"]?["isError"]?.boolValue == false)
        #expect(switchResps.first?["result"]?["structuredContent"]?["targetAlias"]?.stringValue == "Work")
    }

    @Test("MCP respond tool handles allow/deny and rejects always from MCP")
    func respondToolBehavior() async throws {
        let client = MockCDPClient()
        let task = TaskRecord(
            taskId: "t-conf",
            nonce: "n-conf",
            accountAlias: "test@example.com",
            projectDir: "/tmp/proj",
            mountDir: "/tmp/proj",
            convId: "conv-conf",
            phase: .needsAttention,
            briefText: "work",
            resultPath: "/tmp/proj/result.md",
            mailboxDir: "/tmp/proj"
        )
        let pending = PendingConfirmation(
            id: "q1",
            kind: "folder_access",
            title: "Allow access to proj?",
            body: "Needs access",
            names: ["proj"],
            paths: ["proj": "/tmp/proj"],
            buttons: ["Cancel", "Allow"],
            options: ["allow", "always", "deny"],
            askedAt: Date()
        )
        await client.seedTask(task)
        await client.seedPendingConfirmation(taskId: "t-conf", confirmation: pending)

        let harness = MCPTestHarness(client: client)

        // Rejects always directly via MCP respond tool
        let alwaysResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(1),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("respond"),
                "arguments": .object(["task_id": .string("t-conf"), "choice": .string("always")]),
            ]),
        ]))
        #expect(alwaysResps.first?["result"]?["isError"]?.boolValue == true)
        #expect(await client.respondCalls.isEmpty)

        // Allows once via MCP respond tool
        let allowResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(2),
            "method": .string("tools/call"),
            "params": .object([
                "name": .string("respond"),
                "arguments": .object(["task_id": .string("t-conf"), "choice": .string("allow"), "confirmation_id": .string("q1")]),
            ]),
        ]))
        #expect(allowResps.first?["result"]?["isError"]?.boolValue == false)
        let calls = await client.respondCalls
        #expect(calls.count == 1)
        #expect(calls.first?.choice == "allow")
        #expect(calls.first?.source == "mcp")
        #expect(calls.first?.confirmationId == "q1")
    }

    @Test("2026-07-28 tasks/get emits elicitation/create inputRequests and tasks/update handles inputResponses")
    func era2026ElicitationRelay() async throws {
        let client = MockCDPClient()
        let task = TaskRecord(
            taskId: "t-elicit",
            nonce: "n-elicit",
            accountAlias: "test@example.com",
            projectDir: "/tmp/proj",
            mountDir: "/tmp/proj",
            convId: "conv-e",
            phase: .needsAttention,
            briefText: "work",
            resultPath: "/tmp/proj/result.md",
            mailboxDir: "/tmp/proj"
        )
        let pending = PendingConfirmation(
            id: "q1",
            kind: "folder_access",
            title: "Allow access to proj?",
            body: "Needs access",
            names: ["proj"],
            paths: ["proj": "/tmp/proj"],
            buttons: ["Cancel", "Allow"],
            options: ["allow", "always", "deny"],
            askedAt: Date()
        )
        await client.seedTask(task)
        await client.seedPendingConfirmation(taskId: "t-elicit", confirmation: pending)

        let harness = MCPTestHarness(client: client)

        // tasks/get with elicitation capability emits inputRequests
        let getResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(1),
            "method": .string("tasks/get"),
            "params": .object([
                "taskId": .string("t-elicit"),
                "_meta": .object([
                    "io.modelcontextprotocol/protocolVersion": .string("2026-07-28"),
                    "clientCapabilities": .object(["elicitation": .object([:])]),
                ]),
            ]),
        ]))
        let getResult = try #require(getResps.first?["result"])
        #expect(getResult["status"]?.stringValue == "input_required")
        let reqObj = try #require(getResult["inputRequests"]?["t-elicit-q1"])
        #expect(reqObj["method"]?.stringValue == "elicitation/create")

        // tasks/update with action=cancel leaves confirmation unanswered
        _ = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(2),
            "method": .string("tasks/update"),
            "params": .object([
                "taskId": .string("t-elicit"),
                "inputResponses": .object([
                    "t-elicit-q1": .object(["action": .string("cancel")]),
                ]),
                "_meta": .object(["io.modelcontextprotocol/protocolVersion": .string("2026-07-28")]),
            ]),
        ]))
        #expect(await client.respondCalls.isEmpty)

        // tasks/update with action=accept submits choice=always as mcp-elicitation
        let acceptResps = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(3),
            "method": .string("tasks/update"),
            "params": .object([
                "taskId": .string("t-elicit"),
                "inputResponses": .object([
                    "t-elicit-q1": .object([
                        "action": .string("accept"),
                        "content": .object(["choice": .string("always")]),
                    ]),
                ]),
                "_meta": .object(["io.modelcontextprotocol/protocolVersion": .string("2026-07-28")]),
            ]),
        ]))
        #expect(acceptResps.first?["result"]?["status"]?.stringValue == "working")
        let calls1 = await client.respondCalls
        #expect(calls1.count == 1)
        #expect(calls1.first?.choice == "always")
        #expect(calls1.first?.source == "mcp-elicitation")

        // Re-seed pending card and verify action=decline maps to choice=deny
        await client.seedPendingConfirmation(taskId: "t-elicit", confirmation: pending)
        _ = try await harness.sendAndHandle(.object([
            "jsonrpc": .string("2.0"),
            "id": .int(4),
            "method": .string("tasks/update"),
            "params": .object([
                "taskId": .string("t-elicit"),
                "inputResponses": .object([
                    "t-elicit-q1": .object(["action": .string("decline")]),
                ]),
                "_meta": .object(["io.modelcontextprotocol/protocolVersion": .string("2026-07-28")]),
            ]),
        ]))
        let calls2 = await client.respondCalls
        #expect(calls2.count == 2)
        #expect(calls2.last?.choice == "deny")
    }
}

// MARK: - UnixSocketClient Real AF_UNIX Tests

@Suite("UnixSocketClient Tests")
struct UnixSocketClientTests {
    @Test("Unavailable socket throws ERR_DAEMON_UNAVAILABLE with remediation")
    func unavailableSocketError() async {
        let missing = URL(fileURLWithPath: "/tmp/castor-nonexistent-\(UUID().uuidString).sock")
        let client = UnixSocketClient(socketURL: missing)
        do {
            _ = try await client.call(method: "daemon.health", timeoutSec: 1.0)
            Issue.record("Expected daemonUnavailable error")
        } catch let err as CastorError {
            #expect(err.code == .daemonUnavailable)
            #expect(err.remediation?.contains("castor install-daemon") == true)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("Real AF_UNIX round-trip call() and subscribe()")
    func realUnixSocketRoundTrip() async throws {
        let sockPath = "/tmp/castor-test-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(sockPath) }

        let listenFd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(listenFd >= 0)
        defer { Darwin.close(listenFd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            buf.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, b) in sockPath.utf8.enumerated() { buf[i] = b }
        }
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(listenFd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bindRes == 0)
        #expect(Darwin.listen(listenFd, 4) == 0)

        // Background mock server accepting 2 connections (call + subscribe)
        let serverQueue = DispatchQueue(label: "test.mock.unix.server")
        serverQueue.async {
            for _ in 0..<2 {
                let connFd = Darwin.accept(listenFd, nil, nil)
                guard connFd >= 0 else { break }
                defer { Darwin.close(connFd) }

                var lineBuf = Data()
                var b: UInt8 = 0
                while Darwin.read(connFd, &b, 1) == 1 {
                    if b == 0x0A { break }
                    lineBuf.append(b)
                }
                guard let frame = try? CDPFrame.decode(line: lineBuf),
                      case .request(let req) = frame else { continue }

                if req.method == "pool.status" {
                    let resp = CDPResponse(
                        id: req.id,
                        result: try? JSONValue.encodeToValue(PoolStatusResult(accountAlias: "unix@test", slots: []))
                    )
                    if let out = try? CDPFrame.response(resp).encodeLine() {
                        out.withUnsafeBytes { _ = Darwin.write(connFd, $0.baseAddress!, $0.count) }
                    }
                } else if req.method == "task.subscribe" {
                    let resp = CDPResponse(id: req.id, result: .object(["subscribed": .bool(true)]))
                    if let out = try? CDPFrame.response(resp).encodeLine() {
                        out.withUnsafeBytes { _ = Darwin.write(connFd, $0.baseAddress!, $0.count) }
                    }
                    let ev = CDPEvent(event: "task.progress", taskId: "t-1", payload: .object(["pct": .int(75), "message": .string("Testing")]))
                    if let out = try? CDPFrame.event(ev).encodeLine() {
                        out.withUnsafeBytes { _ = Darwin.write(connFd, $0.baseAddress!, $0.count) }
                    }
                }
            }
        }

        let client = UnixSocketClient(socketURL: URL(fileURLWithPath: sockPath))
        let pool: PoolStatusResult = try await client.callTyped(method: "pool.status", timeoutSec: 5.0)
        #expect(pool.accountAlias == "unix@test")

        let collected = EventCollector()
        try await client.subscribe(taskId: "t-1") { ev in
            await collected.append(ev)
        }
        let events = await collected.items()
        #expect(events.count == 1)
        #expect(events.first?.event == "task.progress")
        #expect(events.first?.payload["pct"]?.intValue == 75)
    }
}

private actor EventCollector {
    private var list: [CDPEvent] = []
    func append(_ ev: CDPEvent) { list.append(ev) }
    func items() -> [CDPEvent] { list }
}

// MARK: - CLI Parser, AgentSetup & LaunchAgent Tests

@Suite("CLI & Setup Tests")
struct CLISetupTests {
    @Test("CLIParser parses all subcommands and rejects invalid arguments")
    func cliParserCoverage() throws {
        #expect(try CLIParser.parse([]) == .help)
        #expect(try CLIParser.parse(["--help"]) == .help)
        #expect(try CLIParser.parse(["daemon", "--socket", "/tmp/s.sock"]) == .daemon(socketPath: "/tmp/s.sock", dbPath: nil))
        #expect(try CLIParser.parse(["mcp"]) == .mcp(socketPath: nil))
        #expect(try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hello", "--timeout-min", "2", "--background"]) ==
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: 120.0, background: true, allowFolderMenu: nil, ephemeral: false, account: nil, json: false))
        #expect(try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hello", "--ephemeral"]) ==
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: nil, background: false, allowFolderMenu: nil, ephemeral: true, account: nil, json: false))
        #expect(try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hello", "--auto-delete"]) ==
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: nil, background: false, allowFolderMenu: nil, ephemeral: true, account: nil, json: false))
        #expect(try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hello", "--account", "Work"]) ==
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: nil, background: false, allowFolderMenu: nil, ephemeral: false, account: "Work", json: false))
        #expect(try CLIParser.parse(["account", "list", "--json"]) == .account(.list(sync: false, json: true)))
        #expect(try CLIParser.parse(["account", "list", "--sync"]) == .account(.list(sync: true, json: false)))
        #expect(try CLIParser.parse(["account", "switch", "Work", "--no-wait"]) == .account(.switch(account: "Work", waitForIdle: false, json: false)))
        #expect(try CLIParser.parse(["account", "alias", "user2", "Work"]) == .account(.alias(alias: "user2", nickname: "Work", json: false)))
        #expect(try CLIParser.parse(["account", "route", "add", "~/work/*", "user2"]) == .account(.routeAdd(pattern: "~/work/*", account: "user2", json: false)))
        #expect(try CLIParser.parse(["account", "route", "remove", "rt_123"]) == .account(.routeRemove(id: "rt_123", json: false)))
        #expect(try CLIParser.parse(["followup", "--conv-id", "c1", "--dir", "/tmp", "--text", "next"]) ==
            .followup(convId: "c1", dir: "/tmp", text: "next", model: nil, timeoutSec: nil, background: false, json: false))
        #expect(try CLIParser.parse(["steer", "t1", "change", "plan"]) == .steer(taskId: "t1", text: "change plan", json: false))
        #expect(try CLIParser.parse(["cancel", "t1", "--json"]) == .cancel(taskId: "t1", json: true))
        #expect(try CLIParser.parse(["status", "--include-finished", "--limit", "10"]) == .status(taskId: nil, includeFinished: true, limit: 10, json: false))
        #expect(try CLIParser.parse(["watch", "t1"]) == .watch(taskId: "t1", json: false))
        #expect(try CLIParser.parse(["pool", "status"]) == .poolStatus(json: false))
        #expect(try CLIParser.parse(["pool", "prepare", "--dir", "/tmp", "--count", "2"]) == .poolPrepare(dir: "/tmp", count: 2, json: false))
        #expect(try CLIParser.parse(["pool", "prune", "--keep", "2", "--apply"]) == .poolPrune(keepPerMount: 2, dryRun: false, convIds: nil, json: false))
        #expect(try CLIParser.parse(["mount", "resolve", "/tmp"]) == .mountResolve(dir: "/tmp", json: false))
        #expect(try CLIParser.parse(["install-daemon", "--dry-run"]) == .installDaemon(binaryPath: nil, dryRun: true))
        #expect(try CLIParser.parse(["uninstall-daemon", "--dry-run"]) == .uninstallDaemon(dryRun: true))
        #expect(try CLIParser.parse(["setup-agent", "--agent", "all", "--dry-run"]) == .setupAgent(agent: .all, binaryPath: nil, dryRun: true))
        #expect(try CLIParser.parse(["doctor", "--dry-run", "--json"]) == .doctor(dryRun: true, json: true))
        #expect(try CLIParser.parse(["wait", "tsk_1", "--after-event", "12", "--on", "progress,needs_attention,terminal", "--timeout-min", "2", "--remote", "http://127.0.0.1:17890", "--token", "cst_x", "--json"]) ==
            .wait(taskId: "tsk_1", afterEventId: 12, on: ["needs_attention", "progress", "terminal"], timeoutSec: 120.0, remoteURL: "http://127.0.0.1:17890", token: "cst_x", json: true))
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["wait", "tsk_1", "--after-event", "-1"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["wait", "tsk_1", "--on", "bogus"])
        }
        #expect(try CLIParser.parse(["lan", "status", "--json"]) == .lanStatus(json: true))
        #expect(try CLIParser.parse(["lan", "enable", "--port", "18080", "--allow-dir", "/tmp/a", "--default-dir", "/tmp/b", "--loopback", "--json"]) ==
            .lanEnable(port: 18080, allowedDirs: ["/tmp/a"], defaultDir: "/tmp/b", loopbackOnly: true, json: true))
        #expect(try CLIParser.parse(["lan", "disable"]) == .lanDisable(json: false))
        #expect(try CLIParser.parse(["lan", "rotate-token", "--json"]) == .lanRotateToken(json: true))
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["lan", "enable", "--port", "80"])
        }
        #expect(try CLIParser.parse(["-psn_0_123456"]) == .help)
        #expect(try CLIParser.parse(["onboard", "--step", "2", "--no-open-settings"]) ==
            .onboard(step: 2, noOpenSettings: true, snapshotPath: nil, hud: false))
        #expect(try CLIParser.parse(["setup-gui", "--snapshot", "/tmp/snap.png"]) ==
            .onboard(step: nil, noOpenSettings: false, snapshotPath: "/tmp/snap.png", hud: false))
        #expect(try CLIParser.parse(["onboard", "--hud", "--snapshot", "/tmp/hud.png"]) ==
            .onboard(step: nil, noOpenSettings: false, snapshotPath: "/tmp/hud.png", hud: true))
        #expect(try CLIParser.parse(["onboard", "--lang", "en"]) ==
            .onboard(step: nil, noOpenSettings: false, snapshotPath: nil, hud: false, lang: "en"))
        #expect(try CLIParser.parse(["respond", "t1", "allow"]) ==
            .respond(taskId: "t1", choice: "allow", confirmationId: nil, json: false))
        #expect(try CLIParser.parse(["respond", "--task-id", "t2", "--choice", "always", "--confirmation-id", "q1", "--json"]) ==
            .respond(taskId: "t2", choice: "always", confirmationId: "q1", json: true))
        #expect(try CLIParser.parse(["approvals", "list", "--json"]) ==
            .approvals(action: .list, path: nil, json: true))
        #expect(try CLIParser.parse(["approvals", "add", "/tmp/proj"]) ==
            .approvals(action: .add, path: "/tmp/proj", json: false))
        #expect(try CLIParser.parse(["approvals", "revoke", "/tmp/proj", "--json"]) ==
            .approvals(action: .revoke, path: "/tmp/proj", json: true))
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["approvals", "add"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["approvals", "bogus"])
        }
        #expect(try CLIParser.parse(["console", "--tab", "pool", "--new-task", "--snapshot", "/tmp/pool.png"]) ==
            .console(tab: "pool", snapshotPath: "/tmp/pool.png", showNewTask: true))
        #expect(try CLIParser.parse(["console", "--lang", "zh-CN", "--tab", "integrations"]) ==
            .console(tab: "integrations", snapshotPath: nil, showNewTask: false, lang: "zh-CN"))

        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["console", "--lang", "fr"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["onboard", "--step", "3"])
        }

        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hi", "--timeout", "0"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["setup-agent", "--agent", "unknown"])
        }
        #expect(throws: CLIParseError.self) {
            _ = try CLIParser.parse(["unknown-subcommand"])
        }
    }

    @Test("AgentSetup --dry-run and real install never place castor-host in ~/.gemini/config/skills/")
    func agentSetupSafetyAndDryRun() throws {
        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("castor-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        // Dry-run does not create files
        let dryPlan = try AgentSetup.run(agent: .all, binaryPath: "/usr/local/bin/castor", home: tempHome, dryRun: true)
        #expect(dryPlan.dryRun == true)
        #expect(dryPlan.actions.contains { $0.kind == "worker-skill" && $0.path.hasSuffix(".gemini/config/skills/castor-worker/SKILL.md") })
        let forbiddenPrefix = tempHome.appendingPathComponent(".gemini/config/skills").path
        for action in dryPlan.actions where action.kind == "host-skill" {
            #expect(!action.path.hasPrefix(forbiddenPrefix), "castor-host MUST NEVER be inside ~/.gemini/config/skills/: \(action.path)")
        }
        #expect(!FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".claude.json").path))

        // Real run writes MCP configs and skills cleanly
        let realPlan = try AgentSetup.run(agent: .all, binaryPath: "/usr/local/bin/castor", home: tempHome, dryRun: false)
        #expect(realPlan.dryRun == false)
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".gemini/config/skills/castor-worker/SKILL.md").path))
        #expect(!FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".gemini/config/skills/castor-host").path))
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".gemini/config/mcp_config.json").path))
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".gemini/antigravity-cli/skills/castor-host/SKILL.md").path))
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".agents/skills/castor-host/SKILL.md").path))
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".codex/config.toml").path))
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".claude.json").path))
        #expect(FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".cursor/mcp.json").path))

        // Fail-closed: corrupt JSON config throws without overwriting original file
        let corruptHome = FileManager.default.temporaryDirectory.appendingPathComponent("castor-corrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: corruptHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: corruptHome) }
        let brokenClaude = corruptHome.appendingPathComponent(".claude.json", isDirectory: false)
        try "{broken".write(to: brokenClaude, atomically: true, encoding: .utf8)
        #expect(throws: Error.self) {
            _ = try AgentSetup.run(agent: .claude, binaryPath: "/usr/local/bin/castor", home: corruptHome, dryRun: false)
        }
        #expect(try String(contentsOf: brokenClaude, encoding: .utf8) == "{broken")

        // Whitespace-only JSON MCP config should be initialized cleanly rather than failing JSON parsing
        let wsHome = FileManager.default.temporaryDirectory.appendingPathComponent("castor-ws-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: wsHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: wsHome) }
        let wsClaude = wsHome.appendingPathComponent(".claude.json", isDirectory: false)
        try "   \n\t  ".write(to: wsClaude, atomically: true, encoding: .utf8)
        let wsPlan = try AgentSetup.run(agent: .claude, binaryPath: "/usr/local/bin/castor", home: wsHome, dryRun: false)
        #expect(!wsPlan.actions.isEmpty)
        let wsUpdated = try String(contentsOf: wsClaude, encoding: .utf8)
        #expect(wsUpdated.contains("mcpServers"))
        #expect(wsUpdated.contains("castor"))

        // Standalone ensureWorkerSkillInstalled works even without configuring any editor
        let workerOnlyHome = FileManager.default.temporaryDirectory.appendingPathComponent("castor-worker-only-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workerOnlyHome) }
        let workerDest = try AgentSetup.ensureWorkerSkillInstalled(home: workerOnlyHome)
        let workerText = try String(contentsOf: workerDest, encoding: .utf8)
        #expect(workerText.contains("castor-worker"))
        #expect(workerText.contains("done.json"))
    }

    @Test("LaunchAgentManager plist XML contains label and daemon argument")
    func launchAgentPlistGeneration() throws {
        let xml = LaunchAgentManager.plistXML(binaryPath: "/usr/local/bin/castor")
        #expect(xml.contains("<string>dev.castor.daemon</string>"))
        #expect(xml.contains("<string>/usr/local/bin/castor</string>"))
        #expect(xml.contains("<string>daemon</string>"))
        #expect(xml.contains("<key>KeepAlive</key>"))
        #expect(xml.contains("<key>LimitLoadToSessionType</key>"))
        #expect(xml.contains("<string>Aqua</string>"))
    }
}

// MARK: - LAN HTTP MCP Gateway End-to-End Tests

private final class DummyLANAXDriver: AXDriving, @unchecked Sendable {
    let folders: [String]
    init(folders: [String]) { self.folders = folders }

    func systemState() async -> AXSystemState {
        AXSystemState(
            tccTrusted: true,
            geminiInstalled: true,
            geminiRunning: true,
            screenLocked: false,
            displayAsleep: false,
            activeUserAlias: "user1",
            connectedFolders: folders
        )
    }

    func resolveMount(targetDir: String) async throws -> MountResolveResult {
        let canon = CastorPaths.canonicalPath(targetDir)
        let mount = folders.map(CastorPaths.canonicalPath).first { canon == $0 || canon.hasPrefix($0 + "/") }
        return MountResolveResult(
            targetDir: canon,
            folderMode: mount == nil ? "unconnected" : (mount == canon ? "exact" : "parent"),
            mountDir: mount,
            activeUserAlias: "user1",
            connectedFolders: folders
        )
    }

    func sidebarSnapshot() async throws -> [SidebarConvSnapshot] { [] }

    func dispatch(
        dir: String,
        mountDir: String,
        prompt: String,
        model: String?,
        preferredConvIds: [String],
        excludedConvIds: [String],
        allowFolderMenu: Bool
    ) async throws -> AXDispatchResult {
        _ = (dir, prompt, model, preferredConvIds, excludedConvIds, allowFolderMenu)
        return AXDispatchResult(convId: "conv-lan-1", mountDir: mountDir, mode: "reuse")
    }

    func continueConv(convId: String, mountDir: String, prompt: String, model: String?) async throws -> AXContinueResult {
        _ = (mountDir, prompt, model)
        return AXContinueResult(convId: convId, sent: true)
    }

    func stopConv(convId: String, waitSec: Double) async throws -> Bool { _ = (convId, waitSec); return true }
    func preparePoolSlot(dir: String) async throws -> AXPrepareResult {
        AXPrepareResult(convId: "conv-prep-1", mountDir: dir, idleReady: true)
    }
    func deleteConv(convId: String) async throws -> Bool { _ = convId; return true }
    func renameConv(convId: String, title: String) async throws -> Bool { _ = (convId, title); return true }
    func allowToolOrBackupConfirmation(convId: String) async throws -> AXAttentionActionResult {
        AXAttentionActionResult(convId: convId)
    }
    func answerConfirmation(convId: String, expectTitle: String, buttonLabel: String) async throws -> Bool {
        _ = (convId, expectTitle, buttonLabel)
        return true
    }
    func inspectComposerDraft(includeText: Bool) async throws -> AXDraftInfo {
        _ = includeText
        return AXDraftInfo(composerReady: true, hasDraft: false, draftLength: 0)
    }
    func readModel() async throws -> String? { "Pro" }
    func listModels() async throws -> AXModelsResult { AXModelsResult(models: ["Pro", "Fast"], currentModel: "Pro") }
    func restartGeminiApp() async throws {}
}

@Suite("LAN HTTP MCP Gateway Tests")
struct LANHTTPGatewayTests {
    @Test("Streamable HTTP MCP lifecycle, auth, origin guard, workspace policy, chunked POST, SSE, and hot reload")
    func endToEndLANGatewayWithDaemon() async throws {
        let fm = FileManager.default
        let tempDir = URL(fileURLWithPath: "/tmp/c-lan-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let allowedDir = tempDir.appendingPathComponent("allowed", isDirectory: true)
        let defaultDir = tempDir.appendingPathComponent("default-ws", isDirectory: true)
        let deniedDir = tempDir.appendingPathComponent("private", isDirectory: true)
        try fm.createDirectory(at: allowedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: defaultDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: deniedDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("state.db", isDirectory: false)
        let sockURL = tempDir.appendingPathComponent("daemon.sock", isDirectory: false)
        let store = try SQLiteStore(dbPath: dbURL)
        let ax = DummyLANAXDriver(folders: [allowedDir.path, defaultDir.path, deniedDir.path])

        // Pre-seed a task in `deniedDir` so we can verify LAN status scope isolation
        let secretTask = TaskRecord(
            taskId: "tsk_private_host_only",
            nonce: "sec1",
            accountAlias: "user1",
            projectDir: deniedDir.path,
            mountDir: deniedDir.path,
            convId: "c_priv",
            phase: .done,
            briefText: "Secret local task",
            resultPath: tempDir.appendingPathComponent("sec.md").path,
            mailboxDir: tempDir.appendingPathComponent("sec_mb").path,
            summary: "Secret summary"
        )
        try await store.saveTask(secretTask)

        let daemon = DaemonService(store: store, ax: ax, socketURL: sockURL)
        try await daemon.start()
        let cdpClient = InProcessCDPClient(daemon: daemon)
        defer {
            Task { await daemon.stop() }
        }

        // Enable LAN via CDP/1 on ephemeral loopback port 0
        let lanStatus: LANStatusResult = try await cdpClient.callTyped(
            method: "lan.update",
            params: LANUpdateParams(
                enabled: true,
                port: 0,
                bindMode: .loopbackOnly,
                allowedFolders: [allowedDir.path],
                defaultWorkspaceDir: defaultDir.path,
                advertiseBonjour: false
            )
        )
        #expect(lanStatus.running == true)
        let port = try #require(lanStatus.listeningPort)
        #expect(port > 0)
        let token1 = lanStatus.config.token
        #expect(token1.hasPrefix("cst_"))

        let baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let mcpURL = baseURL.appendingPathComponent("mcp")
        let healthURL = baseURL.appendingPathComponent("health")

        // 1. Unauthenticated /health hides sensitive details
        let (unauthHealthData, unauthHealthResp) = try await URLSession.shared.data(from: healthURL)
        #expect((unauthHealthResp as? HTTPURLResponse)?.statusCode == 200)
        let unauthHealthJSON = try CDPCodec.decoder.decode(JSONValue.self, from: unauthHealthData)
        #expect(unauthHealthJSON["authRequired"]?.boolValue == true)
        #expect(unauthHealthJSON["allowedWorkspaces"] == nil)

        // 2. Authenticated /health reveals allowed workspaces & health
        var authHealthReq = URLRequest(url: healthURL)
        authHealthReq.setValue("Bearer \(token1)", forHTTPHeaderField: "Authorization")
        let (authHealthData, authHealthResp) = try await URLSession.shared.data(for: authHealthReq)
        #expect((authHealthResp as? HTTPURLResponse)?.statusCode == 200)
        let authHealthJSON = try CDPCodec.decoder.decode(JSONValue.self, from: authHealthData)
        #expect(authHealthJSON["tccTrusted"]?.boolValue == true)
        #expect(authHealthJSON["defaultWorkspace"]?.stringValue == LANConfigStore.normalizeFolderRoot(defaultDir.path))

        // 3. Unauthorized POST /mcp -> 401
        var unauthPost = URLRequest(url: mcpURL)
        unauthPost.httpMethod = "POST"
        unauthPost.setValue("application/json", forHTTPHeaderField: "Content-Type")
        unauthPost.httpBody = Data("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}".utf8)
        let (_, unauthPostResp) = try await URLSession.shared.data(for: unauthPost)
        #expect((unauthPostResp as? HTTPURLResponse)?.statusCode == 401)

        // 4. Evil Origin -> 403
        var evilReq = unauthPost
        evilReq.setValue("Bearer \(token1)", forHTTPHeaderField: "Authorization")
        evilReq.setValue("https://evil.example.com", forHTTPHeaderField: "Origin")
        let (_, evilResp) = try await URLSession.shared.data(for: evilReq)
        #expect((evilResp as? HTTPURLResponse)?.statusCode == 403)

        // 5. Initialize session -> returns Mcp-Session-Id header
        let (initJSON, initHTTP) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: nil,
            payload: .object([
                "jsonrpc": .string("2.0"),
                "id": .int(1),
                "method": .string("initialize"),
                "params": .object(["protocolVersion": .string("2025-11-25")]),
            ])
        )
        #expect(initHTTP.statusCode == 200)
        let sessionId = try #require(initHTTP.value(forHTTPHeaderField: "Mcp-Session-Id"))
        #expect(initJSON["result"]?["protocolVersion"]?.stringValue == "2025-11-25")

        // 6. Notification returns 202 Accepted
        let (_, notifHTTP) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object(["jsonrpc": .string("2.0"), "method": .string("notifications/initialized")])
        )
        #expect(notifHTTP.statusCode == 202)

        // 7. tools/list reflects workspace hint and optional dir (since defaultWorkspaceDir is set)
        let (toolsJSON, _) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object(["jsonrpc": .string("2.0"), "id": .int(2), "method": .string("tools/list")])
        )
        let tools = try #require(toolsJSON["result"]?["tools"]?.arrayValue)
        let dispatchSchema = try #require(tools.first { $0["name"]?.stringValue == "dispatch" })
        let reqArray: [JSONValue] = dispatchSchema["inputSchema"]?["required"]?.arrayValue ?? []
        let dispatchRequired = reqArray.compactMap { $0.stringValue }
        #expect(dispatchRequired == ["brief"])

        // 8. Dispatch disallowed directory -> ERR_UNMOUNTED_DIR
        let (deniedJSON, _) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object([
                "jsonrpc": .string("2.0"),
                "id": .int(3),
                "method": .string("tools/call"),
                "params": .object([
                    "name": .string("dispatch"),
                    "arguments": .object(["dir": .string(deniedDir.path), "brief": .string("Should be blocked")]),
                ]),
            ])
        )
        #expect(deniedJSON["result"]?["isError"]?.boolValue == true)
        #expect(deniedJSON["result"]?["structuredContent"]?["code"]?.stringValue == "ERR_UNMOUNTED_DIR")

        // 9. Dispatch without dir uses defaultWorkspaceDir
        let (defaultDispatchJSON, _) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object([
                "jsonrpc": .string("2.0"),
                "id": .int(4),
                "method": .string("tools/call"),
                "params": .object([
                    "name": .string("dispatch"),
                    "arguments": .object(["brief": .string("LAN default workspace test"), "background": .bool(true)]),
                ]),
            ])
        )
        #expect(defaultDispatchJSON["result"]?["isError"]?.boolValue == false)
        let dispatchResObj = try #require(defaultDispatchJSON["result"])
        let dispatchStructured = try #require(dispatchResObj["structuredContent"])
        let dispatchTaskObj = try #require(dispatchStructured["task"])
        let submittedDir = dispatchTaskObj["projectDir"]?.stringValue
        #expect(submittedDir == LANConfigStore.normalizeFolderRoot(defaultDir.path))

        // 10. status listing excludes pre-seeded private task outside allowedFolders, and inspecting it directly fails
        let (listJSON, _) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object([
                "jsonrpc": .string("2.0"),
                "id": .int(5),
                "method": .string("tools/call"),
                "params": .object([
                    "name": .string("status"),
                    "arguments": .object(["include_finished": .bool(true)]),
                ]),
            ])
        )
        let listResObj = try #require(listJSON["result"])
        let listStructured = try #require(listResObj["structuredContent"])
        let listTasksArray: [JSONValue] = listStructured["tasks"]?.arrayValue ?? []
        let visibleTaskIds = listTasksArray.compactMap { $0["taskId"]?.stringValue }
        #expect(!visibleTaskIds.contains("tsk_private_host_only"))

        let (inspectPrivateJSON, _) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object([
                "jsonrpc": .string("2.0"),
                "id": .int(6),
                "method": .string("tools/call"),
                "params": .object([
                    "name": .string("status"),
                    "arguments": .object(["task_id": .string("tsk_private_host_only")]),
                ]),
            ])
        )
        #expect(inspectPrivateJSON["result"]?["isError"]?.boolValue == true)

        // 11. Raw chunked Transfer-Encoding POST + GET SSE check
        let chunkedResponse = try sendRawHTTPRequest(
            port: port,
            rawHTTP: makeChunkedMCPPingRequest(token: token1, sessionId: sessionId)
        )
        #expect(chunkedResponse.contains("200 OK"))
        #expect(chunkedResponse.contains("\"id\":99"))

        let sseHead = try readInitialSSEResponse(port: port, token: token1, sessionId: sessionId)
        #expect(sseHead.contains("HTTP/1.1 200 OK"))
        #expect(sseHead.contains("text/event-stream"))
        #expect(sseHead.contains(": connected"))

        // 12. DELETE /mcp terminates session -> follow-up POST returns 404
        var delReq = URLRequest(url: mcpURL)
        delReq.httpMethod = "DELETE"
        delReq.setValue("Bearer \(token1)", forHTTPHeaderField: "Authorization")
        delReq.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")
        let (_, delResp) = try await URLSession.shared.data(for: delReq)
        #expect((delResp as? HTTPURLResponse)?.statusCode == 204)

        let (_, staleResp) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: sessionId,
            payload: .object(["jsonrpc": .string("2.0"), "id": .int(7), "method": .string("ping")])
        )
        #expect(staleResp.statusCode == 404)

        // 13. Token rotation hot reload: old token rejected, new token accepted
        let rotatedStatus: LANStatusResult = try await cdpClient.callTyped(
            method: "lan.update",
            params: LANUpdateParams(rotateToken: true)
        )
        let token2 = rotatedStatus.config.token
        #expect(token2 != token1)
        #expect(rotatedStatus.listeningPort == port)

        let (_, oldTokenResp) = try await postMCP(
            url: mcpURL,
            token: token1,
            sessionId: nil,
            payload: .object(["jsonrpc": .string("2.0"), "id": .int(8), "method": .string("ping")])
        )
        #expect(oldTokenResp.statusCode == 401)

        let (newTokenJSON, newTokenResp) = try await postMCP(
            url: mcpURL,
            token: token2,
            sessionId: nil,
            payload: .object(["jsonrpc": .string("2.0"), "id": .int(9), "method": .string("ping")])
        )
        #expect(newTokenResp.statusCode == 200)
        #expect(newTokenJSON["id"]?.intValue == 9)

        // 14. Disable stops listener
        let disabledStatus: LANStatusResult = try await cdpClient.callTyped(
            method: "lan.update",
            params: LANUpdateParams(enabled: false)
        )
        #expect(disabledStatus.running == false)

        // 15. Re-enable on an explicit non-zero loopback port (regression check against NWListener EINVAL)
        let explicitStatus: LANStatusResult = try await cdpClient.callTyped(
            method: "lan.update",
            params: LANUpdateParams(
                enabled: true,
                port: port,
                bindMode: .loopbackOnly,
                advertiseBonjour: false
            )
        )
        #expect(explicitStatus.running == true)
        #expect(explicitStatus.listeningPort == port)
        #expect(explicitStatus.lastError == nil)

        let (_, explicitHealthResp) = try await URLSession.shared.data(from: healthURL)
        #expect((explicitHealthResp as? HTTPURLResponse)?.statusCode == 200)

        let finalDisable: LANStatusResult = try await cdpClient.callTyped(
            method: "lan.update",
            params: LANUpdateParams(enabled: false)
        )
        #expect(finalDisable.running == false)
    }

    @Test("Reactive TaskWaiter (local + remote /events) wakes on progress, blocked, and terminal without polling and preserves cursor")
    func reactiveTaskWaiterLocalAndRemote() async throws {
        let fm = FileManager.default
        let tempDir = URL(fileURLWithPath: "/tmp/c-wait-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let allowedDir = tempDir.appendingPathComponent("allowed", isDirectory: true)
        let privateDir = tempDir.appendingPathComponent("private", isDirectory: true)
        try fm.createDirectory(at: allowedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: privateDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("state.db", isDirectory: false)
        let sockURL = tempDir.appendingPathComponent("daemon.sock", isDirectory: false)
        let store = try SQLiteStore(dbPath: dbURL)
        let ax = DummyLANAXDriver(folders: [allowedDir.path, privateDir.path])

        let privateTask = TaskRecord(
            taskId: "tsk_wait_priv",
            nonce: "wp",
            accountAlias: "user1",
            projectDir: privateDir.path,
            mountDir: privateDir.path,
            convId: "c_priv",
            phase: .running,
            briefText: "Private task",
            resultPath: tempDir.appendingPathComponent("p.md").path,
            mailboxDir: tempDir.appendingPathComponent("p_mb").path
        )
        try await store.saveTask(privateTask)

        var supConfig = TaskSupervisorConfig()
        supConfig.mailboxDebounceSec = 0.02
        supConfig.mailboxPollIntervalSec = 0.05
        let daemon = DaemonService(store: store, ax: ax, socketURL: sockURL, supervisorConfig: supConfig)
        try await daemon.start()
        let cdp = InProcessCDPClient(daemon: daemon)
        defer {
            Task { await daemon.stop() }
        }

        let lanStatus: LANStatusResult = try await cdp.callTyped(
            method: "lan.update",
            params: LANUpdateParams(
                enabled: true,
                port: 0,
                bindMode: .loopbackOnly,
                allowedFolders: [allowedDir.path],
                defaultWorkspaceDir: allowedDir.path,
                advertiseBonjour: false
            )
        )
        let port = try #require(lanStatus.listeningPort)
        let token = lanStatus.config.token
        let remoteURL = URL(string: "http://127.0.0.1:\(port)")!

        // Submit a live task via CDP
        let submitRes: TaskSubmitResult = try await cdp.callTyped(
            method: "task.submit",
            params: TaskSubmitParams(dir: allowedDir.path, briefText: "Reactive wait check")
        )
        let taskId = submitRes.task.taskId
        let taskNonce = submitRes.task.nonce
        let mailboxDir = URL(fileURLWithPath: submitRes.task.mailboxDir, isDirectory: true)
        let eventsFile = mailboxDir.appendingPathComponent("events.jsonl", isDirectory: false)
        let resultFile = mailboxDir.appendingPathComponent("result.md", isDirectory: false)
        let doneFile = mailboxDir.appendingPathComponent("done.json", isDirectory: false)

        // 1. Timeout cleanly when nothing matching has arrived yet (triggers: [.progress, .needsAttention, .terminal])
        let timeoutWake = try await TaskWaiter.waitLocal(
            client: cdp,
            taskId: taskId,
            afterEventId: 0,
            triggers: TaskWaitTrigger.defaultSet,
            timeoutSec: 0.20
        )
        #expect(timeoutWake.wakeReason == "timeout")
        #expect(timeoutWake.nextCommand?.contains("castor wait \(taskId)") == true)
        let baselineEventId = timeoutWake.eventId

        // 2. Append tolerant worker progress without ts -> wakes local TaskWaiter immediately + updates live summary
        async let liveProgressWait = TaskWaiter.waitLocal(
            client: cdp,
            taskId: taskId,
            afterEventId: baselineEventId,
            triggers: TaskWaitTrigger.defaultSet,
            timeoutSec: 5.0
        )
        try? await Task.sleep(nanoseconds: 120_000_000)
        try "{\"type\":\"progress\",\"step\":\"edit\",\"pct\":40,\"message\":\"Updating router\"}\n"
            .write(to: eventsFile, atomically: true, encoding: .utf8)

        let progressWake = try await liveProgressWait
        #expect(progressWake.wakeReason == "progress")
        #expect(progressWake.eventId > baselineEventId)
        #expect(progressWake.event?.eventType == "ctp.progress")
        #expect(progressWake.summary == "[40%] Updating router")

        // 3. Emit blocked event BEFORE calling wait -> lossless cursor catches it immediately!
        let existing = try String(contentsOf: eventsFile, encoding: .utf8)
        try (existing + "{\"type\":\"blocked\",\"message\":\"Confirm schema change\"}\n")
            .write(to: eventsFile, atomically: true, encoding: .utf8)
        try? await Task.sleep(nanoseconds: 200_000_000)

        let blockedReplay = try await TaskWaiter.waitLocal(
            client: cdp,
            taskId: taskId,
            afterEventId: progressWake.eventId,
            triggers: TaskWaitTrigger.defaultSet,
            timeoutSec: 2.0
        )
        #expect(blockedReplay.wakeReason == "needs_attention")
        #expect(blockedReplay.eventId > progressWake.eventId)
        #expect(blockedReplay.event?.eventType == "ctp.blocked")

        // 4. Remote GET /events?once=1 rejects unauthenticated and out-of-scope tasks, and wakes on live completion
        await #expect(throws: CastorError.self) {
            _ = try await TaskWaiter.waitRemote(
                baseURL: remoteURL,
                token: token,
                taskId: "tsk_wait_priv",
                afterEventId: 0,
                timeoutSec: 2.0
            )
        }

        async let remoteTerminalWait = TaskWaiter.waitRemote(
            baseURL: remoteURL,
            token: token,
            taskId: taskId,
            afterEventId: blockedReplay.eventId,
            triggers: TaskWaitTrigger.defaultSet,
            timeoutSec: 5.0
        )
        try? await Task.sleep(nanoseconds: 120_000_000)
        try "## Done\nAll checks ok.".write(to: resultFile, atomically: true, encoding: .utf8)
        let doneJSON = "{\"protocol\":\"ctp/1\",\"task_id\":\"\(taskId)\",\"nonce\":\"\(taskNonce)\",\"status\":\"ok\",\"summary\":\"Router updated\"}"
        try doneJSON.write(to: doneFile, atomically: true, encoding: .utf8)

        let remoteTerminal = try await remoteTerminalWait
        #expect(remoteTerminal.wakeReason == "terminal")
        #expect(remoteTerminal.isTerminal == true)
        #expect(remoteTerminal.phase == .done)
        #expect(remoteTerminal.resultText?.contains("All checks ok.") == true)
        #expect(remoteTerminal.nextCommand == nil)
    }

    private func postMCP(
        url: URL,
        token: String,
        sessionId: String?,
        payload: JSONValue
    ) async throws -> (JSONValue, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let sessionId {
            req.setValue(sessionId, forHTTPHeaderField: "Mcp-Session-Id")
        }
        req.httpBody = try CDPCodec.encoder.encode(payload)
        let (data, response) = try await URLSession.shared.data(for: req)
        let http = try #require(response as? HTTPURLResponse)
        if data.isEmpty {
            return (.null, http)
        }
        let decoded = try CDPCodec.decoder.decode(JSONValue.self, from: data)
        return (decoded, http)
    }

    private func makeChunkedMCPPingRequest(token: String, sessionId: String) -> String {
        let body = "{\"jsonrpc\":\"2.0\",\"id\":99,\"method\":\"ping\"}"
        let mid = body.index(body.startIndex, offsetBy: body.count / 2)
        let p1 = String(body[..<mid])
        let p2 = String(body[mid...])
        return "POST /mcp HTTP/1.1\r\n" +
            "Host: 127.0.0.1\r\n" +
            "Authorization: Bearer \(token)\r\n" +
            "Mcp-Session-Id: \(sessionId)\r\n" +
            "Content-Type: application/json\r\n" +
            "Transfer-Encoding: chunked\r\n" +
            "Connection: close\r\n\r\n" +
            "\(String(p1.utf8.count, radix: 16))\r\n\(p1)\r\n" +
            "\(String(p2.utf8.count, radix: 16))\r\n\(p2)\r\n" +
            "0\r\n\r\n"
    }

    private func connectLoopback(port: UInt16) throws -> Int32 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw CastorError(code: .internalError, message: "socket() failed")
        }
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else {
            Darwin.close(fd)
            throw CastorError(code: .internalError, message: "connect() failed: errno=\(errno)")
        }
        return fd
    }

    private func sendRawHTTPRequest(port: UInt16, rawHTTP: String) throws -> String {
        let fd = try connectLoopback(port: port)
        defer { Darwin.close(fd) }
        let out = Data(rawHTTP.utf8)
        out.withUnsafeBytes { raw in
            _ = Darwin.write(fd, raw.baseAddress!, raw.count)
        }
        var collected = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 {
                collected.append(contentsOf: buf[0..<n])
            } else {
                break
            }
        }
        return String(data: collected, encoding: .utf8) ?? ""
    }

    private func readInitialSSEResponse(port: UInt16, token: String, sessionId: String) throws -> String {
        let fd = try connectLoopback(port: port)
        defer { Darwin.close(fd) }
        let rawHTTP = "GET /mcp HTTP/1.1\r\n" +
            "Host: 127.0.0.1\r\n" +
            "Authorization: Bearer \(token)\r\n" +
            "Accept: text/event-stream\r\n" +
            "Mcp-Session-Id: \(sessionId)\r\n\r\n"
        let out = Data(rawHTTP.utf8)
        out.withUnsafeBytes { raw in
            _ = Darwin.write(fd, raw.baseAddress!, raw.count)
        }
        var collected = Data()
        var buf = [UInt8](repeating: 0, count: 2048)
        for _ in 0..<8 {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 {
                collected.append(contentsOf: buf[0..<n])
                if let text = String(data: collected, encoding: .utf8), text.contains(": connected") {
                    return text
                }
            } else {
                break
            }
        }
        return String(data: collected, encoding: .utf8) ?? ""
    }
}
