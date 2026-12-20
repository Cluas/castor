import CastorProtocol
import Darwin
import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public actor SQLiteStore: CastorStoring {
    public nonisolated let dbPath: URL

    nonisolated(unsafe) private var db: OpaquePointer?

    public init(dbPath: URL) throws {
        self.dbPath = dbPath

        let parentDir = dbPath.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let openRc = sqlite3_open_v2(dbPath.path, &handle, flags, nil)
        guard openRc == SQLITE_OK, let openedDb = handle else {
            let err = SQLiteMigrations.sqliteError(db: handle, context: "open \(dbPath.path)", code: openRc)
            if let handle {
                sqlite3_close_v2(handle)
            }
            throw err
        }

        self.db = openedDb

        do {
            if chmod(dbPath.path, 0o600) != 0 {
                let errNo = errno
                throw CastorError(
                    code: .internalError,
                    message: "Failed to chmod 0600 on \(dbPath.path): \(String(cString: strerror(errNo)))"
                )
            }

            try SQLiteMigrations.exec(
                db: openedDb,
                sql: """
                PRAGMA journal_mode=WAL;
                PRAGMA foreign_keys=ON;
                PRAGMA busy_timeout=5000;
                """
            )
            try SQLiteMigrations.migrate(db: openedDb)

            // Best-effort tighten permissions on WAL/SHM sidecar files if present.
            for suffix in ["-wal", "-shm"] {
                let sidecar = dbPath.path + suffix
                if fm.fileExists(atPath: sidecar) {
                    _ = chmod(sidecar, 0o600)
                }
            }
        } catch {
            sqlite3_close_v2(openedDb)
            self.db = nil
            throw error
        }
    }

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        try self.init(dbPath: CastorPaths.dbPath(environment: environment))
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Diagnostics Helpers

    public func schemaVersion() async throws -> Int {
        let db = try requireDB()
        return try SQLiteMigrations.readCurrentVersion(db: db)
    }

    // MARK: - Tasks

    public func saveTask(_ task: TaskRecord) async throws {
        let db = try requireDB()
        let errorJson: String?
        if let err = task.error {
            let data = try CDPCodec.encoder.encode(err)
            errorJson = String(data: data, encoding: .utf8)
        } else {
            errorJson = nil
        }

        let sql = """
        INSERT INTO tasks (
            task_id, nonce, account_alias, project_dir, mount_dir,
            conv_id, conv_title, model, phase, brief_text,
            result_path, mailbox_dir, summary, error_json, protocol_fallback,
            timeout_sec, continue_count, created_at, updated_at, finished_at, ephemeral
        ) VALUES (
            ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?
        )
        ON CONFLICT(task_id) DO UPDATE SET
            nonce = excluded.nonce,
            account_alias = excluded.account_alias,
            project_dir = excluded.project_dir,
            mount_dir = excluded.mount_dir,
            conv_id = excluded.conv_id,
            conv_title = excluded.conv_title,
            model = excluded.model,
            phase = excluded.phase,
            brief_text = excluded.brief_text,
            result_path = excluded.result_path,
            mailbox_dir = excluded.mailbox_dir,
            summary = excluded.summary,
            error_json = excluded.error_json,
            protocol_fallback = excluded.protocol_fallback,
            timeout_sec = excluded.timeout_sec,
            continue_count = excluded.continue_count,
            created_at = excluded.created_at,
            updated_at = excluded.updated_at,
            finished_at = excluded.finished_at,
            ephemeral = excluded.ephemeral;
        """

        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, task.taskId)
        bindText(stmt, 2, task.nonce)
        bindText(stmt, 3, task.accountAlias)
        bindText(stmt, 4, task.projectDir)
        bindText(stmt, 5, task.mountDir)
        bindOptionalText(stmt, 6, task.convId)
        bindOptionalText(stmt, 7, task.convTitle)
        bindOptionalText(stmt, 8, task.model)
        bindText(stmt, 9, task.phase.rawValue)
        bindText(stmt, 10, task.briefText)
        bindText(stmt, 11, task.resultPath)
        bindText(stmt, 12, task.mailboxDir)
        bindOptionalText(stmt, 13, task.summary)
        bindOptionalText(stmt, 14, errorJson)
        sqlite3_bind_int(stmt, 15, task.protocolFallback ? 1 : 0)
        sqlite3_bind_double(stmt, 16, task.timeoutSec)
        sqlite3_bind_int64(stmt, 17, Int64(task.continueCount))
        sqlite3_bind_double(stmt, 18, task.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 19, task.updatedAt.timeIntervalSince1970)
        bindOptionalDouble(stmt, 20, task.finishedAt?.timeIntervalSince1970)
        sqlite3_bind_int(stmt, 21, task.ephemeral ? 1 : 0)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteMigrations.sqliteError(db: db, context: "saveTask", code: rc)
        }
    }

    public func loadTask(taskId: String) async throws -> TaskRecord? {
        let db = try requireDB()
        let sql = """
        SELECT
            task_id, nonce, account_alias, project_dir, mount_dir,
            conv_id, conv_title, model, phase, brief_text,
            result_path, mailbox_dir, summary, error_json, protocol_fallback,
            timeout_sec, continue_count, created_at, updated_at, finished_at, ephemeral
        FROM tasks
        WHERE task_id = ?
        LIMIT 1;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, taskId)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE {
            return nil
        }
        guard rc == SQLITE_ROW else {
            throw SQLiteMigrations.sqliteError(db: db, context: "loadTask", code: rc)
        }
        return try readTaskRow(stmt)
    }

    public func listTasks(includeTerminal: Bool, limit: Int) async throws -> [TaskRecord] {
        guard limit > 0 else { return [] }
        let db = try requireDB()
        let whereClause = includeTerminal
            ? ""
            : "WHERE phase NOT IN ('done', 'partial', 'blocked', 'failed', 'cancelled', 'timeout', 'lost')"
        let sql = """
        SELECT
            task_id, nonce, account_alias, project_dir, mount_dir,
            conv_id, conv_title, model, phase, brief_text,
            result_path, mailbox_dir, summary, error_json, protocol_fallback,
            timeout_sec, continue_count, created_at, updated_at, finished_at, ephemeral
        FROM tasks
        \(whereClause)
        ORDER BY updated_at DESC, created_at DESC, task_id ASC
        LIMIT ?;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, Int64(limit))
        var rows: [TaskRecord] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                rows.append(try readTaskRow(stmt))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteMigrations.sqliteError(db: db, context: "listTasks", code: rc)
            }
        }
        return rows
    }

    @discardableResult
    public func appendTaskEvent(_ event: TaskEventRecord) async throws -> Int64 {
        let db = try requireDB()
        let payloadJson: String?
        if let payload = event.payload {
            let data = try CDPCodec.encoder.encode(payload)
            payloadJson = String(data: data, encoding: .utf8)
        } else {
            payloadJson = nil
        }

        let sql = """
        INSERT INTO task_events (task_id, ts, event_type, message, payload_json)
        VALUES (?, ?, ?, ?, ?);
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, event.taskId)
        sqlite3_bind_double(stmt, 2, event.ts.timeIntervalSince1970)
        bindText(stmt, 3, event.eventType)
        bindText(stmt, 4, event.message)
        bindOptionalText(stmt, 5, payloadJson)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteMigrations.sqliteError(db: db, context: "appendTaskEvent", code: rc)
        }
        return sqlite3_last_insert_rowid(db)
    }

    public func listTaskEvents(taskId: String, limit: Int) async throws -> [TaskEventRecord] {
        guard limit > 0 else { return [] }
        let db = try requireDB()
        let sql = """
        SELECT id, task_id, ts, event_type, message, payload_json
        FROM (
            SELECT id, task_id, ts, event_type, message, payload_json
            FROM task_events
            WHERE task_id = ?
            ORDER BY id DESC
            LIMIT ?
        )
        ORDER BY id ASC;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, taskId)
        sqlite3_bind_int64(stmt, 2, Int64(limit))

        var events: [TaskEventRecord] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let taskIdVal = readText(stmt, 1)
                let ts = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                let eventType = readText(stmt, 3)
                let message = readText(stmt, 4)
                let payload: JSONValue?
                if let rawPayload = readOptionalText(stmt, 5), let data = rawPayload.data(using: .utf8) {
                    payload = try CDPCodec.decoder.decode(JSONValue.self, from: data)
                } else {
                    payload = nil
                }
                events.append(
                    TaskEventRecord(
                        id: id,
                        taskId: taskIdVal,
                        ts: ts,
                        eventType: eventType,
                        message: message,
                        payload: payload
                    )
                )
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteMigrations.sqliteError(db: db, context: "listTaskEvents", code: rc)
            }
        }
        return events
    }

    // MARK: - Slots

    public func upsertSlot(_ slot: SlotRecord) async throws {
        let db = try requireDB()
        let sql = """
        INSERT INTO slots (
            account_alias, conv_id, mount_dir, status, busy_task_id,
            turns, reserved_until, last_outcome, delete_attempts,
            last_used_at, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_alias, conv_id) DO UPDATE SET
            mount_dir = excluded.mount_dir,
            status = excluded.status,
            busy_task_id = excluded.busy_task_id,
            turns = excluded.turns,
            reserved_until = excluded.reserved_until,
            last_outcome = excluded.last_outcome,
            delete_attempts = excluded.delete_attempts,
            last_used_at = excluded.last_used_at,
            created_at = excluded.created_at;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, slot.accountAlias)
        bindText(stmt, 2, slot.convId)
        bindText(stmt, 3, slot.mountDir)
        bindText(stmt, 4, slot.status.rawValue)
        bindOptionalText(stmt, 5, slot.busyTaskId)
        sqlite3_bind_int64(stmt, 6, Int64(slot.turns))
        bindOptionalDouble(stmt, 7, slot.reservedUntil?.timeIntervalSince1970)
        bindOptionalText(stmt, 8, slot.lastOutcome)
        sqlite3_bind_int64(stmt, 9, Int64(slot.deleteAttempts))
        sqlite3_bind_double(stmt, 10, slot.lastUsedAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 11, slot.createdAt.timeIntervalSince1970)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteMigrations.sqliteError(db: db, context: "upsertSlot", code: rc)
        }
    }

    public func loadSlot(accountAlias: String, convId: String) async throws -> SlotRecord? {
        let db = try requireDB()
        return try loadSlotSync(db: db, accountAlias: accountAlias, convId: convId)
    }

    public func listSlots(accountAlias: String?) async throws -> [SlotRecord] {
        let db = try requireDB()
        let sql: String
        if accountAlias != nil {
            sql = """
            SELECT
                account_alias, conv_id, mount_dir, status, busy_task_id,
                turns, reserved_until, last_outcome, delete_attempts,
                last_used_at, created_at
            FROM slots
            WHERE account_alias = ?
            ORDER BY account_alias ASC, mount_dir ASC, turns ASC, last_used_at ASC, conv_id ASC;
            """
        } else {
            sql = """
            SELECT
                account_alias, conv_id, mount_dir, status, busy_task_id,
                turns, reserved_until, last_outcome, delete_attempts,
                last_used_at, created_at
            FROM slots
            ORDER BY account_alias ASC, mount_dir ASC, turns ASC, last_used_at ASC, conv_id ASC;
            """
        }

        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }
        if let accountAlias {
            bindText(stmt, 1, accountAlias)
        }

        var slots: [SlotRecord] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                slots.append(try readSlotRow(stmt))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteMigrations.sqliteError(db: db, context: "listSlots", code: rc)
            }
        }
        return slots
    }

    public func leaseIdleSlot(
        accountAlias: String,
        mountDir: String,
        taskId: String,
        now: Date
    ) async throws -> SlotRecord? {
        let nowEpoch = now.timeIntervalSince1970

        return try withImmediateTransaction {
            let db = try requireDB()
            let selectSQL = """
            SELECT
                account_alias, conv_id, mount_dir, status, busy_task_id,
                turns, reserved_until, last_outcome, delete_attempts,
                last_used_at, created_at
            FROM slots
            WHERE account_alias = ?
              AND mount_dir = ?
              AND status = 'idle'
              AND (reserved_until IS NULL OR reserved_until <= ?)
            ORDER BY turns ASC, last_used_at ASC, conv_id ASC
            LIMIT 1;
            """
            let selectStmt = try prepare(db: db, sql: selectSQL)
            defer { sqlite3_finalize(selectStmt) }

            bindText(selectStmt, 1, accountAlias)
            bindText(selectStmt, 2, mountDir)
            sqlite3_bind_double(selectStmt, 3, nowEpoch)

            let stepRc = sqlite3_step(selectStmt)
            if stepRc == SQLITE_DONE {
                return nil
            }
            guard stepRc == SQLITE_ROW else {
                throw SQLiteMigrations.sqliteError(db: db, context: "leaseIdleSlot select", code: stepRc)
            }

            var slot = try readSlotRow(selectStmt)

            let updateSQL = """
            UPDATE slots
            SET status = 'busy',
                busy_task_id = ?,
                turns = turns + 1,
                reserved_until = NULL,
                last_used_at = ?
            WHERE account_alias = ?
              AND conv_id = ?
              AND status = 'idle';
            """
            let updateStmt = try prepare(db: db, sql: updateSQL)
            defer { sqlite3_finalize(updateStmt) }

            bindText(updateStmt, 1, taskId)
            sqlite3_bind_double(updateStmt, 2, nowEpoch)
            bindText(updateStmt, 3, accountAlias)
            bindText(updateStmt, 4, slot.convId)

            let updRc = sqlite3_step(updateStmt)
            guard updRc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "leaseIdleSlot update", code: updRc)
            }
            guard sqlite3_changes(db) == 1 else {
                return nil
            }

            slot.status = .busy
            slot.busyTaskId = taskId
            slot.turns += 1
            slot.reservedUntil = nil
            slot.lastUsedAt = now
            return slot
        }
    }

    public func claimSlotForFollowup(
        accountAlias: String,
        convId: String,
        taskId: String,
        now: Date
    ) async throws -> SlotRecord? {
        let nowEpoch = now.timeIntervalSince1970

        return try withImmediateTransaction {
            let db = try requireDB()
            guard var slot = try loadSlotSync(db: db, accountAlias: accountAlias, convId: convId) else {
                return nil
            }

            switch slot.status {
            case .idle:
                break
            case .busy, .needsAttention, .mountMismatch, .retired:
                throw CastorError(
                    code: .convUnhealthy,
                    message: "Cannot claim conversation \(convId) for followup while status is '\(slot.status.rawValue)'",
                    retryable: slot.status == .busy,
                    details: [
                        "account_alias": accountAlias,
                        "conv_id": convId,
                        "status": slot.status.rawValue,
                    ]
                )
            }

            let updateSQL = """
            UPDATE slots
            SET status = 'busy',
                busy_task_id = ?,
                turns = turns + 1,
                reserved_until = NULL,
                last_used_at = ?
            WHERE account_alias = ?
              AND conv_id = ?
              AND status = 'idle';
            """
            let updateStmt = try prepare(db: db, sql: updateSQL)
            defer { sqlite3_finalize(updateStmt) }

            bindText(updateStmt, 1, taskId)
            sqlite3_bind_double(updateStmt, 2, nowEpoch)
            bindText(updateStmt, 3, accountAlias)
            bindText(updateStmt, 4, convId)

            let updRc = sqlite3_step(updateStmt)
            guard updRc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "claimSlotForFollowup update", code: updRc)
            }
            guard sqlite3_changes(db) == 1 else {
                throw CastorError(
                    code: .convUnhealthy,
                    message: "Conversation \(convId) changed state concurrently during followup claim",
                    retryable: true,
                    details: ["account_alias": accountAlias, "conv_id": convId]
                )
            }

            slot.status = .busy
            slot.busyTaskId = taskId
            slot.turns += 1
            slot.reservedUntil = nil
            slot.lastUsedAt = now
            return slot
        }
    }

    public func releaseSlot(
        accountAlias: String,
        convId: String,
        outcome: String,
        reserveDurationSec: TimeInterval,
        now: Date
    ) async throws {
        let nowEpoch = now.timeIntervalSince1970
        let reservedUntilEpoch: Double? = reserveDurationSec > 0
            ? now.addingTimeInterval(reserveDurationSec).timeIntervalSince1970
            : nil

        try withImmediateTransaction {
            let db = try requireDB()
            let sql = """
            UPDATE slots
            SET status = 'idle',
                busy_task_id = NULL,
                last_outcome = ?,
                reserved_until = ?,
                last_used_at = ?
            WHERE account_alias = ?
              AND conv_id = ?;
            """
            let stmt = try prepare(db: db, sql: sql)
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, 1, outcome)
            bindOptionalDouble(stmt, 2, reservedUntilEpoch)
            sqlite3_bind_double(stmt, 3, nowEpoch)
            bindText(stmt, 4, accountAlias)
            bindText(stmt, 5, convId)

            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "releaseSlot", code: rc)
            }
        }
    }

    public func markSlotStatus(accountAlias: String, convId: String, status: SlotStatus) async throws {
        let db = try requireDB()
        let sql = """
        UPDATE slots
        SET status = ?,
            busy_task_id = CASE WHEN ? = 'busy' THEN busy_task_id ELSE NULL END
        WHERE account_alias = ?
          AND conv_id = ?;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, status.rawValue)
        bindText(stmt, 2, status.rawValue)
        bindText(stmt, 3, accountAlias)
        bindText(stmt, 4, convId)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteMigrations.sqliteError(db: db, context: "markSlotStatus", code: rc)
        }
    }

    public func deleteRetiredSlot(accountAlias: String, convId: String) async throws {
        let db = try requireDB()
        let sql = """
        DELETE FROM slots
        WHERE account_alias = ?
          AND conv_id = ?
          AND status = 'retired';
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, accountAlias)
        bindText(stmt, 2, convId)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteMigrations.sqliteError(db: db, context: "deleteRetiredSlot", code: rc)
        }
    }

    // MARK: - Daemon Recovery & Pool Maintenance Helpers

    public func resetAllBusySlotsToIdle() async throws {
        try withImmediateTransaction {
            let db = try requireDB()
            try SQLiteMigrations.exec(
                db: db,
                sql: "UPDATE slots SET status = 'idle', busy_task_id = NULL WHERE status = 'busy';"
            )
        }
    }

    public func selectExcessIdleSlots(
        accountAlias: String,
        keepPerMount: Int,
        now: Date
    ) async throws -> [SlotRecord] {
        let db = try requireDB()
        let nowEpoch = now.timeIntervalSince1970
        let keep = max(0, keepPerMount)

        let sql = """
        SELECT
            account_alias, conv_id, mount_dir, status, busy_task_id,
            turns, reserved_until, last_outcome, delete_attempts,
            last_used_at, created_at
        FROM slots
        WHERE account_alias = ?
          AND status = 'idle'
          AND (reserved_until IS NULL OR reserved_until <= ?)
        ORDER BY mount_dir ASC, turns ASC, last_used_at DESC, conv_id ASC;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, accountAlias)
        sqlite3_bind_double(stmt, 2, nowEpoch)

        var excess: [SlotRecord] = []
        var seenCountByMount: [String: Int] = [:]

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                let slot = try readSlotRow(stmt)
                let count = seenCountByMount[slot.mountDir, default: 0]
                if count >= keep {
                    excess.append(slot)
                }
                seenCountByMount[slot.mountDir] = count + 1
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteMigrations.sqliteError(db: db, context: "selectExcessIdleSlots", code: rc)
            }
        }
        return excess
    }

    // MARK: - Metrics & Retention

    public func recordMetric(_ sample: MetricSample) async throws {
        let db = try requireDB()
        let sql = """
        INSERT INTO ax_metrics (ts, op, duration_ms, ok, timed_out)
        VALUES (?, ?, ?, ?, ?);
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_double(stmt, 1, sample.ts.timeIntervalSince1970)
        bindText(stmt, 2, sample.op)
        sqlite3_bind_double(stmt, 3, sample.durationMs)
        sqlite3_bind_int(stmt, 4, sample.ok ? 1 : 0)
        sqlite3_bind_int(stmt, 5, sample.timedOut ? 1 : 0)

        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteMigrations.sqliteError(db: db, context: "recordMetric", code: rc)
        }
    }

    public func recentMetrics(op: String, limit: Int) async throws -> [MetricSample] {
        guard limit > 0 else { return [] }
        let db = try requireDB()
        let sql = """
        SELECT id, ts, op, duration_ms, ok, timed_out
        FROM ax_metrics
        WHERE op = ?
        ORDER BY id DESC
        LIMIT ?;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, op)
        sqlite3_bind_int64(stmt, 2, Int64(limit))

        var samples: [MetricSample] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                samples.append(
                    MetricSample(
                        id: sqlite3_column_int64(stmt, 0),
                        ts: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                        op: readText(stmt, 2),
                        durationMs: sqlite3_column_double(stmt, 3),
                        ok: sqlite3_column_int(stmt, 4) != 0,
                        timedOut: sqlite3_column_int(stmt, 5) != 0
                    )
                )
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw SQLiteMigrations.sqliteError(db: db, context: "recentMetrics", code: rc)
            }
        }
        return samples
    }

    public func pruneOldRecords(olderThan: Date) async throws {
        let cutoff = olderThan.timeIntervalSince1970

        try withImmediateTransaction {
            let db = try requireDB()
            // 1. Delete events belonging to terminal tasks being pruned, or older than cutoff.
            let deleteEventsSQL = """
            DELETE FROM task_events
            WHERE ts < ?
               OR task_id IN (
                   SELECT task_id FROM tasks
                   WHERE phase IN ('done', 'partial', 'blocked', 'failed', 'cancelled', 'timeout', 'lost')
                     AND COALESCE(finished_at, updated_at) < ?
               );
            """
            let eventsStmt = try prepare(db: db, sql: deleteEventsSQL)
            defer { sqlite3_finalize(eventsStmt) }
            sqlite3_bind_double(eventsStmt, 1, cutoff)
            sqlite3_bind_double(eventsStmt, 2, cutoff)
            let evRc = sqlite3_step(eventsStmt)
            guard evRc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "pruneOldRecords task_events", code: evRc)
            }

            // 2. Delete old terminal tasks (never prune active/non-terminal tasks).
            let deleteTasksSQL = """
            DELETE FROM tasks
            WHERE phase IN ('done', 'partial', 'blocked', 'failed', 'cancelled', 'timeout', 'lost')
              AND COALESCE(finished_at, updated_at) < ?;
            """
            let tasksStmt = try prepare(db: db, sql: deleteTasksSQL)
            defer { sqlite3_finalize(tasksStmt) }
            sqlite3_bind_double(tasksStmt, 1, cutoff)
            let taskRc = sqlite3_step(tasksStmt)
            guard taskRc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "pruneOldRecords tasks", code: taskRc)
            }

            // 3. Delete old metrics.
            let deleteMetricsSQL = "DELETE FROM ax_metrics WHERE ts < ?;"
            let metricsStmt = try prepare(db: db, sql: deleteMetricsSQL)
            defer { sqlite3_finalize(metricsStmt) }
            sqlite3_bind_double(metricsStmt, 1, cutoff)
            let metRc = sqlite3_step(metricsStmt)
            guard metRc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "pruneOldRecords ax_metrics", code: metRc)
            }

            // 4. Delete old retired slots.
            let deleteSlotsSQL = "DELETE FROM slots WHERE status = 'retired' AND last_used_at < ?;"
            let slotsStmt = try prepare(db: db, sql: deleteSlotsSQL)
            defer { sqlite3_finalize(slotsStmt) }
            sqlite3_bind_double(slotsStmt, 1, cutoff)
            let slotRc = sqlite3_step(slotsStmt)
            guard slotRc == SQLITE_DONE else {
                throw SQLiteMigrations.sqliteError(db: db, context: "pruneOldRecords slots", code: slotRc)
            }
        }
    }

    // MARK: - Internal SQLite Helpers

    private func requireDB() throws -> OpaquePointer {
        guard let db else {
            throw CastorError(code: .internalError, message: "SQLiteStore database handle is closed")
        }
        return db
    }

    private func withImmediateTransaction<T>(_ body: () throws -> T) throws -> T {
        let txDb = try requireDB()
        try SQLiteMigrations.exec(db: txDb, sql: "BEGIN IMMEDIATE;")
        do {
            let result = try body()
            try SQLiteMigrations.exec(db: txDb, sql: "COMMIT;")
            return result
        } catch {
            try? SQLiteMigrations.exec(db: txDb, sql: "ROLLBACK;")
            throw error
        }
    }

    private func prepare(db: OpaquePointer, sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw SQLiteMigrations.sqliteError(db: db, context: "prepare statement", code: rc)
        }
        return stmt
    }

    private func loadSlotSync(db: OpaquePointer, accountAlias: String, convId: String) throws -> SlotRecord? {
        let sql = """
        SELECT
            account_alias, conv_id, mount_dir, status, busy_task_id,
            turns, reserved_until, last_outcome, delete_attempts,
            last_used_at, created_at
        FROM slots
        WHERE account_alias = ? AND conv_id = ?
        LIMIT 1;
        """
        let stmt = try prepare(db: db, sql: sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, accountAlias)
        bindText(stmt, 2, convId)

        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE {
            return nil
        }
        guard rc == SQLITE_ROW else {
            throw SQLiteMigrations.sqliteError(db: db, context: "loadSlot", code: rc)
        }
        return try readSlotRow(stmt)
    }

    private func readTaskRow(_ stmt: OpaquePointer) throws -> TaskRecord {
        let phaseRaw = readText(stmt, 8)
        guard let phase = TaskPhase(rawValue: phaseRaw) else {
            throw CastorError(code: .internalError, message: "Unknown TaskPhase in SQLite: \(phaseRaw)")
        }

        let errorValue: CastorError?
        if let rawErr = readOptionalText(stmt, 13), let data = rawErr.data(using: .utf8) {
            errorValue = try CDPCodec.decoder.decode(CastorError.self, from: data)
        } else {
            errorValue = nil
        }

        return TaskRecord(
            taskId: readText(stmt, 0),
            nonce: readText(stmt, 1),
            accountAlias: readText(stmt, 2),
            projectDir: readText(stmt, 3),
            mountDir: readText(stmt, 4),
            convId: readOptionalText(stmt, 5),
            convTitle: readOptionalText(stmt, 6),
            model: readOptionalText(stmt, 7),
            phase: phase,
            briefText: readText(stmt, 9),
            resultPath: readText(stmt, 10),
            mailboxDir: readText(stmt, 11),
            summary: readOptionalText(stmt, 12),
            error: errorValue,
            protocolFallback: sqlite3_column_int(stmt, 14) != 0,
            ephemeral: sqlite3_column_int(stmt, 20) != 0,
            timeoutSec: sqlite3_column_double(stmt, 15),
            continueCount: Int(sqlite3_column_int64(stmt, 16)),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 17)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 18)),
            finishedAt: readOptionalDouble(stmt, 19).map { Date(timeIntervalSince1970: $0) }
        )
    }

    private func readSlotRow(_ stmt: OpaquePointer) throws -> SlotRecord {
        let statusRaw = readText(stmt, 3)
        guard let status = SlotStatus(rawValue: statusRaw) else {
            throw CastorError(code: .internalError, message: "Unknown SlotStatus in SQLite: \(statusRaw)")
        }

        return SlotRecord(
            accountAlias: readText(stmt, 0),
            convId: readText(stmt, 1),
            mountDir: readText(stmt, 2),
            status: status,
            busyTaskId: readOptionalText(stmt, 4),
            turns: Int(sqlite3_column_int64(stmt, 5)),
            reservedUntil: readOptionalDouble(stmt, 6).map { Date(timeIntervalSince1970: $0) },
            lastOutcome: readOptionalText(stmt, 7),
            deleteAttempts: Int(sqlite3_column_int64(stmt, 8)),
            lastUsedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9)),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        )
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        value.withCString { cStr in
            _ = sqlite3_bind_text(stmt, index, cStr, -1, sqliteTransient)
        }
    }

    private func bindOptionalText(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            bindText(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer, _ index: Int32, _ value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func readText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else {
            return ""
        }
        return String(cString: cStr)
    }

    private func readOptionalText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cStr)
    }

    private func readOptionalDouble(_ stmt: OpaquePointer, _ index: Int32) -> Double? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else {
            return nil
        }
        return sqlite3_column_double(stmt, index)
    }
}
