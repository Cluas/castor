import Foundation
import CastorProtocol

public struct AgentSetupAction: Sendable, Equatable {
    public var kind: String
    public var path: String
    public var detail: String

    public init(kind: String, path: String, detail: String) {
        self.kind = kind
        self.path = path
        self.detail = detail
    }
}

public struct AgentSetupPlan: Sendable, Equatable {
    public var dryRun: Bool
    public var binaryPath: String
    public var actions: [AgentSetupAction]
    public var warnings: [String]

    public init(dryRun: Bool, binaryPath: String, actions: [AgentSetupAction], warnings: [String] = []) {
        self.dryRun = dryRun
        self.binaryPath = binaryPath
        self.actions = actions
        self.warnings = warnings
    }

    public func formattedSummary() -> String {
        let prefix = dryRun ? "[dry-run] " : ""
        var lines: [String] = ["\(prefix)Castor agent setup (binary: \(binaryPath)):"]
        for action in actions {
            lines.append("  - [\(action.kind)] \(action.path) — \(action.detail)")
        }
        for warning in warnings {
            lines.append("  ! Warning: \(warning)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum AgentSetup {
    public static func run(
        agent: AgentTarget,
        binaryPath: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        skillsSourceDir: URL? = nil,
        dryRun: Bool = false
    ) throws -> AgentSetupPlan {
        let resolvedBinary = CastorPaths.canonicalPath(binaryPath)
        let targets: [AgentTarget] = (agent == .all)
            ? [.antigravity, .codex, .claude, .cursor]
            : [agent]

        var actions: [AgentSetupAction] = []
        var warnings: [String] = []
        var installedHostSkillPaths = Set<String>()

        let hostSkillContent = loadSkillContent(
            skillName: "castor-host",
            sourceDir: skillsSourceDir,
            fallback: Self.defaultHostSkillMarkdown
        )

        for target in targets {
            switch target {
            case .antigravity:
                let mcpConfig = home
                    .appendingPathComponent(".gemini", isDirectory: true)
                    .appendingPathComponent("config", isDirectory: true)
                    .appendingPathComponent("mcp_config.json", isDirectory: false)
                try upsertJSONMCPServer(at: mcpConfig, binaryPath: resolvedBinary, dryRun: dryRun)
                actions.append(AgentSetupAction(
                    kind: "mcp-config",
                    path: mcpConfig.path,
                    detail: "Configure mcpServers.castor -> \(resolvedBinary) mcp"
                ))

                let agentsHostSkill = home
                    .appendingPathComponent(".agents", isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent("castor-host", isDirectory: true)
                    .appendingPathComponent("SKILL.md", isDirectory: false)
                if installedHostSkillPaths.insert(agentsHostSkill.path).inserted {
                    try installHostSkillSafely(to: agentsHostSkill, content: hostSkillContent, home: home, dryRun: dryRun)
                    actions.append(AgentSetupAction(
                        kind: "host-skill",
                        path: agentsHostSkill.path,
                        detail: "Install castor-host SKILL.md"
                    ))
                }

                let cliHostSkill = home
                    .appendingPathComponent(".gemini", isDirectory: true)
                    .appendingPathComponent("antigravity-cli", isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent("castor-host", isDirectory: true)
                    .appendingPathComponent("SKILL.md", isDirectory: false)
                if installedHostSkillPaths.insert(cliHostSkill.path).inserted {
                    try installHostSkillSafely(to: cliHostSkill, content: hostSkillContent, home: home, dryRun: dryRun)
                    actions.append(AgentSetupAction(
                        kind: "host-skill",
                        path: cliHostSkill.path,
                        detail: "Install castor-host SKILL.md"
                    ))
                }

            case .codex:
                let codexConfig = home
                    .appendingPathComponent(".codex", isDirectory: true)
                    .appendingPathComponent("config.toml", isDirectory: false)
                try upsertCodexTOML(at: codexConfig, binaryPath: resolvedBinary, dryRun: dryRun)
                actions.append(AgentSetupAction(
                    kind: "mcp-config",
                    path: codexConfig.path,
                    detail: "Configure [mcp_servers.castor] -> \(resolvedBinary) mcp"
                ))

                let hostSkill = home
                    .appendingPathComponent(".agents", isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent("castor-host", isDirectory: true)
                    .appendingPathComponent("SKILL.md", isDirectory: false)
                if installedHostSkillPaths.insert(hostSkill.path).inserted {
                    try installHostSkillSafely(to: hostSkill, content: hostSkillContent, home: home, dryRun: dryRun)
                    actions.append(AgentSetupAction(
                        kind: "host-skill",
                        path: hostSkill.path,
                        detail: "Install castor-host SKILL.md"
                    ))
                }

            case .claude:
                let claudeConfig = home.appendingPathComponent(".claude.json", isDirectory: false)
                try upsertJSONMCPServer(at: claudeConfig, binaryPath: resolvedBinary, dryRun: dryRun)
                actions.append(AgentSetupAction(
                    kind: "mcp-config",
                    path: claudeConfig.path,
                    detail: "Configure mcpServers.castor -> \(resolvedBinary) mcp"
                ))

                let hostSkill = home
                    .appendingPathComponent(".claude", isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent("castor-host", isDirectory: true)
                    .appendingPathComponent("SKILL.md", isDirectory: false)
                if installedHostSkillPaths.insert(hostSkill.path).inserted {
                    try installHostSkillSafely(to: hostSkill, content: hostSkillContent, home: home, dryRun: dryRun)
                    actions.append(AgentSetupAction(
                        kind: "host-skill",
                        path: hostSkill.path,
                        detail: "Install castor-host SKILL.md"
                    ))
                }

            case .cursor:
                let cursorConfig = home
                    .appendingPathComponent(".cursor", isDirectory: true)
                    .appendingPathComponent("mcp.json", isDirectory: false)
                try upsertJSONMCPServer(at: cursorConfig, binaryPath: resolvedBinary, dryRun: dryRun)
                actions.append(AgentSetupAction(
                    kind: "mcp-config",
                    path: cursorConfig.path,
                    detail: "Configure mcpServers.castor -> \(resolvedBinary) mcp"
                ))

                let hostSkill = home
                    .appendingPathComponent(".cursor", isDirectory: true)
                    .appendingPathComponent("skills", isDirectory: true)
                    .appendingPathComponent("castor-host", isDirectory: true)
                    .appendingPathComponent("SKILL.md", isDirectory: false)
                if installedHostSkillPaths.insert(hostSkill.path).inserted {
                    try installHostSkillSafely(to: hostSkill, content: hostSkillContent, home: home, dryRun: dryRun)
                    actions.append(AgentSetupAction(
                        kind: "host-skill",
                        path: hostSkill.path,
                        detail: "Install castor-host SKILL.md"
                    ))
                }

            case .all:
                break
            }
        }

        // Always install castor-worker skill into ~/.gemini/config/skills/castor-worker/SKILL.md
        let workerSkill = try ensureWorkerSkillInstalled(
            home: home,
            skillsSourceDir: skillsSourceDir,
            dryRun: dryRun
        )
        actions.append(AgentSetupAction(
            kind: "worker-skill",
            path: workerSkill.path,
            detail: "Install castor-worker CTP/1 SKILL.md for Gemini.app Task mode"
        ))

        // Safety check: warn if castor-host ever exists inside ~/.gemini/config/skills/
        let forbiddenHostPath = home
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("skills", isDirectory: true)
            .appendingPathComponent("castor-host", isDirectory: true)
        if FileManager.default.fileExists(atPath: forbiddenHostPath.path) {
            warnings.append("Detected castor-host inside \(forbiddenHostPath.path). Remove it so Gemini.app does not dispatch to itself.")
        }

        return AgentSetupPlan(
            dryRun: dryRun,
            binaryPath: resolvedBinary,
            actions: actions,
            warnings: warnings
        )
    }

    @discardableResult
    public static func ensureWorkerSkillInstalled(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        skillsSourceDir: URL? = nil,
        dryRun: Bool = false
    ) throws -> URL {
        let workerSkill = home
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("skills", isDirectory: true)
            .appendingPathComponent("castor-worker", isDirectory: true)
            .appendingPathComponent("SKILL.md", isDirectory: false)

        if !dryRun {
            let content = loadSkillContent(
                skillName: "castor-worker",
                sourceDir: skillsSourceDir,
                fallback: Self.defaultWorkerSkillMarkdown
            )
            try FileManager.default.createDirectory(
                at: workerSkill.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try content.write(to: workerSkill, atomically: true, encoding: .utf8)
        }
        return workerSkill
    }

    // MARK: - Helpers

    private static func installHostSkillSafely(to destination: URL, content: String, home: URL, dryRun: Bool) throws {
        let forbiddenPrefix = home
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
            .appendingPathComponent("skills", isDirectory: true)
            .standardizedFileURL.path
        let destPath = destination.standardizedFileURL.path
        guard !destPath.hasPrefix(forbiddenPrefix) else {
            throw CastorError(
                code: .internalError,
                message: "Refusing to install castor-host inside ~/.gemini/config/skills/: \(destPath)"
            )
        }
        guard !dryRun else { return }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: destination, atomically: true, encoding: .utf8)
    }

    private static func upsertJSONMCPServer(at url: URL, binaryPath: String, dryRun: Bool) throws {
        guard !dryRun else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var root: [String: JSONValue] = [:]
        if fm.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            let isWhitespaceOnly = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ?? data.isEmpty
            if !isWhitespaceOnly {
                let obj: [String: JSONValue]
                do {
                    let decoded = try CDPCodec.decoder.decode(JSONValue.self, from: data)
                    guard let parsed = decoded.objectValue else {
                        throw CastorError(
                            code: .internalError,
                            message: "Refusing to overwrite invalid JSON config at \(url.path)"
                        )
                    }
                    obj = parsed
                } catch let err as CastorError {
                    throw err
                } catch {
                    throw CastorError(
                        code: .internalError,
                        message: "Refusing to overwrite invalid JSON config at \(url.path)"
                    )
                }
                root = obj
            }
        }

        if let existingServers = root["mcpServers"], existingServers.objectValue == nil {
            throw CastorError(
                code: .internalError,
                message: "Refusing to overwrite non-object mcpServers in \(url.path)"
            )
        }
        var servers = root["mcpServers"]?.objectValue ?? [:]
        servers["castor"] = .object([
            "command": .string(binaryPath),
            "args": .array([.string("mcp")]),
        ])
        root["mcpServers"] = .object(servers)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(JSONValue.object(root))
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
    }

    private static func upsertCodexTOML(at url: URL, binaryPath: String, dryRun: Bool) throws {
        guard !dryRun else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var content = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let escapedBinary = binaryPath.replacingOccurrences(of: "\"", with: "\\\"")
        let block = """
        [mcp_servers.castor]
        command = "\(escapedBinary)"
        args = ["mcp"]
        """

        if content.contains("[mcp_servers.castor]") {
            return
        }
        if !content.isEmpty && !content.hasSuffix("\n") {
            content.append("\n")
        }
        if !content.isEmpty {
            content.append("\n")
        }
        content.append(block)
        content.append("\n")
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func loadSkillContent(skillName: String, sourceDir: URL?, fallback: String) -> String {
        var candidates: [URL] = []
        if let sourceDir {
            candidates.append(sourceDir.appendingPathComponent(skillName).appendingPathComponent("SKILL.md"))
        }
        if let bundleRes = Bundle.main.resourceURL {
            candidates.append(bundleRes.appendingPathComponent("skills").appendingPathComponent(skillName).appendingPathComponent("SKILL.md"))
        }
        if let execURL = Bundle.main.executableURL {
            let bundleSkills = execURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/skills", isDirectory: true)
                .appendingPathComponent(skillName)
                .appendingPathComponent("SKILL.md")
            candidates.append(bundleSkills)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("skills").appendingPathComponent(skillName).appendingPathComponent("SKILL.md"))

        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                return text
            }
        }
        return fallback
    }

    private static let defaultHostSkillMarkdown = """
    ---
    name: castor-host
    description: Dispatch background coding, research, or debugging tasks to Gemini.app Task mode via Castor MCP / CLI.
    ---
    # Castor Host Skill
    1. Dispatch long tasks with `dispatch(..., background: true)` (or `castor run ... --background --json`).
    2. Never start cron timers or poll loops; run `castor wait <task_id> --after-event 0 --json` in the background to wake immediately on progress, `needs_attention`, or completion.
    3. Re-arm with `--after-event <event_id>` until `is_terminal == true`, or use `steer` / `followup` if user input is requested.
    """

    private static let defaultWorkerSkillMarkdown = """
    ---
    name: castor-worker
    description: CTP/1 file-mailbox protocol instructions for Gemini.app Task mode workers.
    ---
    # Castor Worker Skill (CTP/1)
    When receiving `CTP/1 task=<path> nonce=<nonce>` (or `followup=` / `nudge=`):
    1. Read `task.json` and `brief.md` in that directory (plus `inbox.jsonl` if present).
    2. Append brief milestone lines to `events.jsonl` during execution (e.g. `{"type":"progress","step":"analyze","pct":25,"message":"Scanning codebase"}` or `{"type":"blocked","message":"Need confirmation"}` when awaiting steering).
    3. Write clear, human-readable Markdown to `result.md` (without `CTP/1`, `nonce`, or internal IDs in headings).
    4. Atomically write `done.json` (`done.json.tmp` -> `done.json`) with exact fields:
       `{"protocol":"ctp/1","task_id":"<task_id>","nonce":"<nonce>","status":"ok","summary":"1-2 sentence summary"}`
       Allowed `status` values: `ok`, `partial`, `blocked`, `needs_input`.
    """
}
