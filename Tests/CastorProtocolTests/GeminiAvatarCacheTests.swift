@testable import CastorProtocol
import Foundation
import SQLite3
import Testing

@Suite("GeminiAvatarCache")
struct GeminiAvatarCacheTests {
    @Test("readCachedAvatars reads inline JPEG and fsCachedData PNG and skips invalid blobs")
    func readsInlineAndExternalAvatars() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-avatar-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fsDir = tmp.appendingPathComponent("fsCachedData", isDirectory: true)
        try FileManager.default.createDirectory(at: fsDir, withIntermediateDirectories: true)

        let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01])
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])
        let invalidBytes = Data("not-an-image-at-all".utf8)

        let fsToken = "IMG_FS_TOKEN_1"
        try pngBytes.write(to: fsDir.appendingPathComponent(fsToken))

        let dbURL = tmp.appendingPathComponent("Cache.db", isDirectory: false)
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schema = """
        CREATE TABLE cfurl_cache_response (entry_ID INTEGER PRIMARY KEY, time_stamp TEXT, request_key TEXT);
        CREATE TABLE cfurl_cache_receiver_data (entry_ID INTEGER PRIMARY KEY, receiver_data BLOB, isDataOnFS INTEGER);
        """
        #expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)

        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        func insert(id: Int64, ts: String, url: String, data: Data, onFS: Int32) {
            var s1: OpaquePointer?
            #expect(sqlite3_prepare_v2(db, "INSERT INTO cfurl_cache_response VALUES (?, ?, ?)", -1, &s1, nil) == SQLITE_OK)
            sqlite3_bind_int64(s1, 1, id)
            _ = ts.withCString { cStr in
                sqlite3_bind_text(s1, 2, cStr, -1, sqliteTransient)
            }
            _ = url.withCString { cStr in
                sqlite3_bind_text(s1, 3, cStr, -1, sqliteTransient)
            }
            #expect(sqlite3_step(s1) == SQLITE_DONE)
            sqlite3_finalize(s1)

            var s2: OpaquePointer?
            #expect(sqlite3_prepare_v2(db, "INSERT INTO cfurl_cache_receiver_data VALUES (?, ?, ?)", -1, &s2, nil) == SQLITE_OK)
            sqlite3_bind_int64(s2, 1, id)
            _ = data.withUnsafeBytes { raw in
                sqlite3_bind_blob(s2, 2, raw.baseAddress, Int32(data.count), sqliteTransient)
            }
            sqlite3_bind_int(s2, 3, onFS)
            #expect(sqlite3_step(s2) == SQLITE_DONE)
            sqlite3_finalize(s2)
        }

        insert(
            id: 1,
            ts: "2026-12-29 18:35:18",
            url: "https://lh3.googleusercontent.com/a/AAA_USER1=s96-c",
            data: jpegBytes,
            onFS: 0
        )
        insert(
            id: 2,
            ts: "2026-12-29 18:34:05",
            url: "https://lh3.googleusercontent.com/a/BBB_USER2=s96-c",
            data: Data(fsToken.utf8),
            onFS: 1
        )
        insert(
            id: 3,
            ts: "2026-12-29 18:33:00",
            url: "https://lh3.googleusercontent.com/a/CCC_INVALID=s96-c",
            data: invalidBytes,
            onFS: 0
        )
        insert(
            id: 4,
            ts: "2026-12-29 18:36:00",
            url: "https://www.gstatic.com/other/banner.webp",
            data: pngBytes,
            onFS: 0
        )

        let entries = GeminiAvatarCache.readCachedAvatars(environment: [
            GeminiAvatarCache.envCacheDBOverride: dbURL.path,
        ])
        try #require(entries.count == 2)
        #expect(entries[0].url == "https://lh3.googleusercontent.com/a/AAA_USER1=s96-c")
        #expect(entries[0].fileExtension == "jpg")
        #expect(entries[1].url == "https://lh3.googleusercontent.com/a/BBB_USER2=s96-c")
        #expect(entries[1].fileExtension == "png")
    }

    @Test("correlateAndPersist matches auth mtimes and active alias without duplicate URLs and round-trips in AccountsConfigStore")
    func correlateAndStoreRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-avatar-corr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let t1 = Date(timeIntervalSince1970: 1_798_569_318) // 18:35:18
        let t2 = Date(timeIntervalSince1970: 1_798_569_245) // 18:34:05
        let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01])
        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D])

        let cached = [
            CachedGoogleAvatar(entryId: 10, url: "https://lh3.googleusercontent.com/a/ONE=s96-c", timestamp: t1, imageData: jpegBytes, fileExtension: "jpg"),
            CachedGoogleAvatar(entryId: 9, url: "https://lh3.googleusercontent.com/a/TWO=s96-c", timestamp: t2, imageData: pngBytes, fileExtension: "png"),
        ]
        let avatarsDir = tmp.appendingPathComponent("avatars", isDirectory: true)
        let synced = GeminiAvatarCache.correlateAndPersist(
            knownAliases: ["user1", "user2"],
            activeAlias: "user1",
            authMtimes: [
                "user1": t1.addingTimeInterval(1800), // later unrelated auth touch
                "user2": t2.addingTimeInterval(-1),   // 1s before user2 avatar fetch
            ],
            cachedEntries: cached,
            existing: [:],
            avatarsDir: avatarsDir
        )

        #expect(synced["user2"]?.sourceURL == "https://lh3.googleusercontent.com/a/TWO=s96-c")
        #expect(synced["user1"]?.sourceURL == "https://lh3.googleusercontent.com/a/ONE=s96-c")
        #expect(FileManager.default.fileExists(atPath: synced["user1"]?.filePath ?? ""))
        #expect(FileManager.default.fileExists(atPath: synced["user2"]?.filePath ?? ""))

        let store = AccountsConfigStore(fileURL: tmp.appendingPathComponent("accounts.json"))
        for (_, rec) in synced {
            try store.upsertAvatar(alias: rec.alias, filePath: rec.filePath, sourceURL: rec.sourceURL, now: rec.updatedAt)
        }
        let reloaded = store.load()
        #expect(reloaded.avatars["user1"]?.filePath == synced["user1"]?.filePath)
        #expect(reloaded.avatars["user2"]?.filePath == synced["user2"]?.filePath)
    }
}
