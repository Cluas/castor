import Darwin
import Foundation

/// Persists user-approved folder rules (`0600`) for background auto-approval of Gemini folder-access prompts,
/// and provides pure confirmation-card option & path-resolution helpers.
public final class FolderApprovalsStore: @unchecked Sendable {
    public static let envApprovalsFileOverride = "CASTOR_APPROVALS_FILE"

    /// Credential and root-sensitive paths (plus their ancestors and descendants) are never auto-approved.
    public static let neverAutoAllowRelPaths: [String] = [
        ".ssh",
        ".gnupg",
        ".aws",
        ".azure",
        ".kube",
        ".docker",
        ".netrc",
        ".password-store",
        ".config/gh",
        ".config/gcloud",
        ".config/op",
        "Library/Keychains",
        "Library/Cookies",
        "Library/Application Support/Google/Chrome",
        "Library/Mobile Documents",
    ]

    private static let allowButtonLabels: Set<String> = ["allow", "允许"]
    private static let denyButtonLabels: Set<String> = ["cancel", "deny", "don't allow", "取消", "拒绝", "不允许"]

    private struct ApprovalsFilePayload: Codable {
        var folders: [FolderApprovalRule]
    }

    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL = FolderApprovalsStore.defaultFileURL()) {
        self.fileURL = fileURL
    }

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let custom = environment[envApprovalsFileOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return URL(fileURLWithPath: CastorPaths.canonicalPath(custom), isDirectory: false)
        }
        return CastorPaths.homeDir(environment: environment).appendingPathComponent("approvals.json", isDirectory: false)
    }

    // MARK: - Persistence (0600 atomic write inside 0700 parent dir)

    public func load() -> [FolderApprovalRule] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    @discardableResult
    public func add(
        path rawPath: String,
        source: String = "",
        now: Date = Date(),
        requireExistingDirectory: Bool = true
    ) -> (ok: Bool, canonicalPath: String?, message: String, folders: [FolderApprovalRule]) {
        lock.lock()
        defer { lock.unlock() }

        let canon = CastorPaths.canonicalPath(rawPath)
        if Self.isSensitiveOrForbidden(canon) {
            return (false, nil, "\(canon) is home, root, or a credential directory and cannot be auto-approved.", loadLocked())
        }
        if requireExistingDirectory {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: canon, isDirectory: &isDir), isDir.boolValue else {
                return (false, nil, "\(canon) does not exist or is not a directory.", loadLocked())
            }
        }

        var current = loadLocked()
        if current.contains(where: { CastorPaths.canonicalPath($0.path) == canon }) {
            return (true, canon, "Already in trusted folders.", current)
        }
        current.append(FolderApprovalRule(path: canon, addedAt: now, source: source))
        do {
            try saveLocked(current)
            return (true, canon, "Added \(canon) to trusted folders.", current)
        } catch {
            return (false, nil, "Failed to save trusted folders: \(error.localizedDescription)", loadLocked())
        }
    }

    @discardableResult
    public func revoke(path rawPath: String) -> (revoked: Bool, canonicalPath: String, folders: [FolderApprovalRule]) {
        lock.lock()
        defer { lock.unlock() }

        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let canon = CastorPaths.canonicalPath(trimmed)
        let current = loadLocked()
        let kept = current.filter { rule in
            let ruleCanon = CastorPaths.canonicalPath(rule.path)
            return ruleCanon != canon && rule.path != trimmed
        }
        if kept.count == current.count {
            return (false, canon, current)
        }
        try? saveLocked(kept)
        return (true, canon, kept)
    }

    private func loadLocked() -> [FolderApprovalRule] {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            return []
        }
        guard let payload = try? CDPCodec.decoder.decode(ApprovalsFilePayload.self, from: data) else {
            return []
        }
        return payload.folders
    }

    private func saveLocked(_ rules: [FolderApprovalRule]) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(ApprovalsFilePayload(folders: rules))
        data.append(0x0A)

        let tmpURL = dir.appendingPathComponent(".\(fileURL.lastPathComponent).\(ProcessInfo.processInfo.processIdentifier).tmp", isDirectory: false)
        try data.write(to: tmpURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
        _ = try fm.replaceItemAt(fileURL, withItemAt: tmpURL, backupItemName: nil, options: [])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    // MARK: - Pure Security & Confirmation Card Helpers

    public static func isSensitiveOrForbidden(
        _ rawPath: String,
        homeDir: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let canon = trimmed == "~" || trimmed.hasPrefix("~/")
            ? CastorPaths.canonicalPath(trimmed)
            : normalizeRawPath(trimmed)
        let canonHome = normalizeRawPath(CastorPaths.canonicalPath(homeDir))
        guard canon.hasPrefix("/") else { return true }
        if canon == "/" || canon == canonHome {
            return true
        }
        for rel in neverAutoAllowRelPaths {
            let sens = normalizeRawPath(canonHome + "/" + rel)
            if canon == sens ||
               canon.hasPrefix(sens + "/") ||
               sens.hasPrefix(canon + "/") {
                return true
            }
        }
        return false
    }

    public static func isApproved(
        _ rawPath: String,
        rules: [FolderApprovalRule],
        homeDir: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        let canon = normalizeRawPath(CastorPaths.canonicalPath(rawPath))
        guard !isSensitiveOrForbidden(canon, homeDir: homeDir) else {
            return false
        }
        for rule in rules {
            let rp = normalizeRawPath(CastorPaths.canonicalPath(rule.path))
            guard !rp.isEmpty, rp != "/", !isSensitiveOrForbidden(rp, homeDir: homeDir) else { continue }
            if canon == rp || canon.hasPrefix(rp + "/") {
                return true
            }
        }
        return false
    }

    public static func resolveFolderNames(_ names: [String], connectedFolders: [String]) -> [String: String] {
        let canonConnected = connectedFolders
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { normalizeRawPath(CastorPaths.canonicalPath($0)) }
        var out: [String: String] = [:]
        for name in names {
            let baseTarget = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !baseTarget.isEmpty else {
                out[name] = ""
                continue
            }
            let cands = canonConnected.filter { URL(fileURLWithPath: $0).lastPathComponent == baseTarget }
            out[name] = (cands.count == 1) ? cands[0] : ""
        }
        return out
    }

    public static func confirmationButtons(from buttons: [String]) -> (allow: String?, deny: String?) {
        let allow = buttons.first { allowButtonLabels.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
        let deny = buttons.first { denyButtonLabels.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
        return (allow, deny)
    }

    public static func confirmationOptions(for card: ConfirmationCard) -> [String] {
        let (allow, deny) = confirmationButtons(from: card.buttons)
        var opts: [String] = []
        if allow != nil {
            opts.append("allow")
            if card.kind == "folder_access" {
                opts.append("always")
            }
        }
        if deny != nil {
            opts.append("deny")
        }
        for button in card.buttons {
            if button != allow && button != deny {
                opts.append(button)
            }
        }
        return opts
    }

    public static func resolveChoiceButton(pending: PendingConfirmation, choice: String) -> String? {
        let trimmed = choice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let (allow, deny) = confirmationButtons(from: pending.buttons)
        switch trimmed {
        case "allow":
            return allow
        case "always":
            return pending.kind == "folder_access" ? allow : nil
        case "deny":
            return deny
        default:
            if pending.buttons.contains(trimmed) && trimmed != allow && trimmed != deny {
                return trimmed
            }
            return nil
        }
    }

    private static func normalizeRawPath(_ raw: String) -> String {
        var s = CastorPaths.canonicalPath(raw)
        while s.count > 1 && s.hasSuffix("/") {
            s.removeLast()
        }
        return s
    }
}
