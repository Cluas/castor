import CastorProtocol
import CastorStore
import Darwin
import Foundation
import SQLite3
import Testing

@Suite("SQLiteStore")
struct SQLiteStoreTests {
    private func makeTempDBURL(name: String = "state.db") throws -> (dir: URL, dbURL: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-store-tests-\(UUID().uuidString)", isDirectory: true)
        let dbURL = dir.appendingPathComponent(name, isDirectory: false)
        return (dir, dbURL)
    }

    private func posixMode(of path: String) throws -> mode_t {
        var st = stat()
        let rc = stat(path, &st)
        #expect(rc == 0)
        return st.st_mode & 0o777
    }

    private func queryPragmaString(dbPath: URL, pragma: String) throws -> String {
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbPath.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        defer { sqlite3_close_v2(db) }
        var stmt: OpaquePointer?
        #expect(sqlite3_prepare_v2(db, "PRAGMA \(pragma);", -1, &stmt, nil) == SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        #expect(sqlite3_step(stmt) == SQLITE_ROW)
        let cStr = try #require(sqlite3_column_text(stmt, 0))
        return String(cString: cStr)
    }

    private func makeTask(
        id: String,
        account: String = "acct-a",
        phase: TaskPhase = .queued,
        createdAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        updatedAt: Date? = nil,
        finishedAt: Date? = nil,
        error: CastorError? = nil
    ) -> TaskRecord {
        TaskRecord(
            taskId: id,
            nonce: "nonce-\(id)",
            accountAlias: account,
            projectDir: "/tmp/proj",
            mountDir: "/tmp",
            convId: "conv-1",
            convTitle: "Title \(id)",
            model: "Neon",
            phase: phase,
            briefText: "Do work for \(id)",
            resultPath: "/tmp/proj/.castor/tasks/\(id)/result.md",
            mailboxDir: "/tmp/proj/.castor/tasks/\(id)",
            summary: phase.isTerminal ? "Finished \(id)" : nil,
            error: error,
            protocolFallback: false,
            timeoutSec: 900,
            continueCount: 0,
            createdAt: createdAt,
            updatedAt: updatedAt ?? createdAt,
            finishedAt: finishedAt
        )
    }

    @Test("WAL mode, 0700 parent dir, 0600 file permissions, and CASTOR_HOME init")
    func walPermissionsAndEnvironmentInit() async throws {
        let tempHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-env-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        let store = try SQLiteStore(environment: ["CASTOR_HOME": tempHome.path])
        let dbPath = store.dbPath
        #expect(dbPath.lastPathComponent == "state.db")

        let dirMode = try posixMode(of: dbPath.deletingLastPathComponent().path)
        let dbMode = try posixMode(of: dbPath.path)
        #expect(dirMode == 0o700)
        #expect(dbMode == 0o600)

        let journalMode = try queryPragmaString(dbPath: dbPath, pragma: "journal_mode")
        #expect(journalMode.lowercased() == "wal")

        let version = try await store.schemaVersion()
        #expect(version == 2)

        // Re-opening the same DB must be idempotent.
        let reopened = try SQLiteStore(dbPath: dbPath)
        #expect(try await reopened.schemaVersion() == 2)
    }

    @Test("Task CRUD, terminal filtering, and task events round trip")
    func taskCRUDAndEvents() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let err = CastorError(
            code: .timeout,
            message: "Task timed out",
            retryable: true,
            remediation: "Increase timeout",
            details: ["phase": "running"]
        )
        let t1 = makeTask(id: "t-1", phase: .running, createdAt: base, updatedAt: base.addingTimeInterval(10))
        let t2 = makeTask(
            id: "t-2",
            phase: .timeout,
            createdAt: base.addingTimeInterval(5),
            updatedAt: base.addingTimeInterval(20),
            finishedAt: base.addingTimeInterval(20),
            error: err
        )
        let t3 = makeTask(id: "t-3", phase: .queued, createdAt: base.addingTimeInterval(15), updatedAt: base.addingTimeInterval(30))

        try await store.saveTask(t1)
        try await store.saveTask(t2)
        try await store.saveTask(t3)

        let loadedT2 = try #require(await store.loadTask(taskId: "t-2"))
        #expect(loadedT2 == t2)
        #expect(loadedT2.error == err)
        #expect(try await store.loadTask(taskId: "missing") == nil)

        // Update existing task via saveTask upsert.
        var updatedT1 = t1
        updatedT1.phase = .verifying
        updatedT1.continueCount = 2
        updatedT1.protocolFallback = true
        updatedT1.updatedAt = base.addingTimeInterval(40)
        try await store.saveTask(updatedT1)
        #expect(try await store.loadTask(taskId: "t-1") == updatedT1)

        let activeOnly = try await store.listTasks(includeTerminal: false, limit: 10)
        #expect(activeOnly.map(\.taskId) == ["t-1", "t-3"])

        let allTasks = try await store.listTasks(includeTerminal: true, limit: 10)
        #expect(allTasks.map(\.taskId) == ["t-1", "t-3", "t-2"])

        let limited = try await store.listTasks(includeTerminal: true, limit: 2)
        #expect(limited.count == 2)

        // Task events
        for i in 1...5 {
            try await store.appendTaskEvent(
                TaskEventRecord(
                    taskId: "t-1",
                    ts: base.addingTimeInterval(Double(i)),
                    eventType: "state",
                    message: "step \(i)",
                    payload: .object(["step": .int(Int64(i))])
                )
            )
        }
        let recent3 = try await store.listTaskEvents(taskId: "t-1", limit: 3)
        #expect(recent3.count == 3)
        #expect(recent3.map(\.message) == ["step 3", "step 4", "step 5"])
        #expect(recent3.last?.payload?["step"]?.intValue == 5)
        #expect(recent3.first?.id != nil)
    }

    @Test("Multi-account slot isolation and lease ordering")
    func multiAccountSlotIsolationAndLeaseOrdering() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Same convId across two different accounts must be isolated.
        try await store.upsertSlot(SlotRecord(
            accountAlias: "alice",
            convId: "conv-shared",
            mountDir: "/repo",
            status: .idle,
            turns: 2,
            lastUsedAt: t0.addingTimeInterval(10),
            createdAt: t0
        ))
        try await store.upsertSlot(SlotRecord(
            accountAlias: "bob",
            convId: "conv-shared",
            mountDir: "/repo",
            status: .idle,
            turns: 0,
            lastUsedAt: t0.addingTimeInterval(5),
            createdAt: t0
        ))
        // Additional slots for alice to test ordering: turns ASC, last_used_at ASC, conv_id ASC.
        try await store.upsertSlot(SlotRecord(
            accountAlias: "alice",
            convId: "conv-b",
            mountDir: "/repo",
            status: .idle,
            turns: 1,
            lastUsedAt: t0.addingTimeInterval(20),
            createdAt: t0
        ))
        try await store.upsertSlot(SlotRecord(
            accountAlias: "alice",
            convId: "conv-a",
            mountDir: "/repo",
            status: .idle,
            turns: 1,
            lastUsedAt: t0.addingTimeInterval(10),
            createdAt: t0
        ))
        try await store.upsertSlot(SlotRecord(
            accountAlias: "alice",
            convId: "conv-other-mount",
            mountDir: "/other",
            status: .idle,
            turns: 0,
            lastUsedAt: t0,
            createdAt: t0
        ))

        let aliceSlots = try await store.listSlots(accountAlias: "alice")
        let bobSlots = try await store.listSlots(accountAlias: "bob")
        #expect(aliceSlots.count == 4)
        #expect(bobSlots.count == 1)

        // Leasing for alice on /repo should pick conv-a (turns=1, older lastUsedAt than conv-b).
        let leased1 = try #require(await store.leaseIdleSlot(
            accountAlias: "alice",
            mountDir: "/repo",
            taskId: "task-1",
            now: t0.addingTimeInterval(100)
        ))
        #expect(leased1.convId == "conv-a")
        #expect(leased1.status == .busy)
        #expect(leased1.busyTaskId == "task-1")
        #expect(leased1.turns == 2)

        // Bob's slot with conv-shared is still idle and unaffected.
        let bobSlot = try #require(await store.loadSlot(accountAlias: "bob", convId: "conv-shared"))
        #expect(bobSlot.status == .idle)
        #expect(bobSlot.turns == 0)

        // Leasing for bob on /repo returns bob's conv-shared.
        let leasedBob = try #require(await store.leaseIdleSlot(
            accountAlias: "bob",
            mountDir: "/repo",
            taskId: "task-bob",
            now: t0.addingTimeInterval(105)
        ))
        #expect(leasedBob.accountAlias == "bob")
        #expect(leasedBob.convId == "conv-shared")
        #expect(leasedBob.turns == 1)
    }

    @Test("Atomic concurrent lease contention: 20 parallel tasks leasing 1 slot")
    func atomicConcurrentLeaseContention() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try await store.upsertSlot(SlotRecord(
            accountAlias: "acct",
            convId: "only-slot",
            mountDir: "/work",
            status: .idle,
            turns: 0,
            lastUsedAt: now,
            createdAt: now
        ))

        // 1) 20 concurrent tasks hitting the same SQLiteStore actor.
        let winnersSingleActor = try await withThrowingTaskGroup(of: SlotRecord?.self) { group in
            for i in 0..<20 {
                group.addTask {
                    try await store.leaseIdleSlot(
                        accountAlias: "acct",
                        mountDir: "/work",
                        taskId: "task-\(i)",
                        now: now.addingTimeInterval(1)
                    )
                }
            }
            var leased: [SlotRecord] = []
            for try await result in group {
                if let slot = result {
                    leased.append(slot)
                }
            }
            return leased
        }

        #expect(winnersSingleActor.count == 1)
        let persisted = try #require(await store.loadSlot(accountAlias: "acct", convId: "only-slot"))
        #expect(persisted.status == .busy)
        #expect(persisted.turns == 1)
        #expect(persisted.busyTaskId == winnersSingleActor[0].busyTaskId)

        // 2) Reset and test 20 concurrent tasks across 4 independent SQLiteStore connections to the same DB.
        try await store.resetAllBusySlotsToIdle()
        let stores = try (0..<4).map { _ in try SQLiteStore(dbPath: dbURL) }

        let winnersMultiConn = try await withThrowingTaskGroup(of: SlotRecord?.self) { group in
            for i in 0..<20 {
                let conn = stores[i % stores.count]
                group.addTask {
                    try await conn.leaseIdleSlot(
                        accountAlias: "acct",
                        mountDir: "/work",
                        taskId: "multi-\(i)",
                        now: now.addingTimeInterval(2)
                    )
                }
            }
            var leased: [SlotRecord] = []
            for try await result in group {
                if let slot = result {
                    leased.append(slot)
                }
            }
            return leased
        }

        #expect(winnersMultiConn.count == 1)
        let persisted2 = try #require(await store.loadSlot(accountAlias: "acct", convId: "only-slot"))
        #expect(persisted2.status == .busy)
        #expect(persisted2.turns == 2)
    }

    @Test("2h reservation TTL blocks general lease until expiry but allows followup")
    func reservationTTLAndFollowupClaim() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        try await store.upsertSlot(SlotRecord(
            accountAlias: "acct",
            convId: "conv-res",
            mountDir: "/work",
            status: .busy,
            busyTaskId: "t-initial",
            turns: 1,
            lastUsedAt: t0,
            createdAt: t0
        ))

        // Release with 2h (7200s) reservation TTL.
        try await store.releaseSlot(
            accountAlias: "acct",
            convId: "conv-res",
            outcome: "done",
            reserveDurationSec: 7200,
            now: t0
        )

        let afterRelease = try #require(await store.loadSlot(accountAlias: "acct", convId: "conv-res"))
        #expect(afterRelease.status == .idle)
        #expect(afterRelease.busyTaskId == nil)
        #expect(afterRelease.lastOutcome == "done")
        #expect(afterRelease.reservedUntil == t0.addingTimeInterval(7200))

        // Before 2h expires: leaseIdleSlot returns nil.
        let beforeExpiry = try await store.leaseIdleSlot(
            accountAlias: "acct",
            mountDir: "/work",
            taskId: "t-new",
            now: t0.addingTimeInterval(7199)
        )
        #expect(beforeExpiry == nil)

        // Followup targeting this convId succeeds even while reserved.
        let followupClaimed = try #require(await store.claimSlotForFollowup(
            accountAlias: "acct",
            convId: "conv-res",
            taskId: "t-followup",
            now: t0.addingTimeInterval(60)
        ))
        #expect(followupClaimed.status == .busy)
        #expect(followupClaimed.busyTaskId == "t-followup")
        #expect(followupClaimed.turns == 2)

        // Release again with 2h TTL and verify leaseIdleSlot succeeds exactly at expiry.
        let t1 = t0.addingTimeInterval(120)
        try await store.releaseSlot(
            accountAlias: "acct",
            convId: "conv-res",
            outcome: "done",
            reserveDurationSec: 7200,
            now: t1
        )
        let atExpiry = try #require(await store.leaseIdleSlot(
            accountAlias: "acct",
            mountDir: "/work",
            taskId: "t-after-ttl",
            now: t1.addingTimeInterval(7200)
        ))
        #expect(atExpiry.convId == "conv-res")
        #expect(atExpiry.status == .busy)
        #expect(atExpiry.turns == 3)
    }

    @Test("Followup claim rejects busy, needs_attention, mount_mismatch, and retired slots")
    func followupClaimRejections() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Missing slot returns nil.
        #expect(try await store.claimSlotForFollowup(accountAlias: "acct", convId: "missing", taskId: "t", now: now) == nil)

        let unhealthyStatuses: [(SlotStatus, Bool)] = [
            (.busy, true),
            (.needsAttention, false),
            (.mountMismatch, false),
            (.retired, false),
        ]

        for (status, expectedRetryable) in unhealthyStatuses {
            let convId = "conv-\(status.rawValue)"
            try await store.upsertSlot(SlotRecord(
                accountAlias: "acct",
                convId: convId,
                mountDir: "/work",
                status: status,
                busyTaskId: status == .busy ? "other-task" : nil,
                turns: 1,
                lastUsedAt: now,
                createdAt: now
            ))

            do {
                _ = try await store.claimSlotForFollowup(accountAlias: "acct", convId: convId, taskId: "t-follow", now: now)
                Issue.record("Expected CastorError(.convUnhealthy) for status \(status.rawValue)")
            } catch let err as CastorError {
                #expect(err.code == .convUnhealthy)
                #expect(err.retryable == expectedRetryable)
            }
        }
    }

    @Test("Slot status transitions, crash recovery reset, retired delete, and excess selection")
    func slotMaintenanceHelpers() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "c1", mountDir: "/m1", status: .busy, busyTaskId: "t1", turns: 1, lastUsedAt: t0, createdAt: t0))
        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "c2", mountDir: "/m1", status: .idle, turns: 0, lastUsedAt: t0.addingTimeInterval(30), createdAt: t0))
        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "c3", mountDir: "/m1", status: .idle, turns: 2, lastUsedAt: t0.addingTimeInterval(20), createdAt: t0))
        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "c4", mountDir: "/m1", status: .idle, turns: 5, reservedUntil: t0.addingTimeInterval(3600), lastUsedAt: t0.addingTimeInterval(10), createdAt: t0))
        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "c5", mountDir: "/m1", status: .retired, turns: 4, lastUsedAt: t0, createdAt: t0))

        // deleteRetiredSlot only removes retired slots.
        try await store.deleteRetiredSlot(accountAlias: "acct", convId: "c2")
        #expect(try await store.loadSlot(accountAlias: "acct", convId: "c2") != nil)
        try await store.deleteRetiredSlot(accountAlias: "acct", convId: "c5")
        #expect(try await store.loadSlot(accountAlias: "acct", convId: "c5") == nil)

        // resetAllBusySlotsToIdle recovers crashed busy slots.
        try await store.resetAllBusySlotsToIdle()
        let c1 = try #require(await store.loadSlot(accountAlias: "acct", convId: "c1"))
        #expect(c1.status == .idle)
        #expect(c1.busyTaskId == nil)

        // Now idle unreserved slots on /m1 are: c2 (turns 0), c1 (turns 1), c3 (turns 2).
        // c4 is reserved so must NOT be selected as excess.
        let excess = try await store.selectExcessIdleSlots(accountAlias: "acct", keepPerMount: 2, now: t0.addingTimeInterval(60))
        #expect(excess.map(\.convId) == ["c3"])

        // markSlotStatus updates status and clears busyTaskId when leaving busy.
        try await store.markSlotStatus(accountAlias: "acct", convId: "c3", status: .retired)
        #expect(try await store.loadSlot(accountAlias: "acct", convId: "c3")?.status == .retired)
    }

    @Test("Metrics recording and retention pruning")
    func metricsAndRetentionPruning() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(dbPath: dbURL)
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let cutoff = oldDate.addingTimeInterval(3600)
        let newDate = cutoff.addingTimeInterval(3600)

        // Metrics
        try await store.recordMetric(MetricSample(ts: oldDate, op: "dispatch", durationMs: 120.5, ok: true, timedOut: false))
        try await store.recordMetric(MetricSample(ts: newDate, op: "dispatch", durationMs: 2500.0, ok: false, timedOut: true))
        try await store.recordMetric(MetricSample(ts: newDate, op: "sidebar", durationMs: 42.0, ok: true, timedOut: false))

        let dispatchMetrics = try await store.recentMetrics(op: "dispatch", limit: 10)
        #expect(dispatchMetrics.count == 2)
        #expect(dispatchMetrics[0].timedOut == true)
        #expect(dispatchMetrics[0].ok == false)
        #expect(dispatchMetrics[0].durationMs == 2500.0)
        #expect(dispatchMetrics[1].durationMs == 120.5)

        // Tasks & events & slots for pruning test
        try await store.saveTask(makeTask(id: "old-done", phase: .done, createdAt: oldDate, updatedAt: oldDate, finishedAt: oldDate))
        try await store.saveTask(makeTask(id: "old-running", phase: .running, createdAt: oldDate, updatedAt: oldDate))
        try await store.saveTask(makeTask(id: "new-done", phase: .done, createdAt: newDate, updatedAt: newDate, finishedAt: newDate))

        try await store.appendTaskEvent(TaskEventRecord(taskId: "old-done", ts: newDate, eventType: "note", message: "attached to old terminal task"))
        try await store.appendTaskEvent(TaskEventRecord(taskId: "old-running", ts: oldDate, eventType: "old", message: "old event"))
        try await store.appendTaskEvent(TaskEventRecord(taskId: "new-done", ts: newDate, eventType: "new", message: "recent event"))

        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "old-retired", mountDir: "/m", status: .retired, lastUsedAt: oldDate, createdAt: oldDate))
        try await store.upsertSlot(SlotRecord(accountAlias: "acct", convId: "old-idle", mountDir: "/m", status: .idle, lastUsedAt: oldDate, createdAt: oldDate))

        try await store.pruneOldRecords(olderThan: cutoff)

        // Old terminal task pruned; old active task & new terminal task preserved.
        #expect(try await store.loadTask(taskId: "old-done") == nil)
        #expect(try await store.loadTask(taskId: "old-running") != nil)
        #expect(try await store.loadTask(taskId: "new-done") != nil)

        // Events pruned appropriately.
        #expect(try await store.listTaskEvents(taskId: "old-done", limit: 10).isEmpty)
        #expect(try await store.listTaskEvents(taskId: "old-running", limit: 10).isEmpty)
        #expect(try await store.listTaskEvents(taskId: "new-done", limit: 10).count == 1)

        // Old metric pruned; new metric preserved.
        let remainingDispatchMetrics = try await store.recentMetrics(op: "dispatch", limit: 10)
        #expect(remainingDispatchMetrics.count == 1)
        #expect(remainingDispatchMetrics[0].timedOut == true)

        // Old retired slot pruned; old idle slot preserved.
        #expect(try await store.loadSlot(accountAlias: "acct", convId: "old-retired") == nil)
        #expect(try await store.loadSlot(accountAlias: "acct", convId: "old-idle") != nil)
    }

    @Test("Ephemeral field persists and migrates cleanly from v1 SQLite database")
    func v1ToV2MigrationAndEphemeralRoundTrip() async throws {
        let (dir, dbURL) = try makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Seed a legacy v1 SQLite database without the `ephemeral` column.
        do {
            var db: OpaquePointer?
            #expect(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
            defer { sqlite3_close_v2(db) }
            let legacySQL = """
            CREATE TABLE schema_version (version INTEGER PRIMARY KEY, applied_at REAL NOT NULL);
            INSERT INTO schema_version (version, applied_at) VALUES (1, 1700000000.0);
            CREATE TABLE tasks (
                task_id TEXT PRIMARY KEY,
                nonce TEXT NOT NULL,
                account_alias TEXT NOT NULL,
                project_dir TEXT NOT NULL,
                mount_dir TEXT NOT NULL,
                conv_id TEXT,
                conv_title TEXT,
                model TEXT,
                phase TEXT NOT NULL,
                brief_text TEXT NOT NULL,
                result_path TEXT NOT NULL,
                mailbox_dir TEXT NOT NULL,
                summary TEXT,
                error_json TEXT,
                protocol_fallback INTEGER NOT NULL DEFAULT 0,
                timeout_sec REAL NOT NULL,
                continue_count INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                finished_at REAL
            );
            CREATE TABLE slots (
                account_alias TEXT NOT NULL,
                conv_id TEXT NOT NULL,
                mount_dir TEXT NOT NULL,
                status TEXT NOT NULL,
                busy_task_id TEXT,
                turns INTEGER NOT NULL DEFAULT 0,
                reserved_until REAL,
                last_outcome TEXT,
                delete_attempts INTEGER NOT NULL DEFAULT 0,
                last_used_at REAL NOT NULL,
                created_at REAL NOT NULL,
                PRIMARY KEY (account_alias, conv_id)
            );
            CREATE TABLE task_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                task_id TEXT NOT NULL,
                ts REAL NOT NULL,
                event_type TEXT NOT NULL,
                message TEXT NOT NULL,
                payload_json TEXT
            );
            CREATE TABLE ax_metrics (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                ts REAL NOT NULL,
                op TEXT NOT NULL,
                duration_ms REAL NOT NULL,
                ok INTEGER NOT NULL,
                timed_out INTEGER NOT NULL
            );
            INSERT INTO tasks (
                task_id, nonce, account_alias, project_dir, mount_dir,
                conv_id, conv_title, model, phase, brief_text,
                result_path, mailbox_dir, summary, error_json, protocol_fallback,
                timeout_sec, continue_count, created_at, updated_at, finished_at
            ) VALUES (
                'legacy-t1', 'legacy-nonce', 'user1', '/tmp/proj', '/tmp',
                'c1', NULL, 'Neon', 'done', 'old brief',
                '/tmp/proj/.castor/tasks/legacy-t1/result.md', '/tmp/proj/.castor/tasks/legacy-t1',
                'done ok', NULL, 0, 900.0, 0, 1700000000.0, 1700000010.0, 1700000010.0
            );
            """
            #expect(sqlite3_exec(db, legacySQL, nil, nil, nil) == SQLITE_OK)
        }

        let store = try SQLiteStore(dbPath: dbURL)
        #expect(try await store.schemaVersion() == 2)

        let migrated = try #require(try await store.loadTask(taskId: "legacy-t1"))
        #expect(migrated.ephemeral == false)
        #expect(migrated.summary == "done ok")

        var ephTask = makeTask(id: "new-eph", phase: .running)
        ephTask.ephemeral = true
        try await store.saveTask(ephTask)

        let loadedEph = try #require(try await store.loadTask(taskId: "new-eph"))
        #expect(loadedEph.ephemeral == true)
        let listed = try await store.listTasks(includeTerminal: false, limit: 10)
        #expect(listed.first(where: { $0.taskId == "new-eph" })?.ephemeral == true)
    }
}
