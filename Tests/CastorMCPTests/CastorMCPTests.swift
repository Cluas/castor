import Foundation
import Darwin
import Testing
@testable import CastorMCP
import CastorProtocol

// MARK: - Mock CDP Client

private actor MockCDPClient: CDPClientProtocol {
    var tasks: [String: TaskRecord] = [:]
    var resultTexts: [String: String] = [:]
    var slots: [SlotRecord] = []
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
            let detail = TaskDetailResult(task: record, resultText: resultTexts[p.taskId])
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(detail))

        case "task.list":
            let all = Array(tasks.values).sorted { $0.taskId < $1.taskId }
            return CDPResponse(id: "1", result: try JSONValue.encodeToValue(TaskListResult(tasks: all)))

        case "pool.status":
            let res = PoolStatusResult(accountAlias: "test@example.com", slots: slots)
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
        #expect(toolNames == Set(["dispatch", "followup", "steer", "cancel", "status", "pool_status"]))
        let dispatchTool = try #require(tools.first { $0["name"]?.stringValue == "dispatch" })
        #expect(dispatchTool["inputSchema"]?["properties"]?["ephemeral"]?["type"]?.stringValue == "boolean")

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
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: 120.0, background: true, allowFolderMenu: nil, ephemeral: false, json: false))
        #expect(try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hello", "--ephemeral"]) ==
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: nil, background: false, allowFolderMenu: nil, ephemeral: true, json: false))
        #expect(try CLIParser.parse(["run", "--dir", "/tmp", "--brief", "hello", "--auto-delete"]) ==
            .run(dir: "/tmp", brief: "hello", model: nil, convTitle: nil, timeoutSec: nil, background: false, allowFolderMenu: nil, ephemeral: true, json: false))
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
        #expect(try CLIParser.parse(["-psn_0_123456"]) == .help)
        #expect(try CLIParser.parse(["onboard", "--step", "2", "--no-open-settings"]) ==
            .onboard(step: 2, noOpenSettings: true, snapshotPath: nil, hud: false))
        #expect(try CLIParser.parse(["setup-gui", "--snapshot", "/tmp/snap.png"]) ==
            .onboard(step: nil, noOpenSettings: false, snapshotPath: "/tmp/snap.png", hud: false))
        #expect(try CLIParser.parse(["onboard", "--hud", "--snapshot", "/tmp/hud.png"]) ==
            .onboard(step: nil, noOpenSettings: false, snapshotPath: "/tmp/hud.png", hud: true))
        #expect(try CLIParser.parse(["onboard", "--lang", "en"]) ==
            .onboard(step: nil, noOpenSettings: false, snapshotPath: nil, hud: false, lang: "en"))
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
