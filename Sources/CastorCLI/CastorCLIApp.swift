import Foundation
import Darwin
import MachO
import CastorProtocol
import CastorStore
import CastorAX
import CastorDaemon
import CastorMCP
import CastorUI

@discardableResult
func printJSON<T: Encodable>(_ value: T) -> Bool {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(value),
          let text = String(data: data, encoding: .utf8) else {
        return false
    }
    print(text)
    return true
}

func printStderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func resolveCurrentBinaryPath() -> String {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    if size > 0 {
        var buffer = [CChar](repeating: 0, count: Int(size))
        if _NSGetExecutablePath(&buffer, &size) == 0 {
            let len = buffer.firstIndex(of: 0) ?? buffer.count
            let raw = String(decoding: buffer[..<len].map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !raw.isEmpty {
                return CastorPaths.canonicalPath(raw)
            }
        }
    }
    if let bundleExec = Bundle.main.executableURL?.path, !bundleExec.isEmpty {
        return CastorPaths.canonicalPath(bundleExec)
    }
    let raw = CommandLine.arguments.first ?? "castor"
    return CastorPaths.canonicalPath(raw)
}

func makeClient(socketPath: String? = nil) -> UnixSocketClient {
    let url = socketPath.map { URL(fileURLWithPath: CastorPaths.canonicalPath($0)) } ?? CastorPaths.socketPath()
    return UnixSocketClient(socketURL: url)
}

func waitForTask(client: UnixSocketClient, taskId: String, timeoutSec: Double) async throws -> TaskDetailResult {
    let initial: TaskDetailResult = try await client.callTyped(
        method: "task.get",
        params: TaskGetParams(taskId: taskId),
        timeoutSec: 15.0
    )
    if initial.task.phase.isTerminal {
        return initial
    }

    let deadline = Date().addingTimeInterval(max(1.0, timeoutSec))
    let box = CLILockedTaskBox()

    await withTaskGroup(of: Void.self) { group in
        let sub = Task {
            do {
                try await client.subscribe(taskId: taskId) { event in
                    if let phaseStr = event.payload["phase"]?.stringValue,
                       let phase = TaskPhase(rawValue: phaseStr),
                       phase.isTerminal {
                        box.cancel()
                    }
                }
            } catch {
                // Fall through to task.get
            }
        }
        box.set(sub)

        group.addTask { await sub.value }
        group.addTask {
            let remaining = max(0.05, deadline.timeIntervalSinceNow)
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            box.cancel()
        }

        _ = await group.next()
        group.cancelAll()
        box.cancel()
    }

    return try await client.callTyped(
        method: "task.get",
        params: TaskGetParams(taskId: taskId),
        timeoutSec: 15.0
    )
}

func printTaskDetail(_ detail: TaskDetailResult, json: Bool) {
    if json {
        printJSON(detail)
        return
    }
    let t = detail.task
    print("Task: \(t.taskId)")
    print("Phase: \(t.phase.rawValue)")
    print("Dir: \(t.projectDir)")
    if let convId = t.convId { print("Conversation: \(convId)") }
    if let summary = t.summary, !summary.isEmpty { print("Summary: \(summary)") }
    if let err = t.error {
        print("Error: \(err.code.rawValue) — \(err.message)")
        if let rem = err.remediation { print("Remediation: \(rem)") }
    }
    if let resultText = detail.resultText, !resultText.isEmpty {
        print("\n--- Result ---\n\(resultText)")
    }
}

func printLANStatus(_ status: LANStatusResult, json: Bool) {
    if json {
        printJSON(status)
        return
    }
    let stateLabel = status.running ? "running" : (status.config.enabled ? "error" : "disabled")
    print("LAN Access: \(stateLabel)")
    let effectivePort = status.listeningPort ?? status.config.port
    print("Bind Mode:  \(status.config.bindMode.rawValue) (port \(effectivePort))")
    if status.config.bindMode == .loopbackOnly {
        print("Endpoint:   http://127.0.0.1:\(effectivePort)/mcp")
    } else if let ip = status.lanAddresses.first {
        print("Endpoint:   http://\(ip):\(effectivePort)/mcp")
    }
    if !status.lanAddresses.isEmpty {
        print("Addresses:  \(status.lanAddresses.joined(separator: ", "))")
    }
    if let err = status.lastError, !err.isEmpty {
        print("Error:      \(err)")
    }
    if !status.config.token.isEmpty {
        let tok = status.config.token
        let masked = tok.count > 12 ? "\(tok.prefix(8))...\(tok.suffix(4))" : "(set)"
        print("Token:      \(masked)")
    }
    print("Allowed:    \(status.config.allowedFolders.isEmpty ? "(none)" : status.config.allowedFolders.joined(separator: ", "))")
    print("Default:    \(status.config.defaultWorkspaceDir ?? "(none)")")
    print("Sessions:   \(status.activeSessionCount)")
}

func runDoctor(dryRun: Bool, json: Bool) async -> Int32 {
    let home = CastorPaths.homeDir()
    let sock = CastorPaths.socketPath()
    let db = CastorPaths.dbPath()
    let plist = CastorPaths.launchAgentPath()
    let workerSkill = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini/config/skills/castor-worker/SKILL.md", isDirectory: false)
    let fm = FileManager.default

    var checks: [String: JSONValue] = [
        "castor_home": .string(home.path),
        "socket_path": .string(sock.path),
        "socket_exists": .bool(fm.fileExists(atPath: sock.path)),
        "db_path": .string(db.path),
        "db_exists": .bool(fm.fileExists(atPath: db.path)),
        "launch_agent_plist": .string(plist.path),
        "launch_agent_installed": .bool(fm.fileExists(atPath: plist.path)),
        "worker_skill_path": .string(workerSkill.path),
        "worker_skill_installed": .bool(fm.fileExists(atPath: workerSkill.path)),
        "gemini_app_installed": .bool(fm.fileExists(atPath: "/Applications/Gemini.app")),
        "dry_run": .bool(dryRun),
    ]

    if let sockAttrs = try? fm.attributesOfItem(atPath: sock.path),
       let perm = sockAttrs[.posixPermissions] as? Int {
        checks["socket_permissions"] = .string(String(format: "0%o", perm))
    }
    if let dbAttrs = try? fm.attributesOfItem(atPath: db.path),
       let perm = dbAttrs[.posixPermissions] as? Int {
        checks["db_permissions"] = .string(String(format: "0%o", perm))
    }

    var daemonHealthy = false
    if !dryRun {
        let client = makeClient()
        do {
            let health: DaemonHealthResult = try await client.callTyped(method: "daemon.health", timeoutSec: 5.0)
            daemonHealthy = true
            checks["daemon_running"] = .bool(true)
            checks["daemon_health"] = (try? JSONValue.encodeToValue(health)) ?? .null
        } catch let err as CastorError {
            checks["daemon_running"] = .bool(false)
            checks["daemon_error"] = .string("\(err.code.rawValue): \(err.message)")
            if let rem = err.remediation {
                checks["remediation"] = .string(rem)
            }
        } catch {
            checks["daemon_running"] = .bool(false)
            checks["daemon_error"] = .string(error.localizedDescription)
        }
    }

    if json {
        printJSON(JSONValue.object(checks))
        return 0
    }

    print("Castor Doctor")
    print("  CASTOR_HOME:        \(home.path)")
    print("  Socket:             \(sock.path) (\(fm.fileExists(atPath: sock.path) ? "present" : "missing"))")
    print("  Database:           \(db.path) (\(fm.fileExists(atPath: db.path) ? "present" : "missing"))")
    print("  LaunchAgent plist:  \(plist.path) (\(fm.fileExists(atPath: plist.path) ? "installed" : "not installed"))")
    print("  Worker SKILL.md:    \(workerSkill.path) (\(fm.fileExists(atPath: workerSkill.path) ? "installed" : "MISSING — run `castor install-daemon`"))")
    print("  Gemini.app:         \(fm.fileExists(atPath: "/Applications/Gemini.app") ? "installed" : "NOT FOUND at /Applications/Gemini.app")")
    if dryRun {
        print("  Daemon health:      [dry-run skipped]")
    } else if daemonHealthy, let health = checks["daemon_health"] {
        print("  Daemon:             running (pid=\(health["pid"]?.intValue ?? 0), tcc=\(health["tccTrusted"]?.boolValue ?? false), geminiRunning=\(health["geminiRunning"]?.boolValue ?? false))")
    } else {
        print("  Daemon:             not running")
        if let rem = checks["remediation"]?.stringValue {
            print("  Remediation:        \(rem)")
        }
    }
    return 0
}

final class CLILockedTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func set(_ t: Task<Void, Never>) {
        lock.lock()
        task = t
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        let t = task
        lock.unlock()
        t?.cancel()
    }
}

func runCLI(args: [String]) async -> Int32 {
    let command: CLICommand
    do {
        command = try CLIParser.parse(args)
    } catch {
        printStderr("Error: \(error)")
        return 2
    }

    do {
        switch command {
        case .help:
            print(CLIParser.helpText)
            return 0

        case .version:
            print("castor \(CLIParser.version)")
            return 0

        case .daemon(let socketPath, let dbPath):
            try CastorPaths.ensureHomeDirectories()
            _ = try? AgentSetup.ensureWorkerSkillInstalled()
            let resolvedDB = dbPath.map { URL(fileURLWithPath: CastorPaths.canonicalPath($0)) } ?? CastorPaths.dbPath()
            let resolvedSocket = socketPath.map { URL(fileURLWithPath: CastorPaths.canonicalPath($0)) } ?? CastorPaths.socketPath()
            let store = try SQLiteStore(dbPath: resolvedDB)
            let ax = GeminiAXDriver()
            let env = ProcessInfo.processInfo.environment
            var supervisorConfig = TaskSupervisorConfig()
            if let raw = env["CASTOR_RESERVE_SEC"], let val = Double(raw), val >= 0 {
                supervisorConfig.reserveDurationSec = val
            }
            if let raw = env["CASTOR_AUTO_GC"]?.lowercased() {
                supervisorConfig.autoGcEnabled = !(["0", "false", "no", "off"].contains(raw))
            }
            if let raw = env["CASTOR_AUTO_GC_KEEP"], let val = Int(raw), val >= 0 {
                supervisorConfig.autoGcKeepPerMount = val
            }
            if let raw = env["CASTOR_MAX_SLOT_TURNS"], let val = Int(raw), val >= 0 {
                supervisorConfig.maxSlotTurns = val
            }
            if let raw = env["CASTOR_AUTO_GC_INTERVAL_SEC"], let val = Double(raw), val > 0 {
                supervisorConfig.autoGcIntervalSec = val
            }
            if let raw = env["CASTOR_CONFIRM_WAIT_SEC"], let val = Double(raw), val > 0 {
                supervisorConfig.confirmWaitSec = val
            }
            if let raw = env[FolderApprovalsStore.envApprovalsFileOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                supervisorConfig.approvalsFileURL = URL(fileURLWithPath: CastorPaths.canonicalPath(raw), isDirectory: false)
            }
            if let raw = env[AccountsConfigStore.envAccountsFileOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                supervisorConfig.accountsFileURL = URL(fileURLWithPath: CastorPaths.canonicalPath(raw), isDirectory: false)
            }
            let service = DaemonService(
                store: store,
                ax: ax,
                socketURL: resolvedSocket,
                supervisorConfig: supervisorConfig
            )

            Darwin.signal(SIGINT, SIG_IGN)
            Darwin.signal(SIGTERM, SIG_IGN)
            let sigQueue = DispatchQueue(label: "dev.castor.cli.signals")
            let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
            let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
            sigInt.setEventHandler {
                Task { await service.stop() }
            }
            sigTerm.setEventHandler {
                Task { await service.stop() }
            }
            sigInt.resume()
            sigTerm.resume()
            defer {
                sigInt.cancel()
                sigTerm.cancel()
            }

            try await service.start()
            await service.waitUntilStopped()
            return 0

        case .mcp(let socketPath):
            let client = makeClient(socketPath: socketPath)
            let server = MCPServer(client: client, serverVersion: CLIParser.version)
            await server.run()
            return 0

        case .run(let dir, let brief, let model, let convTitle, let timeoutSec, let background, let allowFolderMenu, let ephemeral, let account, let json):
            let client = makeClient()
            let params = TaskSubmitParams(
                dir: CastorPaths.canonicalPath(dir),
                briefText: brief,
                model: model,
                timeoutSec: timeoutSec,
                convTitle: convTitle,
                allowFolderMenu: allowFolderMenu,
                ephemeral: ephemeral ? true : nil,
                account: account
            )
            let res: TaskSubmitResult = try await client.callTyped(method: "task.submit", params: params, timeoutSec: 60.0)
            if background {
                if json { printJSON(res) }
                else { print("Submitted task \(res.task.taskId) [\(res.task.phase.rawValue)]") }
                return 0
            }
            let detail = try await waitForTask(client: client, taskId: res.task.taskId, timeoutSec: timeoutSec ?? res.task.timeoutSec)
            printTaskDetail(detail, json: json)
            return detail.task.phase == .done || detail.task.phase == .partial ? 0 : 1

        case .followup(let convId, let dir, let text, let model, let timeoutSec, let background, let json):
            let client = makeClient()
            let params = TaskFollowupParams(
                convId: convId,
                dir: CastorPaths.canonicalPath(dir),
                text: text,
                model: model,
                timeoutSec: timeoutSec
            )
            let res: TaskSubmitResult = try await client.callTyped(method: "task.followup", params: params, timeoutSec: 60.0)
            if background {
                if json { printJSON(res) }
                else { print("Submitted follow-up task \(res.task.taskId) [\(res.task.phase.rawValue)]") }
                return 0
            }
            let detail = try await waitForTask(client: client, taskId: res.task.taskId, timeoutSec: timeoutSec ?? res.task.timeoutSec)
            printTaskDetail(detail, json: json)
            return detail.task.phase == .done || detail.task.phase == .partial ? 0 : 1

        case .steer(let taskId, let text, let json):
            let client = makeClient()
            let res: TaskSubmitResult = try await client.callTyped(
                method: "task.steer",
                params: TaskSteerParams(taskId: taskId, text: text),
                timeoutSec: 30.0
            )
            if json { printJSON(res) }
            else { print("Steered task \(res.task.taskId) [\(res.task.phase.rawValue)]") }
            return 0

        case .respond(let taskId, let choice, let confirmationId, let json):
            let client = makeClient()
            let res: TaskRespondResult = try await client.callTyped(
                method: "task.respond",
                params: TaskRespondParams(
                    taskId: taskId,
                    choice: choice,
                    confirmationId: confirmationId,
                    source: "cli"
                ),
                timeoutSec: 30.0
            )
            if json { printJSON(res) }
            else { print(res.message) }
            return res.answered ? 0 : 1

        case .approvals(let action, let path, let json):
            let client = makeClient()
            switch action {
            case .list:
                let res: ApprovalsListResult = try await client.callTyped(method: "approvals.list", timeoutSec: 15.0)
                if json { printJSON(res) }
                else if res.folders.isEmpty {
                    print("No trusted auto-approval folder rules (\(res.filePath)).")
                } else {
                    print("Trusted auto-approval folders (\(res.filePath)):")
                    for r in res.folders {
                        print("  - \(r.path)  [source: \(r.source.isEmpty ? "-" : r.source)]")
                    }
                }
                return 0

            case .add:
                let res: ApprovalAddResult = try await client.callTyped(
                    method: "approvals.add",
                    params: ApprovalAddParams(path: CastorPaths.canonicalPath(path ?? ""), source: "cli"),
                    timeoutSec: 15.0
                )
                if json { printJSON(res) }
                else { print(res.message) }
                return res.ok ? 0 : 1

            case .revoke:
                let res: ApprovalRevokeResult = try await client.callTyped(
                    method: "approvals.revoke",
                    params: ApprovalRevokeParams(path: CastorPaths.canonicalPath(path ?? "")),
                    timeoutSec: 15.0
                )
                if json { printJSON(res) }
                else { print(res.revoked ? "Revoked: \(res.path)" : "Not found in trusted folders: \(res.path)") }
                return res.revoked ? 0 : 1
            }

        case .cancel(let taskId, let json):
            let client = makeClient()
            let res: TaskSubmitResult = try await client.callTyped(
                method: "task.cancel",
                params: TaskCancelParams(taskId: taskId),
                timeoutSec: 30.0
            )
            if json { printJSON(res) }
            else { print("Cancelled task \(res.task.taskId) [\(res.task.phase.rawValue)]") }
            return 0

        case .status(let taskId, let includeFinished, let limit, let json):
            let client = makeClient()
            if let taskId {
                let detail: TaskDetailResult = try await client.callTyped(
                    method: "task.get",
                    params: TaskGetParams(taskId: taskId),
                    timeoutSec: 15.0
                )
                printTaskDetail(detail, json: json)
            } else {
                let list: TaskListResult = try await client.callTyped(
                    method: "task.list",
                    params: TaskListParams(includeFinished: includeFinished, limit: limit),
                    timeoutSec: 15.0
                )
                if json {
                    printJSON(list)
                } else if list.tasks.isEmpty {
                    print("No tasks.")
                } else {
                    for t in list.tasks {
                        print("\(t.taskId)\t[\(t.phase.rawValue)]\t\(t.projectDir)\(t.convId.map { "\tconv=\($0)" } ?? "")")
                    }
                }
            }
            return 0

        case .watch(let taskId, let json):
            let client = makeClient()
            try await client.subscribe(taskId: taskId) { event in
                if json {
                    if let data = try? CDPCodec.encoder.encode(event),
                       let line = String(data: data, encoding: .utf8) {
                        print(line)
                    }
                } else {
                    let tid = event.taskId ?? "-"
                    let msg = event.payload["message"]?.stringValue ?? event.payload["phase"]?.stringValue ?? ""
                    print("[\(event.event)] task=\(tid) \(msg)")
                }
                fflush(stdout)
            }
            return 0

        case .wait(let taskId, let afterEventId, let onList, let timeoutSec, let remoteURLRaw, let tokenRaw, let json):
            let triggers: Set<TaskWaitTrigger> = {
                guard let onList, !onList.isEmpty else { return TaskWaitTrigger.defaultSet }
                return Set(onList.compactMap(TaskWaitTrigger.init(rawValue:)))
            }()
            let effectiveTimeout = timeoutSec ?? 300.0
            let env = ProcessInfo.processInfo.environment
            let effectiveRemote = remoteURLRaw ?? env["CASTOR_REMOTE_URL"]
            let effectiveToken = tokenRaw ?? env["CASTOR_LAN_TOKEN"] ?? ""

            let waitResult: TaskWaitResult
            if let remoteStr = effectiveRemote?.trimmingCharacters(in: .whitespacesAndNewlines), !remoteStr.isEmpty {
                guard let baseURL = URL(string: remoteStr) else {
                    throw CastorError(code: .invalidArgs, message: "Invalid --remote URL: '\(remoteStr)'")
                }
                waitResult = try await TaskWaiter.waitRemote(
                    baseURL: baseURL,
                    token: effectiveToken,
                    taskId: taskId,
                    afterEventId: afterEventId,
                    triggers: triggers,
                    timeoutSec: effectiveTimeout
                )
            } else {
                let client = makeClient()
                waitResult = try await TaskWaiter.waitLocal(
                    client: client,
                    taskId: taskId,
                    afterEventId: afterEventId,
                    triggers: triggers,
                    timeoutSec: effectiveTimeout
                )
            }

            if json {
                printJSON(waitResult)
            } else {
                print("Wake:    \(waitResult.wakeReason) [phase=\(waitResult.phase.rawValue)] (event_id=\(waitResult.eventId), \(waitResult.elapsedSec)s)")
                if let ev = waitResult.event {
                    print("Event:   [\(ev.eventType)] \(ev.message)")
                } else if let summary = waitResult.summary, !summary.isEmpty {
                    print("Summary: \(summary)")
                }
                if let resultText = waitResult.resultText, !resultText.isEmpty {
                    print("\n--- Result ---\n\(resultText)")
                } else if let next = waitResult.nextCommand {
                    print("Next:    \(next)")
                }
            }
            return 0

        case .poolStatus(let json):
            let client = makeClient()
            let res: PoolStatusResult = try await client.callTyped(method: "pool.status", timeoutSec: 15.0)
            if json {
                printJSON(res)
            } else {
                print("Pool (\(res.accountAlias)): \(res.slots.count) slot(s)")
                for s in res.slots {
                    print("  \(s.convId)\t[\(s.status.rawValue)]\tturns=\(s.turns)\tmount=\(s.mountDir)")
                }
            }
            return 0

        case .poolPrepare(let dir, let count, let json):
            let client = makeClient()
            let res: PoolPrepareResult = try await client.callTyped(
                method: "pool.prepare",
                params: PoolPrepareParams(dir: CastorPaths.canonicalPath(dir), count: count),
                timeoutSec: 120.0
            )
            if json { printJSON(res) }
            else { print("Prepared \(res.createdConvIds.count) slot(s) for \(res.mountDir): \(res.createdConvIds.joined(separator: ", "))") }
            return 0

        case .poolPrune(let keepPerMount, let dryRun, let convIds, let json):
            let client = makeClient()
            let res: PoolPruneResult = try await client.callTyped(
                method: "pool.prune",
                params: PoolPruneParams(keepPerMount: keepPerMount, dryRun: dryRun, convIds: convIds),
                timeoutSec: 60.0
            )
            if json { printJSON(res) }
            else {
                print("Pool prune (\(dryRun ? "dry-run" : "applied")):")
                print("  Candidates: \(res.candidateConvIds.count)")
                print("  Deleted:    \(res.deletedConvIds.count)")
                print("  Pending:    \(res.pendingConvIds.count)")
            }
            return 0

        case .mountResolve(let dir, let json):
            let client = makeClient()
            let res: MountResolveResult = try await client.callTyped(
                method: "mount.resolve",
                params: MountResolveParams(dir: CastorPaths.canonicalPath(dir)),
                timeoutSec: 15.0
            )
            if json { printJSON(res) }
            else {
                print("Target: \(res.targetDir)")
                print("Mode:   \(res.folderMode)")
                print("Mount:  \(res.mountDir ?? "(none)")")
            }
            return 0

        case .account(let sub):
            let client = makeClient()
            switch sub {
            case .list(let sync, let json):
                let res: AccountsListResult = try await client.callTyped(
                    method: "account.list",
                    params: sync ? AccountListParams(syncLabels: true) : nil,
                    timeoutSec: 15.0
                )
                if json { printJSON(res) }
                else {
                    print("Accounts (active: \(res.activeAlias ?? "none")):")
                    for a in res.accounts {
                        let mark = a.isActive ? "*" : " "
                        let cd = a.cooldownReason.map { " [cooldown: \($0)]" } ?? ""
                        let emailSuffix = (a.email != nil && a.email != a.nickname) ? " <\(a.email!)>" : ""
                        print("  \(mark) \(a.nickname)\(emailSuffix) (\(a.alias)) [\(a.status)] active=\(a.activeTaskCount) slots=\(a.idleSlotCount) folders=\(a.authorizedFolders.count)\(cd)")
                    }
                    if let p = res.pendingSwitch {
                        print("Pending switch: \(p.fromAlias) -> \(p.targetAlias) (\(p.reason))")
                    }
                }
                return 0

            case .switch(let account, let waitForIdle, let json):
                let res: AccountSwitchResult = try await client.callTyped(
                    method: "account.switch",
                    params: AccountSwitchParams(account: account, waitForIdle: waitForIdle, reason: "CLI account switch"),
                    timeoutSec: 30.0
                )
                if json { printJSON(res) }
                else { print(res.message) }
                return (res.switched || res.queued) ? 0 : 1

            case .cancelSwitch(let json):
                let res: AccountsListResult = try await client.callTyped(method: "account.cancelSwitch", timeoutSec: 15.0)
                if json { printJSON(res) }
                else { print("Cancelled any pending account switch.") }
                return 0

            case .alias(let alias, let nickname, let json):
                let res: AccountsListResult = try await client.callTyped(
                    method: "account.setNickname",
                    params: AccountNicknameParams(alias: alias, nickname: nickname),
                    timeoutSec: 15.0
                )
                if json { printJSON(res) }
                else { print("Updated nickname for \(alias) -> \(nickname)") }
                return 0

            case .routeList(let json):
                let res: AccountsListResult = try await client.callTyped(method: "account.list", timeoutSec: 15.0)
                if json { printJSON(res) }
                else if res.routes.isEmpty {
                    print("No account routing rules configured (autoSwitch=\(res.autoRouteSwitchEnabled), failover=\(res.adaptiveFailoverEnabled)).")
                } else {
                    print("Account routing rules (autoSwitch=\(res.autoRouteSwitchEnabled), failover=\(res.adaptiveFailoverEnabled)):")
                    for r in res.routes {
                        print("  [\(r.id)] \(r.pattern) -> \(r.accountAlias)")
                    }
                }
                return 0

            case .routeAdd(let pattern, let account, let json):
                let res: AccountsListResult = try await client.callTyped(
                    method: "account.addRoute",
                    params: AccountRouteAddParams(pattern: pattern, accountAlias: account),
                    timeoutSec: 15.0
                )
                if json { printJSON(res) }
                else { print("Added route \(pattern) -> \(account)") }
                return 0

            case .routeRemove(let id, let json):
                let res: AccountsListResult = try await client.callTyped(
                    method: "account.removeRoute",
                    params: AccountRouteRemoveParams(id: id),
                    timeoutSec: 15.0
                )
                if json { printJSON(res) }
                else { print("Removed route \(id)") }
                return 0
            }

        case .installDaemon(let binaryPath, let dryRun):
            let resolved = binaryPath ?? resolveCurrentBinaryPath()
            let msg = try LaunchAgentManager.install(binaryPath: resolved, dryRun: dryRun)
            print(msg)
            return 0

        case .uninstallDaemon(let dryRun):
            let msg = try LaunchAgentManager.uninstall(dryRun: dryRun)
            print(msg)
            return 0

        case .setupAgent(let agent, let binaryPath, let dryRun):
            let resolved = binaryPath ?? resolveCurrentBinaryPath()
            let plan = try AgentSetup.run(agent: agent, binaryPath: resolved, dryRun: dryRun)
            print(plan.formattedSummary())
            return 0

        case .doctor(let dryRun, let json):
            return await runDoctor(dryRun: dryRun, json: json)

        case .lanStatus(let json):
            let client = makeClient()
            let res: LANStatusResult = try await client.callTyped(method: "lan.status", timeoutSec: 15.0)
            printLANStatus(res, json: json)
            return 0

        case .lanEnable(let port, let allowedDirs, let defaultDir, let loopbackOnly, let json):
            let client = makeClient()
            let params = LANUpdateParams(
                enabled: true,
                port: port,
                bindMode: loopbackOnly ? .loopbackOnly : .allInterfaces,
                allowedFolders: allowedDirs?.map(CastorPaths.canonicalPath),
                defaultWorkspaceDir: defaultDir.map(CastorPaths.canonicalPath)
            )
            let res: LANStatusResult = try await client.callTyped(method: "lan.update", params: params, timeoutSec: 15.0)
            printLANStatus(res, json: json)
            return res.running ? 0 : 1

        case .lanDisable(let json):
            let client = makeClient()
            let res: LANStatusResult = try await client.callTyped(
                method: "lan.update",
                params: LANUpdateParams(enabled: false),
                timeoutSec: 15.0
            )
            printLANStatus(res, json: json)
            return 0

        case .lanRotateToken(let json):
            let client = makeClient()
            let res: LANStatusResult = try await client.callTyped(
                method: "lan.update",
                params: LANUpdateParams(rotateToken: true),
                timeoutSec: 15.0
            )
            printLANStatus(res, json: json)
            return 0

        case .onboard, .console:
            // Handled synchronously before entering async Task.
            return 0
        }
    } catch let err as CastorError {
        printStderr("Error [\(err.code.rawValue)]: \(err.message)")
        if let rem = err.remediation {
            printStderr("Remediation: \(rem)")
        }
        return 1
    } catch {
        printStderr("Error: \(error.localizedDescription)")
        return 1
    }
}

@main
enum CastorCLIApp {
    static func main() {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let args = rawArgs.filter { !$0.hasPrefix("-psn_") }
        let launchedFromAppBundle = Bundle.main.bundleURL.pathExtension == "app" && isatty(STDIN_FILENO) == 0

        // Run GUI directly on the C main thread so NSApp.run() does not occupy Swift's MainActor executor.
        if args.isEmpty && launchedFromAppBundle {
            MainActor.assumeIsolated {
                CastorConsoleApp.run()
            }
            Darwin.exit(0)
        }

        if let first = args.first, first == "console" || first == "ui" {
            do {
                let cmd = try CLIParser.parse(args)
                if case .console(let tabRaw, let snapshotPath, let showNewTask, let langRaw) = cmd {
                    let tab = tabRaw.flatMap { ConsoleStore.ConsoleTab(rawValue: $0) } ?? .tasks
                    let transientLang = langRaw.flatMap { AppLanguagePreference.parse($0)?.resolvedLanguage }
                    if let snapshotPath {
                        let outURL = URL(fileURLWithPath: CastorPaths.canonicalPath(snapshotPath), isDirectory: false)
                        try MainActor.assumeIsolated {
                            try CastorConsoleApp.renderConsoleSnapshot(to: outURL, tab: tab, showNewTask: showNewTask, language: transientLang)
                        }
                        print(outURL.path)
                        Darwin.exit(0)
                    }
                    MainActor.assumeIsolated {
                        CastorConsoleApp.run(initialTab: tab, openNewTask: showNewTask, language: transientLang)
                    }
                    Darwin.exit(0)
                }
            } catch {
                printStderr("Error: \(error)")
                Darwin.exit(2)
            }
        }

        if let first = args.first, first == "onboard" || first == "setup-gui" {
            do {
                let cmd = try CLIParser.parse(args)
                if case .onboard(let step, let noOpenSettings, let snapshotPath, let hud, let langRaw) = cmd {
                    let zeroBasedStep = max(0, (step ?? 1) - 1)
                    let transientLang = langRaw.flatMap { AppLanguagePreference.parse($0)?.resolvedLanguage }
                    if let snapshotPath {
                        let outURL = URL(fileURLWithPath: CastorPaths.canonicalPath(snapshotPath), isDirectory: false)
                        try MainActor.assumeIsolated {
                            if hud {
                                try CastorOnboardingApp.renderFloatingHUDSnapshot(to: outURL, language: transientLang)
                            } else {
                                try CastorOnboardingApp.renderSnapshot(to: outURL, step: zeroBasedStep, language: transientLang)
                            }
                        }
                        print(outURL.path)
                        Darwin.exit(0)
                    }
                    MainActor.assumeIsolated {
                        CastorOnboardingApp.run(initialStep: zeroBasedStep, autoOpenSettings: !noOpenSettings, language: transientLang)
                    }
                    Darwin.exit(0)
                }
            } catch {
                printStderr("Error: \(error)")
                Darwin.exit(2)
            }
        }

        Task {
            let exitCode = await runCLI(args: args)
            Darwin.exit(exitCode)
        }
        dispatchMain()
    }
}
