import CastorProtocol
import Foundation

public enum GeminiConstants {
    public static let bundleID = "com.google.GeminiMacOS"
    public static let appPath = "/Applications/Gemini.app"
    public static let defaultPlistRelPath = "Library/Preferences/com.google.GeminiMacOS.plist"
    public static let defaultAccountConfigRelPath = "Library/Application Support/com.google.GeminiMacOS/account_config"
    public static let connectedFoldersPlistKeySuffix = "_connected_folders_bookmarks"
    public static let legacyConnectedFoldersPlistKey = "connected_folders_bookmarks"

    public static let envPlistOverride = "CASTOR_GEMINI_PLIST"
    public static let envAccountConfigOverride = "CASTOR_ACCOUNT_CONFIG"
    public static let envUserAliasOverride = "CASTOR_USER_ALIAS"
    public static let envPrepareIdleWaitSec = "CASTOR_PREPARE_IDLE_WAIT_SEC"
}

public enum AccountBookmarks {
    public static func canonicalPath(_ raw: String) -> String {
        CastorPaths.canonicalPath(raw)
    }

    public static func plistPath(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let custom = environment[GeminiConstants.envPlistOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return canonicalPath(custom)
        }
        return FileManager.default.homeDirectoryForCurrentUser.path + "/" + GeminiConstants.defaultPlistRelPath
    }

    public static func accountConfigPath(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let custom = environment[GeminiConstants.envAccountConfigOverride] {
            let trimmed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : canonicalPath(trimmed)
        }
        if let customPlist = environment[GeminiConstants.envPlistOverride],
           !customPlist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Isolated plist mode: do not read host account_config unless explicitly configured.
            return nil
        }
        return FileManager.default.homeDirectoryForCurrentUser.path + "/" + GeminiConstants.defaultAccountConfigRelPath
    }

    public static func isAllowedMountRoot(_ path: String) -> Bool {
        if path == "/" || path == "/Users" || path == "/Volumes" || path == "/tmp" || path == "/private/tmp" {
            return false
        }
        return path.hasPrefix("/")
    }

    public static func isPath(_ targetCanonical: String, under rootCanonical: String) -> Bool {
        guard isAllowedMountRoot(rootCanonical) else { return false }
        if targetCanonical == rootCanonical { return true }
        let prefix = rootCanonical.hasSuffix("/") ? rootCanonical : (rootCanonical + "/")
        return targetCanonical.hasPrefix(prefix)
    }

    public static func readProtobufVarint(_ bytes: [UInt8], offset: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let byte = bytes[offset]
            offset += 1
            if shift == 63 && byte > 1 {
                return nil
            }
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift > 63 {
                return nil
            }
        }
        return nil
    }

    private static func decodeValidAlias(from slice: ArraySlice<UInt8>) -> String? {
        guard !slice.isEmpty,
              let raw = String(bytes: slice, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed == raw,
              trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value <= 0x7E }) else {
            return nil
        }
        return trimmed
    }

    private static func parseNestedStoredAlias(from slice: ArraySlice<UInt8>) -> String? {
        let bytes = Array(slice)
        var offset = 0
        var alias: String? = nil

        while offset < bytes.count {
            guard let tag = readProtobufVarint(bytes, offset: &offset) else { return nil }
            let fieldNumber = tag >> 3
            let wireType = tag & 0x7
            guard fieldNumber > 0 else { return nil }

            switch wireType {
            case 0:
                guard readProtobufVarint(bytes, offset: &offset) != nil else { return nil }
            case 1:
                guard bytes.count - offset >= 8 else { return nil }
                offset += 8
            case 2:
                guard let lenU64 = readProtobufVarint(bytes, offset: &offset),
                      lenU64 <= UInt64(bytes.count - offset) else { return nil }
                let len = Int(lenU64)
                let start = offset
                offset += len
                if fieldNumber == 1, let valid = decodeValidAlias(from: bytes[start..<offset]) {
                    alias = valid
                }
            case 5:
                guard bytes.count - offset >= 4 else { return nil }
                offset += 4
            default:
                return nil
            }
        }
        return alias
    }

    /// Parses Gemini.app `account_config` (`argo.auth.AccountManagerConfig` protobuf):
    /// - field 4 (`active_user_alias`, last-one-wins)
    /// - repeated field 6 (stored account entry with nested field 1 alias)
    /// Supports wire types 0 (varint), 1 (64-bit), 2 (length-delimited), and 5 (32-bit).
    public static func parseAccountConfig(from data: Data) -> (activeAlias: String?, storedAliases: [String]) {
        let bytes = [UInt8](data)
        var offset = 0
        var activeAlias: String? = nil
        var storedAliases: [String] = []

        while offset < bytes.count {
            guard let tag = readProtobufVarint(bytes, offset: &offset) else { return (nil, []) }
            let fieldNumber = tag >> 3
            let wireType = tag & 0x7
            guard fieldNumber > 0 else { return (nil, []) }

            switch wireType {
            case 0: // varint
                guard readProtobufVarint(bytes, offset: &offset) != nil else { return (nil, []) }
            case 1: // 64-bit
                guard bytes.count - offset >= 8 else { return (nil, []) }
                offset += 8
            case 2: // length-delimited
                guard let lenU64 = readProtobufVarint(bytes, offset: &offset),
                      lenU64 <= UInt64(bytes.count - offset) else { return (nil, []) }
                let len = Int(lenU64)
                let start = offset
                offset += len
                if fieldNumber == 4 {
                    if len == 0 {
                        activeAlias = nil
                    } else {
                        guard let valid = decodeValidAlias(from: bytes[start..<offset]) else { return (nil, []) }
                        activeAlias = valid
                    }
                } else if fieldNumber == 6, len > 0 {
                    if let nestedAlias = parseNestedStoredAlias(from: bytes[start..<offset]),
                       !storedAliases.contains(nestedAlias) {
                        storedAliases.append(nestedAlias)
                    }
                }
            case 5: // 32-bit
                guard bytes.count - offset >= 4 else { return (nil, []) }
                offset += 4
            default:
                return (nil, [])
            }
        }
        return (activeAlias, storedAliases)
    }

    public static func parseActiveUserAlias(from data: Data) -> String? {
        parseAccountConfig(from: data).activeAlias
    }

    public static func resolveStoredUserAliases(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        var aliases: [String] = []
        if let cfgPath = accountConfigPath(environment: environment),
           let data = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)) {
            let parsed = parseAccountConfig(from: data)
            for a in parsed.storedAliases where !aliases.contains(a) {
                aliases.append(a)
            }
            if let active = parsed.activeAlias, !active.isEmpty, !aliases.contains(active) {
                aliases.append(active)
            }
        }
        if let override = environment[GeminiConstants.envUserAliasOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty, !aliases.contains(override) {
            aliases.append(override)
        }
        if aliases.isEmpty {
            let path = plistPath(environment: environment)
            if let dict = NSDictionary(contentsOfFile: path) {
                let keys = (dict.allKeys as? [String] ?? []).sorted()
                let suffix = GeminiConstants.connectedFoldersPlistKeySuffix
                for key in keys where key.count > suffix.count && key.hasSuffix(suffix) {
                    if dict[key] is [String: Data] {
                        let alias = String(key.dropLast(suffix.count))
                        if !alias.isEmpty, !aliases.contains(alias) {
                            aliases.append(alias)
                        }
                    }
                }
            }
        }
        return aliases
    }

    public static func readAllAccountConnectedFolders(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: [String]] {
        let aliases = resolveStoredUserAliases(environment: environment)
        let path = plistPath(environment: environment)
        guard let dict = NSDictionary(contentsOfFile: path) else {
            return Dictionary(uniqueKeysWithValues: aliases.map { ($0, []) })
        }
        var result: [String: [String]] = [:]
        for alias in aliases {
            result[alias] = extractAuthorizedConnectedFolders(in: dict, activeUserAlias: alias, environment: environment)
        }
        return result
    }

    public static func resolveActiveUserAlias(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        if let raw = environment[GeminiConstants.envUserAliasOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return raw
        }
        if let cfgPath = accountConfigPath(environment: environment),
           let data = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
           let alias = parseActiveUserAlias(from: data) {
            return alias
        }
        return nil
    }

    public static func connectedFolderBookmarkDicts(
        in dict: NSDictionary,
        activeUserAlias: String?
    ) -> [[String: Data]] {
        if let alias = activeUserAlias, !alias.isEmpty {
            let key = alias + GeminiConstants.connectedFoldersPlistKeySuffix
            if let bms = dict[key] as? [String: Data] {
                return [bms]
            }
            return []
        }
        var out: [[String: Data]] = []
        let keys = (dict.allKeys as? [String] ?? []).sorted()
        for key in keys {
            let isBookmarkKey = (key.count > GeminiConstants.connectedFoldersPlistKeySuffix.count &&
                                 key.hasSuffix(GeminiConstants.connectedFoldersPlistKeySuffix)) ||
                                key == GeminiConstants.legacyConnectedFoldersPlistKey
            guard isBookmarkKey, let bms = dict[key] as? [String: Data] else { continue }
            out.append(bms)
        }
        return out
    }

    public static func readAuthorizedConnectedFolders(
        activeUserAlias: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        let path = plistPath(environment: environment)
        guard let dict = NSDictionary(contentsOfFile: path) else { return [] }
        return extractAuthorizedConnectedFolders(in: dict, activeUserAlias: activeUserAlias, environment: environment)
    }

    private static func extractAuthorizedConnectedFolders(
        in dict: NSDictionary,
        activeUserAlias: String?,
        environment: [String: String]
    ) -> [String] {
        var paths: Set<String> = []

        for bms in connectedFolderBookmarkDicts(in: dict, activeUserAlias: activeUserAlias) {
            for (_, data) in bms {
                // Check resourceValues first to avoid macOS 27.3 "sandbox_extension_consume failed: 22" stderr spam.
                if let vals = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data),
                   let rawPath = vals.path, !rawPath.isEmpty {
                    let p = canonicalPath(rawPath)
                    if isAllowedMountRoot(p) && FileManager.default.fileExists(atPath: p) {
                        paths.insert(p)
                        continue
                    }
                }
                var isStale = false
                if let url = try? URL(
                    resolvingBookmarkData: data,
                    options: [.withoutUI, .withoutMounting],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                ), !isStale {
                    let p = canonicalPath(url.path)
                    if isAllowedMountRoot(p) {
                        paths.insert(p)
                    }
                }
            }
        }

        if let customPlist = environment[GeminiConstants.envPlistOverride],
           !customPlist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let testArr = dict["test_connected_folders"] as? [String] {
            for raw in testArr {
                let p = canonicalPath(raw)
                if isAllowedMountRoot(p) {
                    paths.insert(p)
                }
            }
        }

        return paths.sorted()
    }

    public static func readAuthorizedConnectedFolders(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        let alias = resolveActiveUserAlias(environment: environment)
        return readAuthorizedConnectedFolders(activeUserAlias: alias, environment: environment)
    }

    public static func findBestConnectedRoot(targetCanonical: String, roots: [String]) -> String? {
        var best: String? = nil
        for raw in roots {
            let r = canonicalPath(raw)
            guard isPath(targetCanonical, under: r) else { continue }
            if best == nil || r.count > best!.count {
                best = r
            }
        }
        return best
    }

    /// Returns true only when `expectedMountCanonical` is an allowed mount root whose basename uniquely
    /// identifies it among `authorizedFolders`, proving a pre-attached folder chip matches this mount.
    public static func canKeepPreattachedFolderChip(
        expectedMountCanonical: String,
        authorizedFolders: [String]
    ) -> Bool {
        let expected = canonicalPath(expectedMountCanonical)
        guard isAllowedMountRoot(expected) else { return false }
        let base = URL(fileURLWithPath: expected).lastPathComponent
        guard !base.isEmpty, base != "/" else { return false }

        var canonicalAuthorized: [String] = []
        var seen: Set<String> = []
        for raw in authorizedFolders {
            let canon = canonicalPath(raw)
            if seen.insert(canon).inserted {
                canonicalAuthorized.append(canon)
            }
        }

        let sameBase = canonicalAuthorized.filter {
            URL(fileURLWithPath: $0).lastPathComponent == base
        }
        return sameBase.count == 1 && sameBase[0] == expected
    }

    public static func resolveMount(
        targetDir: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> MountResolveResult {
        let absDir = canonicalPath(targetDir)
        let activeUserAlias = resolveActiveUserAlias(environment: environment)
        let connected = readAuthorizedConnectedFolders(
            activeUserAlias: activeUserAlias,
            environment: environment
        )
        if let best = findBestConnectedRoot(targetCanonical: absDir, roots: connected) {
            let mode = (best == absDir) ? "exact" : "parent"
            return MountResolveResult(
                targetDir: absDir,
                folderMode: mode,
                mountDir: best,
                activeUserAlias: activeUserAlias,
                connectedFolders: connected
            )
        }
        return MountResolveResult(
            targetDir: absDir,
            folderMode: "unconnected",
            mountDir: nil,
            activeUserAlias: activeUserAlias,
            connectedFolders: connected
        )
    }
}
