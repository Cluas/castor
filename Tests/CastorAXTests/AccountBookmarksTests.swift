import CastorAX
import CastorProtocol
import Foundation
import Testing

@Suite("AccountBookmarks & Protobuf Wire Parsing")
struct AccountBookmarksTests {
    // MARK: - Protobuf Helpers

    private func encodeVarint(_ value: UInt64) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    private func encodeLengthDelimited(field: UInt64, payload: [UInt8]) -> [UInt8] {
        encodeVarint((field << 3) | 2) + encodeVarint(UInt64(payload.count)) + payload
    }

    private func encodeStringField(field: UInt64, value: String) -> [UInt8] {
        encodeLengthDelimited(field: field, payload: Array(value.utf8))
    }

    // MARK: - Protobuf Wire Parsing Tests

    @Test("Parses field 4 active_user_alias with mixed wire types 0, 1, 2, 5")
    func parseProtobufMixedWireTypes() {
        var bytes: [UInt8] = []
        // Field 1, wire type 0 (varint = 300)
        bytes += encodeVarint((1 << 3) | 0) + encodeVarint(300)
        // Field 2, wire type 1 (64-bit fixed)
        bytes += encodeVarint((2 << 3) | 1) + [1, 2, 3, 4, 5, 6, 7, 8]
        // Field 3, wire type 2 (nested bytes)
        bytes += encodeStringField(field: 3, value: "ignored-nested-record")
        // Field 5, wire type 5 (32-bit fixed)
        bytes += encodeVarint((5 << 3) | 5) + [0xAA, 0xBB, 0xCC, 0xDD]
        // Field 4, wire type 2 (active_user_alias)
        bytes += encodeStringField(field: 4, value: "user2")
        // Trailing field 6, wire type 0
        bytes += encodeVarint((6 << 3) | 0) + encodeVarint(1)

        let alias = AccountBookmarks.parseActiveUserAlias(from: Data(bytes))
        #expect(alias == "user2")
    }

    @Test("Last field 4 wins and empty field 4 clears alias")
    func parseProtobufRepeatedAndEmptyField4() {
        let repeated = encodeStringField(field: 4, value: "user1") +
                       encodeStringField(field: 4, value: "user3")
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(repeated)) == "user3")

        let cleared = encodeStringField(field: 4, value: "user1") +
                      encodeStringField(field: 4, value: "")
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(cleared)) == nil)
    }

    @Test("Rejects malformed protobuf wire data and invalid alias characters")
    func parseProtobufRejectsMalformed() {
        // Unsupported wire type 3
        let badWireType = encodeVarint((4 << 3) | 3)
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(badWireType)) == nil)

        // Field number 0
        let zeroField = encodeVarint(0)
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(zeroField)) == nil)

        // Truncated length-delimited payload
        let truncatedPayload = encodeVarint((4 << 3) | 2) + encodeVarint(10) + Array("abc".utf8)
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(truncatedPayload)) == nil)

        // Truncated 64-bit fixed
        let truncated64 = encodeVarint((2 << 3) | 1) + [1, 2, 3]
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(truncated64)) == nil)

        // Truncated 32-bit fixed
        let truncated32 = encodeVarint((5 << 3) | 5) + [1, 2]
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(truncated32)) == nil)

        // Whitespace in alias rejected
        let whitespaceAlias = encodeStringField(field: 4, value: " user1 ")
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(whitespaceAlias)) == nil)

        // Non-UTF8 bytes in field 4 rejected
        let badUtf8 = encodeLengthDelimited(field: 4, payload: [0xFF, 0xFE])
        #expect(AccountBookmarks.parseActiveUserAlias(from: Data(badUtf8)) == nil)

        // Varint overflow (10th byte > 1)
        var offset = 0
        let overflowVarint: [UInt8] = Array(repeating: 0x80, count: 9) + [0x02]
        #expect(AccountBookmarks.readProtobufVarint(overflowVarint, offset: &offset) == nil)
    }

    // MARK: - Multi-Account Plist Isolation & Mount Resolution

    @Test("Isolates bookmarks per account alias and respects account_config protobuf")
    func multiAccountBookmarkIsolation() throws {
        let fm = FileManager.default
        let tempBase = fm.temporaryDirectory.appendingPathComponent("castor-ax-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempBase) }

        let dirUser1 = tempBase.appendingPathComponent("workspace-u1", isDirectory: true)
        let dirUser2 = tempBase.appendingPathComponent("workspace-u2", isDirectory: true)
        let nestedDirUser1 = dirUser1.appendingPathComponent("repo-a", isDirectory: true)
        try fm.createDirectory(at: nestedDirUser1, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirUser2, withIntermediateDirectories: true)

        let bm1 = try dirUser1.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let bm2 = try dirUser2.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

        let plistURL = tempBase.appendingPathComponent("gemini.plist")
        let plistDict: NSDictionary = [
            "user1_connected_folders_bookmarks": ["k1": bm1],
            "user2_connected_folders_bookmarks": ["k2": bm2],
        ]
        #expect(plistDict.write(to: plistURL, atomically: true))

        let cfgURL = tempBase.appendingPathComponent("account_config")
        try Data(encodeStringField(field: 4, value: "user1")).write(to: cfgURL)

        let canonU1 = AccountBookmarks.canonicalPath(dirUser1.path)
        let canonU2 = AccountBookmarks.canonicalPath(dirUser2.path)
        let canonNestedU1 = AccountBookmarks.canonicalPath(nestedDirUser1.path)

        // 1. Account config selects user1 -> only user1's folders visible
        let envCfg = [
            GeminiConstants.envPlistOverride: plistURL.path,
            GeminiConstants.envAccountConfigOverride: cfgURL.path,
        ]
        let mountNested = AccountBookmarks.resolveMount(targetDir: nestedDirUser1.path, environment: envCfg)
        #expect(mountNested.activeUserAlias == "user1")
        #expect(mountNested.folderMode == "parent")
        #expect(mountNested.mountDir == canonU1)
        #expect(mountNested.targetDir == canonNestedU1)
        #expect(mountNested.connectedFolders == [canonU1])

        // user2's folder must be unconnected when active account is user1
        let mountOther = AccountBookmarks.resolveMount(targetDir: dirUser2.path, environment: envCfg)
        #expect(mountOther.folderMode == "unconnected")
        #expect(mountOther.mountDir == nil)

        // 2. Explicit CASTOR_USER_ALIAS overrides account_config to user2
        let envUser2 = [
            GeminiConstants.envPlistOverride: plistURL.path,
            GeminiConstants.envAccountConfigOverride: cfgURL.path,
            GeminiConstants.envUserAliasOverride: "user2",
        ]
        let mountExactU2 = AccountBookmarks.resolveMount(targetDir: dirUser2.path, environment: envUser2)
        #expect(mountExactU2.activeUserAlias == "user2")
        #expect(mountExactU2.folderMode == "exact")
        #expect(mountExactU2.mountDir == canonU2)
        #expect(mountExactU2.connectedFolders == [canonU2])

        // 3. Unknown alias user3 returns empty connected folders (no cross-account fallback)
        let envUser3 = [
            GeminiConstants.envPlistOverride: plistURL.path,
            GeminiConstants.envUserAliasOverride: "user3",
        ]
        let foldersU3 = AccountBookmarks.readAuthorizedConnectedFolders(environment: envUser3)
        #expect(foldersU3.isEmpty)

        // 4. Isolated plist without account_config/user_alias does not read host account_config, scans all plist bookmark keys
        let envPlistOnly = [
            GeminiConstants.envPlistOverride: plistURL.path,
        ]
        #expect(AccountBookmarks.accountConfigPath(environment: envPlistOnly) == nil)
        let allFolders = AccountBookmarks.readAuthorizedConnectedFolders(environment: envPlistOnly)
        #expect(allFolders == [canonU1, canonU2].sorted())
    }

    @Test("Path root guardrails, test_connected_folders, and longest-prefix matching")
    func pathResolutionAndRootGuardrails() throws {
        #expect(!AccountBookmarks.isAllowedMountRoot("/"))
        #expect(!AccountBookmarks.isAllowedMountRoot("/Users"))
        #expect(!AccountBookmarks.isAllowedMountRoot("/Volumes"))
        #expect(!AccountBookmarks.isAllowedMountRoot("/tmp"))
        #expect(!AccountBookmarks.isAllowedMountRoot("/private/tmp"))
        #expect(!AccountBookmarks.isAllowedMountRoot("relative/path"))
        #expect(AccountBookmarks.isAllowedMountRoot("/Users/alice/code"))

        // Boundary check: /Users/alice/work2 is NOT under /Users/alice/work
        #expect(!AccountBookmarks.isPath("/Users/alice/work2", under: "/Users/alice/work"))
        #expect(AccountBookmarks.isPath("/Users/alice/work", under: "/Users/alice/work"))
        #expect(AccountBookmarks.isPath("/Users/alice/work/sub", under: "/Users/alice/work"))

        // Longest matching connected root wins
        let best = AccountBookmarks.findBestConnectedRoot(
            targetCanonical: "/Users/alice/work/project/src",
            roots: ["/Users/alice/work", "/Users/alice/work/project", "/tmp"]
        )
        #expect(best == "/Users/alice/work/project")

        // test_connected_folders in isolated plist
        let fm = FileManager.default
        let tempBase = fm.temporaryDirectory.appendingPathComponent("castor-ax-test-arr-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempBase) }
        try fm.createDirectory(at: tempBase, withIntermediateDirectories: true)

        let plistURL = tempBase.appendingPathComponent("test.plist")
        let plistDict: NSDictionary = [
            "test_connected_folders": ["/tmp", "/Users/alice/work", "/Users/alice/work/app"],
        ]
        #expect(plistDict.write(to: plistURL, atomically: true))

        let env = [GeminiConstants.envPlistOverride: plistURL.path]
        let res = AccountBookmarks.resolveMount(targetDir: "/Users/alice/work/app/Sources", environment: env)
        #expect(res.folderMode == "parent")
        #expect(res.mountDir == "/Users/alice/work/app")
        #expect(!res.connectedFolders.contains("/tmp"))
    }

    @Test("Pre-attached folder chip safety check accepts unique basenames and rejects collisions")
    func preattachedFolderChipCheck() {
        let uniqueFolders = [
            "/Users/alice/code",
            "/Users/alice/code/x",
            "/Users/alice/notes",
        ]
        #expect(AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/code/x",
            authorizedFolders: uniqueFolders
        ))
        #expect(AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/code/",
            authorizedFolders: uniqueFolders
        ))

        let collidingFolders = [
            "/Users/alice/a/work",
            "/Users/alice/b/work",
            "/Users/alice/code/x",
        ]
        #expect(!AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/a/work",
            authorizedFolders: collidingFolders
        ))
        #expect(!AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/b/work",
            authorizedFolders: collidingFolders
        ))
        #expect(AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/code/x",
            authorizedFolders: collidingFolders
        ))

        // Unlisted, empty, or disallowed roots must be rejected.
        #expect(!AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/other",
            authorizedFolders: uniqueFolders
        ))
        #expect(!AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/Users/alice/code/x",
            authorizedFolders: []
        ))
        #expect(!AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/",
            authorizedFolders: ["/"]
        ))
        #expect(!AccountBookmarks.canKeepPreattachedFolderChip(
            expectedMountCanonical: "/tmp",
            authorizedFolders: ["/tmp"]
        ))
    }

    @Test("parseAccountConfig decodes field 4 active alias and repeated field 6 stored aliases")
    func parseMultiAccountConfigAndResolveAllFolders() throws {
        func pbVarint(_ v: UInt64) -> [UInt8] {
            var n = v
            var out: [UInt8] = []
            while true {
                let b = UInt8(n & 0x7F)
                n >>= 7
                if n == 0 {
                    out.append(b)
                    return out
                }
                out.append(b | 0x80)
            }
        }
        func pbLen(_ field: UInt64, _ payload: [UInt8]) -> [UInt8] {
            pbVarint((field << 3) | 2) + pbVarint(UInt64(payload.count)) + payload
        }
        let u1Entry = pbLen(1, Array("user1".utf8)) + [0x10, 0x02]
        let u2Entry = pbLen(1, Array("user2".utf8)) + [0x10, 0x01]
        let u3Entry = pbLen(1, Array("user3".utf8)) + [0x10, 0x01]
        let raw = Data(
            pbLen(4, Array("user2".utf8)) +
            pbLen(6, u1Entry) +
            pbLen(6, u2Entry) +
            pbLen(6, u3Entry)
        )

        let parsed = AccountBookmarks.parseAccountConfig(from: raw)
        #expect(parsed.activeAlias == "user2")
        #expect(parsed.storedAliases == ["user1", "user2", "user3"])
        #expect(AccountBookmarks.parseActiveUserAlias(from: raw) == "user2")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-acct-bms-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let cfgURL = tempDir.appendingPathComponent("account_config")
        try raw.write(to: cfgURL)

        let f1 = tempDir.appendingPathComponent("repo_u1", isDirectory: true)
        let f2 = tempDir.appendingPathComponent("repo_u2", isDirectory: true)
        try FileManager.default.createDirectory(at: f1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: f2, withIntermediateDirectories: true)

        let b1 = try f1.bookmarkData()
        let b2 = try f2.bookmarkData()
        let plistURL = tempDir.appendingPathComponent("test.plist")
        let plistDict: NSDictionary = [
            "user1_connected_folders_bookmarks": ["A": b1],
            "user2_connected_folders_bookmarks": ["B": b2],
        ]
        #expect(plistDict.write(to: plistURL, atomically: true))

        let env = [
            GeminiConstants.envPlistOverride: plistURL.path,
            GeminiConstants.envAccountConfigOverride: cfgURL.path,
        ]
        #expect(AccountBookmarks.resolveStoredUserAliases(environment: env) == ["user1", "user2", "user3"])
        let all = AccountBookmarks.readAllAccountConnectedFolders(environment: env)
        #expect(all["user1"] == [CastorPaths.canonicalPath(f1.path)])
        #expect(all["user2"] == [CastorPaths.canonicalPath(f2.path)])
        #expect(all["user3"] == [])
    }
}
