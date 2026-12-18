import CastorProtocol
import Foundation
import SQLite3

internal enum SQLiteMigrations {
    static let currentVersion = 2

    static func migrate(db: OpaquePointer) throws {
        try exec(
            db: db,
            sql: """
            CREATE TABLE IF NOT EXISTS schema_version (
                version INTEGER PRIMARY KEY,
                applied_at REAL NOT NULL
            );
            """
        )

        let existingVersion = try readCurrentVersion(db: db)
        if existingVersion >= currentVersion {
            return
        }

        try exec(db: db, sql: "BEGIN IMMEDIATE;")
        do {
            let lockedVersion = try readCurrentVersion(db: db)
            if lockedVersion < 1 {
                try applyV1(db: db)
            }
            if lockedVersion < 2 {
                try applyV2(db: db)
            }
            try exec(db: db, sql: "COMMIT;")
        } catch {
            try? exec(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    static func readCurrentVersion(db: OpaquePointer) throws -> Int {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(version), 0) FROM schema_version;", -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw sqliteError(db: db, context: "prepare schema_version query", code: rc)
        }
        defer { sqlite3_finalize(stmt) }
        let stepRc = sqlite3_step(stmt)
        guard stepRc == SQLITE_ROW else {
            throw sqliteError(db: db, context: "step schema_version query", code: stepRc)
        }
        return Int(sqlite3_column_int(stmt, 0))
    }

    private static func applyV1(db: OpaquePointer) throws {
        let ddl = """
        CREATE TABLE IF NOT EXISTS tasks (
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
        CREATE INDEX IF NOT EXISTS idx_tasks_phase_updated ON tasks(phase, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_tasks_created ON tasks(created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_tasks_finished ON tasks(finished_at);

        CREATE TABLE IF NOT EXISTS slots (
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
        CREATE INDEX IF NOT EXISTS idx_slots_lease
            ON slots(account_alias, mount_dir, status, reserved_until, turns, last_used_at, conv_id);

        CREATE TABLE IF NOT EXISTS task_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            task_id TEXT NOT NULL,
            ts REAL NOT NULL,
            event_type TEXT NOT NULL,
            message TEXT NOT NULL,
            payload_json TEXT
        );
        CREATE INDEX IF NOT EXISTS idx_task_events_task_id ON task_events(task_id, id DESC);
        CREATE INDEX IF NOT EXISTS idx_task_events_ts ON task_events(ts);

        CREATE TABLE IF NOT EXISTS ax_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            op TEXT NOT NULL,
            duration_ms REAL NOT NULL,
            ok INTEGER NOT NULL,
            timed_out INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_ax_metrics_op_id ON ax_metrics(op, id DESC);
        CREATE INDEX IF NOT EXISTS idx_ax_metrics_ts ON ax_metrics(ts);
        """
        try exec(db: db, sql: ddl)

        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(
            db,
            "INSERT INTO schema_version (version, applied_at) VALUES (1, ?);",
            -1,
            &stmt,
            nil
        )
        guard rc == SQLITE_OK, let stmt else {
            throw sqliteError(db: db, context: "prepare insert schema_version", code: rc)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
        let stepRc = sqlite3_step(stmt)
        guard stepRc == SQLITE_DONE else {
            throw sqliteError(db: db, context: "insert schema_version v1", code: stepRc)
        }
    }

    private static func applyV2(db: OpaquePointer) throws {
        if !(try columnExists(db: db, table: "tasks", column: "ephemeral")) {
            try exec(db: db, sql: "ALTER TABLE tasks ADD COLUMN ephemeral INTEGER NOT NULL DEFAULT 0;")
        }

        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(
            db,
            "INSERT OR REPLACE INTO schema_version (version, applied_at) VALUES (2, ?);",
            -1,
            &stmt,
            nil
        )
        guard rc == SQLITE_OK, let stmt else {
            throw sqliteError(db: db, context: "prepare insert schema_version v2", code: rc)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
        let stepRc = sqlite3_step(stmt)
        guard stepRc == SQLITE_DONE else {
            throw sqliteError(db: db, context: "insert schema_version v2", code: stepRc)
        }
    }

    private static func columnExists(db: OpaquePointer, table: String, column: String) throws -> Bool {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw sqliteError(db: db, context: "prepare table_info(\(table))", code: rc)
        }
        defer { sqlite3_finalize(stmt) }
        while true {
            let stepRc = sqlite3_step(stmt)
            if stepRc == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 1), String(cString: cStr) == column {
                    return true
                }
            } else if stepRc == SQLITE_DONE {
                return false
            } else {
                throw sqliteError(db: db, context: "step table_info(\(table))", code: stepRc)
            }
        }
    }

    static func exec(db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let message: String
            if let errMsg {
                message = String(cString: errMsg)
                sqlite3_free(errMsg)
            } else {
                message = String(cString: sqlite3_errmsg(db))
            }
            throw CastorError(
                code: .internalError,
                message: "SQLite exec failed (\(rc)): \(message)",
                retryable: rc == SQLITE_BUSY || rc == SQLITE_LOCKED
            )
        }
    }

    static func sqliteError(db: OpaquePointer?, context: String, code: Int32) -> CastorError {
        let detail = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
        return CastorError(
            code: .internalError,
            message: "SQLite \(context) failed (\(code)): \(detail)",
            retryable: code == SQLITE_BUSY || code == SQLITE_LOCKED
        )
    }
}
