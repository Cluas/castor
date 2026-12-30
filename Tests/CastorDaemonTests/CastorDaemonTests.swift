import CastorDaemon
import CastorProtocol
import CastorStore
import Foundation
import Testing

@Suite("CastorDaemon")
struct CastorDaemonTests {
    private func fastConfig(draftBackupDir: URL? = nil) -> TaskSupervisorConfig {
        TaskSupervisorConfig(
            sidebarPollIntervalSec: 0.04,
            watchdogIntervalSec: 60.0, // Driven deterministically in watchdog tests
            mailboxDebounceSec: 0.02,
            mailboxPollIntervalSec: 0.04,
            defaultTimeoutSec: 30.0,
            attentionTimeoutSec: 0.25,
            idleConfirmSec: 0.05,
            nudgeGraceSec: 0.15,
            maxContinueAttempts: 2,
            reserveDurationSec: 7200,
            maxGeminiRssBytes: 4 * 1024 * 1024 * 1024,
            maxGeminiUptimeSec: 20 * 3600,
            slowAxThresholdMs: 5000.0,
            slowAxConsecutiveCount: 3,
            draftBackupDir: draftBackupDir,
            autoGcEnabled: true,
            autoGcIntervalSec: 300.0,
            autoGcKeepPerMount: 2,
            maxSlotTurns: 15,
            maxDeleteAttempts: 5,
            ephemeralCleanupPollIntervalSec: 0.02,
            ephemeralCleanupMaxWaitSec: 0.5
        )
    }

    // MARK: - 1. CTP/1 Submit -> events.jsonl -> valid done.json (ok & blocked fast-return)

    @Test("CTP/1 submit -> events.jsonl progress -> valid done.json (ok)")
    func ctpSubmitEventsAndValidDoneOk() async throws {
        let projectDir = try makeTempTestDir(prefix: "proj")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let stream = await supervisor.subscribe()
        let collectedEvents = EventCollector()
        let subTask = Task {
            for await ev in stream {
                await collectedEvents.append(ev)
            }
        }
        defer { subTask.cancel() }

        let submitRes = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Implement feature X and run tests",
            model: "Neon",
            convTitle: "Feature X"
        ))
        let task = submitRes.task
        #expect(task.phase == .running)
        #expect(task.convId != nil)

        // Verify task.json and brief.md were written
        let mailboxDir = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)
        let manifestData = try Data(contentsOf: mailboxDir.appendingPathComponent("task.json"))
        let manifest = try CDPCodec.decoder.decode(CTPTaskManifest.self, from: manifestData)
        #expect(manifest.protocol == "ctp/1")
        #expect(manifest.taskId == task.taskId)
        #expect(manifest.nonce == task.nonce)
        #expect(manifest.isFollowup == false)

        let briefText = try String(contentsOf: mailboxDir.appendingPathComponent("brief.md"), encoding: .utf8)
        #expect(briefText == "Implement feature X and run tests")

        // Verify wire prompt format
        let dispatchCalls = await ax.dispatchCalls
        #expect(dispatchCalls.count == 1)
        #expect(dispatchCalls[0].prompt == "CTP/1 task=.castor/tasks/\(task.taskId)/task.json nonce=\(task.nonce)")

        // Write progress and milestone lines to events.jsonl
        let ev1 = CTPEventEntry(type: .progress, step: "analyze", pct: 25, message: "Reading files")
        let ev2 = CTPEventEntry(type: .milestone, step: "tests", pct: 80, message: "Unit tests passing")
        var eventsBytes = try CDPCodec.encoder.encode(ev1)
        eventsBytes.append(0x0A)
        eventsBytes.append(try CDPCodec.encoder.encode(ev2))
        eventsBytes.append(0x0A)
        try eventsBytes.write(to: mailboxDir.appendingPathComponent("events.jsonl"), options: .atomic)

        // Wait for progress events
        let sawProgress = await waitUntil(timeoutSec: 3.0) {
            await collectedEvents.events.filter { $0.event == "task.progress" }.count >= 2
        }
        #expect(sawProgress)

        // Write result.md and valid done.json
        try Data("# Done\nAll tests pass.\n".utf8).write(to: mailboxDir.appendingPathComponent("result.md"))
        let receipt = CTPDoneReceipt(
            taskId: task.taskId,
            nonce: task.nonce,
            status: .ok,
            summary: "Implemented feature X with passing tests",
            changedFiles: ["Sources/Foo.swift"],
            checks: [CTPCheckResult(cmd: "swift test", exitCode: 0, summary: "12 passed")]
        )
        try CDPCodec.encoder.encode(receipt).write(to: mailboxDir.appendingPathComponent("done.json"), options: .atomic)

        let reachedDone = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: task.taskId)).task.phase) == .done
        }
        #expect(reachedDone)

        let detail = try await supervisor.get(TaskGetParams(taskId: task.taskId))
        #expect(detail.task.phase == .done)
        #expect(detail.task.protocolFallback == false)
        #expect(detail.task.summary == "Implemented feature X with passing tests")
        #expect(detail.receipt == receipt)
        #expect(detail.resultText?.contains("All tests pass") == true)
        #expect(detail.events.contains(where: { $0.eventType == "ctp.progress" }))
        #expect(detail.events.contains(where: { $0.eventType == "ctp.milestone" }))

        // Verify slot released with 2h reservation
        let taskConvId = try #require(task.convId)
        let slot = try #require(try await store.loadSlot(accountAlias: "tester", convId: taskConvId))
        #expect(slot.status == .idle)
        #expect(slot.busyTaskId == nil)
        let reservedUntil = try #require(slot.reservedUntil)
        #expect(reservedUntil.timeIntervalSinceNow > 7000)
    }

    @Test("CTP/1 done.json blocked fast-return surfaces CTPBlocker immediately")
    func ctpBlockedFastReturn() async throws {
        let projectDir = try makeTempTestDir(prefix: "blk")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let stream = await supervisor.subscribe()
        let collected = EventCollector()
        let subTask = Task {
            for await ev in stream { await collected.append(ev) }
        }
        defer { subTask.cancel() }

        let submitRes = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Run npm install and build",
            timeoutSec: 600
        ))
        let task = submitRes.task
        let mailboxDir = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)

        let blocker = CTPBlocker(
            kind: "host_command",
            message: "Sandbox has no network access for npm install",
            suggestedCommand: "npm install"
        )
        let receipt = CTPDoneReceipt(
            taskId: task.taskId,
            nonce: task.nonce,
            status: .blocked,
            summary: "Blocked waiting for host npm install",
            blocked: blocker
        )
        try CDPCodec.encoder.encode(receipt).write(to: mailboxDir.appendingPathComponent("done.json"), options: .atomic)

        let reachedBlocked = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: task.taskId)).task.phase) == .blocked
        }
        #expect(reachedBlocked)

        let detail = try await supervisor.get(TaskGetParams(taskId: task.taskId))
        #expect(detail.task.phase == .blocked)
        #expect(detail.receipt?.blocked == blocker)

        let sawBlockedEvent = await waitUntil(timeoutSec: 2.0) {
            let stateEvents = await collected.events.filter { $0.event == "task.state" && $0.taskId == task.taskId }
            return stateEvents.contains(where: { $0.payload["phase"]?.stringValue == "blocked" })
        }
        #expect(sawBlockedEvent)
        let stateEvents = await collected.events.filter { $0.event == "task.state" && $0.taskId == task.taskId }
        let blockedEvent = stateEvents.first(where: { $0.payload["phase"]?.stringValue == "blocked" })
        #expect(blockedEvent?.payload["blocked"]?["suggested_command"]?.stringValue == "npm install")
    }

    // MARK: - 2. Nonce mismatch rejection + graceful result.md fallback

    @Test("done.json nonce mismatch is rejected and falls back to result.md after single nudge")
    func nonceMismatchRejectionAndResultFallback() async throws {
        let projectDir = try makeTempTestDir(prefix: "nonce")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        // When nudge is sent, leave conversation idle (simulating model ignoring done.json)
        await ax.setOnContinueHook { call in
            AXContinueResult(convId: call.convId, sent: true)
        }

        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let submitRes = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Produce report"
        ))
        let task = submitRes.task
        let convId = try #require(task.convId)
        let mailboxDir = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)

        // Write done.json with WRONG nonce!
        let badReceipt = CTPDoneReceipt(
            taskId: task.taskId,
            nonce: "wrong-nonce-9999",
            status: .ok,
            summary: "Crosstalk from another task"
        )
        try CDPCodec.encoder.encode(badReceipt).write(to: mailboxDir.appendingPathComponent("done.json"), options: .atomic)

        // Wait for rejection event to be recorded
        let sawRejected = await waitUntil(timeoutSec: 2.0) {
            let detail = try? await supervisor.get(TaskGetParams(taskId: task.taskId))
            return detail?.events.contains(where: { $0.eventType == "ctp.receipt_rejected" }) == true
        }
        #expect(sawRejected)

        // Task MUST still be running (bad nonce rejected!)
        let midDetail = try await supervisor.get(TaskGetParams(taskId: task.taskId))
        #expect(midDetail.task.phase == .running)
        #expect(midDetail.receipt == nil)

        // Now write result.md and mark conversation idle
        try Data("# Fallback Report\nCompleted all requested changes.\n".utf8)
            .write(to: mailboxDir.appendingPathComponent("result.md"), options: .atomic)
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: convId,
            titleDesc: "Task \(convId)",
            isBusy: false,
            needsAttention: false,
            isSelected: true
        ))

        let completedFallback = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: task.taskId)).task.phase) == .done
        }
        #expect(completedFallback)

        let finalDetail = try await supervisor.get(TaskGetParams(taskId: task.taskId))
        #expect(finalDetail.task.phase == .done)
        #expect(finalDetail.task.protocolFallback == true)
        #expect(finalDetail.receipt == nil) // Bad-nonce done.json still NOT trusted
        #expect(finalDetail.resultText?.contains("Fallback Report") == true)

        // Verify self-contained nudge prompt includes header, rejection reason, and JSON guidance
        let continues = await ax.continueCalls
        #expect(continues.count == 1)
        #expect(continues[0].prompt.hasPrefix("CTP/1 nudge=.castor/tasks/\(task.taskId)/done.json task_id=\(task.taskId) nonce=\(task.nonce)"))
        #expect(continues[0].prompt.contains("Nonce mismatch"))
        #expect(continues[0].prompt.contains(".castor/tasks/\(task.taskId)/result.md"))
    }

    // MARK: - 3. Followup & Mid-task Steer writing inbox.jsonl

    @Test("followup and mid-task steer append CTPInboxEntry lines to inbox.jsonl")
    func followupAndMidTaskSteerWriteInboxJsonl() async throws {
        let projectDir = try makeTempTestDir(prefix: "inbox")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // Prepare an idle slot first
        let prep = try await SlotScheduler(store: store, ax: ax).preparePool(dir: projectDir.path, count: 1)
        let convId = try #require(prep.createdConvIds.first)

        // Followup on that conversation
        let followupRes = try await supervisor.followup(TaskFollowupParams(
            convId: convId,
            dir: projectDir.path,
            text: "Now add edge-case tests too",
            model: "Neon"
        ))
        let task = followupRes.task
        #expect(task.phase == .running)
        #expect(task.convId == convId)

        // Mid-task steer
        _ = try await supervisor.steer(TaskSteerParams(
            taskId: task.taskId,
            text: "Also verify error messages"
        ))

        let inboxURL = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)
            .appendingPathComponent("inbox.jsonl")
        let inboxText = try String(contentsOf: inboxURL, encoding: .utf8)
        let lines = inboxText.split(separator: "\n").map(String.init)
        #expect(lines.count == 2)

        let entry1 = try CDPCodec.decoder.decode(CTPInboxEntry.self, from: Data(lines[0].utf8))
        let entry2 = try CDPCodec.decoder.decode(CTPInboxEntry.self, from: Data(lines[1].utf8))
        #expect(entry1.kind == .followup)
        #expect(entry1.text == "Now add edge-case tests too")
        #expect(entry1.nonce == task.nonce)

        #expect(entry2.kind == .steer)
        #expect(entry2.text == "Also verify error messages")
        #expect(entry2.nonce == task.nonce)

        let continues = await ax.continueCalls
        #expect(continues.count == 2)
        #expect(continues[0].prompt == "CTP/1 followup=.castor/tasks/\(task.taskId)/task.json nonce=\(task.nonce)")
        #expect(continues[1].prompt == "CTP/1 steer=.castor/tasks/\(task.taskId)/inbox.jsonl nonce=\(task.nonce)")
    }

    // MARK: - 4. Cancel calls ax.stopConv and releases slot immediately

    @Test("cancel stops conversation via AX and immediately releases slot")
    func cancelStopsConvAndReleasesSlot() async throws {
        let projectDir = try makeTempTestDir(prefix: "cancel")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let submitRes = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Long running refactor"
        ))
        let task = submitRes.task
        let convId = try #require(task.convId)

        let cancelRes = try await supervisor.cancel(TaskCancelParams(taskId: task.taskId))
        #expect(cancelRes.task.phase == .cancelled)
        #expect(cancelRes.task.error?.code == .cancelled)

        let stops = await ax.stopCalls
        #expect(stops == [convId])

        // Slot must be released immediately with NO 2h reservation
        let slot = try #require(try await store.loadSlot(accountAlias: "tester", convId: convId))
        #expect(slot.status == .idle)
        #expect(slot.busyTaskId == nil)
        #expect(slot.reservedUntil == nil)
    }

    // MARK: - 5. MAYBE_SENT non-retry invariant

    @Test("MAYBE_SENT never retries or redispatches on submit or followup")
    func maybeSentNeverRetries() async throws {
        let projectDir = try makeTempTestDir(prefix: "maybe")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        // Even if retryable were mistakenly true, MAYBE_SENT MUST NOT retry!
        await ax.enqueueDispatchErrors([
            CastorError(code: .maybeSent, message: "Return key sent but busy transition ambiguous", retryable: true),
        ])

        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        do {
            _ = try await supervisor.submit(TaskSubmitParams(
                dir: projectDir.path,
                briefText: "Mutating deployment script"
            ))
            Issue.record("Expected MAYBE_SENT error to be thrown")
        } catch let err as CastorError {
            #expect(err.code == .maybeSent)
        }

        // CRITICAL: ax.dispatch MUST have been called ONCE and NEVER retried!
        #expect(await ax.dispatchCalls.count == 1)

        let allTasks = try await store.listTasks(includeTerminal: true, limit: 10)
        #expect(allTasks.count == 1)
        #expect(allTasks[0].phase == .failed)
        #expect(allTasks[0].error?.code == .maybeSent)
        #expect(allTasks[0].continueCount == 0)

        // Also test MAYBE_SENT on followup
        await ax.enqueueContinueErrors([
            CastorError(code: .maybeSent, message: "Ambiguous followup send", retryable: true),
        ])
        do {
            _ = try await supervisor.followup(TaskFollowupParams(
                convId: "conv-existing",
                dir: projectDir.path,
                text: "Apply migration"
            ))
            Issue.record("Expected MAYBE_SENT error on followup")
        } catch let err as CastorError {
            #expect(err.code == .maybeSent)
        }
        #expect(await ax.continueCalls.count == 1)
        let slot = try #require(try await store.loadSlot(accountAlias: "tester", convId: "conv-existing"))
        #expect(slot.status == .needsAttention)
    }

    // MARK: - 6. needsAttention auto-handling & timeout failure

    @Test("needsAttention auto-allows tool and fails with convUnhealthy if unresolved past threshold")
    func needsAttentionAutoAllowAndTimeout() async throws {
        let projectDir = try makeTempTestDir(prefix: "attn")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // Case A: Tool gets allowed and resumes running
        let task1 = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Task needing tool approval"
        )).task
        let conv1 = try #require(task1.convId)

        await ax.setAttentionBehavior { cid in
            AXAttentionActionResult(convId: cid, toolAllowed: "shell_exec", backupSkipped: false, stillNeedsAttention: false)
        }
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: conv1,
            titleDesc: "Task 1",
            isBusy: false,
            needsAttention: true,
            isSelected: true
        ))

        let resolved = await waitUntil(timeoutSec: 2.0) {
            let calls = await ax.attentionCalls
            let detail = try? await supervisor.get(TaskGetParams(taskId: task1.taskId))
            return calls.contains(conv1) && detail?.task.phase == .running
        }
        #expect(resolved)

        // Complete task1 cleanly
        let receipt1 = CTPDoneReceipt(taskId: task1.taskId, nonce: task1.nonce, status: .ok, summary: "ok")
        try CDPCodec.encoder.encode(receipt1).write(
            to: URL(fileURLWithPath: task1.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )
        #expect(await waitUntil(timeoutSec: 2.0) {
            (try? await supervisor.get(TaskGetParams(taskId: task1.taskId)).task.phase) == .done
        })

        // Case B: Unresolved attention past attentionTimeoutSec (0.25s) -> fails with .convUnhealthy
        let task2 = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Task stuck in attention"
        )).task
        let conv2 = try #require(task2.convId)

        await ax.setAttentionBehavior { cid in
            AXAttentionActionResult(convId: cid, toolAllowed: nil, backupSkipped: false, stillNeedsAttention: true)
        }
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: conv2,
            titleDesc: "Task 2",
            isBusy: false,
            needsAttention: true,
            isSelected: true
        ))

        let failedUnhealthy = await waitUntil(timeoutSec: 2.0) {
            let detail = try? await supervisor.get(TaskGetParams(taskId: task2.taskId))
            return detail?.task.phase == .failed && detail?.task.error?.code == .convUnhealthy
        }
        #expect(failedUnhealthy)
    }

    // MARK: - 7. SlotScheduler preparePool & prunePool

    @Test("SlotScheduler preparePool preserves existing slots and prunePool never deletes needsAttention")
    func slotSchedulerPrepareAndPrune() async throws {
        let projectDir = try makeTempTestDir(prefix: "pool")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let scheduler = SlotScheduler(store: store, ax: ax)

        // Prepare 2 slots, then prepare 2 more -> must have all 4 without prematurely retiring
        let prep1 = try await scheduler.preparePool(dir: projectDir.path, count: 2)
        let prep2 = try await scheduler.preparePool(dir: projectDir.path, count: 2)
        #expect(prep1.createdConvIds.count == 2)
        #expect(prep2.createdConvIds.count == 2)

        let statusBefore = try await scheduler.status()
        #expect(statusBefore.slots.count == 4)
        #expect(statusBefore.slots.allSatisfy { $0.status == .idle })

        // Mark one slot as needsAttention
        let protectedConv = prep1.createdConvIds[0]
        try await store.markSlotStatus(accountAlias: "tester", convId: protectedConv, status: .needsAttention)

        // Dry run with keepPerMount = 1 -> should propose 2 candidates (never the needsAttention slot!)
        let dryRes = try await scheduler.prunePool(params: PoolPruneParams(keepPerMount: 1, dryRun: true))
        #expect(dryRes.candidateConvIds.count == 2)
        #expect(!dryRes.candidateConvIds.contains(protectedConv))
        #expect(dryRes.deletedConvIds.isEmpty)

        // Explicit prune attempting to delete protectedConv + one idle slot -> protectedConv skipped!
        let targetIdle = prep1.createdConvIds[1]
        let explicitRes = try await scheduler.prunePool(params: PoolPruneParams(
            keepPerMount: 1,
            dryRun: false,
            convIds: [protectedConv, targetIdle]
        ))
        #expect(explicitRes.candidateConvIds == [targetIdle])
        #expect(explicitRes.deletedConvIds == [targetIdle])
        #expect(try await store.loadSlot(accountAlias: "tester", convId: protectedConv)?.status == .needsAttention)
        #expect(try await store.loadSlot(accountAlias: "tester", convId: targetIdle) == nil)
    }

    // MARK: - 8. Watchdog: screen lock, manual quit, draft-aware preventive & forced slow restart

    @Test("Watchdog detects screen lock, manual quit, skips preventive restart on draft, backs up 0600 on forced slow restart")
    func watchdogBehaviors() async throws {
        let projectDir = try makeTempTestDir(prefix: "wdog")
        let backupDir = try makeTempTestDir(prefix: "drafts")
        defer {
            try? FileManager.default.removeItem(at: projectDir)
            try? FileManager.default.removeItem(at: backupDir)
        }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig(draftBackupDir: backupDir))
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let stream = await supervisor.subscribe()
        let collector = EventCollector()
        let subTask = Task {
            for await ev in stream { await collector.append(ev) }
        }
        defer { subTask.cancel() }

        // 1. Screen lock detection
        await ax.updateSystemState { $0.screenLocked = true }
        await supervisor.runWatchdogTick()
        await ax.updateSystemState { $0.screenLocked = false }
        await supervisor.runWatchdogTick()

        // 2. Manual Gemini quit detection (must NOT auto-restart!)
        await ax.updateSystemState { $0.geminiRunning = false }
        await supervisor.runWatchdogTick()
        #expect(await ax.restartCount == 0)

        // Gemini launched again by user
        await ax.updateSystemState { $0.geminiRunning = true }
        await supervisor.runWatchdogTick()

        // 3. Preventive restart (>20h uptime) SKIPPED when composer draft exists
        await ax.setDraftInfo(AXDraftInfo(
            composerReady: true,
            hasDraft: true,
            draftLength: 24,
            draftText: "Unsent important message"
        ))
        await ax.updateSystemState { $0.geminiUptimeSec = 21 * 3600 }
        await supervisor.runWatchdogTick()
        #expect(await ax.restartCount == 0)

        // Start a busy task so we also verify resume after forced slow restart
        let runningTask = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "In-flight task during slow AX restart"
        )).task

        // 4. Forced slow AX restart (3 consecutive slow AX calls): MUST back up draft 0600, restart, and resume busy task!
        await supervisor.recordSlowAxObservation(durationMs: 6500, timedOut: false)
        await supervisor.recordSlowAxObservation(durationMs: 7000, timedOut: false)
        await supervisor.recordSlowAxObservation(durationMs: 8000, timedOut: true)
        await supervisor.runWatchdogTick()

        #expect(await ax.restartCount == 1)

        // Verify 0600 draft backup file exists with exact draft contents
        let backupFiles = try FileManager.default.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil)
        #expect(backupFiles.count == 1)
        let backupFile = try #require(backupFiles.first)
        let backedUpText = try String(contentsOf: backupFile, encoding: .utf8)
        #expect(backedUpText == "Unsent important message")
        let attrs = try FileManager.default.attributesOfItem(atPath: backupFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        // Verify busy task was resumed via ax.continueConv
        let continues = await ax.continueCalls
        #expect(continues.contains(where: { $0.convId == runningTask.convId && $0.prompt.contains(runningTask.nonce) }))

        // Verify watchdog events emitted
        let gotEvents = await waitUntil(timeoutSec: 2.0) {
            let kinds = Set(await collector.events.compactMap { $0.payload["kind"]?.stringValue })
            return kinds.contains("screen_locked") &&
                kinds.contains("gemini_quit_detected") &&
                kinds.contains("restart_skipped_draft") &&
                kinds.contains("draft_backed_up") &&
                kinds.contains("gemini_restarted")
        }
        #expect(gotEvents)
    }

    // MARK: - 9. End-to-end UnixSocketServer CDP/1 RPC + task.subscribe streaming

    @Test("End-to-end UnixSocketServer CDP/1 RPC (all 12 methods) + 0600 socket + task.subscribe streaming")
    func unixSocketServerEndToEndRPCAndStreaming() async throws {
        let rootDir = try makeTempTestDir(prefix: "sock")
        let projectDir = rootDir.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let socketURL = rootDir.appendingPathComponent("d.sock", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        // Create a stale file at socketURL to verify unlink-before-bind
        try Data("stale".utf8).write(to: socketURL)

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let daemon = DaemonService(
            store: store,
            ax: ax,
            socketURL: socketURL,
            supervisorConfig: fastConfig()
        )
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        // Verify 0600 socket permissions
        let sockAttrs = try FileManager.default.attributesOfItem(atPath: socketURL.path)
        let sockPerms = (sockAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(sockPerms == 0o600)

        let rpcClient = try TestUnixClient(socketURL: socketURL)

        // 1. daemon.health
        let healthResp = try rpcClient.rpc(method: "daemon.health")
        #expect(healthResp.error == nil)
        let health = try #require(healthResp.result).decode(DaemonHealthResult.self)
        #expect(health.tccTrusted == true)
        #expect(health.geminiRunning == true)

        // 2. mount.resolve
        let mountResp = try rpcClient.rpc(
            method: "mount.resolve",
            params: try JSONValue.encodeToValue(MountResolveParams(dir: projectDir.path))
        )
        let mount = try #require(mountResp.result).decode(MountResolveResult.self)
        #expect(mount.folderMode == "exact")

        // 3. pool.prepare
        let prepResp = try rpcClient.rpc(
            method: "pool.prepare",
            params: try JSONValue.encodeToValue(PoolPrepareParams(dir: projectDir.path, count: 2))
        )
        let prep = try #require(prepResp.result).decode(PoolPrepareResult.self)
        #expect(prep.createdConvIds.count == 2)

        // 4. pool.status
        let poolStatusResp = try rpcClient.rpc(method: "pool.status")
        let poolStatus = try #require(poolStatusResp.result).decode(PoolStatusResult.self)
        #expect(poolStatus.slots.count == 2)

        // 5. pool.prune (dryRun)
        let pruneResp = try rpcClient.rpc(
            method: "pool.prune",
            params: try JSONValue.encodeToValue(PoolPruneParams(keepPerMount: 1, dryRun: true))
        )
        let prune = try #require(pruneResp.result).decode(PoolPruneResult.self)
        #expect(prune.candidateConvIds.count == 1)
        #expect(prune.deletedConvIds.isEmpty)

        // 6. Open a second connection for task.subscribe streaming!
        let subClient = try TestUnixClient(socketURL: socketURL)
        let subInitResp = try subClient.rpc(method: "task.subscribe", params: .object([:]))
        #expect(subInitResp.error == nil)
        #expect(subInitResp.result?["subscribed"]?.boolValue == true)

        // 7. task.submit over RPC
        let submitResp = try rpcClient.rpc(
            method: "task.submit",
            params: try JSONValue.encodeToValue(TaskSubmitParams(
                dir: projectDir.path,
                briefText: "Streamed RPC task"
            ))
        )
        let submitted = try #require(submitResp.result).decode(TaskSubmitResult.self)
        let taskId = submitted.task.taskId

        // 8. task.steer over RPC
        let steerResp = try rpcClient.rpc(
            method: "task.steer",
            params: try JSONValue.encodeToValue(TaskSteerParams(taskId: taskId, text: "Keep it concise"))
        )
        #expect(steerResp.error == nil)

        // 9. task.list over RPC (with empty params to verify defaulted decoding)
        let listResp = try rpcClient.rpc(method: "task.list", params: .object([:]))
        let listResult = try #require(listResp.result).decode(TaskListResult.self)
        #expect(listResult.tasks.contains(where: { $0.taskId == taskId }))

        // Complete task via done.json so subscriber receives real-time task.state = done!
        let receipt = CTPDoneReceipt(taskId: taskId, nonce: submitted.task.nonce, status: .ok, summary: "RPC done")
        try CDPCodec.encoder.encode(receipt).write(
            to: URL(fileURLWithPath: submitted.task.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )

        // Read streamed CDPEvents from subClient until we see task.state phase == "done"
        var receivedDoneEvent = false
        for _ in 0..<25 {
            let frame = try subClient.readFrame(timeoutMs: 3000)
            if case .event(let ev) = frame,
               ev.taskId == taskId,
               ev.event == "task.state",
               ev.payload["phase"]?.stringValue == "done" {
                receivedDoneEvent = true
                break
            }
        }
        #expect(receivedDoneEvent)

        // 10. task.get over RPC
        let getResp = try rpcClient.rpc(
            method: "task.get",
            params: try JSONValue.encodeToValue(TaskGetParams(taskId: taskId))
        )
        let detail = try #require(getResp.result).decode(TaskDetailResult.self)
        #expect(detail.task.phase == .done)
        #expect(detail.receipt?.summary == "RPC done")

        // 11. task.followup + 12. task.cancel over RPC
        let followResp = try rpcClient.rpc(
            method: "task.followup",
            params: try JSONValue.encodeToValue(TaskFollowupParams(
                convId: try #require(submitted.task.convId),
                dir: projectDir.path,
                text: "Followup turn"
            ))
        )
        let followed = try #require(followResp.result).decode(TaskSubmitResult.self)
        #expect(followed.task.phase == .running)

        let cancelResp = try rpcClient.rpc(
            method: "task.cancel",
            params: try JSONValue.encodeToValue(TaskCancelParams(taskId: followed.task.taskId))
        )
        let cancelled = try #require(cancelResp.result).decode(TaskSubmitResult.self)
        #expect(cancelled.task.phase == .cancelled)

        // Clean stop unlinks socket and wakes waitUntilStopped
        let waitTask = Task { await daemon.waitUntilStopped() }
        await daemon.stop()
        await waitTask.value
        #expect(!FileManager.default.fileExists(atPath: socketURL.path))
    }

    // MARK: - 10. 20-Task Concurrent Dispatch Stress Test (Single Shared Sidebar Snapshot!)

    @Test("20-task concurrent dispatch stress test uses single shared sidebarSnapshot per tick with zero lock timeouts")
    func twentyTaskConcurrentDispatchStressTest() async throws {
        let projectDir = try makeTempTestDir(prefix: "stress20")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])

        // Use a long sidebarPollIntervalSec so we can drive ticks deterministically AND prove
        // 1 tick across all 20 active tasks invokes ax.sidebarSnapshot() EXACTLY ONCE!
        var cfg = fastConfig()
        cfg.sidebarPollIntervalSec = 60.0
        let supervisor = TaskSupervisor(store: store, ax: ax, config: cfg)
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // Submit 20 tasks concurrently
        let submittedTasks: [TaskRecord] = try await withThrowingTaskGroup(of: TaskRecord.self) { group in
            for i in 0..<20 {
                group.addTask {
                    let res = try await supervisor.submit(TaskSubmitParams(
                        dir: projectDir.path,
                        briefText: "Concurrent stress task #\(i)"
                    ))
                    return res.task
                }
            }
            var out: [TaskRecord] = []
            for try await t in group {
                out.append(t)
            }
            return out
        }

        #expect(submittedTasks.count == 20)
        #expect(Set(submittedTasks.map(\.taskId)).count == 20)
        #expect(Set(submittedTasks.compactMap(\.convId)).count == 20)
        #expect(await supervisor.activeTaskCount() == 20)

        // Verify SINGLE shared sidebarSnapshot() per tick for all 20 active tasks!
        await ax.resetSidebarSnapshotCount()
        await supervisor.runObserverTick()
        await supervisor.runObserverTick()
        await supervisor.runObserverTick()
        #expect(await ax.sidebarSnapshotCount == 3)

        // Concurrently emit progress + valid done.json for all 20 tasks
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (idx, task) in submittedTasks.enumerated() {
                group.addTask {
                    let dir = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)
                    let ev = CTPEventEntry(type: .progress, step: "work", pct: 50, message: "Halfway #\(idx)")
                    var evLine = try CDPCodec.encoder.encode(ev)
                    evLine.append(0x0A)
                    try evLine.write(to: dir.appendingPathComponent("events.jsonl"), options: .atomic)

                    let receipt = CTPDoneReceipt(
                        taskId: task.taskId,
                        nonce: task.nonce,
                        status: .ok,
                        summary: "Completed stress task #\(idx)"
                    )
                    try CDPCodec.encoder.encode(receipt).write(
                        to: dir.appendingPathComponent("done.json"),
                        options: .atomic
                    )
                }
            }
            try await group.waitForAll()
        }

        // Wait until all 20 tasks reach .done cleanly
        let allDone = await waitUntil(timeoutSec: 5.0) {
            await supervisor.activeTaskCount() == 0
        }
        #expect(allDone)

        let listed = try await supervisor.list(TaskListParams(includeFinished: true, limit: 50))
        #expect(listed.tasks.count == 20)
        #expect(listed.tasks.allSatisfy { $0.phase == .done && !$0.protocolFallback })

        // All 20 slots must be cleanly released back to idle
        let slots = try await store.listSlots(accountAlias: "tester")
        #expect(slots.count == 20)
        #expect(slots.allSatisfy { $0.status == .idle && $0.busyTaskId == nil })
    }

    // MARK: - 11. Parent-mount relative CTP/1 path + auto-nudge recovery + bounded non-MAYBE_SENT retry

    @Test("Parent-mount relative CTP/1 path and single auto-nudge recovery with valid done.json")
    func parentMountRelativePathAndAutoNudgeRecovery() async throws {
        let mountDir = try makeTempTestDir(prefix: "parent")
        let subProject = mountDir.appendingPathComponent("services/api", isDirectory: true)
        try FileManager.default.createDirectory(at: subProject, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mountDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [mountDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // Transient retryable non-MAYBE_SENT error once -> should retry once and succeed!
        await ax.enqueueDispatchErrors([
            CastorError(code: .windowUnavailable, message: "Transient window focus", retryable: true),
        ])

        let task = try await supervisor.submit(TaskSubmitParams(
            dir: subProject.path,
            briefText: "Sub-project task"
        )).task
        let convId = try #require(task.convId)
        #expect(task.phase == .running)
        #expect(task.continueCount == 1)

        // Verify parent-relative wire prompt path
        let dispatches = await ax.dispatchCalls
        #expect(dispatches.count == 2)
        #expect(dispatches[0].prompt == "CTP/1 task=services/api/.castor/tasks/\(task.taskId)/task.json nonce=\(task.nonce)")

        // Simulate conversation going idle with NEITHER done.json NOR result.md
        let mailboxDir = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)
        let taskId = task.taskId
        let nonce = task.nonce
        await ax.setOnContinueHook { call in
            // Worker receives nudge and writes valid done.json
            let receipt = CTPDoneReceipt(
                taskId: taskId,
                nonce: nonce,
                status: .ok,
                summary: "Wrote done.json after nudge"
            )
            if let data = try? CDPCodec.encoder.encode(receipt) {
                try? data.write(to: mailboxDir.appendingPathComponent("done.json"), options: .atomic)
            }
            return AXContinueResult(convId: call.convId, sent: true)
        }
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: convId,
            titleDesc: "Sub-project",
            isBusy: false,
            needsAttention: false,
            isSelected: true
        ))

        let doneAfterNudge = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: taskId)).task.phase) == .done
        }
        #expect(doneAfterNudge)

        let detail = try await supervisor.get(TaskGetParams(taskId: taskId))
        #expect(detail.task.protocolFallback == false)
        #expect(detail.receipt?.summary == "Wrote done.json after nudge")
        let continues = await ax.continueCalls
        #expect(continues.count == 1)
        #expect(continues[0].prompt.hasPrefix("CTP/1 nudge=services/api/.castor/tasks/\(taskId)/done.json task_id=\(taskId) nonce=\(nonce)"))
        #expect(continues[0].prompt.contains("services/api/.castor/tasks/\(taskId)/result.md"))
    }

    // MARK: - 12. Real SQLiteStore + DaemonService 20-task concurrent integration test

    @Test("Real SQLiteStore + DaemonService handles 20 concurrent RPC submissions with zero SQLite lock timeouts")
    func sqliteStoreAndDaemonServiceConcurrentIntegration() async throws {
        let rootDir = try makeTempTestDir(prefix: "int20")
        let projectDir = rootDir.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let dbURL = rootDir.appendingPathComponent("state.db", isDirectory: false)
        let socketURL = rootDir.appendingPathComponent("d.sock", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let daemon = DaemonService(
            store: store,
            ax: ax,
            socketURL: socketURL,
            supervisorConfig: fastConfig()
        )
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        let submitted: [TaskRecord] = try await withThrowingTaskGroup(of: TaskRecord.self) { group in
            for i in 0..<20 {
                group.addTask {
                    let client = try TestUnixClient(socketURL: socketURL)
                    let resp = try client.rpc(
                        method: "task.submit",
                        params: try JSONValue.encodeToValue(TaskSubmitParams(
                            dir: projectDir.path,
                            briefText: "SQLite concurrent task #\(i)"
                        ))
                    )
                    if let err = resp.error {
                        throw err
                    }
                    let res = try #require(resp.result).decode(TaskSubmitResult.self)
                    return res.task
                }
            }
            var out: [TaskRecord] = []
            for try await task in group {
                out.append(task)
            }
            return out
        }

        #expect(submitted.count == 20)
        #expect(Set(submitted.map(\.taskId)).count == 20)

        for task in submitted {
            let receipt = CTPDoneReceipt(
                taskId: task.taskId,
                nonce: task.nonce,
                status: .ok,
                summary: "SQLite ok \(task.taskId)"
            )
            try CDPCodec.encoder.encode(receipt).write(
                to: URL(fileURLWithPath: task.mailboxDir).appendingPathComponent("done.json"),
                options: .atomic
            )
        }

        let allCompleted = await waitUntil(timeoutSec: 5.0) {
            await daemon.supervisor.activeTaskCount() == 0
        }
        #expect(allCompleted)

        let listed = try await daemon.supervisor.list(TaskListParams(includeFinished: true, limit: 50))
        #expect(listed.tasks.count == 20)
        #expect(listed.tasks.allSatisfy { $0.phase == .done })

        // Confirm state.db has 0600 permissions
        let dbAttrs = try FileManager.default.attributesOfItem(atPath: dbURL.path)
        #expect((dbAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    // MARK: - 13. Subscribe to already-terminal task (fast-completion race guard)

    @Test("subscribe(taskId:) on an already-terminal task immediately yields terminal task.state and finishes")
    func subscribeAlreadyTerminalTaskImmediatelyYieldsState() async throws {
        let rootDir = try makeTempTestDir(prefix: "subterm")
        let projectDir = rootDir.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let socketURL = rootDir.appendingPathComponent("d.sock", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let daemon = DaemonService(
            store: store,
            ax: ax,
            socketURL: socketURL,
            supervisorConfig: fastConfig()
        )
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        // Submit and complete a task BEFORE subscribing
        let task = try await daemon.supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Fast completing task"
        )).task

        let receipt = CTPDoneReceipt(
            taskId: task.taskId,
            nonce: task.nonce,
            status: .blocked,
            summary: "Needs host command",
            blocked: CTPBlocker(kind: "host_command", message: "Run brew install", suggestedCommand: "brew install jq")
        )
        try CDPCodec.encoder.encode(receipt).write(
            to: URL(fileURLWithPath: task.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )

        let reachedBlocked = await waitUntil(timeoutSec: 3.0) {
            (try? await daemon.supervisor.get(TaskGetParams(taskId: task.taskId)).task.phase) == .blocked
        }
        #expect(reachedBlocked)

        // Direct TaskSupervisor.subscribe(taskId:) after completion must yield immediately and finish
        let directStream = await daemon.supervisor.subscribe(taskId: task.taskId)
        var directEvents: [CDPEvent] = []
        for await ev in directStream {
            directEvents.append(ev)
        }
        #expect(directEvents.count == 1)
        #expect(directEvents[0].event == "task.state")
        #expect(directEvents[0].taskId == task.taskId)
        #expect(directEvents[0].payload["phase"]?.stringValue == "blocked")
        #expect(directEvents[0].payload["blocked"]?["suggested_command"]?.stringValue == "brew install jq")

        // Also verify over live UnixSocketServer CDP/1 task.subscribe RPC
        let subClient = try TestUnixClient(socketURL: socketURL)
        let initResp = try subClient.rpc(
            method: "task.subscribe",
            params: try JSONValue.encodeToValue(TaskSubscribeParams(taskId: task.taskId))
        )
        #expect(initResp.error == nil)
        #expect(initResp.result?["subscribed"]?.boolValue == true)

        let frame = try subClient.readFrame(timeoutMs: 2000)
        guard case .event(let streamedEvent) = frame else {
            Issue.record("Expected terminal task.state event frame")
            return
        }
        #expect(streamedEvent.event == "task.state")
        #expect(streamedEvent.taskId == task.taskId)
        #expect(streamedEvent.payload["phase"]?.stringValue == "blocked")
    }

    // MARK: - 14. Crash recovery on TaskSupervisor.start()

    @Test("start() fails stuck queued/leasing tasks, releases orphaned busy slots, and resumes running tasks")
    func crashRecoveryOnStartup() async throws {
        let projectDir = try makeTempTestDir(prefix: "crashrec")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let now = Date()

        // 1. Persisted stuck .queued task
        let queuedPaths = try MailboxWatcher.createMailbox(
            projectDir: projectDir.path,
            mountDir: projectDir.path,
            taskId: "task-stuck-queued",
            nonce: "nonce-q1",
            briefText: "Queued before crash",
            timeoutSec: 300,
            model: nil,
            isFollowup: false,
            createdAt: now
        )
        let queuedTask = TaskRecord(
            taskId: "task-stuck-queued",
            nonce: "nonce-q1",
            accountAlias: "tester",
            projectDir: projectDir.path,
            mountDir: projectDir.path,
            phase: .queued,
            briefText: "Queued before crash",
            resultPath: queuedPaths.resultURL.path,
            mailboxDir: queuedPaths.mailboxDir.path,
            createdAt: now,
            updatedAt: now
        )
        try await store.saveTask(queuedTask)

        // 2. Persisted stuck .leasing task
        let leasingPaths = try MailboxWatcher.createMailbox(
            projectDir: projectDir.path,
            mountDir: projectDir.path,
            taskId: "task-stuck-leasing",
            nonce: "nonce-l1",
            briefText: "Leasing before crash",
            timeoutSec: 300,
            model: nil,
            isFollowup: false,
            createdAt: now
        )
        let leasingTask = TaskRecord(
            taskId: "task-stuck-leasing",
            nonce: "nonce-l1",
            accountAlias: "tester",
            projectDir: projectDir.path,
            mountDir: projectDir.path,
            phase: .leasing,
            briefText: "Leasing before crash",
            resultPath: leasingPaths.resultURL.path,
            mailboxDir: leasingPaths.mailboxDir.path,
            createdAt: now,
            updatedAt: now
        )
        try await store.saveTask(leasingTask)

        // 3. Persisted .running task with valid convId (should stay active and re-attach watcher)
        let runningPaths = try MailboxWatcher.createMailbox(
            projectDir: projectDir.path,
            mountDir: projectDir.path,
            taskId: "task-surviving-run",
            nonce: "nonce-r1",
            briefText: "Running across restart",
            timeoutSec: 300,
            model: nil,
            isFollowup: false,
            createdAt: now
        )
        let runningTask = TaskRecord(
            taskId: "task-surviving-run",
            nonce: "nonce-r1",
            accountAlias: "tester",
            projectDir: projectDir.path,
            mountDir: projectDir.path,
            convId: "conv-live",
            phase: .running,
            briefText: "Running across restart",
            resultPath: runningPaths.resultURL.path,
            mailboxDir: runningPaths.mailboxDir.path,
            createdAt: now,
            updatedAt: now
        )
        try await store.saveTask(runningTask)
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: "conv-live",
            titleDesc: "Live",
            isBusy: true,
            needsAttention: false,
            isSelected: true
        ))

        // 4. Slots: one orphaned busy slot (pointing to non-existent/dead task) + one live busy slot
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "conv-orphan",
            mountDir: projectDir.path,
            status: .busy,
            busyTaskId: "task-stuck-leasing",
            turns: 1,
            lastUsedAt: now,
            createdAt: now
        ))
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "conv-live",
            mountDir: projectDir.path,
            status: .busy,
            busyTaskId: "task-surviving-run",
            turns: 1,
            lastUsedAt: now,
            createdAt: now
        ))

        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // Only the running task remains active
        #expect(await supervisor.activeTaskCount() == 1)

        let qAfter = try await supervisor.get(TaskGetParams(taskId: "task-stuck-queued")).task
        #expect(qAfter.phase == .failed)
        #expect(qAfter.error?.code == .daemonUnavailable)

        let lAfter = try await supervisor.get(TaskGetParams(taskId: "task-stuck-leasing")).task
        #expect(lAfter.phase == .failed)
        #expect(lAfter.error?.code == .daemonUnavailable)

        // Orphaned slot must be released immediately (idle, no reservation); live slot stays busy
        let orphanSlot = try #require(try await store.loadSlot(accountAlias: "tester", convId: "conv-orphan"))
        #expect(orphanSlot.status == .idle)
        #expect(orphanSlot.busyTaskId == nil)
        #expect(orphanSlot.reservedUntil == nil)
        #expect(orphanSlot.lastOutcome == "crash_recovered")

        let liveSlot = try #require(try await store.loadSlot(accountAlias: "tester", convId: "conv-live"))
        #expect(liveSlot.status == .busy)
        #expect(liveSlot.busyTaskId == "task-surviving-run")

        // Surviving running task completes cleanly when done.json lands
        let receipt = CTPDoneReceipt(taskId: "task-surviving-run", nonce: "nonce-r1", status: .ok, summary: "Recovered ok")
        try CDPCodec.encoder.encode(receipt).write(to: runningPaths.doneURL, options: .atomic)
        let finished = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: "task-surviving-run")).task.phase) == .done
        }
        #expect(finished)
    }

    // MARK: - 15. Rapid subscribe connect/disconnect churn (no fd use-after-close)

    @Test("UnixSocketServer handles rapid task.subscribe connect/disconnect churn cleanly")
    func unixSocketServerSubscribeDisconnectChurn() async throws {
        let rootDir = try makeTempTestDir(prefix: "churn")
        let projectDir = rootDir.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let socketURL = rootDir.appendingPathComponent("d.sock", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let daemon = DaemonService(store: store, ax: ax, socketURL: socketURL, supervisorConfig: fastConfig())
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        // Open and immediately close 20 concurrent subscribe connections
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<20 {
                group.addTask {
                    let client = try TestUnixClient(socketURL: socketURL)
                    let resp = try client.rpc(method: "task.subscribe", params: .object([:]))
                    #expect(resp.error == nil)
                    #expect(resp.result?["subscribed"]?.boolValue == true)
                    // Client drops & closes fd immediately on scope exit
                }
            }
            try await group.waitForAll()
        }

        // Daemon must still be completely healthy after churn
        let healthClient = try TestUnixClient(socketURL: socketURL)
        let healthResp = try healthClient.rpc(method: "daemon.health")
        #expect(healthResp.error == nil)
    }

    // MARK: - 16. Ephemeral auto-delete, maxSlotTurns retirement & Watchdog Auto-GC

    @Test("Ephemeral task retires and deletes conversation on done, but preserves blocked conversation for followup")
    func ephemeralAutoDeleteAndBlockedPreservation() async throws {
        let projectDir = try makeTempTestDir(prefix: "eph")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // 1. Ephemeral task completes -> slot retired and deleted cleanly
        let ephDone = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "One-shot read task",
            ephemeral: true
        )).task
        let doneConv = try #require(ephDone.convId)

        let receipt = CTPDoneReceipt(taskId: ephDone.taskId, nonce: ephDone.nonce, status: .ok, summary: "Done one-shot")
        try CDPCodec.encoder.encode(receipt).write(
            to: URL(fileURLWithPath: ephDone.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )
        await ax.setSidebarConv(SidebarConvSnapshot(convId: doneConv, titleDesc: "Done", isBusy: false, needsAttention: false, isSelected: false))

        let removedFromStore = await waitUntil(timeoutSec: 3.0) {
            (try? await store.loadSlot(accountAlias: "tester", convId: doneConv)) == nil
        }
        #expect(removedFromStore)
        #expect(await ax.deleteCalls.contains(doneConv))

        // 2. Ephemeral task ending in `.blocked` must NOT delete conversation so host can followup
        let ephBlocked = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "May ask for confirmation",
            ephemeral: true
        )).task
        let blockedConv = try #require(ephBlocked.convId)
        #expect(blockedConv != doneConv)

        let blockedReceipt = CTPDoneReceipt(
            taskId: ephBlocked.taskId,
            nonce: ephBlocked.nonce,
            status: .blocked,
            summary: "Need approval",
            blocked: CTPBlocker(kind: "confirmation", message: "Proceed?")
        )
        try CDPCodec.encoder.encode(blockedReceipt).write(
            to: URL(fileURLWithPath: ephBlocked.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )
        await ax.setSidebarConv(SidebarConvSnapshot(convId: blockedConv, titleDesc: "Blocked", isBusy: false, needsAttention: false, isSelected: false))

        let becameBlocked = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: ephBlocked.taskId)).task.phase) == .blocked
        }
        #expect(becameBlocked)
        try await Task.sleep(nanoseconds: 120_000_000)
        let keptSlot = try #require(try await store.loadSlot(accountAlias: "tester", convId: blockedConv))
        #expect(keptSlot.status == .idle)
        #expect(!(await ax.deleteCalls.contains(blockedConv)))
    }

    @Test("Slot reaching maxSlotTurns auto-retires and gets cleaned up after task completion")
    func maxSlotTurnsAutoRetire() async throws {
        let projectDir = try makeTempTestDir(prefix: "maxturns")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        var cfg = fastConfig()
        cfg.maxSlotTurns = 2

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let now = Date()
        await ax.setSidebarConv(SidebarConvSnapshot(convId: "conv-turn-limit", titleDesc: "Used once", isBusy: false, needsAttention: false, isSelected: false))
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "conv-turn-limit",
            mountDir: projectDir.path,
            status: .idle,
            turns: 1,
            lastUsedAt: now.addingTimeInterval(-60),
            createdAt: now.addingTimeInterval(-120)
        ))

        let supervisor = TaskSupervisor(store: store, ax: ax, config: cfg)
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let task = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Second turn pushes turns=2 == maxSlotTurns"
        )).task
        #expect(task.convId == "conv-turn-limit")

        let receipt = CTPDoneReceipt(taskId: task.taskId, nonce: task.nonce, status: .ok, summary: "Turn 2 done")
        try CDPCodec.encoder.encode(receipt).write(
            to: URL(fileURLWithPath: task.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )
        await ax.setSidebarConv(SidebarConvSnapshot(convId: "conv-turn-limit", titleDesc: "Done", isBusy: false, needsAttention: false, isSelected: false))

        let retiredAndDeleted = await waitUntil(timeoutSec: 3.0) {
            (try? await store.loadSlot(accountAlias: "tester", convId: "conv-turn-limit")) == nil
        }
        #expect(retiredAndDeleted)
        #expect(await ax.deleteCalls == ["conv-turn-limit"])
    }

    @Test("Watchdog auto-GC prunes expired excess slots, preserves reserved slots, handles convLost and skipped_hidden safely")
    func watchdogAutoGCAndDeleteEdgeCases() async throws {
        let projectDir = try makeTempTestDir(prefix: "autogc")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        var cfg = fastConfig()
        cfg.autoGcEnabled = true
        cfg.autoGcKeepPerMount = 1
        cfg.autoGcIntervalSec = 0.05
        cfg.maxDeleteAttempts = 3

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let now = Date()

        for cid in ["c-reserved", "c-newest", "c-expired-excess", "c-already-gone", "c-hidden-retry"] {
            await ax.setSidebarConv(SidebarConvSnapshot(convId: cid, titleDesc: cid, isBusy: false, needsAttention: false, isSelected: false))
        }

        // c-reserved: active 1h reservation -> must never be auto-pruned
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "c-reserved",
            mountDir: projectDir.path,
            status: .idle,
            reservedUntil: now.addingTimeInterval(3600),
            lastUsedAt: now.addingTimeInterval(-300),
            createdAt: now.addingTimeInterval(-500)
        ))
        // c-newest: expired reservation but newest -> kept as reserved #1 (Wait: c-reserved takes keep slot 0, so let's keep 2)
        cfg.autoGcKeepPerMount = 2
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "c-newest",
            mountDir: projectDir.path,
            status: .idle,
            reservedUntil: now.addingTimeInterval(-10),
            lastUsedAt: now.addingTimeInterval(-30),
            createdAt: now.addingTimeInterval(-400)
        ))
        // c-expired-excess: older expired idle beyond keepPerMount=2 -> deleted by full GC
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "c-expired-excess",
            mountDir: projectDir.path,
            status: .idle,
            reservedUntil: now.addingTimeInterval(-120),
            lastUsedAt: now.addingTimeInterval(-200),
            createdAt: now.addingTimeInterval(-600)
        ))
        // c-already-gone: retired slot whose AX delete throws .convLost -> treated as deleted
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "c-already-gone",
            mountDir: projectDir.path,
            status: .retired,
            lastUsedAt: now.addingTimeInterval(-100),
            createdAt: now.addingTimeInterval(-700)
        ))
        // c-hidden-retry: retired slot returning skipped_hidden on first tick, succeeds on second tick without losing attempts
        try await store.upsertSlot(SlotRecord(
            accountAlias: "tester",
            convId: "c-hidden-retry",
            mountDir: projectDir.path,
            status: .retired,
            deleteAttempts: 2,
            lastUsedAt: now.addingTimeInterval(-100),
            createdAt: now.addingTimeInterval(-800)
        ))

        let attemptState = HiddenAttemptFlag()
        await ax.setDeleteBehavior { convId in
            if convId == "c-already-gone" {
                throw CastorError(code: .convLost, message: "missing from sidebar")
            }
            if convId == "c-hidden-retry", await attemptState.consumeFirstHidden() {
                throw CastorError(
                    code: .windowUnavailable,
                    message: "hidden window",
                    retryable: true,
                    details: ["skipped_hidden": "true"]
                )
            }
            return true
        }

        let supervisor = TaskSupervisor(store: store, ax: ax, config: cfg)
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // Tick 1: deletes c-expired-excess and c-already-gone; c-hidden-retry skipped without incrementing deleteAttempts
        try await Task.sleep(nanoseconds: 60_000_000)
        await supervisor.runWatchdogTick()

        #expect(try await store.loadSlot(accountAlias: "tester", convId: "c-reserved")?.status == .idle)
        #expect(try await store.loadSlot(accountAlias: "tester", convId: "c-newest")?.status == .idle)
        #expect(try await store.loadSlot(accountAlias: "tester", convId: "c-expired-excess") == nil)
        #expect(try await store.loadSlot(accountAlias: "tester", convId: "c-already-gone") == nil)

        let pendingHidden = try #require(try await store.loadSlot(accountAlias: "tester", convId: "c-hidden-retry"))
        #expect(pendingHidden.status == .retired)
        #expect(pendingHidden.deleteAttempts == 2) // skipped_hidden did NOT burn retry attempt!

        // Tick 2: window visible now -> retries c-hidden-retry and deletes it cleanly
        try await Task.sleep(nanoseconds: 60_000_000)
        await supervisor.runWatchdogTick()
        #expect(try await store.loadSlot(accountAlias: "tester", convId: "c-hidden-retry") == nil)
    }

    @Test("models.list returns cached live models, supports force refresh, and falls back to preset list")
    func modelsListDiscoveryAndFallback() async throws {
        let rootDir = URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("cm-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let socketURL = rootDir.appendingPathComponent("daemon.sock")
        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [rootDir.path], activeUserAlias: "user1")
        await ax.setAvailableModels(["Fast", "Thinking", "Pro"], current: "Pro", error: nil)

        let daemon = DaemonService(
            store: store,
            ax: ax,
            socketURL: socketURL,
            supervisorConfig: fastConfig()
        )
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        let client = try TestUnixClient(socketURL: socketURL)

        // 1. Live fetch populates cache
        let firstResp = try client.rpc(method: "models.list")
        #expect(firstResp.error == nil)
        let first = try #require(firstResp.result).decode(ModelListResult.self)
        #expect(first.models == ["Fast", "Thinking", "Pro"])
        #expect(first.currentModel == "Pro")
        #expect(first.source == "live")
        #expect(await ax.listModelsCallCount == 1)

        // 2. Subsequent call hits cache without touching AX
        let secondResp = try client.rpc(method: "models.list")
        let second = try #require(secondResp.result).decode(ModelListResult.self)
        #expect(second.models == ["Fast", "Thinking", "Pro"])
        #expect(await ax.listModelsCallCount == 1)

        // 3. Explicit refresh bypasses cache
        await ax.setAvailableModels(["Pro", "Ultra"], current: "Ultra", error: nil)
        let refreshResp = try client.rpc(
            method: "models.list",
            params: try JSONValue.encodeToValue(ModelListParams(refresh: true))
        )
        let refreshed = try #require(refreshResp.result).decode(ModelListResult.self)
        #expect(refreshed.models == ["Pro", "Ultra"])
        #expect(refreshed.currentModel == "Ultra")
        #expect(refreshed.source == "live")
        #expect(await ax.listModelsCallCount == 2)

        // 4. Fresh daemon with failing AX falls back to default preset enum cleanly
        let fallbackSocketURL = rootDir.appendingPathComponent("fallback.sock")
        let failingAX = MockAXDriver(connectedFolders: [rootDir.path], activeUserAlias: "user2")
        await failingAX.setAvailableModels([], current: "Neon", error: CastorError(code: .windowUnavailable, message: "No window"))
        let fallbackDaemon = DaemonService(
            store: InMemoryStore(),
            ax: failingAX,
            socketURL: fallbackSocketURL,
            supervisorConfig: fastConfig()
        )
        try await fallbackDaemon.start()
        defer { Task { await fallbackDaemon.stop() } }

        let fallbackClient = try TestUnixClient(socketURL: fallbackSocketURL)
        let fallbackResp = try fallbackClient.rpc(method: "models.list")
        let fallback = try #require(fallbackResp.result).decode(ModelListResult.self)
        #expect(fallback.source == "fallback")
        #expect(fallback.models == ["Neon", "Pro", "Thinking", "Fast"])
    }

    @Test("done.json with status='done' and extra keys completes without nudge")
    func tolerantDoneStatusCompletesTaskWithoutNudge() async throws {
        let projectDir = try makeTempTestDir(prefix: "tolerant")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let task = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Run tolerant receipt check"
        )).task

        let taskJsonData = try Data(contentsOf: URL(fileURLWithPath: task.mailboxDir).appendingPathComponent("task.json"))
        let manifest = try CDPCodec.decoder.decode(CTPTaskManifest.self, from: taskJsonData)
        #expect(manifest.resultFile == "result.md")
        #expect(manifest.doneFile == "done.json")
        #expect(manifest.instructions?.contains(task.nonce) == true)

        let rawDone = """
        {
          "protocol": "CTP/1",
          "task_id": "\(task.taskId)",
          "nonce": "\(task.nonce)",
          "status": "done",
          "verdict": "Go",
          "summary": "Completed with status=done"
        }
        """
        try Data(rawDone.utf8).write(
            to: URL(fileURLWithPath: task.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )

        let finished = await waitUntil(timeoutSec: 2.0) {
            (try? await supervisor.get(TaskGetParams(taskId: task.taskId)).task.phase) == .done
        }
        #expect(finished)
        let detail = try await supervisor.get(TaskGetParams(taskId: task.taskId))
        #expect(detail.task.summary == "Completed with status=done")
        #expect(await ax.continueCalls.isEmpty)
    }

    @Test("Corrupt done.json surfaces invalid-receipt rejection and diagnostic failure message")
    func corruptDoneJsonDiagnostics() async throws {
        let projectDir = try makeTempTestDir(prefix: "corrupt")
        defer { try? FileManager.default.removeItem(at: projectDir) }

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [projectDir.path])
        await ax.setOnContinueHook { call in
            AXContinueResult(convId: call.convId, sent: true)
        }
        let supervisor = TaskSupervisor(store: store, ax: ax, config: fastConfig())
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        let task = try await supervisor.submit(TaskSubmitParams(
            dir: projectDir.path,
            briefText: "Produce broken done.json"
        )).task
        let convId = try #require(task.convId)

        try Data("{not-json".utf8).write(
            to: URL(fileURLWithPath: task.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )

        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: convId,
            titleDesc: "Corrupt",
            isBusy: false,
            needsAttention: false,
            isSelected: true
        ))

        let failed = await waitUntil(timeoutSec: 3.0) {
            (try? await supervisor.get(TaskGetParams(taskId: task.taskId)).task.phase) == .failed
        }
        #expect(failed)

        let continues = await ax.continueCalls
        #expect(continues.count == 1)
        #expect(continues[0].prompt.contains("Previous done.json was rejected"))

        let detail = try await supervisor.get(TaskGetParams(taskId: task.taskId))
        #expect(detail.task.error?.message.contains("invalid done.json after nudge:") == true)
        #expect(detail.events.contains(where: { $0.eventType == "ctp.receipt_rejected" }))
    }

    @Test("Folder confirmation relay, always trust persistence, auto-allow, mcp rejection, and stale clearance")
    func folderConfirmationRelayTrustAndStaleClearance() async throws {
        let root = try makeTempTestDir(prefix: "confirm-relay")
        defer { try? FileManager.default.removeItem(at: root) }

        let proj = root.appendingPathComponent("proj", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let approvalsURL = root.appendingPathComponent("approvals.json", isDirectory: false)

        var cfg = fastConfig()
        cfg.approvalsFileURL = approvalsURL
        cfg.attentionTimeoutSec = 0.05
        cfg.confirmWaitSec = 10.0

        let store = InMemoryStore()
        let ax = MockAXDriver(connectedFolders: [proj.path])
        let card = ConfirmationCard(
            kind: "folder_access",
            title: "Allow access to proj?",
            body: "Gemini needs read access",
            names: ["proj"],
            buttons: ["Cancel", "Allow"]
        )
        await ax.setAttentionBehavior { convId in
            AXAttentionActionResult(
                convId: convId,
                toolAllowed: nil,
                backupSkipped: false,
                stillNeedsAttention: true,
                confirmation: card
            )
        }

        let supervisor = TaskSupervisor(store: store, ax: ax, config: cfg)
        await supervisor.start()
        defer { Task { await supervisor.stop() } }

        // First task: needs attention -> relays pendingConfirmation (does NOT prematurely fail after 0.05s attentionTimeoutSec!)
        let submit1 = try await supervisor.submit(TaskSubmitParams(
            dir: proj.path,
            briefText: "Task 1 needing folder approval"
        ))
        let tid1 = submit1.task.taskId
        let convId1 = try #require(submit1.task.convId)
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: convId1,
            titleDesc: "Task 1",
            isBusy: false,
            needsAttention: true,
            isSelected: true
        ))

        let gotPending = await waitUntil(timeoutSec: 2.0) {
            (try? await supervisor.get(TaskGetParams(taskId: tid1)).pendingConfirmation) != nil
        }
        #expect(gotPending)

        // Ensure confirmWaitSec (10s) holds task open past 0.05s attentionTimeoutSec
        try await Task.sleep(nanoseconds: 120_000_000)
        let detailBefore = try await supervisor.get(TaskGetParams(taskId: tid1))
        #expect(detailBefore.task.phase == .needsAttention)
        #expect(detailBefore.pendingConfirmation?.options == ["allow", "always", "deny"])
        #expect(detailBefore.events.contains(where: { $0.eventType == "confirmation.requested" }))

        // "always" via MCP must be rejected with invalidArgs
        do {
            _ = try await supervisor.respond(TaskRespondParams(taskId: tid1, choice: "always", source: "mcp"))
            Issue.record("Expected invalidArgs for choice=always from mcp")
        } catch let err as CastorError {
            #expect(err.code == .invalidArgs)
        }

        // ExpectTitle mismatch clears stale confirmation cleanly
        await ax.setAnswerBehavior { _, _, _ in false }
        let staleRes = try await supervisor.respond(TaskRespondParams(taskId: tid1, choice: "allow", source: "cli"))
        #expect(staleRes.answered == false)
        let detailAfterStale = try await supervisor.get(TaskGetParams(taskId: tid1))
        #expect(detailAfterStale.pendingConfirmation?.id != detailBefore.pendingConfirmation?.id)
        #expect(detailAfterStale.events.contains(where: { $0.eventType == "confirmation.stale" }))

        // Wait for re-relay, then answer with choice=always from Console -> trusts folder and answers confirmation
        let reRelayed = await waitUntil(timeoutSec: 2.0) {
            (try? await supervisor.get(TaskGetParams(taskId: tid1)).pendingConfirmation) != nil
        }
        #expect(reRelayed)

        await ax.setAnswerBehavior { _, _, _ in true }
        let respondRes = try await supervisor.respond(TaskRespondParams(taskId: tid1, choice: "always", source: "console"))
        #expect(respondRes.answered == true)
        #expect(respondRes.remembered.contains(CastorPaths.canonicalPath(proj.path)))

        let detailAfterAnswer = try await supervisor.get(TaskGetParams(taskId: tid1))
        #expect(detailAfterAnswer.pendingConfirmation == nil)
        #expect(detailAfterAnswer.confirmations.count == 1)
        #expect(detailAfterAnswer.confirmations.first?.choice == "always")
        #expect(detailAfterAnswer.events.contains(where: { $0.eventType == "confirmation.answered" }))

        // Complete task 1 cleanly
        let receipt1 = CTPDoneReceipt(
            taskId: tid1,
            nonce: submit1.task.nonce,
            status: .ok,
            summary: "Done 1"
        )
        try CDPCodec.encoder.encode(receipt1).write(
            to: URL(fileURLWithPath: submit1.task.mailboxDir).appendingPathComponent("done.json"),
            options: .atomic
        )
        _ = await waitUntil(timeoutSec: 2.0) {
            (try? await supervisor.get(TaskGetParams(taskId: tid1)).task.phase) == .done
        }

        // Task 2 in the same trusted folder: auto-allows without pausing for confirmation
        let answerCountBeforeTask2 = await ax.answerCalls.count
        let submit2 = try await supervisor.submit(TaskSubmitParams(
            dir: proj.path,
            briefText: "Task 2 should auto-allow"
        ))
        let tid2 = submit2.task.taskId
        let convId2 = try #require(submit2.task.convId)
        await ax.setSidebarConv(SidebarConvSnapshot(
            convId: convId2,
            titleDesc: "Task 2",
            isBusy: false,
            needsAttention: true,
            isSelected: true
        ))

        let autoAllowed = await waitUntil(timeoutSec: 2.0) {
            guard let detail = try? await supervisor.get(TaskGetParams(taskId: tid2)) else { return false }
            return detail.events.contains(where: { $0.eventType == "confirmation.auto_allowed" })
        }
        #expect(autoAllowed)
        #expect(await ax.answerCalls.count == answerCountBeforeTask2 + 1)
    }

    @Test("CDP RPC approvals.list, approvals.add (with sensitive guard), and approvals.revoke round-trip")
    func cdpApprovalsRPCRoundTrip() async throws {
        let root = try makeTempTestDir(prefix: "approvals-rpc")
        defer { try? FileManager.default.removeItem(at: root) }

        let safeDir = root.appendingPathComponent("safe-workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: safeDir, withIntermediateDirectories: true)
        let approvalsURL = root.appendingPathComponent("approvals.json", isDirectory: false)

        var cfg = fastConfig()
        cfg.approvalsFileURL = approvalsURL
        let socketURL = root.appendingPathComponent("castor.sock", isDirectory: false)
        let daemon = DaemonService(
            store: InMemoryStore(),
            ax: MockAXDriver(connectedFolders: [safeDir.path]),
            socketURL: socketURL,
            supervisorConfig: cfg
        )
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        let client = try TestUnixClient(socketURL: socketURL)

        let initialList = try #require(client.rpc(method: "approvals.list").result).decode(ApprovalsListResult.self)
        #expect(initialList.folders.isEmpty)

        // Sensitive ~/.ssh must be rejected
        let sshAdd = try #require(client.rpc(
            method: "approvals.add",
            params: try JSONValue.encodeToValue(ApprovalAddParams(path: "~/.ssh", source: "cli"))
        ).result).decode(ApprovalAddResult.self)
        #expect(sshAdd.ok == false)

        // Valid folder add succeeds
        let okAdd = try #require(client.rpc(
            method: "approvals.add",
            params: try JSONValue.encodeToValue(ApprovalAddParams(path: safeDir.path, source: "console"))
        ).result).decode(ApprovalAddResult.self)
        #expect(okAdd.ok == true)
        #expect(okAdd.folders.count == 1)

        let listed = try #require(client.rpc(method: "approvals.list").result).decode(ApprovalsListResult.self)
        #expect(listed.folders.count == 1)

        let revoked = try #require(client.rpc(
            method: "approvals.revoke",
            params: try JSONValue.encodeToValue(ApprovalRevokeParams(path: safeDir.path))
        ).result).decode(ApprovalRevokeResult.self)
        #expect(revoked.revoked == true)
        #expect(revoked.folders.isEmpty)
    }

    @Test("Multi-account adaptive routing, busy drain barrier, batch affinity, and quota failover")
    func multiAccountAdaptiveRoutingAndDrainBarrier() async throws {
        let dir = URL(fileURLWithPath: "/tmp/castor-multi-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dirPersonal = dir.appendingPathComponent("personal_repo", isDirectory: true)
        let dirWork = dir.appendingPathComponent("work_repo", isDirectory: true)
        let dirShared = dir.appendingPathComponent("shared_repo", isDirectory: true)
        try FileManager.default.createDirectory(at: dirPersonal, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirWork, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirShared, withIntermediateDirectories: true)

        let ax = MockAXDriver(connectedFolders: [dirPersonal.path, dirShared.path], activeUserAlias: "user1")
        await ax.configureMultiAccount(
            activeAlias: "user1",
            storedAliases: ["user1", "user2"],
            foldersByAccount: [
                "user1": [dirPersonal.path, dirShared.path],
                "user2": [dirWork.path, dirShared.path],
            ]
        )
        let store = InMemoryStore()
        let sockURL = dir.appendingPathComponent("castor.sock")
        let accountsURL = dir.appendingPathComponent("accounts.json")
        let supCfg = TaskSupervisorConfig(
            sidebarPollIntervalSec: 0.08,
            watchdogIntervalSec: 1.0,
            mailboxDebounceSec: 0.02,
            mailboxPollIntervalSec: 0.04,
            accountsFileURL: accountsURL
        )
        let daemon = DaemonService(store: store, ax: ax, socketURL: sockURL, supervisorConfig: supCfg)
        try await daemon.start()
        defer { Task { await daemon.stop() } }

        let client = try TestUnixClient(socketURL: sockURL)

        // Nickname & routing configuration
        let nickRes = try #require(client.rpc(
            method: "account.setNickname",
            params: try JSONValue.encodeToValue(AccountNicknameParams(alias: "user1", nickname: "Personal"))
        ).result).decode(AccountsListResult.self)
        _ = try #require(client.rpc(
            method: "account.setNickname",
            params: try JSONValue.encodeToValue(AccountNicknameParams(alias: "user2", nickname: "Work"))
        ).result)
        #expect(nickRes.accounts.count == 2)

        _ = try #require(client.rpc(
            method: "account.setPolicy",
            params: try JSONValue.encodeToValue(AccountPolicyParams(autoRouteSwitchEnabled: true, adaptiveFailoverEnabled: true, minSwitchCooldownSec: 0))
        ).result)

        // 1. Dispatch active task on user1 (Personal)
        let t1 = try #require(client.rpc(
            method: "task.submit",
            params: try JSONValue.encodeToValue(TaskSubmitParams(dir: dirPersonal.path, briefText: "work on personal"))
        ).result).decode(TaskSubmitResult.self)
        #expect(t1.task.accountAlias == "user1")
        #expect(t1.task.phase == .running)

        // 2. Submit task for dirWork (owned only by user2) while user1 is busy -> must queue in drain barrier (not interrupt user1)
        let t2 = try #require(client.rpc(
            method: "task.submit",
            params: try JSONValue.encodeToValue(TaskSubmitParams(dir: dirWork.path, briefText: "work on work_repo"))
        ).result).decode(TaskSubmitResult.self)
        #expect(t2.task.accountAlias == "user2")
        #expect(t2.task.phase == .queued)

        let midAccounts = try #require(client.rpc(method: "account.list").result).decode(AccountsListResult.self)
        #expect(midAccounts.activeAlias == "user1")
        #expect(midAccounts.pendingSwitch?.targetAlias == "user2")

        // 3. Batch affinity: submit a second queued task for user1 while pendingSwitch -> should stay queued for user1 or wait cleanly, and let t1 finish
        let t1Done = CTPDoneReceipt(
            taskId: t1.task.taskId,
            nonce: t1.task.nonce,
            status: .ok,
            summary: "Done personal",
            changedFiles: []
        )
        let t1DoneData = try CDPCodec.encoder.encode(t1Done)
        try t1DoneData.write(to: URL(fileURLWithPath: t1.task.mailboxDir).appendingPathComponent("done.json"))

        // Wait up to 2s for drain barrier to switch Gemini to user2 and dispatch t2!
        var switchedAndDispatched = false
        for _ in 0..<40 {
            let detail2 = try #require(client.rpc(
                method: "task.get",
                params: try JSONValue.encodeToValue(TaskGetParams(taskId: t2.task.taskId))
            ).result).decode(TaskDetailResult.self)
            let curAccts = try #require(client.rpc(method: "account.list").result).decode(AccountsListResult.self)
            if curAccts.activeAlias == "user2" && detail2.task.phase == .running {
                switchedAndDispatched = true
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(switchedAndDispatched)

        // Finish t2 so user2 becomes idle
        let t2Detail = try #require(client.rpc(
            method: "task.get",
            params: try JSONValue.encodeToValue(TaskGetParams(taskId: t2.task.taskId))
        ).result).decode(TaskDetailResult.self)
        let t2DoneData = try CDPCodec.encoder.encode(CTPDoneReceipt(
            taskId: t2Detail.task.taskId,
            nonce: t2Detail.task.nonce,
            status: .ok,
            summary: "Done work",
            changedFiles: []
        ))
        try t2DoneData.write(to: URL(fileURLWithPath: t2Detail.task.mailboxDir).appendingPathComponent("done.json"))
        try await Task.sleep(nanoseconds: 120_000_000)

        // 4. Quota limit failure on user2 marks user2 in cooldown and fails over dirShared to user1!
        await ax.enqueueDispatchErrors([
            CastorError(code: .convUnhealthy, message: "Usage limit reached on this account", retryable: false),
        ])
        let failedSubmit = try client.rpc(
            method: "task.submit",
            params: try JSONValue.encodeToValue(TaskSubmitParams(dir: dirShared.path, briefText: "trigger limit"))
        )
        #expect(failedSubmit.error != nil)

        let afterLimit = try #require(client.rpc(method: "account.list").result).decode(AccountsListResult.self)
        let user2Info = try #require(afterLimit.accounts.first(where: { $0.alias == "user2" }))
        #expect(user2Info.status == "cooldown")

        // Subsequent submit on dirShared automatically fails over from cooldown user2 -> healthy user1
        let tFailover = try #require(client.rpc(
            method: "task.submit",
            params: try JSONValue.encodeToValue(TaskSubmitParams(dir: dirShared.path, briefText: "failover task"))
        ).result).decode(TaskSubmitResult.self)
        #expect(tFailover.task.accountAlias == "user1")
        #expect(tFailover.task.phase == .running)

        // 5. Sync real account labels/emails from inspectAccountMenu without switching & resolve by email
        let syncedList = try #require(client.rpc(
            method: "account.list",
            params: try JSONValue.encodeToValue(AccountListParams(syncLabels: true))
        ).result).decode(AccountsListResult.self)
        let u1Synced = try #require(syncedList.accounts.first(where: { $0.alias == "user1" }))
        let u2Synced = try #require(syncedList.accounts.first(where: { $0.alias == "user2" }))
        #expect(u1Synced.email == "user1@example.com")
        #expect(u2Synced.email == "user2@example.com")
        // user1 has custom nickname "Personal", user2 has custom nickname "Work"; clearing user2 falls back to detected email
        #expect(u1Synced.nickname == "Personal")
        #expect(u2Synced.nickname == "Work")
        let clearedList = try #require(client.rpc(
            method: "account.setNickname",
            params: try JSONValue.encodeToValue(AccountNicknameParams(alias: "user2", nickname: ""))
        ).result).decode(AccountsListResult.self)
        let u2AfterClear = try #require(clearedList.accounts.first(where: { $0.alias == "user2" }))
        #expect(u2AfterClear.nickname == "user2@example.com")

        // Switch by email passes cleanly
        let switchByEmail = try #require(client.rpc(
            method: "account.switch",
            params: try JSONValue.encodeToValue(AccountSwitchParams(account: "user2@example.com", waitForIdle: false))
        ).result).decode(AccountSwitchResult.self)
        #expect(switchByEmail.targetAlias == "user2")
    }
}

private actor HiddenAttemptFlag {
    private var isFirst = true
    func consumeFirstHidden() -> Bool {
        if isFirst {
            isFirst = false
            return true
        }
        return false
    }
}

private actor EventCollector {
    var events: [CDPEvent] = []
    func append(_ event: CDPEvent) {
        events.append(event)
    }
}
