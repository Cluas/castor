import CryptoKit
import Foundation

public struct AccountRouteRule: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var pattern: String
    public var accountAlias: String
    public var addedAt: Date

    public init(
        id: String = "rt_\(UUID().uuidString.prefix(8).lowercased())",
        pattern: String,
        accountAlias: String,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.pattern = pattern
        self.accountAlias = accountAlias
        self.addedAt = addedAt
    }
}

public struct AccountMenuMapping: Codable, Sendable, Equatable {
    public var alias: String
    public var labelFingerprint: String
    public var displayLabel: String?
    public var menuIndex: Int?
    public var updatedAt: Date

    public init(
        alias: String,
        labelFingerprint: String,
        displayLabel: String? = nil,
        menuIndex: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.alias = alias
        self.labelFingerprint = labelFingerprint
        self.displayLabel = displayLabel
        self.menuIndex = menuIndex
        self.updatedAt = updatedAt
    }
}

public struct AccountAvatarRecord: Codable, Sendable, Equatable {
    public var alias: String
    public var filePath: String
    public var sourceURL: String
    public var updatedAt: Date

    public init(
        alias: String,
        filePath: String,
        sourceURL: String,
        updatedAt: Date = Date()
    ) {
        self.alias = alias
        self.filePath = filePath
        self.sourceURL = sourceURL
        self.updatedAt = updatedAt
    }
}

public struct AccountsConfig: Codable, Sendable, Equatable {
    public var nicknames: [String: String]
    public var autoRouteSwitchEnabled: Bool
    public var adaptiveFailoverEnabled: Bool
    public var minSwitchCooldownSec: Double
    public var routes: [AccountRouteRule]
    public var menuMappings: [AccountMenuMapping]
    public var avatars: [String: AccountAvatarRecord]

    enum CodingKeys: String, CodingKey {
        case nicknames
        case autoRouteSwitchEnabled
        case adaptiveFailoverEnabled
        case minSwitchCooldownSec
        case routes
        case menuMappings
        case avatars
    }

    public init(
        nicknames: [String: String] = [:],
        autoRouteSwitchEnabled: Bool = true,
        adaptiveFailoverEnabled: Bool = true,
        minSwitchCooldownSec: Double = 15.0,
        routes: [AccountRouteRule] = [],
        menuMappings: [AccountMenuMapping] = [],
        avatars: [String: AccountAvatarRecord] = [:]
    ) {
        self.nicknames = nicknames
        self.autoRouteSwitchEnabled = autoRouteSwitchEnabled
        self.adaptiveFailoverEnabled = adaptiveFailoverEnabled
        self.minSwitchCooldownSec = minSwitchCooldownSec
        self.routes = routes
        self.menuMappings = menuMappings
        self.avatars = avatars
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nicknames = try c.decodeIfPresent([String: String].self, forKey: .nicknames) ?? [:]
        autoRouteSwitchEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoRouteSwitchEnabled) ?? true
        adaptiveFailoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .adaptiveFailoverEnabled) ?? true
        minSwitchCooldownSec = try c.decodeIfPresent(Double.self, forKey: .minSwitchCooldownSec) ?? 15.0
        routes = try c.decodeIfPresent([AccountRouteRule].self, forKey: .routes) ?? []
        menuMappings = try c.decodeIfPresent([AccountMenuMapping].self, forKey: .menuMappings) ?? []
        avatars = try c.decodeIfPresent([String: AccountAvatarRecord].self, forKey: .avatars) ?? [:]
    }
}

/// Persists multi-account nicknames, project-to-account routing rules, switching policies, and
/// privacy-preserving menu fingerprints (`0600` atomic write inside `0700` dir).
public final class AccountsConfigStore: @unchecked Sendable {
    public static let envAccountsFileOverride = "CASTOR_ACCOUNTS_FILE"

    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL = AccountsConfigStore.defaultFileURL()) {
        self.fileURL = fileURL
    }

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let custom = environment[envAccountsFileOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return URL(fileURLWithPath: CastorPaths.canonicalPath(custom), isDirectory: false)
        }
        return CastorPaths.homeDir(environment: environment).appendingPathComponent("accounts.json", isDirectory: false)
    }

    // MARK: - Pure Static Helpers

    /// Computes a non-reversible 16-char lowercase SHA-256 hex fingerprint for an account menu label.
    public static func fingerprint(forMenuLabel raw: String) -> String {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Normalizes a routing rule pattern (`~/work/*`, `/Users/x/work/`, etc.) to a canonical prefix.
    public static func canonicalRoutePrefix(_ rawPattern: String) -> String {
        var trimmed = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/**") {
            trimmed = String(trimmed.dropLast(3))
        }
        while trimmed.hasSuffix("/*") {
            trimmed = String(trimmed.dropLast(2))
        }
        while trimmed.count > 1 && trimmed.hasSuffix("/") {
            trimmed = String(trimmed.dropLast())
        }
        guard !trimmed.isEmpty else { return "" }
        return CastorPaths.canonicalPath(trimmed)
    }

    /// Longest-prefix route matcher with deterministic `id` tie-breaking.
    public static func matchRoute(forDir canonicalDir: String, routes: [AccountRouteRule]) -> AccountRouteRule? {
        let target = CastorPaths.canonicalPath(canonicalDir)
        var bestRule: AccountRouteRule? = nil
        var bestPrefixLen = -1

        for rule in routes {
            let prefix = canonicalRoutePrefix(rule.pattern)
            guard !prefix.isEmpty, prefix != "/" else { continue }
            let matched = (target == prefix) || target.hasPrefix(prefix + "/")
            guard matched else { continue }
            if prefix.count > bestPrefixLen || (prefix.count == bestPrefixLen && (bestRule == nil || rule.id < bestRule!.id)) {
                bestPrefixLen = prefix.count
                bestRule = rule
            }
        }
        return bestRule
    }

    public static func detectedLabels(from mappings: [AccountMenuMapping]) -> [String: String] {
        var out: [String: String] = [:]
        for mapping in mappings {
            if let label = mapping.displayLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
               !label.isEmpty {
                out[mapping.alias] = label
            }
        }
        return out
    }

    public static func displayName(
        forAlias alias: String,
        nicknames: [String: String],
        detectedLabels: [String: String] = [:]
    ) -> String {
        let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAlias.isEmpty else { return "default" }
        if let custom = nicknames[trimmedAlias]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if let match = nicknames.first(where: { $0.key.caseInsensitiveCompare(trimmedAlias) == .orderedSame }),
           !match.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return match.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let detected = detectedLabels[trimmedAlias]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !detected.isEmpty {
            return detected
        }
        if let match = detectedLabels.first(where: { $0.key.caseInsensitiveCompare(trimmedAlias) == .orderedSame }),
           !match.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return match.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmedAlias.lowercased().hasPrefix("user") {
            let suffix = String(trimmedAlias.dropFirst(4))
            if !suffix.isEmpty, Int(suffix) != nil {
                return "Account \(suffix)"
            }
        }
        return trimmedAlias
    }

    /// Resolves a user-provided query (alias, custom nickname, detected email, or `Account N` / `账号 N`) to a known alias.
    public static func resolveAlias(
        query: String,
        knownAliases: [String],
        nicknames: [String: String],
        detectedLabels: [String: String] = [:]
    ) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Exact alias (case-insensitive)
        if let exactAlias = knownAliases.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exactAlias
        }
        // 2. Custom nickname (case-insensitive)
        if let nickMatch = knownAliases.first(where: { alias in
            let nick = nicknames[alias]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !nick.isEmpty && nick.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return nickMatch
        }
        // 3. Exact detected label/email or unique local-part before '@'
        if let emailMatch = knownAliases.first(where: { alias in
            let label = detectedLabels[alias]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !label.isEmpty && label.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return emailMatch
        }
        let localPartMatches = knownAliases.filter { alias in
            guard let label = detectedLabels[alias]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let atIdx = label.firstIndex(of: "@") else { return false }
            let localPart = String(label[..<atIdx])
            return !localPart.isEmpty && localPart.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if localPartMatches.count == 1 {
            return localPartMatches[0]
        }
        // 4. Default "Account N" / "账号 N" fallback
        if let fallbackMatch = knownAliases.first(where: { alias in
            let def = displayName(forAlias: alias, nicknames: [:]).lowercased()
            if def == trimmed.lowercased() { return true }
            if alias.lowercased().hasPrefix("user") {
                let suffix = String(alias.dropFirst(4))
                if trimmed == "账号 \(suffix)" || trimmed == "账号\(suffix)" {
                    return true
                }
            }
            return false
        }) {
            return fallbackMatch
        }
        return nil
    }

    // MARK: - Persistence & CRUD

    public func load() -> AccountsConfig {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    public func save(_ config: AccountsConfig) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveLocked(config)
    }

    @discardableResult
    public func setNickname(alias rawAlias: String, nickname rawNickname: String) throws -> AccountsConfig {
        lock.lock()
        defer { lock.unlock() }
        let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !alias.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "account alias must not be empty")
        }
        var cfg = loadLocked()
        let trimmedNick = rawNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedNick.isEmpty {
            cfg.nicknames.removeValue(forKey: alias)
        } else {
            cfg.nicknames[alias] = trimmedNick
        }
        try saveLocked(cfg)
        return cfg
    }

    @discardableResult
    public func setPolicy(
        autoRoute: Bool? = nil,
        adaptiveFailover: Bool? = nil,
        minCooldownSec: Double? = nil
    ) throws -> AccountsConfig {
        lock.lock()
        defer { lock.unlock() }
        var cfg = loadLocked()
        if let autoRoute { cfg.autoRouteSwitchEnabled = autoRoute }
        if let adaptiveFailover { cfg.adaptiveFailoverEnabled = adaptiveFailover }
        if let minCooldownSec { cfg.minSwitchCooldownSec = max(0, minCooldownSec) }
        try saveLocked(cfg)
        return cfg
    }

    @discardableResult
    public func addRoute(
        pattern rawPattern: String,
        accountAlias rawAlias: String,
        now: Date = Date()
    ) throws -> (rule: AccountRouteRule, config: AccountsConfig) {
        lock.lock()
        defer { lock.unlock() }

        let trimmedPattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = Self.canonicalRoutePrefix(trimmedPattern)
        guard !prefix.isEmpty, prefix != "/", prefix != FileManager.default.homeDirectoryForCurrentUser.path else {
            throw CastorError(code: .invalidArgs, message: "Invalid route pattern: '\(rawPattern)'")
        }
        let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !alias.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "accountAlias must not be empty")
        }

        var cfg = loadLocked()
        if let existingIdx = cfg.routes.firstIndex(where: { Self.canonicalRoutePrefix($0.pattern) == prefix }) {
            cfg.routes[existingIdx].accountAlias = alias
            cfg.routes[existingIdx].pattern = trimmedPattern
            let updatedRule = cfg.routes[existingIdx]
            try saveLocked(cfg)
            return (updatedRule, cfg)
        }

        let rule = AccountRouteRule(pattern: trimmedPattern, accountAlias: alias, addedAt: now)
        cfg.routes.append(rule)
        try saveLocked(cfg)
        return (rule, cfg)
    }

    @discardableResult
    public func updateRoute(id: String, accountAlias rawAlias: String) throws -> (updated: Bool, config: AccountsConfig) {
        lock.lock()
        defer { lock.unlock() }
        let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !alias.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "accountAlias must not be empty")
        }
        var cfg = loadLocked()
        guard let idx = cfg.routes.firstIndex(where: { $0.id == id }) else {
            return (false, cfg)
        }
        cfg.routes[idx].accountAlias = alias
        try saveLocked(cfg)
        return (true, cfg)
    }

    @discardableResult
    public func removeRoute(id: String) throws -> (removed: Bool, config: AccountsConfig) {
        lock.lock()
        defer { lock.unlock() }
        var cfg = loadLocked()
        let before = cfg.routes.count
        cfg.routes.removeAll { $0.id == id }
        if cfg.routes.count == before {
            return (false, cfg)
        }
        try saveLocked(cfg)
        return (true, cfg)
    }

    @discardableResult
    public func upsertMenuMapping(
        alias rawAlias: String,
        labelFingerprint: String,
        menuIndex: Int?,
        displayLabel: String? = nil,
        now: Date = Date()
    ) throws -> AccountsConfig {
        lock.lock()
        defer { lock.unlock() }
        let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !alias.isEmpty, !labelFingerprint.isEmpty else { return loadLocked() }

        var cfg = loadLocked()
        let cleanedLabel = displayLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingLabel = cfg.menuMappings.first(where: { $0.alias == alias })?.displayLabel
        let resolvedLabel = (cleanedLabel?.isEmpty == false) ? cleanedLabel : existingLabel
        let entry = AccountMenuMapping(
            alias: alias,
            labelFingerprint: labelFingerprint,
            displayLabel: resolvedLabel,
            menuIndex: menuIndex,
            updatedAt: now
        )
        if let idx = cfg.menuMappings.firstIndex(where: { $0.alias == alias }) {
            cfg.menuMappings[idx] = entry
        } else {
            cfg.menuMappings.append(entry)
        }
        try saveLocked(cfg)
        return cfg
    }

    @discardableResult
    public func upsertAvatar(
        alias rawAlias: String,
        filePath: String,
        sourceURL: String,
        now: Date = Date()
    ) throws -> AccountsConfig {
        lock.lock()
        defer { lock.unlock() }
        let alias = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !alias.isEmpty, !filePath.isEmpty else { return loadLocked() }

        var cfg = loadLocked()
        cfg.avatars[alias] = AccountAvatarRecord(
            alias: alias,
            filePath: filePath,
            sourceURL: sourceURL,
            updatedAt: now
        )
        try saveLocked(cfg)
        return cfg
    }

    private func loadLocked() -> AccountsConfig {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            return AccountsConfig()
        }
        return (try? CDPCodec.decoder.decode(AccountsConfig.self, from: data)) ?? AccountsConfig()
    }

    private func saveLocked(_ config: AccountsConfig) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(config)
        data.append(0x0A)

        let tmpURL = dir.appendingPathComponent(".\(fileURL.lastPathComponent).\(ProcessInfo.processInfo.processIdentifier).tmp", isDirectory: false)
        try data.write(to: tmpURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
        _ = try fm.replaceItemAt(fileURL, withItemAt: tmpURL, backupItemName: nil, options: [])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
