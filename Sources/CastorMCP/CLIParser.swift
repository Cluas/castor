import Foundation
import CastorProtocol

public enum AgentTarget: String, Sendable, Equatable, CaseIterable {
    case antigravity
    case codex
    case claude
    case cursor
    case all
}

public enum ApprovalSubcommand: String, Sendable, Equatable {
    case list
    case add
    case revoke
}

public enum AccountSubcommand: Sendable, Equatable {
    case list(sync: Bool, json: Bool)
    case `switch`(account: String, waitForIdle: Bool, json: Bool)
    case cancelSwitch(json: Bool)
    case alias(alias: String, nickname: String, json: Bool)
    case routeList(json: Bool)
    case routeAdd(pattern: String, account: String, json: Bool)
    case routeRemove(id: String, json: Bool)
}

public enum CLICommand: Sendable, Equatable {
    case help
    case version
    case daemon(socketPath: String?, dbPath: String?)
    case mcp(socketPath: String?)
    case run(
        dir: String,
        brief: String,
        model: String?,
        convTitle: String?,
        timeoutSec: Double?,
        background: Bool,
        allowFolderMenu: Bool?,
        ephemeral: Bool,
        account: String?,
        json: Bool
    )
    case followup(
        convId: String,
        dir: String,
        text: String,
        model: String?,
        timeoutSec: Double?,
        background: Bool,
        json: Bool
    )
    case steer(taskId: String, text: String, json: Bool)
    case respond(taskId: String, choice: String, confirmationId: String?, json: Bool)
    case approvals(action: ApprovalSubcommand, path: String?, json: Bool)
    case cancel(taskId: String, json: Bool)
    case status(taskId: String?, includeFinished: Bool, limit: Int, json: Bool)
    case watch(taskId: String?, json: Bool)
    case wait(
        taskId: String,
        afterEventId: Int64,
        on: [String]?,
        timeoutSec: Double?,
        remoteURL: String?,
        token: String?,
        json: Bool
    )
    case poolStatus(json: Bool)
    case poolPrepare(dir: String, count: Int, json: Bool)
    case poolPrune(keepPerMount: Int, dryRun: Bool, convIds: [String]?, json: Bool)
    case mountResolve(dir: String, json: Bool)
    case account(AccountSubcommand)
    case installDaemon(binaryPath: String?, dryRun: Bool)
    case uninstallDaemon(dryRun: Bool)
    case setupAgent(agent: AgentTarget, binaryPath: String?, dryRun: Bool)
    case doctor(dryRun: Bool, json: Bool)
    case lanStatus(json: Bool)
    case lanEnable(port: UInt16?, allowedDirs: [String]?, defaultDir: String?, loopbackOnly: Bool, json: Bool)
    case lanDisable(json: Bool)
    case lanRotateToken(json: Bool)
    case onboard(step: Int?, noOpenSettings: Bool, snapshotPath: String?, hud: Bool = false, lang: String? = nil)
    case console(tab: String?, snapshotPath: String?, showNewTask: Bool = false, lang: String? = nil)
}

public enum CLIParseError: Error, Sendable, Equatable, CustomStringConvertible {
    case unknownCommand(String)
    case missingArgument(String)
    case invalidArgument(String)

    public var description: String {
        switch self {
        case .unknownCommand(let cmd): return "Unknown command: '\(cmd)'. Run `castor --help` for usage."
        case .missingArgument(let msg): return "Missing argument: \(msg)"
        case .invalidArgument(let msg): return "Invalid argument: \(msg)"
        }
    }
}

public enum CLIParser {
    public static let version = CastorVersion.current

    public static let helpText = """
    castor \(version) — Native Swift 6 Task-Mode Dispatcher & MCP Server for Gemini.app

    USAGE:
      castor <subcommand> [options]

    SUBCOMMANDS:
      daemon [--socket <path>] [--db <path>]
          Run the resident Castor daemon (CDP/1 Unix socket server + FSEvents + AX driver).

      mcp [--socket <path>]
          Run the stdio JSON-RPC 2.0 MCP server (2024-11-05 / 2025-11-25 / 2026-07-28).

      run --dir <path> (--brief <text> | --brief-file <file>) [--model <name>]
          [--conv-title <title>] [--timeout <sec> | --timeout-min <min>]
          [--account <name|alias|auto>] [--background] [--allow-folder-menu]
          [--ephemeral] [--json]
          Dispatch a new task to Gemini.app via CTP/1.

      followup --conv-id <id> --dir <path> --text <text> [--model <name>]
               [--timeout <sec> | --timeout-min <min>] [--background] [--json]
          Send a follow-up task to an existing Gemini.app conversation.

      steer <task_id> <text> [--json]
      steer --task-id <id> --text <text> [--json]
          Send mid-task steering instructions or an answer to an active task.

      respond (--task-id <id> --choice <choice> | <task_id> <choice>) [--confirmation-id <id>] [--json]
          Answer a pending Gemini confirmation card (allow, always, deny, or card button label).

      approvals [list | add <dir> | revoke <dir>] [--json]
          Manage persistent trusted folders for automatic folder-access approval.

      cancel <task_id> [--json]
      cancel --task-id <id> [--json]
          Cancel an active task.

      status [<task_id>] [--include-finished] [--limit <n>] [--json]
          Show status of a specific task or list tasks.

      watch [<task_id>] [--json]
          Stream live CDP/1 events from the daemon.

      wait <task_id> [--after-event <id>] [--on <progress,needs_attention,state,terminal,all>]
           [--timeout <sec> | --timeout-min <min>] [--remote <url> --token <tok>] [--json]
          Wait quietly until the next matching event occurs and exit immediately (no polling).

      pool status [--json]
      pool prepare --dir <path> [--count <n>] [--json]
      pool prune [--keep <n>] [--dry-run | --apply] [--conv-ids <id1,id2>] [--json]
          Manage the Gemini.app conversation slot pool.

      mount resolve <dir> [--json]
          Resolve how a directory maps to Gemini.app connected folders.

      account list [--json]
      account switch <name|alias> [--no-wait] [--json]
      account cancel-switch [--json]
      account alias <userX> <nickname> [--json]
      account route list [--json]
      account route add <pattern> <account> [--json]
      account route remove <id> [--json]
          Manage Gemini.app multi-account isolation, aliases, safe switching, and project routing rules.

      install-daemon [--binary <path>] [--dry-run]
          Install and bootstrap the ~/Library/LaunchAgents/dev.castor.daemon.plist LaunchAgent.

      uninstall-daemon [--dry-run]
          Unload and remove the LaunchAgent plist.

      setup-agent --agent <antigravity|codex|claude|cursor|all> [--binary <path>] [--dry-run]
          Configure MCP server entry and install castor-host / castor-worker skills.

      doctor [--dry-run] [--json]
          Check daemon health, TCC accessibility trust, Gemini.app, and socket permissions.

      lan status [--json]
      lan enable [--port <N>] [--allow-dir <path>]... [--default-dir <path>] [--loopback] [--json]
      lan disable [--json]
      lan rotate-token [--json]
          Manage optional Streamable HTTP MCP gateway for LAN clients.

      onboard [--step <1|2>] [--no-open-settings] [--snapshot <path>] [--hud] [--lang <auto|en|zh>]
          Launch the interactive Castor setup window (drag-to-Accessibility & agent setup).

      console [--tab <tasks|routing|pool|integrations|settings>] [--new-task] [--snapshot <path>] [--lang <auto|en|zh>]
          Launch the Castor Console control center (or render a UI snapshot).
    """

    public static func parse(_ args: [String]) throws -> CLICommand {
        let filteredArgs = args.filter { !$0.hasPrefix("-psn_") }
        guard let first = filteredArgs.first else {
            return .help
        }
        let rest = Array(filteredArgs.dropFirst())

        switch first {
        case "-h", "--help", "help":
            return .help
        case "-v", "--version", "version":
            return .version
        case "daemon":
            return try parseDaemon(rest)
        case "mcp":
            return try parseMCP(rest)
        case "run":
            return try parseRun(rest)
        case "followup":
            return try parseFollowup(rest)
        case "steer":
            return try parseSteer(rest)
        case "respond":
            return try parseRespond(rest)
        case "approvals":
            return try parseApprovals(rest)
        case "cancel":
            return try parseCancel(rest)
        case "status":
            return try parseStatus(rest)
        case "watch":
            return try parseWatch(rest)
        case "wait":
            return try parseWait(rest)
        case "pool":
            return try parsePool(rest)
        case "mount":
            return try parseMount(rest)
        case "account", "accounts":
            return try parseAccount(rest)
        case "install-daemon":
            return try parseInstallDaemon(rest)
        case "uninstall-daemon":
            return try parseUninstallDaemon(rest)
        case "setup-agent":
            return try parseSetupAgent(rest)
        case "doctor":
            return try parseDoctor(rest)
        case "lan":
            return try parseLAN(rest)
        case "onboard", "setup-gui":
            return try parseOnboard(rest)
        case "console", "ui":
            return try parseConsole(rest)
        default:
            throw CLIParseError.unknownCommand(first)
        }
    }

    // MARK: - Subcommand Parsers

    private static func parseDaemon(_ args: [String]) throws -> CLICommand {
        var socketPath: String?
        var dbPath: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--socket":
                socketPath = try nextValue(args, index: &i, flag: "--socket")
            case "--db":
                dbPath = try nextValue(args, index: &i, flag: "--db")
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for daemon")
            }
            i += 1
        }
        return .daemon(socketPath: socketPath, dbPath: dbPath)
    }

    private static func parseMCP(_ args: [String]) throws -> CLICommand {
        var socketPath: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--socket":
                socketPath = try nextValue(args, index: &i, flag: "--socket")
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for mcp")
            }
            i += 1
        }
        return .mcp(socketPath: socketPath)
    }

    private static func parseRun(_ args: [String]) throws -> CLICommand {
        var dir: String?
        var brief: String?
        var briefFile: String?
        var model: String?
        var convTitle: String?
        var timeoutSec: Double?
        var background = false
        var allowFolderMenu: Bool?
        var ephemeral = false
        var account: String?
        var json = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--dir", "-d":
                dir = try nextValue(args, index: &i, flag: args[i])
            case "--brief", "--prompt", "-p":
                brief = try nextValue(args, index: &i, flag: args[i])
            case "--brief-file":
                briefFile = try nextValue(args, index: &i, flag: "--brief-file")
            case "--model", "-m":
                model = try nextValue(args, index: &i, flag: args[i])
            case "--conv-title":
                convTitle = try nextValue(args, index: &i, flag: "--conv-title")
            case "--timeout":
                let raw = try nextValue(args, index: &i, flag: "--timeout")
                timeoutSec = try parsePositiveDouble(raw, flag: "--timeout")
            case "--timeout-min":
                let raw = try nextValue(args, index: &i, flag: "--timeout-min")
                timeoutSec = try parsePositiveDouble(raw, flag: "--timeout-min") * 60.0
            case "--background", "--bg":
                background = true
            case "--allow-folder-menu":
                allowFolderMenu = true
            case "--no-folder-menu":
                allowFolderMenu = false
            case "--ephemeral", "--auto-delete":
                ephemeral = true
            case "--account", "-a":
                account = try nextValue(args, index: &i, flag: args[i])
            case "--json":
                json = true
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for run")
            }
            i += 1
        }

        guard let dir, !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.missingArgument("--dir <path> is required for `castor run`")
        }

        let resolvedBrief: String
        if let briefFile {
            let content = try String(contentsOfFile: CastorPaths.canonicalPath(briefFile), encoding: .utf8)
            resolvedBrief = content
        } else if let brief {
            resolvedBrief = brief
        } else {
            throw CLIParseError.missingArgument("--brief <text> or --brief-file <file> is required for `castor run`")
        }

        guard !resolvedBrief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.invalidArgument("Brief text must not be empty")
        }

        return .run(
            dir: dir,
            brief: resolvedBrief,
            model: model,
            convTitle: convTitle,
            timeoutSec: timeoutSec,
            background: background,
            allowFolderMenu: allowFolderMenu,
            ephemeral: ephemeral,
            account: account,
            json: json
        )
    }

    private static func parseFollowup(_ args: [String]) throws -> CLICommand {
        var convId: String?
        var dir: String?
        var text: String?
        var model: String?
        var timeoutSec: Double?
        var background = false
        var json = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--conv-id":
                convId = try nextValue(args, index: &i, flag: "--conv-id")
            case "--dir", "-d":
                dir = try nextValue(args, index: &i, flag: args[i])
            case "--text", "--brief", "--prompt", "-p":
                text = try nextValue(args, index: &i, flag: args[i])
            case "--model", "-m":
                model = try nextValue(args, index: &i, flag: args[i])
            case "--timeout":
                let raw = try nextValue(args, index: &i, flag: "--timeout")
                timeoutSec = try parsePositiveDouble(raw, flag: "--timeout")
            case "--timeout-min":
                let raw = try nextValue(args, index: &i, flag: "--timeout-min")
                timeoutSec = try parsePositiveDouble(raw, flag: "--timeout-min") * 60.0
            case "--background", "--bg":
                background = true
            case "--json":
                json = true
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for followup")
            }
            i += 1
        }

        guard let convId, !convId.isEmpty else {
            throw CLIParseError.missingArgument("--conv-id <id> is required for `castor followup`")
        }
        guard let dir, !dir.isEmpty else {
            throw CLIParseError.missingArgument("--dir <path> is required for `castor followup`")
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.missingArgument("--text <text> is required for `castor followup`")
        }

        return .followup(
            convId: convId,
            dir: dir,
            text: text,
            model: model,
            timeoutSec: timeoutSec,
            background: background,
            json: json
        )
    }

    private static func parseSteer(_ args: [String]) throws -> CLICommand {
        var taskId: String?
        var text: String?
        var json = false
        var positionals: [String] = []

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--task-id":
                taskId = try nextValue(args, index: &i, flag: "--task-id")
            case "--text":
                text = try nextValue(args, index: &i, flag: "--text")
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for steer")
                }
                positionals.append(args[i])
            }
            i += 1
        }

        if taskId == nil, let first = positionals.first {
            taskId = first
            positionals.removeFirst()
        }
        if text == nil, !positionals.isEmpty {
            text = positionals.joined(separator: " ")
        }

        guard let taskId, !taskId.isEmpty else {
            throw CLIParseError.missingArgument("<task_id> or --task-id <id> is required for `castor steer`")
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.missingArgument("<text> or --text <text> is required for `castor steer`")
        }
        return .steer(taskId: taskId, text: text, json: json)
    }

    private static func parseRespond(_ args: [String]) throws -> CLICommand {
        var taskId: String?
        var choice: String?
        var confirmationId: String?
        var json = false
        var positionals: [String] = []

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--task-id":
                taskId = try nextValue(args, index: &i, flag: "--task-id")
            case "--choice":
                choice = try nextValue(args, index: &i, flag: "--choice")
            case "--confirmation-id":
                confirmationId = try nextValue(args, index: &i, flag: "--confirmation-id")
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for respond")
                }
                positionals.append(args[i])
            }
            i += 1
        }

        if taskId == nil, let first = positionals.first {
            taskId = first
            positionals.removeFirst()
        }
        if choice == nil, let first = positionals.first {
            choice = first
            positionals.removeFirst()
        }
        if !positionals.isEmpty {
            throw CLIParseError.invalidArgument("Unexpected positional argument '\(positionals[0])' for respond")
        }

        guard let taskId, !taskId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.missingArgument("<task_id> or --task-id <id> is required for `castor respond`")
        }
        guard let choice, !choice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.missingArgument("<choice> or --choice <choice> is required for `castor respond`")
        }
        return .respond(
            taskId: taskId.trimmingCharacters(in: .whitespacesAndNewlines),
            choice: choice.trimmingCharacters(in: .whitespacesAndNewlines),
            confirmationId: confirmationId?.trimmingCharacters(in: .whitespacesAndNewlines),
            json: json
        )
    }

    private static func parseApprovals(_ args: [String]) throws -> CLICommand {
        var json = false
        var positionals: [String] = []
        for arg in args {
            if arg == "--json" {
                json = true
            } else if arg.hasPrefix("-") {
                throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for approvals")
            } else {
                positionals.append(arg)
            }
        }
        let rawAction = positionals.first?.lowercased() ?? "list"
        guard let action = ApprovalSubcommand(rawValue: rawAction) else {
            throw CLIParseError.invalidArgument("Unknown approvals action '\(rawAction)'. Expected: list | add | revoke")
        }
        let pathArg = positionals.dropFirst().first
        if (action == .add || action == .revoke), (pathArg?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            throw CLIParseError.missingArgument("Path is required for `castor approvals \(action.rawValue) <dir>`")
        }
        if positionals.count > 2 {
            throw CLIParseError.invalidArgument("Too many arguments for `castor approvals`")
        }
        return .approvals(action: action, path: pathArg, json: json)
    }

    private static func parseCancel(_ args: [String]) throws -> CLICommand {
        var taskId: String?
        var json = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--task-id":
                taskId = try nextValue(args, index: &i, flag: "--task-id")
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for cancel")
                }
                if taskId == nil {
                    taskId = args[i]
                } else {
                    throw CLIParseError.invalidArgument("Unexpected extra argument '\(args[i])' for cancel")
                }
            }
            i += 1
        }

        guard let taskId, !taskId.isEmpty else {
            throw CLIParseError.missingArgument("<task_id> is required for `castor cancel`")
        }
        return .cancel(taskId: taskId, json: json)
    }

    private static func parseStatus(_ args: [String]) throws -> CLICommand {
        var taskId: String?
        var includeFinished = false
        var limit = 50
        var json = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--task-id":
                taskId = try nextValue(args, index: &i, flag: "--task-id")
            case "--include-finished", "--all":
                includeFinished = true
            case "--limit":
                let raw = try nextValue(args, index: &i, flag: "--limit")
                limit = try parsePositiveInt(raw, flag: "--limit")
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for status")
                }
                if taskId == nil {
                    taskId = args[i]
                } else {
                    throw CLIParseError.invalidArgument("Unexpected extra argument '\(args[i])' for status")
                }
            }
            i += 1
        }
        return .status(taskId: taskId, includeFinished: includeFinished, limit: limit, json: json)
    }

    private static func parseWatch(_ args: [String]) throws -> CLICommand {
        var taskId: String?
        var json = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--task-id":
                taskId = try nextValue(args, index: &i, flag: "--task-id")
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for watch")
                }
                if taskId == nil {
                    taskId = args[i]
                } else {
                    throw CLIParseError.invalidArgument("Unexpected extra argument '\(args[i])' for watch")
                }
            }
            i += 1
        }
        return .watch(taskId: taskId, json: json)
    }

    private static func parseWait(_ args: [String]) throws -> CLICommand {
        var taskId: String?
        var afterEventId: Int64 = 0
        var onList: [String]?
        var timeoutSec: Double?
        var remoteURL: String?
        var token: String?
        var json = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--task-id":
                taskId = try nextValue(args, index: &i, flag: "--task-id")
            case "--after-event":
                let raw = try nextValue(args, index: &i, flag: "--after-event")
                guard let val = Int64(raw), val >= 0 else {
                    throw CLIParseError.invalidArgument("--after-event must be a non-negative integer, got '\(raw)'")
                }
                afterEventId = val
            case "--on":
                let raw = try nextValue(args, index: &i, flag: "--on")
                do {
                    let parsed = try TaskWaitTrigger.parseCSV(raw)
                    onList = parsed.map(\.rawValue).sorted()
                } catch {
                    throw CLIParseError.invalidArgument(error.localizedDescription)
                }
            case "--timeout":
                let raw = try nextValue(args, index: &i, flag: "--timeout")
                timeoutSec = try parsePositiveDouble(raw, flag: "--timeout")
            case "--timeout-min":
                let raw = try nextValue(args, index: &i, flag: "--timeout-min")
                timeoutSec = try parsePositiveDouble(raw, flag: "--timeout-min") * 60.0
            case "--remote":
                remoteURL = try nextValue(args, index: &i, flag: "--remote")
            case "--token":
                token = try nextValue(args, index: &i, flag: "--token")
            case "--json":
                json = true
            default:
                if args[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for wait")
                }
                if taskId == nil {
                    taskId = args[i]
                } else {
                    throw CLIParseError.invalidArgument("Unexpected extra argument '\(args[i])' for wait")
                }
            }
            i += 1
        }

        guard let taskId, !taskId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIParseError.missingArgument("<task_id> is required for `castor wait`")
        }
        return .wait(
            taskId: taskId,
            afterEventId: afterEventId,
            on: onList,
            timeoutSec: timeoutSec,
            remoteURL: remoteURL,
            token: token,
            json: json
        )
    }

    private static func parsePool(_ args: [String]) throws -> CLICommand {
        guard let sub = args.first else {
            throw CLIParseError.missingArgument("pool subcommand required: status | prepare | prune")
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "status":
            var json = false
            for arg in rest {
                if arg == "--json" { json = true }
                else { throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for pool status") }
            }
            return .poolStatus(json: json)

        case "prepare":
            var dir: String?
            var count = 1
            var json = false
            var i = 0
            while i < rest.count {
                switch rest[i] {
                case "--dir", "-d":
                    dir = try nextValue(rest, index: &i, flag: rest[i])
                case "--count":
                    let raw = try nextValue(rest, index: &i, flag: "--count")
                    count = try parsePositiveInt(raw, flag: "--count")
                case "--json":
                    json = true
                default:
                    if rest[i].hasPrefix("-") {
                        throw CLIParseError.invalidArgument("Unexpected option '\(rest[i])' for pool prepare")
                    }
                    if dir == nil { dir = rest[i] }
                    else { throw CLIParseError.invalidArgument("Unexpected argument '\(rest[i])' for pool prepare") }
                }
                i += 1
            }
            guard let dir, !dir.isEmpty else {
                throw CLIParseError.missingArgument("--dir <path> is required for `castor pool prepare`")
            }
            return .poolPrepare(dir: dir, count: count, json: json)

        case "prune":
            var keep = 3
            var dryRun = true
            var convIds: [String]?
            var json = false
            var i = 0
            while i < rest.count {
                switch rest[i] {
                case "--keep":
                    let raw = try nextValue(rest, index: &i, flag: "--keep")
                    guard let v = Int(raw), v >= 0 else {
                        throw CLIParseError.invalidArgument("--keep must be a non-negative integer")
                    }
                    keep = v
                case "--dry-run":
                    dryRun = true
                case "--apply":
                    dryRun = false
                case "--conv-ids":
                    let raw = try nextValue(rest, index: &i, flag: "--conv-ids")
                    convIds = raw.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                case "--json":
                    json = true
                default:
                    throw CLIParseError.invalidArgument("Unexpected option '\(rest[i])' for pool prune")
                }
                i += 1
            }
            return .poolPrune(keepPerMount: keep, dryRun: dryRun, convIds: convIds, json: json)

        default:
            throw CLIParseError.unknownCommand("pool \(sub)")
        }
    }

    private static func parseMount(_ args: [String]) throws -> CLICommand {
        guard let sub = args.first, sub == "resolve" else {
            throw CLIParseError.missingArgument("mount subcommand required: resolve <dir>")
        }
        let rest = Array(args.dropFirst())
        var dir: String?
        var json = false
        var i = 0
        while i < rest.count {
            switch rest[i] {
            case "--dir", "-d":
                dir = try nextValue(rest, index: &i, flag: rest[i])
            case "--json":
                json = true
            default:
                if rest[i].hasPrefix("-") {
                    throw CLIParseError.invalidArgument("Unexpected option '\(rest[i])' for mount resolve")
                }
                if dir == nil { dir = rest[i] }
                else { throw CLIParseError.invalidArgument("Unexpected argument '\(rest[i])' for mount resolve") }
            }
            i += 1
        }
        guard let dir, !dir.isEmpty else {
            throw CLIParseError.missingArgument("<dir> is required for `castor mount resolve`")
        }
        return .mountResolve(dir: dir, json: json)
    }

    private static func parseAccount(_ args: [String]) throws -> CLICommand {
        let sub = args.first ?? "list"
        let rest = args.isEmpty ? [] : Array(args.dropFirst())

        switch sub {
        case "list":
            var sync = false
            var json = false
            for a in rest {
                if a == "--sync" { sync = true }
                else if a == "--json" { json = true }
                else { throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account list") }
            }
            return .account(.list(sync: sync, json: json))

        case "switch":
            var target: String?
            var waitForIdle = true
            var json = false
            for a in rest {
                switch a {
                case "--no-wait", "--now": waitForIdle = false
                case "--json": json = true
                default:
                    if a.hasPrefix("-") {
                        throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account switch")
                    }
                    if target == nil { target = a }
                    else { throw CLIParseError.invalidArgument("Unexpected argument '\(a)' for account switch") }
                }
            }
            guard let target, !target.isEmpty else {
                throw CLIParseError.missingArgument("<name|alias> is required for `castor account switch`")
            }
            return .account(.switch(account: target, waitForIdle: waitForIdle, json: json))

        case "cancel-switch":
            var json = false
            for a in rest {
                if a == "--json" { json = true }
                else { throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account cancel-switch") }
            }
            return .account(.cancelSwitch(json: json))

        case "alias":
            var positionals: [String] = []
            var json = false
            for a in rest {
                if a == "--json" { json = true }
                else if a.hasPrefix("-") { throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account alias") }
                else { positionals.append(a) }
            }
            guard positionals.count == 2 else {
                throw CLIParseError.missingArgument("Usage: castor account alias <userX> <nickname> [--json]")
            }
            return .account(.alias(alias: positionals[0], nickname: positionals[1], json: json))

        case "route":
            guard let rSub = rest.first else {
                throw CLIParseError.missingArgument("route subcommand required: list | add | remove")
            }
            let rRest = Array(rest.dropFirst())
            switch rSub {
            case "list":
                var json = false
                for a in rRest {
                    if a == "--json" { json = true }
                    else { throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account route list") }
                }
                return .account(.routeList(json: json))
            case "add":
                var pos: [String] = []
                var json = false
                for a in rRest {
                    if a == "--json" { json = true }
                    else if a.hasPrefix("-") { throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account route add") }
                    else { pos.append(a) }
                }
                guard pos.count == 2 else {
                    throw CLIParseError.missingArgument("Usage: castor account route add <pattern> <account> [--json]")
                }
                return .account(.routeAdd(pattern: pos[0], account: pos[1], json: json))
            case "remove", "rm":
                var id: String?
                var json = false
                for a in rRest {
                    if a == "--json" { json = true }
                    else if a.hasPrefix("-") { throw CLIParseError.invalidArgument("Unexpected option '\(a)' for account route remove") }
                    else if id == nil { id = a }
                    else { throw CLIParseError.invalidArgument("Unexpected argument '\(a)' for account route remove") }
                }
                guard let id, !id.isEmpty else {
                    throw CLIParseError.missingArgument("<id> is required for `castor account route remove`")
                }
                return .account(.routeRemove(id: id, json: json))
            default:
                throw CLIParseError.unknownCommand("account route \(rSub)")
            }

        default:
            throw CLIParseError.unknownCommand("account \(sub)")
        }
    }

    private static func parseInstallDaemon(_ args: [String]) throws -> CLICommand {
        var binaryPath: String?
        var dryRun = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--binary":
                binaryPath = try nextValue(args, index: &i, flag: "--binary")
            case "--dry-run":
                dryRun = true
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for install-daemon")
            }
            i += 1
        }
        return .installDaemon(binaryPath: binaryPath, dryRun: dryRun)
    }

    private static func parseUninstallDaemon(_ args: [String]) throws -> CLICommand {
        var dryRun = false
        for arg in args {
            if arg == "--dry-run" { dryRun = true }
            else { throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for uninstall-daemon") }
        }
        return .uninstallDaemon(dryRun: dryRun)
    }

    private static func parseSetupAgent(_ args: [String]) throws -> CLICommand {
        var agent: AgentTarget?
        var binaryPath: String?
        var dryRun = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--agent":
                let raw = try nextValue(args, index: &i, flag: "--agent")
                guard let parsed = AgentTarget(rawValue: raw.lowercased()) else {
                    throw CLIParseError.invalidArgument("Invalid --agent '\(raw)'. Expected one of: antigravity, codex, claude, cursor, all")
                }
                agent = parsed
            case "--binary":
                binaryPath = try nextValue(args, index: &i, flag: "--binary")
            case "--dry-run":
                dryRun = true
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for setup-agent")
            }
            i += 1
        }
        guard let agent else {
            throw CLIParseError.missingArgument("--agent <antigravity|codex|claude|cursor|all> is required")
        }
        return .setupAgent(agent: agent, binaryPath: binaryPath, dryRun: dryRun)
    }

    private static func parseDoctor(_ args: [String]) throws -> CLICommand {
        var dryRun = false
        var json = false
        for arg in args {
            switch arg {
            case "--dry-run": dryRun = true
            case "--json": json = true
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for doctor")
            }
        }
        return .doctor(dryRun: dryRun, json: json)
    }

    private static func parseLAN(_ args: [String]) throws -> CLICommand {
        let sub = args.first ?? "status"
        let rest = args.isEmpty ? [] : Array(args.dropFirst())

        switch sub {
        case "status":
            var json = false
            for arg in rest {
                if arg == "--json" { json = true }
                else { throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for lan status") }
            }
            return .lanStatus(json: json)

        case "disable":
            var json = false
            for arg in rest {
                if arg == "--json" { json = true }
                else { throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for lan disable") }
            }
            return .lanDisable(json: json)

        case "rotate-token":
            var json = false
            for arg in rest {
                if arg == "--json" { json = true }
                else { throw CLIParseError.invalidArgument("Unexpected option '\(arg)' for lan rotate-token") }
            }
            return .lanRotateToken(json: json)

        case "enable":
            var port: UInt16?
            var allowedDirs: [String] = []
            var defaultDir: String?
            var loopbackOnly = false
            var json = false
            var i = 0
            while i < rest.count {
                switch rest[i] {
                case "--port", "-p":
                    let raw = try nextValue(rest, index: &i, flag: rest[i])
                    guard let val = UInt16(raw), val >= 1024 else {
                        throw CLIParseError.invalidArgument("--port must be an integer between 1024 and 65535, got '\(raw)'")
                    }
                    port = val
                case "--allow-dir":
                    let raw = try nextValue(rest, index: &i, flag: "--allow-dir")
                    guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw CLIParseError.invalidArgument("--allow-dir must not be empty")
                    }
                    allowedDirs.append(raw)
                case "--default-dir":
                    let raw = try nextValue(rest, index: &i, flag: "--default-dir")
                    guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw CLIParseError.invalidArgument("--default-dir must not be empty")
                    }
                    defaultDir = raw
                case "--loopback":
                    loopbackOnly = true
                case "--json":
                    json = true
                default:
                    throw CLIParseError.invalidArgument("Unexpected option '\(rest[i])' for lan enable")
                }
                i += 1
            }
            return .lanEnable(
                port: port,
                allowedDirs: allowedDirs.isEmpty ? nil : allowedDirs,
                defaultDir: defaultDir,
                loopbackOnly: loopbackOnly,
                json: json
            )

        default:
            throw CLIParseError.unknownCommand("lan \(sub)")
        }
    }

    private static func parseOnboard(_ args: [String]) throws -> CLICommand {
        var step: Int?
        var noOpenSettings = false
        var snapshotPath: String?
        var hud = false
        var lang: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--step":
                let raw = try nextValue(args, index: &i, flag: "--step")
                let parsed = try parsePositiveInt(raw, flag: "--step")
                guard parsed >= 1 && parsed <= 2 else {
                    throw CLIParseError.invalidArgument("--step must be 1 or 2, got '\(raw)'")
                }
                step = parsed
            case "--no-open-settings":
                noOpenSettings = true
            case "--snapshot":
                snapshotPath = try nextValue(args, index: &i, flag: "--snapshot")
            case "--hud":
                hud = true
            case "--lang":
                let raw = try nextValue(args, index: &i, flag: "--lang")
                lang = try validateLanguageOption(raw, flag: "--lang")
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for onboard")
            }
            i += 1
        }
        return .onboard(step: step, noOpenSettings: noOpenSettings, snapshotPath: snapshotPath, hud: hud, lang: lang)
    }

    private static func parseConsole(_ args: [String]) throws -> CLICommand {
        var tab: String?
        var snapshotPath: String?
        var showNewTask = false
        var lang: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--tab":
                let raw = try nextValue(args, index: &i, flag: "--tab")
                guard ["tasks", "routing", "pool", "integrations", "settings"].contains(raw) else {
                    throw CLIParseError.invalidArgument("--tab must be tasks, routing, pool, integrations, or settings, got '\(raw)'")
                }
                tab = raw
            case "--snapshot":
                snapshotPath = try nextValue(args, index: &i, flag: "--snapshot")
            case "--new-task":
                showNewTask = true
            case "--lang":
                let raw = try nextValue(args, index: &i, flag: "--lang")
                lang = try validateLanguageOption(raw, flag: "--lang")
            default:
                throw CLIParseError.invalidArgument("Unexpected option '\(args[i])' for console")
            }
            i += 1
        }
        return .console(tab: tab, snapshotPath: snapshotPath, showNewTask: showNewTask, lang: lang)
    }

    private static func validateLanguageOption(_ raw: String, flag: String) throws -> String {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        let allowed: Set<String> = ["auto", "system", "en", "en-us", "en-gb", "zh", "zh-cn", "zh-hans", "zh-hans-cn"]
        guard allowed.contains(normalized) else {
            throw CLIParseError.invalidArgument("\(flag) must be auto, en, or zh, got '\(raw)'")
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Primitive Helpers

    private static func nextValue(_ args: [String], index: inout Int, flag: String) throws -> String {
        guard index + 1 < args.count else {
            throw CLIParseError.missingArgument("Expected value after '\(flag)'")
        }
        index += 1
        return args[index]
    }

    private static func parsePositiveDouble(_ raw: String, flag: String) throws -> Double {
        guard let v = Double(raw), v.isFinite, v > 0 else {
            throw CLIParseError.invalidArgument("\(flag) must be a positive number (> 0), got '\(raw)'")
        }
        return v
    }

    private static func parsePositiveInt(_ raw: String, flag: String) throws -> Int {
        guard let v = Int(raw), v > 0 else {
            throw CLIParseError.invalidArgument("\(flag) must be a positive integer (> 0), got '\(raw)'")
        }
        return v
    }
}
