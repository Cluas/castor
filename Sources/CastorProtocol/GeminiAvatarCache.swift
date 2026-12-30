import Foundation
import SQLite3

public struct CachedGoogleAvatar: Sendable, Equatable {
    public let entryId: Int64
    public let url: String
    public let timestamp: Date
    public let imageData: Data
    public let fileExtension: String

    public init(
        entryId: Int64,
        url: String,
        timestamp: Date,
        imageData: Data,
        fileExtension: String
    ) {
        self.entryId = entryId
        self.url = url
        self.timestamp = timestamp
        self.imageData = imageData
        self.fileExtension = fileExtension
    }
}

/// Read-only extractor & timestamp-based correlator for Google account avatars cached in Gemini.app's NSURLCache (`Cache.db`).
public enum GeminiAvatarCache {
    public static let envCacheDBOverride = "CASTOR_GEMINI_CACHE_DB"
    public static let envDataDirOverride = "CASTOR_GEMINI_DATA_DIR"
    public static let defaultCacheDBRelPath = "Library/Caches/com.google.GeminiMacOS/Cache.db"
    public static let defaultDataDirRelPath = "Library/Application Support/com.google.GeminiMacOS/Data"

    public static func cacheDBURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        if let custom = environment[envCacheDBOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return URL(fileURLWithPath: CastorPaths.canonicalPath(custom), isDirectory: false)
        }
        // Keep test / isolated runs free of host Gemini cache reads unless explicitly overridden.
        if let plist = environment["CASTOR_GEMINI_PLIST"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plist.isEmpty {
            return nil
        }
        if let accountsFile = environment["CASTOR_ACCOUNTS_FILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !accountsFile.isEmpty {
            return nil
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(defaultCacheDBRelPath, isDirectory: false)
    }

    public static func geminiDataDirURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        if let custom = environment[envDataDirOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return URL(fileURLWithPath: CastorPaths.canonicalPath(custom), isDirectory: true)
        }
        if let plist = environment["CASTOR_GEMINI_PLIST"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !plist.isEmpty {
            return nil
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(defaultDataDirRelPath, isDirectory: true)
    }

    public static func authFileMtimes(
        for aliases: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: Date] {
        guard let dataDir = geminiDataDirURL(environment: environment) else { return [:] }
        let fm = FileManager.default
        var out: [String: Date] = [:]
        for alias in aliases where !alias.isEmpty {
            let authPath = dataDir.appendingPathComponent(alias, isDirectory: true)
                .appendingPathComponent("auth", isDirectory: false)
                .path
            if let attrs = try? fm.attributesOfItem(atPath: authPath),
               let mtime = attrs[.modificationDate] as? Date {
                out[alias] = mtime
            }
        }
        return out
    }

    public static func imageFileExtension(for data: Data) -> String? {
        guard data.count >= 12 else { return nil }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF {
            return "jpg"
        }
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 {
            return "png"
        }
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46
            && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 {
            return "webp"
        }
        return nil
    }

    public static func readCachedAvatars(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [CachedGoogleAvatar] {
        guard let dbURL = cacheDBURL(environment: environment),
              FileManager.default.fileExists(atPath: dbURL.path) else {
            return []
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT r.entry_ID, r.request_key, r.time_stamp, d.receiver_data, d.isDataOnFS
        FROM cfurl_cache_response r
        JOIN cfurl_cache_receiver_data d ON d.entry_ID = r.entry_ID
        WHERE r.request_key LIKE '%lh3.googleusercontent.com/a/%'
        ORDER BY r.time_stamp DESC
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            return []
        }
        defer { sqlite3_finalize(stmt) }

        let fsCachedDir = dbURL.deletingLastPathComponent().appendingPathComponent("fsCachedData", isDirectory: true)
        var results: [CachedGoogleAvatar] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            let entryId = sqlite3_column_int64(stmt, 0)
            guard let urlPtr = sqlite3_column_text(stmt, 1) else { continue }
            let url = String(cString: urlPtr)
            let timestamp = parseSQLiteTimestamp(stmt: stmt, column: 2) ?? .distantPast

            guard let blobPtr = sqlite3_column_blob(stmt, 3) else { continue }
            let blobLen = Int(sqlite3_column_bytes(stmt, 3))
            guard blobLen > 0 else { continue }
            let rawData = Data(bytes: blobPtr, count: blobLen)
            let isOnFS = sqlite3_column_int(stmt, 4) != 0

            let imageData: Data
            if isOnFS {
                guard let name = String(data: rawData, encoding: .utf8)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0 \t\r\n")),
                      !name.isEmpty,
                      !name.contains("..") else {
                    continue
                }
                let fileURL = fsCachedDir.appendingPathComponent(name, isDirectory: false)
                guard let onDisk = try? Data(contentsOf: fileURL), !onDisk.isEmpty else {
                    continue
                }
                imageData = onDisk
            } else {
                imageData = rawData
            }

            guard let ext = imageFileExtension(for: imageData) else { continue }
            results.append(
                CachedGoogleAvatar(
                    entryId: entryId,
                    url: url,
                    timestamp: timestamp,
                    imageData: imageData,
                    fileExtension: ext
                )
            )
        }

        return results
    }

    /// Correlates cached Google avatars with known Gemini account aliases and writes matched images to `<avatarsDir>/<alias>.<ext>`.
    public static func correlateAndPersist(
        knownAliases: [String],
        activeAlias: String?,
        justSwitchedAlias: String? = nil,
        switchTimestamp: Date? = nil,
        authMtimes: [String: Date],
        cachedEntries: [CachedGoogleAvatar],
        existing: [String: AccountAvatarRecord],
        avatarsDir: URL
    ) -> [String: AccountAvatarRecord] {
        guard !knownAliases.isEmpty, !cachedEntries.isEmpty else {
            return existing
        }

        let fm = FileManager.default
        var updated: [String: AccountAvatarRecord] = [:]
        var claimedURLs = Set<String>()

        // Preserve valid existing bindings whose files still exist on disk (deduplicating URLs).
        for alias in knownAliases {
            if let rec = existing[alias],
               !rec.sourceURL.isEmpty,
               !claimedURLs.contains(rec.sourceURL),
               fm.fileExists(atPath: rec.filePath) {
                updated[alias] = rec
                claimedURLs.insert(rec.sourceURL)
            }
        }

        func persist(_ entry: CachedGoogleAvatar, for alias: String) -> AccountAvatarRecord? {
            do {
                try fm.createDirectory(at: avatarsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: avatarsDir.path)
                let sanitizedAlias = alias.replacingOccurrences(of: "/", with: "_")
                let targetURL = avatarsDir.appendingPathComponent("\(sanitizedAlias).\(entry.fileExtension)", isDirectory: false)
                try entry.imageData.write(to: targetURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)
                return AccountAvatarRecord(
                    alias: alias,
                    filePath: targetURL.path,
                    sourceURL: entry.url,
                    updatedAt: Date()
                )
            } catch {
                return nil
            }
        }

        // 1. Fresh account switch: match an entry fetched right around switchTimestamp for justSwitchedAlias.
        if let switched = justSwitchedAlias?.trimmingCharacters(in: .whitespacesAndNewlines),
           !switched.isEmpty,
           knownAliases.contains(switched) {
            let refTime = switchTimestamp ?? Date()
            let candidate = cachedEntries.first { entry in
                entry.timestamp >= refTime.addingTimeInterval(-3.0) &&
                !claimedURLs.contains(entry.url)
            } ?? cachedEntries.first { entry in
                abs(entry.timestamp.timeIntervalSince(refTime)) <= 20.0 &&
                !claimedURLs.contains(entry.url)
            }
            if let candidate, let record = persist(candidate, for: switched) {
                if let oldURL = updated[switched]?.sourceURL {
                    claimedURLs.remove(oldURL)
                }
                updated[switched] = record
                claimedURLs.insert(candidate.url)
            }
        }

        // 2. Match unbound aliases against Data/<alias>/auth mtimes (within +-20 seconds).
        for alias in knownAliases where updated[alias] == nil {
            guard let mtime = authMtimes[alias] else { continue }
            let nearby = cachedEntries
                .filter { !claimedURLs.contains($0.url) }
                .map { ($0, abs($0.timestamp.timeIntervalSince(mtime))) }
                .filter { $0.1 <= 20.0 }
                .sorted { $0.1 < $1.1 }
            if let best = nearby.first?.0, let record = persist(best, for: alias) {
                updated[alias] = record
                claimedURLs.insert(best.url)
            }
        }

        // 3. Fallback for activeAlias if still unbound: take the newest unclaimed avatar entry.
        if let active = activeAlias?.trimmingCharacters(in: .whitespacesAndNewlines),
           !active.isEmpty,
           knownAliases.contains(active),
           updated[active] == nil,
           let newest = cachedEntries.first(where: { !claimedURLs.contains($0.url) }),
           let record = persist(newest, for: active) {
            updated[active] = record
            claimedURLs.insert(newest.url)
        }

        // 4. Residual 1-to-1 deduction when counts match cleanly.
        let remainingAliases = knownAliases.filter { updated[$0] == nil }
        let remainingEntries = cachedEntries.filter { !claimedURLs.contains($0.url) }
        if remainingAliases.count == 1,
           remainingEntries.count == 1,
           knownAliases.count == cachedEntries.count,
           let record = persist(remainingEntries[0], for: remainingAliases[0]) {
            updated[remainingAliases[0]] = record
        }

        return updated
    }

    private static func parseSQLiteTimestamp(stmt: OpaquePointer, column: Int32) -> Date? {
        let colType = sqlite3_column_type(stmt, column)
        if colType == SQLITE_FLOAT || colType == SQLITE_INTEGER {
            let val = sqlite3_column_double(stmt, column)
            if val > 1_000_000_000 {
                return Date(timeIntervalSince1970: val)
            }
            return Date(timeIntervalSinceReferenceDate: val)
        }
        guard let cStr = sqlite3_column_text(stmt, column) else { return nil }
        let raw = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }

        let sqlFormatter = DateFormatter()
        sqlFormatter.locale = Locale(identifier: "en_US_POSIX")
        sqlFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        sqlFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let d = sqlFormatter.date(from: raw) { return d }

        sqlFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return sqlFormatter.date(from: raw)
    }
}
