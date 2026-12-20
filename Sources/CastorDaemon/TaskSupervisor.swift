import CastorProtocol
import Foundation

public struct TaskSupervisorConfig: Sendable, Equatable {
    public var sidebarPollIntervalSec: Double
    public var watchdogIntervalSec: Double
    public var mailboxDebounceSec: Double
    public var mailboxPollIntervalSec: Double
    public var defaultTimeoutSec: Double
    public var attentionTimeoutSec: Double
    public var idleConfirmSec: Double
    public var nudgeGraceSec: Double
    public var maxContinueAttempts: Int
    public var reserveDurationSec: TimeInterval
    public var maxGeminiRssBytes: UInt64
    public var maxGeminiUptimeSec: Double
    public var slowAxThresholdMs: Double
    public var slowAxConsecutiveCount: Int
    public var draftBackupDir: URL?
    public var autoGcEnabled: Bool
    public var autoGcIntervalSec: Double
    public var autoGcKeepPerMount: Int
    public var maxSlotTurns: Int
    public var maxDeleteAttempts: Int
    public var ephemeralCleanupPollIntervalSec: Double
    public var ephemeralCleanupMaxWaitSec: Double

    public init(
        sidebarPollIntervalSec: Double = 2.0,
        watchdogIntervalSec: Double = 30.0,
        mailboxDebounceSec: Double = 0.15,
        mailboxPollIntervalSec: Double = 0.25,
        defaultTimeoutSec: Double = 900.0,
        attentionTimeoutSec: Double = 60.0,
        idleConfirmSec: Double = 0.5,
        nudgeGraceSec: Double = 5.0,
        maxContinueAttempts: Int = 2,
        reserveDurationSec: TimeInterval = 900,
        maxGeminiRssBytes: UInt64 = 4 * 1024 * 1024 * 1024,
        maxGeminiUptimeSec: Double = 20 * 3600,
        slowAxThresholdMs: Double = 5000.0,
        slowAxConsecutiveCount: Int = 3,
        draftBackupDir: URL? = nil,
        autoGcEnabled: Bool = true,
        autoGcIntervalSec: Double = 300.0,
        autoGcKeepPerMount: Int = 2,
        maxSlotTurns: Int = 15,
        maxDeleteAttempts: Int = 5,
        ephemeralCleanupPollIntervalSec: Double = 0.5,
        ephemeralCleanupMaxWaitSec: Double = 6.0
    ) {
        self.sidebarPollIntervalSec = sidebarPollIntervalSec
        self.watchdogIntervalSec = watchdogIntervalSec
        self.mailboxDebounceSec = mailboxDebounceSec
        self.mailboxPollIntervalSec = mailboxPollIntervalSec
        self.defaultTimeoutSec = defaultTimeoutSec
        self.attentionTimeoutSec = attentionTimeoutSec
        self.idleConfirmSec = idleConfirmSec
        self.nudgeGraceSec = nudgeGraceSec
        self.maxContinueAttempts = maxContinueAttempts
        self.reserveDurationSec = reserveDurationSec
        self.maxGeminiRssBytes = maxGeminiRssBytes
        self.maxGeminiUptimeSec = maxGeminiUptimeSec
        self.slowAxThresholdMs = slowAxThresholdMs
        self.slowAxConsecutiveCount = slowAxConsecutiveCount
        self.draftBackupDir = draftBackupDir
        self.autoGcEnabled = autoGcEnabled
        self.autoGcIntervalSec = autoGcIntervalSec
        self.autoGcKeepPerMount = autoGcKeepPerMount
        self.maxSlotTurns = maxSlotTurns
        self.maxDeleteAttempts = maxDeleteAttempts
        self.ephemeralCleanupPollIntervalSec = ephemeralCleanupPollIntervalSec
        self.ephemeralCleanupMaxWaitSec = ephemeralCleanupMaxWaitSec
    }
}

public actor TaskSupervisor {
    private struct ActiveTaskContext {
        var task: TaskRecord
        var mailbox: MailboxPaths
        var watcher: MailboxWatcher
        var attentionSince: Date?
        var idleSince: Date?
        var nudged: Bool = false
        var nudgedAt: Date?
        var missingSidebarTicks: Int = 0
    }

    private struct Subscriber {
        let taskIdFilter: String?
        let continuation: AsyncStream<CDPEvent>.Continuation
    }

    private let store: any CastorStoring
    private let ax: any AXDriving
    private let scheduler: SlotScheduler
    public let config: TaskSupervisorConfig

    private var activeTasks: [String: ActiveTaskContext] = [:]
    private var subscribers: [UUID: Subscriber] = [:]
    private var observerTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var isStarted = false

    // Watchdog & GC state
    private var wasScreenLocked = false
    private var wasGeminiRunning = false
    private var watchdogInitialized = false
    private var isRestartingGemini = false
    private var consecutiveSlowAxCount = 0
    private var lastAutoGcAt: Date = .distantPast
    private var cleanupTasks: [UUID: Task<Void, Never>] = [:]

    public init(
        store: any CastorStoring,
        ax: any AXDriving,
        scheduler: SlotScheduler? = nil,
        config: TaskSupervisorConfig = TaskSupervisorConfig()
    ) {
        self.store = store
        self.ax = ax
        self.scheduler = scheduler ?? SlotScheduler(
            store: store,
            ax: ax,
            defaultReserveDurationSec: config.reserveDurationSec
        )
        self.config = config
    }

    // MARK: - Lifecycle

    public func start() async {
        guard !isStarted else { return }
        isStarted = true

        let sys = await ax.systemState()
        wasScreenLocked = sys.screenLocked
        wasGeminiRunning = sys.geminiRunning
        watchdogInitialized = true

        // Crash recovery: reconcile persisted non-terminal tasks from prior daemon runs
        if let persisted = try? await store.listTasks(includeTerminal: false, limit: 200) {
            for task in persisted where activeTasks[task.taskId] == nil {
                switch task.phase {
                case .queued, .leasing:
                    // Never dispatched before crash: fail cleanly instead of hanging until timeout
                    let err = CastorError(
                        code: .daemonUnavailable,
                        message: "Daemon restarted before task \(task.taskId) was dispatched",
                        retryable: true
                    )
                    await transitionTask(
                        task.taskId,
                        to: .failed,
                        error: err,
                        message: err.message,
                        releaseSlot: true,
                        reserveOverrideSec: 0
                    )
                case .dispatching where task.convId == nil:
                    // Crashed mid-dispatch with unknown convId: do not retry (MAYBE_SENT safety)
                    let err = CastorError(
                        code: .maybeSent,
                        message: "Daemon restarted while dispatch for task \(task.taskId) was in-flight",
                        retryable: false
                    )
                    await transitionTask(
                        task.taskId,
                        to: .failed,
                        error: err,
                        message: err.message,
                        releaseSlot: false
                    )
                default:
                    let paths = MailboxWatcher.mailboxPaths(
                        projectDir: task.projectDir,
                        mountDir: task.mountDir,
                        taskId: task.taskId
                    )
                    let watcher = makeWatcher(taskId: task.taskId, nonce: task.nonce, mailboxDir: paths.mailboxDir)
                    activeTasks[task.taskId] = ActiveTaskContext(task: task, mailbox: paths, watcher: watcher)
                    watcher.start()
                }
            }
        }

        // Crash recovery: release any orphaned busy slots whose busyTaskId is no longer active
        if let allSlots = try? await store.listSlots(accountAlias: nil) {
            let now = Date()
            for slot in allSlots where slot.status == .busy {
                let hasActiveOwner: Bool
                if let ownerTaskId = slot.busyTaskId, let ctx = activeTasks[ownerTaskId], !ctx.task.phase.isTerminal {
                    hasActiveOwner = true
                } else {
                    hasActiveOwner = false
                }
                if !hasActiveOwner {
                    try? await scheduler.releaseSlot(
                        accountAlias: slot.accountAlias,
                        convId: slot.convId,
                        outcome: "crash_recovered",
                        reserveDurationSec: 0,
                        now: now
                    )
                }
            }
        }

        let pollNs = max(10_000_000, UInt64(config.sidebarPollIntervalSec * 1_000_000_000))
        observerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: pollNs)
                if Task.isCancelled { break }
                guard let self else { break }
                await self.runObserverTick()
            }
        }

        let watchdogNs = max(20_000_000, UInt64(config.watchdogIntervalSec * 1_000_000_000))
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: watchdogNs)
                if Task.isCancelled { break }
                guard let self else { break }
                await self.runWatchdogTick()
            }
        }
    }

    public func stop() async {
        isStarted = false
        observerTask?.cancel()
        observerTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil

        for (_, ctx) in activeTasks {
            ctx.watcher.stop()
        }
        activeTasks.removeAll()

        for (_, cleanupTask) in cleanupTasks {
            cleanupTask.cancel()
        }
        cleanupTasks.removeAll()

        for (_, sub) in subscribers {
            sub.continuation.finish()
        }
        subscribers.removeAll()
    }

    public func activeTaskCount() -> Int {
        activeTasks.count
    }

    // MARK: - Event Subscriptions

    public func subscribe(taskId: String? = nil) async -> AsyncStream<CDPEvent> {
        // Guard against fast-completion and actor-reentrancy races: if subscribing to a specific task
        // that is already terminal (either in activeTasks mid-transition or persisted in store),
        // immediately yield its terminal task.state event and finish.
        if let filterId = taskId {
            let activeTask = activeTasks[filterId]?.task
            let resolvedTask: TaskRecord?
            if let activeTask, activeTask.phase.isTerminal {
                resolvedTask = activeTask
            } else if activeTask == nil {
                resolvedTask = try? await store.loadTask(taskId: filterId)
            } else {
                resolvedTask = nil
            }
            if let terminalTask = resolvedTask, terminalTask.phase.isTerminal {
                let doneURL = URL(fileURLWithPath: terminalTask.mailboxDir, isDirectory: true)
                    .appendingPathComponent("done.json", isDirectory: false)
                let blocked: CTPBlocker?
                if case .valid(let receipt) = MailboxWatcher.readValidatedReceipt(
                    doneURL: doneURL,
                    expectedTaskId: terminalTask.taskId,
                    expectedNonce: terminalTask.nonce
                ) {
                    blocked = receipt.blocked
                } else {
                    blocked = nil
                }
                let latestEventId = (try? await store.listTaskEvents(taskId: filterId, limit: 1))?.last?.id
                let baseTerminalEvent = Self.makeTaskStateEvent(terminalTask, blocked: blocked)
                let terminalEvent = CDPEvent(
                    event: baseTerminalEvent.event,
                    taskId: baseTerminalEvent.taskId,
                    payload: Self.attachEventId(baseTerminalEvent.payload, eventId: latestEventId)
                )
                return AsyncStream { continuation in
                    continuation.yield(terminalEvent)
                    continuation.finish()
                }
            }
        }

        let subId = UUID()
        return AsyncStream { continuation in
            subscribers[subId] = Subscriber(taskIdFilter: taskId, continuation: continuation)
            continuation.onTermination = { [weak self] _ in
                Task { [weak self] in
                    await self?.removeSubscriber(subId)
                }
            }
        }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    private func emitEvent(_ event: CDPEvent) {
        for (_, sub) in subscribers {
            if let filter = sub.taskIdFilter, filter != event.taskId {
                continue
            }
            sub.continuation.yield(event)
        }
    }

    // MARK: - Task Operations

    public func submit(_ params: TaskSubmitParams) async throws -> TaskSubmitResult {
        let trimmedDir = params.dir.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBrief = params.briefText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDir.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "dir must not be empty")
        }
        guard !trimmedBrief.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "briefText must not be empty")
        }
        let timeoutSec = params.timeoutSec ?? config.defaultTimeoutSec
        guard timeoutSec > 0 else {
            throw CastorError(code: .invalidArgs, message: "timeoutSec must be positive")
        }

        let sys = await ax.systemState()
        try validateSystemReady(sys)

        let mount = try await ax.resolveMount(targetDir: trimmedDir)
        guard mount.folderMode != "unconnected", let rawMountDir = mount.mountDir else {
            throw CastorError(
                code: .unmountedDir,
                message: "Directory is not mounted in Gemini.app: \(trimmedDir)",
                remediation: "Connect this folder or an ancestor folder in Gemini.app first"
            )
        }

        let projectDir = CastorPaths.canonicalPath(trimmedDir)
        let mountDir = CastorPaths.canonicalPath(rawMountDir)
        let accountAlias = mount.activeUserAlias ?? sys.activeUserAlias ?? "default"

        let taskId = Self.generateTaskId()
        let nonce = Self.generateNonce()
        let now = Date()

        let mailbox = try MailboxWatcher.createMailbox(
            projectDir: projectDir,
            mountDir: mountDir,
            taskId: taskId,
            nonce: nonce,
            briefText: params.briefText,
            timeoutSec: timeoutSec,
            model: params.model,
            isFollowup: false,
            createdAt: now
        )

        var task = TaskRecord(
            taskId: taskId,
            nonce: nonce,
            accountAlias: accountAlias,
            projectDir: projectDir,
            mountDir: mountDir,
            convId: nil,
            convTitle: params.convTitle,
            model: params.model,
            phase: .queued,
            briefText: params.briefText,
            resultPath: mailbox.resultURL.path,
            mailboxDir: mailbox.mailboxDir.path,
            summary: nil,
            error: nil,
            protocolFallback: false,
            ephemeral: params.ephemeral ?? false,
            timeoutSec: timeoutSec,
            continueCount: 0,
            createdAt: now,
            updatedAt: now,
            finishedAt: nil
        )
        try await store.saveTask(task)
        await recordTaskStateChange(task, message: "Task queued")

        // Lease idle slot (best-effort; AX dispatch can still open a new conv if allowFolderMenu is true)
        task.phase = .leasing
        task.updatedAt = Date()
        try await store.saveTask(task)
        await recordTaskStateChange(task, message: "Leasing conversation slot")

        let leasedSlot = try await scheduler.leaseIdleSlot(
            accountAlias: accountAlias,
            mountDir: mountDir,
            taskId: taskId,
            now: Date()
        )

        let (preferred, excluded) = try await scheduler.preferredAndExcludedConvIds(
            accountAlias: accountAlias,
            mountDir: mountDir,
            leasedConvId: leasedSlot?.convId,
            now: Date()
        )

        // Start MailboxWatcher BEFORE ax.dispatch so fast responses are never missed
        let watcher = makeWatcher(taskId: taskId, nonce: nonce, mailboxDir: mailbox.mailboxDir)
        task.phase = .dispatching
        task.convId = leasedSlot?.convId
        task.updatedAt = Date()
        try await store.saveTask(task)
        activeTasks[taskId] = ActiveTaskContext(task: task, mailbox: mailbox, watcher: watcher)
        await recordTaskStateChange(task, message: "Dispatching CTP/1 wire prompt")
        watcher.start()

        let wirePrompt = CTPWire.dispatchPrompt(
            relTaskJson: mailbox.relTaskJson,
            nonce: nonce,
            isFollowup: false
        )
        let allowFolderMenu = params.allowFolderMenu ?? true

        var lastError: CastorError?
        var dispatchResult: AXDispatchResult?
        let maxAttempts = 1 + max(0, config.maxContinueAttempts)

        for attempt in 0..<maxAttempts {
            let start = Date()
            do {
                let res = try await ax.dispatch(
                    dir: projectDir,
                    mountDir: mountDir,
                    prompt: wirePrompt,
                    model: params.model,
                    preferredConvIds: preferred,
                    excludedConvIds: excluded,
                    allowFolderMenu: allowFolderMenu
                )
                let elapsedMs = Date().timeIntervalSince(start) * 1000.0
                await recordAxMetric(op: "dispatch", durationMs: elapsedMs, ok: true, timedOut: false)
                dispatchResult = res
                break
            } catch {
                let elapsedMs = Date().timeIntervalSince(start) * 1000.0
                let castorErr = Self.asCastorError(error)
                await recordAxMetric(
                    op: "dispatch",
                    durationMs: elapsedMs,
                    ok: false,
                    timedOut: castorErr.code == .timeout
                )
                lastError = castorErr

                // CRITICAL INVARIANT: MAYBE_SENT MUST NEVER retry or redispatch!
                if castorErr.code == .maybeSent {
                    break
                }
                if !castorErr.retryable || attempt + 1 >= maxAttempts {
                    break
                }
                // Increment continueCount for bounded retry
                if var ctx = activeTasks[taskId] {
                    ctx.task.continueCount += 1
                    ctx.task.updatedAt = Date()
                    activeTasks[taskId] = ctx
                    try? await store.saveTask(ctx.task)
                }
            }
        }

        guard let res = dispatchResult else {
            let err = lastError ?? CastorError(code: .internalError, message: "Dispatch failed")
            if let leased = leasedSlot {
                if err.code == .maybeSent {
                    // Protect slot from immediate reuse on ambiguous send
                    try? await scheduler.markSlotStatus(
                        accountAlias: accountAlias,
                        convId: leased.convId,
                        status: .needsAttention
                    )
                } else {
                    try? await scheduler.releaseSlot(
                        accountAlias: accountAlias,
                        convId: leased.convId,
                        outcome: "dispatch_failed",
                        reserveDurationSec: 0,
                        now: Date()
                    )
                }
            }
            await transitionTask(taskId, to: .failed, error: err, message: err.message, releaseSlot: false)
            throw err
        }

        // Release leased slot if AX chose a different conversation
        if let leased = leasedSlot, leased.convId != res.convId {
            try? await scheduler.releaseSlot(
                accountAlias: accountAlias,
                convId: leased.convId,
                outcome: "reassigned",
                reserveDurationSec: 0,
                now: Date()
            )
        }

        _ = try? await scheduler.registerDispatchedSlot(
            accountAlias: accountAlias,
            convId: res.convId,
            mountDir: res.mountDir,
            taskId: taskId,
            now: Date()
        )

        if let title = params.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            _ = try? await ax.renameConv(convId: res.convId, title: title)
        }

        // Re-read task in case MailboxWatcher already transitioned it to a terminal state
        if var ctx = activeTasks[taskId] {
            ctx.task.convId = res.convId
            ctx.task.model = res.modelUsed ?? ctx.task.model
            ctx.task.updatedAt = Date()
            activeTasks[taskId] = ctx
            try await store.saveTask(ctx.task)

            if !ctx.task.phase.isTerminal {
                await transitionTask(taskId, to: .running, message: "Dispatched to conversation \(res.convId)")
            }
            let latest = await latestTaskRecord(taskId, fallback: ctx.task)
            return TaskSubmitResult(task: latest)
        } else {
            // Already finalized while awaiting ax.dispatch: attach convId and release slot
            if var persisted = try await store.loadTask(taskId: taskId) {
                persisted.convId = res.convId
                persisted.model = res.modelUsed ?? persisted.model
                try? await store.saveTask(persisted)
                let reserve: TimeInterval? = persisted.phase == .cancelled ? 0 : nil
                await finalizeSlotAfterTask(
                    task: persisted,
                    convId: res.convId,
                    reserveOverrideSec: reserve,
                    now: Date()
                )
                return TaskSubmitResult(task: persisted)
            }
            return TaskSubmitResult(task: task)
        }
    }

    public func followup(_ params: TaskFollowupParams) async throws -> TaskSubmitResult {
        let trimmedConv = params.convId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDir = params.dir.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = params.text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedConv.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "convId must not be empty")
        }
        guard !trimmedDir.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "dir must not be empty")
        }
        guard !trimmedText.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "text must not be empty")
        }
        let timeoutSec = params.timeoutSec ?? config.defaultTimeoutSec
        guard timeoutSec > 0 else {
            throw CastorError(code: .invalidArgs, message: "timeoutSec must be positive")
        }

        let sys = await ax.systemState()
        try validateSystemReady(sys)

        let mount = try await ax.resolveMount(targetDir: trimmedDir)
        guard mount.folderMode != "unconnected", let rawMountDir = mount.mountDir else {
            throw CastorError(
                code: .unmountedDir,
                message: "Directory is not mounted in Gemini.app: \(trimmedDir)",
                remediation: "Connect this folder or an ancestor folder in Gemini.app first"
            )
        }

        let projectDir = CastorPaths.canonicalPath(trimmedDir)
        let mountDir = CastorPaths.canonicalPath(rawMountDir)
        let accountAlias = mount.activeUserAlias ?? sys.activeUserAlias ?? "default"

        let taskId = Self.generateTaskId()
        let nonce = Self.generateNonce()
        let now = Date()

        guard let claimedSlot = try await scheduler.claimSlotForFollowup(
            accountAlias: accountAlias,
            convId: trimmedConv,
            mountDir: mountDir,
            taskId: taskId,
            now: now
        ) else {
            throw CastorError(
                code: .poolExhausted,
                message: "Conversation \(trimmedConv) is currently busy",
                retryable: true
            )
        }

        let mailbox = try MailboxWatcher.createMailbox(
            projectDir: projectDir,
            mountDir: mountDir,
            taskId: taskId,
            nonce: nonce,
            briefText: params.text,
            timeoutSec: timeoutSec,
            model: params.model,
            isFollowup: true,
            createdAt: now
        )

        // Also append CTPInboxEntry(.followup) to inbox.jsonl per CTP/1 spec
        let inboxEntry = CTPInboxEntry(ts: now, kind: .followup, nonce: nonce, text: params.text)
        try MailboxWatcher.appendInboxEntry(inboxEntry, to: mailbox.inboxURL)

        let task = TaskRecord(
            taskId: taskId,
            nonce: nonce,
            accountAlias: accountAlias,
            projectDir: projectDir,
            mountDir: mountDir,
            convId: claimedSlot.convId,
            convTitle: nil,
            model: params.model,
            phase: .dispatching,
            briefText: params.text,
            resultPath: mailbox.resultURL.path,
            mailboxDir: mailbox.mailboxDir.path,
            summary: nil,
            error: nil,
            protocolFallback: false,
            timeoutSec: timeoutSec,
            continueCount: 0,
            createdAt: now,
            updatedAt: now,
            finishedAt: nil
        )
        try await store.saveTask(task)

        let watcher = makeWatcher(taskId: taskId, nonce: nonce, mailboxDir: mailbox.mailboxDir)
        activeTasks[taskId] = ActiveTaskContext(task: task, mailbox: mailbox, watcher: watcher)
        await recordTaskStateChange(task, message: "Dispatching followup to \(trimmedConv)")
        watcher.start()

        let wirePrompt = CTPWire.dispatchPrompt(
            relTaskJson: mailbox.relTaskJson,
            nonce: nonce,
            isFollowup: true
        )

        let start = Date()
        let contResult: AXContinueResult
        do {
            contResult = try await ax.continueConv(
                convId: trimmedConv,
                mountDir: mountDir,
                prompt: wirePrompt,
                model: params.model
            )
            let elapsedMs = Date().timeIntervalSince(start) * 1000.0
            await recordAxMetric(op: "continue_conv", durationMs: elapsedMs, ok: true, timedOut: false)
        } catch {
            let elapsedMs = Date().timeIntervalSince(start) * 1000.0
            let castorErr = Self.asCastorError(error)
            await recordAxMetric(
                op: "continue_conv",
                durationMs: elapsedMs,
                ok: false,
                timedOut: castorErr.code == .timeout
            )
            // MAYBE_SENT never retries; protect slot
            if castorErr.code == .maybeSent {
                try? await scheduler.markSlotStatus(
                    accountAlias: accountAlias,
                    convId: trimmedConv,
                    status: .needsAttention
                )
            } else {
                try? await scheduler.releaseSlot(
                    accountAlias: accountAlias,
                    convId: trimmedConv,
                    outcome: "followup_failed",
                    reserveDurationSec: 0,
                    now: Date()
                )
            }
            await transitionTask(taskId, to: .failed, error: castorErr, message: castorErr.message, releaseSlot: false)
            throw castorErr
        }

        if !contResult.sent {
            if contResult.needsAttention {
                await transitionTask(taskId, to: .needsAttention, message: "Conversation needs attention before followup")
                try? await scheduler.markSlotStatus(accountAlias: accountAlias, convId: trimmedConv, status: .needsAttention)
                let latest = activeTasks[taskId]?.task ?? task
                return TaskSubmitResult(task: latest)
            }
            let err = CastorError(
                code: contResult.alreadyInProgress ? .poolExhausted : .convUnhealthy,
                message: contResult.alreadyInProgress
                    ? "Conversation \(trimmedConv) is already running another turn"
                    : "Failed to send followup to conversation \(trimmedConv)",
                retryable: contResult.alreadyInProgress
            )
            try? await scheduler.releaseSlot(
                accountAlias: accountAlias,
                convId: trimmedConv,
                outcome: "followup_not_sent",
                reserveDurationSec: 0,
                now: Date()
            )
            await transitionTask(taskId, to: .failed, error: err, message: err.message, releaseSlot: false)
            throw err
        }

        if var ctx = activeTasks[taskId] {
            ctx.task.model = contResult.modelUsed ?? ctx.task.model
            ctx.task.updatedAt = Date()
            activeTasks[taskId] = ctx
            try await store.saveTask(ctx.task)

            if !ctx.task.phase.isTerminal {
                await transitionTask(taskId, to: .running, message: "Followup running on \(trimmedConv)")
            }
            let latest = await latestTaskRecord(taskId, fallback: ctx.task)
            return TaskSubmitResult(task: latest)
        } else {
            let persisted = (try? await store.loadTask(taskId: taskId)) ?? task
            return TaskSubmitResult(task: persisted)
        }
    }

    public func steer(_ params: TaskSteerParams) async throws -> TaskSubmitResult {
        let trimmedText = params.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "steer text must not be empty")
        }

        guard let task = try await loadActiveOrStoredTask(params.taskId) else {
            throw CastorError(code: .notFound, message: "Task not found: \(params.taskId)")
        }
        guard !task.phase.isTerminal else {
            throw CastorError(
                code: .invalidArgs,
                message: "Cannot steer terminal task \(task.taskId) in phase \(task.phase.rawValue)"
            )
        }

        let paths = activeTasks[task.taskId]?.mailbox ?? MailboxWatcher.mailboxPaths(
            projectDir: task.projectDir,
            mountDir: task.mountDir,
            taskId: task.taskId
        )

        let entry = CTPInboxEntry(ts: Date(), kind: .steer, nonce: task.nonce, text: params.text)
        try MailboxWatcher.appendInboxEntry(entry, to: paths.inboxURL)

        let ev = TaskEventRecord(
            taskId: task.taskId,
            ts: entry.ts,
            eventType: "task.steer",
            message: params.text,
            payload: .object([
                "kind": .string(CTPInboxKind.steer.rawValue),
                "nonce": .string(task.nonce),
            ])
        )
        let steerEventId = try? await store.appendTaskEvent(ev)
        emitEvent(CDPEvent(
            event: "task.steer",
            taskId: task.taskId,
            payload: Self.attachEventId(.object([
                "text": .string(params.text),
                "nonce": .string(task.nonce),
            ]), eventId: steerEventId)
        ))

        if let convId = task.convId {
            let prompt = CTPWire.steerPrompt(relInboxJsonl: paths.relInboxJsonl, nonce: task.nonce)
            do {
                _ = try await ax.continueConv(
                    convId: convId,
                    mountDir: task.mountDir,
                    prompt: prompt,
                    model: task.model
                )
            } catch {
                // Steer is already durably written to inbox.jsonl; do not retry on MAYBE_SENT
                let castorErr = Self.asCastorError(error)
                if castorErr.code == .maybeSent {
                    _ = try? await store.appendTaskEvent(TaskEventRecord(
                        taskId: task.taskId,
                        eventType: "task.steer_warning",
                        message: "Steer AX send returned MAYBE_SENT; not retrying"
                    ))
                }
            }
        }

        let latest = await latestTaskRecord(task.taskId, fallback: task)
        return TaskSubmitResult(task: latest)
    }

    public func cancel(_ params: TaskCancelParams) async throws -> TaskSubmitResult {
        guard let task = try await loadActiveOrStoredTask(params.taskId) else {
            throw CastorError(code: .notFound, message: "Task not found: \(params.taskId)")
        }
        if task.phase.isTerminal {
            return TaskSubmitResult(task: task)
        }

        let paths = activeTasks[task.taskId]?.mailbox ?? MailboxWatcher.mailboxPaths(
            projectDir: task.projectDir,
            mountDir: task.mountDir,
            taskId: task.taskId
        )
        let cancelEntry = CTPInboxEntry(
            ts: Date(),
            kind: .cancel,
            nonce: task.nonce,
            text: "Cancelled by caller"
        )
        try? MailboxWatcher.appendInboxEntry(cancelEntry, to: paths.inboxURL)

        if let convId = task.convId {
            _ = try? await ax.stopConv(convId: convId, waitSec: 5.0)
        }

        let cancelErr = CastorError(code: .cancelled, message: "Task cancelled by caller")
        await transitionTask(
            task.taskId,
            to: .cancelled,
            error: cancelErr,
            message: "Task cancelled",
            releaseSlot: true,
            reserveOverrideSec: 0
        )

        let updated = (try? await store.loadTask(taskId: task.taskId)) ?? task
        return TaskSubmitResult(task: updated)
    }

    public func get(_ params: TaskGetParams) async throws -> TaskDetailResult {
        guard let task = try await loadActiveOrStoredTask(params.taskId) else {
            throw CastorError(code: .notFound, message: "Task not found: \(params.taskId)")
        }
        let events = try await store.listTaskEvents(taskId: task.taskId, limit: 200)
        let resultText = MailboxWatcher.readResultMarkdown(resultURL: URL(fileURLWithPath: task.resultPath))
        let doneURL = URL(fileURLWithPath: task.mailboxDir, isDirectory: true)
            .appendingPathComponent("done.json", isDirectory: false)
        let receipt: CTPDoneReceipt?
        if case .valid(let validReceipt) = MailboxWatcher.readValidatedReceipt(
            doneURL: doneURL,
            expectedTaskId: task.taskId,
            expectedNonce: task.nonce
        ) {
            receipt = validReceipt
        } else {
            receipt = nil
        }
        return TaskDetailResult(task: task, resultText: resultText, receipt: receipt, events: events)
    }

    public func list(_ params: TaskListParams) async throws -> TaskListResult {
        guard params.limit > 0 else {
            throw CastorError(code: .invalidArgs, message: "limit must be positive")
        }
        let tasks = try await store.listTasks(includeTerminal: params.includeFinished, limit: params.limit)
        return TaskListResult(tasks: tasks)
    }

    // MARK: - Shared Sidebar Observer Loop (Single Snapshot Per Tick)

    public func runObserverTick() async {
        guard !activeTasks.isEmpty else { return }

        let now = Date()
        let taskIds = Array(activeTasks.keys)

        // 1. Check timeouts first
        for taskId in taskIds {
            guard let ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { continue }
            if now.timeIntervalSince(ctx.task.createdAt) >= ctx.task.timeoutSec {
                // Check mailbox one last time before declaring timeout
                if case .valid(let receipt) = ctx.watcher.readValidatedReceipt() {
                    await completeWithReceipt(taskId: taskId, receipt: receipt)
                    continue
                }
                if let convId = ctx.task.convId {
                    _ = try? await ax.stopConv(convId: convId, waitSec: 3.0)
                }
                let err = CastorError(
                    code: .timeout,
                    message: "Task \(taskId) timed out after \(Int(ctx.task.timeoutSec))s"
                )
                await transitionTask(taskId, to: .timeout, error: err, message: err.message, releaseSlot: true)
            }
        }

        // 2. Collect tasks that have a convId and are in observable active phases
        let observableIds = activeTasks.values
            .filter { ctx in
                !ctx.task.phase.isTerminal &&
                ctx.task.convId != nil &&
                (ctx.task.phase == .running || ctx.task.phase == .needsAttention || ctx.task.phase == .verifying)
            }
            .map { $0.task.taskId }

        guard !observableIds.isEmpty else { return }

        // 3. Single shared sidebarSnapshot() call for ALL active tasks!
        let snapStart = Date()
        let snapshots: [SidebarConvSnapshot]
        do {
            snapshots = try await ax.sidebarSnapshot()
            let elapsedMs = Date().timeIntervalSince(snapStart) * 1000.0
            await recordAxMetric(op: "sidebar_snapshot", durationMs: elapsedMs, ok: true, timedOut: false)
        } catch {
            let elapsedMs = Date().timeIntervalSince(snapStart) * 1000.0
            let castorErr = Self.asCastorError(error)
            await recordAxMetric(
                op: "sidebar_snapshot",
                durationMs: elapsedMs,
                ok: false,
                timedOut: castorErr.code == .timeout
            )
            return
        }

        var snapshotByConv: [String: SidebarConvSnapshot] = [:]
        snapshotByConv.reserveCapacity(snapshots.count)
        for snap in snapshots {
            snapshotByConv[snap.convId] = snap
        }

        // 4. Reconcile every observable task against this single snapshot
        for taskId in observableIds {
            guard let ctx = activeTasks[taskId],
                  !ctx.task.phase.isTerminal,
                  let convId = ctx.task.convId else {
                continue
            }

            // Always check if valid receipt already landed
            if case .valid(let receipt) = ctx.watcher.readValidatedReceipt() {
                await completeWithReceipt(taskId: taskId, receipt: receipt)
                continue
            }

            guard let snap = snapshotByConv[convId] else {
                await handleMissingConversation(taskId: taskId, convId: convId)
                continue
            }

            if snap.needsAttention {
                await handleNeedsAttention(taskId: taskId, convId: convId, now: Date())
            } else if snap.isBusy {
                await handleBusyConversation(taskId: taskId, convId: convId)
            } else {
                await handleIdleConversation(taskId: taskId, convId: convId, now: Date())
            }
        }
    }

    private func handleMissingConversation(taskId: String, convId: String) async {
        guard var ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }
        ctx.missingSidebarTicks += 1
        activeTasks[taskId] = ctx

        if ctx.missingSidebarTicks >= 3 {
            if case .valid(let receipt) = ctx.watcher.readValidatedReceipt() {
                await completeWithReceipt(taskId: taskId, receipt: receipt)
                return
            }
            let err = CastorError(
                code: .convLost,
                message: "Conversation \(convId) disappeared from Gemini sidebar"
            )
            await transitionTask(taskId, to: .lost, error: err, message: err.message, releaseSlot: true, reserveOverrideSec: 0)
        }
    }

    private func handleNeedsAttention(taskId: String, convId: String, now: Date) async {
        guard var ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }
        ctx.missingSidebarTicks = 0
        ctx.idleSince = nil
        if ctx.attentionSince == nil {
            ctx.attentionSince = now
        }
        activeTasks[taskId] = ctx

        if ctx.task.phase != .needsAttention {
            await transitionTask(taskId, to: .needsAttention, message: "Conversation \(convId) requires attention")
            try? await scheduler.markSlotStatus(
                accountAlias: ctx.task.accountAlias,
                convId: convId,
                status: .needsAttention
            )
        }

        // Auto-handle tool approval or backup confirmation
        do {
            let action = try await ax.allowToolOrBackupConfirmation(convId: convId)
            guard var latestCtx = activeTasks[taskId], !latestCtx.task.phase.isTerminal else { return }

            if action.toolAllowed != nil || action.backupSkipped {
                // Reset attention timer whenever progress is made
                latestCtx.attentionSince = Date()
                activeTasks[taskId] = latestCtx

                var details: [String: JSONValue] = [
                    "conv_id": .string(convId),
                    "backup_skipped": .bool(action.backupSkipped),
                    "still_needs_attention": .bool(action.stillNeedsAttention),
                ]
                if let tool = action.toolAllowed {
                    details["tool_allowed"] = .string(tool)
                }
                let msg = action.toolAllowed != nil
                    ? "Auto-allowed tool: \(action.toolAllowed!)"
                    : "Dismissed backup confirmation"
                let attentionEventId = try? await store.appendTaskEvent(TaskEventRecord(
                    taskId: taskId,
                    eventType: "attention.handled",
                    message: msg,
                    payload: .object(details)
                ))
                emitEvent(CDPEvent(
                    event: "task.progress",
                    taskId: taskId,
                    payload: Self.attachEventId(.object(details), eventId: attentionEventId)
                ))

                if !action.stillNeedsAttention {
                    latestCtx.attentionSince = nil
                    activeTasks[taskId] = latestCtx
                    await transitionTask(taskId, to: .running, message: "Attention resolved; resuming")
                    try? await scheduler.markSlotStatus(
                        accountAlias: latestCtx.task.accountAlias,
                        convId: convId,
                        status: .busy
                    )
                    return
                }
            }

            // Still unresolved: check threshold
            if action.stillNeedsAttention,
               let since = latestCtx.attentionSince,
               Date().timeIntervalSince(since) >= config.attentionTimeoutSec {
                let err = CastorError(
                    code: .convUnhealthy,
                    message: "Conversation \(convId) remained in needs_attention past \(Int(config.attentionTimeoutSec))s threshold",
                    retryable: false
                )
                await transitionTask(taskId, to: .failed, error: err, message: err.message, releaseSlot: false)
                try? await scheduler.markSlotStatus(
                    accountAlias: latestCtx.task.accountAlias,
                    convId: convId,
                    status: .needsAttention
                )
            }
        } catch {
            guard let latestCtx = activeTasks[taskId], !latestCtx.task.phase.isTerminal else { return }
            if let since = latestCtx.attentionSince,
               Date().timeIntervalSince(since) >= config.attentionTimeoutSec {
                let err = CastorError(
                    code: .convUnhealthy,
                    message: "Failed to resolve needs_attention for \(convId): \(error.localizedDescription)",
                    retryable: false
                )
                await transitionTask(taskId, to: .failed, error: err, message: err.message, releaseSlot: false)
            }
        }
    }

    private func handleBusyConversation(taskId: String, convId: String) async {
        guard var ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }
        ctx.missingSidebarTicks = 0
        ctx.idleSince = nil
        ctx.attentionSince = nil
        activeTasks[taskId] = ctx

        if ctx.task.phase == .needsAttention || ctx.task.phase == .verifying {
            await transitionTask(taskId, to: .running, message: "Conversation \(convId) is running")
            try? await scheduler.markSlotStatus(
                accountAlias: ctx.task.accountAlias,
                convId: convId,
                status: .busy
            )
        }
    }

    private func handleIdleConversation(taskId: String, convId: String, now: Date) async {
        guard var ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }
        ctx.missingSidebarTicks = 0
        ctx.attentionSince = nil
        if ctx.idleSince == nil {
            ctx.idleSince = now
        }
        activeTasks[taskId] = ctx

        if ctx.task.phase == .running || ctx.task.phase == .needsAttention {
            await transitionTask(taskId, to: .verifying, message: "Conversation idle; verifying CTP/1 receipt")
        }

        // Wait idleConfirmSec for non-atomic file writes / debounce to settle
        guard let idleSince = activeTasks[taskId]?.idleSince,
              now.timeIntervalSince(idleSince) >= config.idleConfirmSec else {
            return
        }

        guard let latestCtx = activeTasks[taskId], !latestCtx.task.phase.isTerminal else { return }

        // Check validated done.json first
        let receiptCheck = latestCtx.watcher.readValidatedReceipt()
        if case .valid(let receipt) = receiptCheck {
            await completeWithReceipt(taskId: taskId, receipt: receipt)
            return
        }

        let rejectionReason: String? = {
            switch receiptCheck {
            case .invalidJSON(let reason), .mismatch(let reason):
                return reason
            case .missing, .valid:
                return nil
            }
        }()

        let resultMarkdown = latestCtx.watcher.readResultMarkdown()

        // If we haven't nudged yet: send ONE self-contained nudge for missing/invalid done.json
        if !latestCtx.nudged {
            if let rejectionReason {
                await handleReceiptRejected(taskId: taskId, reason: rejectionReason)
            }
            var mutableCtx = latestCtx
            mutableCtx.nudged = true
            mutableCtx.nudgedAt = now
            activeTasks[taskId] = mutableCtx

            if mutableCtx.task.continueCount < config.maxContinueAttempts {
                let nudgePrompt = CTPWire.nudgeReceiptPrompt(
                    relDoneJson: mutableCtx.mailbox.relDoneJson,
                    relResultMd: mutableCtx.mailbox.relResultMd,
                    taskId: mutableCtx.task.taskId,
                    nonce: mutableCtx.task.nonce,
                    rejectionReason: rejectionReason
                )
                do {
                    let res = try await ax.continueConv(
                        convId: convId,
                        mountDir: mutableCtx.task.mountDir,
                        prompt: nudgePrompt,
                        model: mutableCtx.task.model
                    )
                    if var afterCtx = activeTasks[taskId], !afterCtx.task.phase.isTerminal {
                        afterCtx.task.continueCount += 1
                        afterCtx.task.updatedAt = Date()
                        if res.sent {
                            afterCtx.idleSince = nil
                        }
                        activeTasks[taskId] = afterCtx
                        try? await store.saveTask(afterCtx.task)
                        let nudgeEventId = try? await store.appendTaskEvent(TaskEventRecord(
                            taskId: taskId,
                            eventType: "task.nudge",
                            message: "Sent CTP/1 nudge for missing done.json"
                        ))
                        emitEvent(CDPEvent(
                            event: "task.progress",
                            taskId: taskId,
                            payload: Self.attachEventId(.object([
                                "type": .string("nudge"),
                                "message": .string("Sent CTP/1 nudge for missing done.json"),
                            ]), eventId: nudgeEventId)
                        ))
                        if res.sent {
                            await transitionTask(taskId, to: .running, message: "Waiting for done.json after nudge")
                            return
                        }
                    }
                } catch {
                    let castorErr = Self.asCastorError(error)
                    // MAYBE_SENT never retries
                    if castorErr.code == .maybeSent {
                        await transitionTask(
                            taskId,
                            to: .failed,
                            error: castorErr,
                            message: "Nudge returned MAYBE_SENT; aborting without retry",
                            releaseSlot: false
                        )
                        try? await scheduler.markSlotStatus(
                            accountAlias: mutableCtx.task.accountAlias,
                            convId: convId,
                            status: .needsAttention
                        )
                        return
                    }
                    // If nudge failed with another error but result.md exists, gracefully fall back now
                    if let fallbackText = resultMarkdown {
                        await completeWithResultFallback(taskId: taskId, resultText: fallbackText)
                        return
                    }
                }
            }

            // If we could not nudge (e.g., maxContinueAttempts == 0 or sent == false) and result.md exists, fall back
            if let fallbackText = resultMarkdown {
                await completeWithResultFallback(taskId: taskId, resultText: fallbackText)
            }
            return
        }

        // Already nudged once and conversation is idle again:
        if let fallbackText = resultMarkdown {
            await completeWithResultFallback(taskId: taskId, resultText: fallbackText)
            return
        }

        // Neither valid done.json nor result.md after nudge + grace period
        let nudgeAnchor = latestCtx.nudgedAt ?? idleSince
        if now.timeIntervalSince(nudgeAnchor) >= config.nudgeGraceSec {
            let finalCheck = latestCtx.watcher.readValidatedReceipt()
            let err: CastorError
            switch finalCheck {
            case .invalidJSON(let reason), .mismatch(let reason):
                err = CastorError(
                    code: .convUnhealthy,
                    message: "Conversation \(convId) became idle with invalid done.json after nudge: \(reason)",
                    retryable: false,
                    remediation: "Inspect \(latestCtx.mailbox.doneURL.path) or run the task again."
                )
            case .missing, .valid:
                err = CastorError(
                    code: .convUnhealthy,
                    message: "Conversation \(convId) became idle without done.json or result.md after nudge",
                    retryable: false,
                    remediation: "Run `castor doctor` to verify ~/.gemini/config/skills/castor-worker/SKILL.md is installed, or check the Gemini chat."
                )
            }
            await transitionTask(taskId, to: .failed, error: err, message: err.message, releaseSlot: true)
        }
    }

    // MARK: - Mailbox Watcher Callbacks

    private func makeWatcher(taskId: String, nonce: String, mailboxDir: URL) -> MailboxWatcher {
        MailboxWatcher(
            mailboxDir: mailboxDir,
            taskId: taskId,
            nonce: nonce,
            debounceSec: config.mailboxDebounceSec,
            fallbackPollSec: config.mailboxPollIntervalSec,
            onEvent: { [weak self] entry in
                Task { [weak self] in
                    await self?.handleMailboxEvent(taskId: taskId, entry: entry)
                }
            },
            onReceipt: { [weak self] receipt in
                Task { [weak self] in
                    await self?.completeWithReceipt(taskId: taskId, receipt: receipt)
                }
            },
            onReceiptRejected: { [weak self] reason in
                Task { [weak self] in
                    await self?.handleReceiptRejected(taskId: taskId, reason: reason)
                }
            }
        )
    }

    private func handleMailboxEvent(taskId: String, entry: CTPEventEntry) async {
        guard var ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }

        var payloadDict: [String: JSONValue] = [
            "type": .string(entry.type.rawValue),
            "message": .string(entry.message),
        ]
        if let step = entry.step {
            payloadDict["step"] = .string(step)
        }
        if let pct = entry.pct {
            payloadDict["pct"] = .int(Int64(pct))
        }
        if let blocker = entry.blocked, let encoded = try? JSONValue.encodeToValue(blocker) {
            payloadDict["blocked"] = encoded
        }
        if entry.type == .blocked {
            payloadDict["needs_attention"] = .bool(true)
        }

        if entry.type != .heartbeat {
            let trimmed = entry.message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let liveSummary = entry.pct.map { "[\($0)%] \(trimmed)" } ?? trimmed
                ctx.task.summary = liveSummary
                ctx.task.updatedAt = Date()
                activeTasks[taskId] = ctx
                try? await store.saveTask(ctx.task)
            }
        }

        let record = TaskEventRecord(
            taskId: taskId,
            ts: entry.ts,
            eventType: "ctp.\(entry.type.rawValue)",
            message: entry.message,
            payload: .object(payloadDict)
        )
        let eventId = try? await store.appendTaskEvent(record)

        emitEvent(CDPEvent(
            event: "task.progress",
            taskId: taskId,
            payload: Self.attachEventId(.object(payloadDict), eventId: eventId)
        ))
    }

    private func handleReceiptRejected(taskId: String, reason: String) async {
        guard let ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }

        let record = TaskEventRecord(
            taskId: taskId,
            ts: Date(),
            eventType: "ctp.receipt_rejected",
            message: reason,
            payload: .object(["reason": .string(reason)])
        )
        _ = try? await store.appendTaskEvent(record)

        emitEvent(CDPEvent(
            event: "task.receipt_rejected",
            taskId: taskId,
            payload: .object(["reason": .string(reason)])
        ))
    }

    private func completeWithReceipt(taskId: String, receipt: CTPDoneReceipt) async {
        guard let ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }

        let targetPhase: TaskPhase
        switch receipt.status {
        case .ok:
            targetPhase = .done
        case .partial:
            targetPhase = .partial
        case .blocked, .needsInput:
            targetPhase = .blocked
        }

        if let receiptVal = try? JSONValue.encodeToValue(receipt) {
            emitEvent(CDPEvent(
                event: "task.receipt",
                taskId: taskId,
                payload: receiptVal
            ))
        }

        var resolvedSummary = receipt.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedSummary.isEmpty {
            if let resultText = ctx.watcher.readResultMarkdown() {
                let firstLine = resultText
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty })
                resolvedSummary = firstLine.map { String($0.prefix(240)) } ?? "Completed"
            } else {
                resolvedSummary = "Completed"
            }
        }

        await transitionTask(
            taskId,
            to: targetPhase,
            summary: resolvedSummary,
            protocolFallback: false,
            blocked: receipt.blocked,
            message: resolvedSummary,
            releaseSlot: true
        )
    }

    private func completeWithResultFallback(taskId: String, resultText: String) async {
        guard let ctx = activeTasks[taskId], !ctx.task.phase.isTerminal else { return }

        let firstLine = resultText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Completed via result.md fallback"
        let summary = String(firstLine.prefix(240))

        await transitionTask(
            taskId,
            to: .done,
            summary: summary,
            protocolFallback: true,
            message: "Completed via result.md fallback (done.json omitted)",
            releaseSlot: true
        )
    }

    // MARK: - Watchdog

    public func recordSlowAxObservation(durationMs: Double, timedOut: Bool = false) async {
        await recordAxMetric(op: "ax_probe", durationMs: durationMs, ok: !timedOut, timedOut: timedOut)
    }

    private func recordAxMetric(op: String, durationMs: Double, ok: Bool, timedOut: Bool) async {
        let sample = MetricSample(
            ts: Date(),
            op: op,
            durationMs: durationMs,
            ok: ok,
            timedOut: timedOut
        )
        try? await store.recordMetric(sample)

        if timedOut || durationMs >= config.slowAxThresholdMs {
            consecutiveSlowAxCount += 1
        } else if ok {
            consecutiveSlowAxCount = 0
        }
    }

    public func runWatchdogTick() async {
        let sys = await ax.systemState()

        if !watchdogInitialized {
            wasScreenLocked = sys.screenLocked
            wasGeminiRunning = sys.geminiRunning
            watchdogInitialized = true
        }

        // 1. Screen lock transitions
        if sys.screenLocked != wasScreenLocked {
            wasScreenLocked = sys.screenLocked
            emitEvent(CDPEvent(
                event: "daemon.watchdog",
                taskId: nil,
                payload: .object([
                    "kind": .string(sys.screenLocked ? "screen_locked" : "screen_unlocked"),
                ])
            ))
        }

        // 2. Manual Gemini quit detection (geminiRunning transitioned true -> false outside daemon restart)
        if wasGeminiRunning && !sys.geminiRunning && !isRestartingGemini {
            wasGeminiRunning = false
            emitEvent(CDPEvent(
                event: "daemon.watchdog",
                taskId: nil,
                payload: .object([
                    "kind": .string("gemini_quit_detected"),
                    "active_tasks": .int(Int64(activeTasks.count)),
                ])
            ))
            // Do NOT auto-relaunch when the user manually quit Gemini.app
            return
        } else if sys.geminiRunning {
            wasGeminiRunning = true
        }

        // Do not attempt GC or restarts when Gemini isn't running or screen/display is locked/asleep
        guard sys.geminiRunning, !sys.screenLocked, !sys.displayAsleep, !isRestartingGemini else {
            return
        }

        if config.autoGcEnabled {
            let now = Date()
            let fullGcDue = now.timeIntervalSince(lastAutoGcAt) >= config.autoGcIntervalSec
            if fullGcDue {
                lastAutoGcAt = now
            }
            if let gcRes = try? await scheduler.autoPrunePool(
                keepPerMount: config.autoGcKeepPerMount,
                retiredOnly: !fullGcDue,
                maxDeleteAttempts: config.maxDeleteAttempts,
                accountAlias: sys.activeUserAlias,
                now: now
            ), !gcRes.deletedConvIds.isEmpty || !gcRes.pendingConvIds.isEmpty {
                if !gcRes.deletedConvIds.isEmpty {
                    emitEvent(CDPEvent(
                        event: "daemon.watchdog",
                        taskId: nil,
                        payload: .object([
                            "kind": .string("slot_gc_pruned"),
                            "deleted_count": .int(Int64(gcRes.deletedConvIds.count)),
                            "deleted_conv_ids": .array(gcRes.deletedConvIds.map { .string($0) }),
                            "pending_count": .int(Int64(gcRes.pendingConvIds.count)),
                        ])
                    ))
                }
            }
        }

        let isForcedSlow = consecutiveSlowAxCount >= config.slowAxConsecutiveCount
        let isHighRss = (sys.geminiRssBytes ?? 0) >= config.maxGeminiRssBytes
        let isLongUptime = (sys.geminiUptimeSec ?? 0) >= config.maxGeminiUptimeSec

        guard isForcedSlow || isHighRss || isLongUptime else {
            return
        }

        let reason: String
        if isForcedSlow {
            reason = "slow_ax"
        } else if isHighRss {
            reason = "high_rss"
        } else {
            reason = "long_uptime"
        }

        let draft = try? await ax.inspectComposerDraft(includeText: true)

        if !isForcedSlow {
            // Preventive restart: ALWAYS skip if user has an unsent composer draft!
            if draft?.hasDraft == true {
                emitEvent(CDPEvent(
                    event: "daemon.watchdog",
                    taskId: nil,
                    payload: .object([
                        "kind": .string("restart_skipped_draft"),
                        "reason": .string(reason),
                        "draft_length": .int(Int64(draft?.draftLength ?? 0)),
                    ])
                ))
                return
            }
        } else if draft?.hasDraft == true {
            // Forced slow restart: back up composer draft with 0600 permissions before restarting
            if let backupURL = backupComposerDraft(draft?.draftText ?? "") {
                emitEvent(CDPEvent(
                    event: "daemon.watchdog",
                    taskId: nil,
                    payload: .object([
                        "kind": .string("draft_backed_up"),
                        "reason": .string(reason),
                        "path": .string(backupURL.path),
                    ])
                ))
            }
        }

        isRestartingGemini = true
        defer { isRestartingGemini = false }

        emitEvent(CDPEvent(
            event: "daemon.watchdog",
            taskId: nil,
            payload: .object([
                "kind": .string("gemini_restarting"),
                "reason": .string(reason),
                "forced": .bool(isForcedSlow),
            ])
        ))

        do {
            try await ax.restartGeminiApp()
            consecutiveSlowAxCount = 0
            wasGeminiRunning = true
        } catch {
            emitEvent(CDPEvent(
                event: "daemon.watchdog",
                taskId: nil,
                payload: .object([
                    "kind": .string("gemini_restart_failed"),
                    "reason": .string(reason),
                    "error": .string(error.localizedDescription),
                ])
            ))
            return
        }

        emitEvent(CDPEvent(
            event: "daemon.watchdog",
            taskId: nil,
            payload: .object([
                "kind": .string("gemini_restarted"),
                "reason": .string(reason),
            ])
        ))

        // Resume busy tasks after restart (bounded by maxContinueAttempts, never retrying MAYBE_SENT)
        let activeIds = Array(activeTasks.keys)
        for taskId in activeIds {
            guard let ctx = activeTasks[taskId],
                  !ctx.task.phase.isTerminal,
                  let convId = ctx.task.convId else {
                continue
            }
            guard ctx.task.continueCount < config.maxContinueAttempts else {
                let err = CastorError(
                    code: .convUnhealthy,
                    message: "Exceeded max continue attempts (\(config.maxContinueAttempts)) after Gemini restart"
                )
                await transitionTask(taskId, to: .failed, error: err, message: err.message, releaseSlot: true)
                continue
            }

            let resumePrompt = CTPWire.dispatchPrompt(
                relTaskJson: ctx.mailbox.relTaskJson,
                nonce: ctx.task.nonce,
                isFollowup: false
            )
            do {
                _ = try await ax.continueConv(
                    convId: convId,
                    mountDir: ctx.task.mountDir,
                    prompt: resumePrompt,
                    model: ctx.task.model
                )
                if var updated = activeTasks[taskId], !updated.task.phase.isTerminal {
                    updated.task.continueCount += 1
                    updated.task.updatedAt = Date()
                    updated.idleSince = nil
                    activeTasks[taskId] = updated
                    try? await store.saveTask(updated.task)
                    let resumeEventId = try? await store.appendTaskEvent(TaskEventRecord(
                        taskId: taskId,
                        eventType: "task.resumed_after_restart",
                        message: "Resumed task on \(convId) after Gemini restart"
                    ))
                    emitEvent(CDPEvent(
                        event: "task.progress",
                        taskId: taskId,
                        payload: Self.attachEventId(.object([
                            "type": .string("resumed_after_restart"),
                            "conv_id": .string(convId),
                        ]), eventId: resumeEventId)
                    ))
                }
            } catch {
                let castorErr = Self.asCastorError(error)
                if castorErr.code == .maybeSent {
                    await transitionTask(
                        taskId,
                        to: .failed,
                        error: castorErr,
                        message: "Post-restart resume returned MAYBE_SENT; not retrying",
                        releaseSlot: false
                    )
                }
            }
        }
    }

    private func backupComposerDraft(_ text: String) -> URL? {
        let dir = config.draftBackupDir ?? CastorPaths.homeDir().appendingPathComponent("draft-backups", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let fileURL = dir.appendingPathComponent("draft-\(stamp)-\(Self.generateNonce().prefix(6)).txt", isDirectory: false)
            try Data(text.utf8).write(to: fileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return fileURL
        } catch {
            return nil
        }
    }

    // MARK: - FSM Transition & Helpers

    private func loadActiveOrStoredTask(_ taskId: String) async throws -> TaskRecord? {
        if let active = activeTasks[taskId]?.task {
            return active
        }
        return try await store.loadTask(taskId: taskId)
    }

    private func latestTaskRecord(_ taskId: String, fallback: TaskRecord) async -> TaskRecord {
        if let active = activeTasks[taskId]?.task {
            return active
        }
        if let loaded = try? await store.loadTask(taskId: taskId) {
            return loaded
        }
        return fallback
    }

    private func transitionTask(
        _ taskId: String,
        to nextPhase: TaskPhase,
        summary: String? = nil,
        error: CastorError? = nil,
        protocolFallback: Bool? = nil,
        blocked: CTPBlocker? = nil,
        message: String,
        releaseSlot: Bool = false,
        reserveOverrideSec: TimeInterval? = nil
    ) async {
        var task: TaskRecord
        if let ctx = activeTasks[taskId] {
            task = ctx.task
        } else if let loaded = try? await store.loadTask(taskId: taskId) {
            task = loaded
        } else {
            return
        }

        guard task.phase.canTransition(to: nextPhase) else {
            return
        }

        let now = Date()
        task.phase = nextPhase
        task.updatedAt = now
        if let summary { task.summary = summary }
        if let error { task.error = error }
        if let protocolFallback { task.protocolFallback = protocolFallback }
        if nextPhase.isTerminal {
            task.finishedAt = now
        }

        if var ctx = activeTasks[taskId] {
            ctx.task = task
            activeTasks[taskId] = ctx
        }

        try? await store.saveTask(task)
        await recordTaskStateChange(task, message: message, blocked: blocked)

        if nextPhase.isTerminal {
            if let ctx = activeTasks.removeValue(forKey: taskId) {
                ctx.watcher.stop()
            }
            if releaseSlot, let convId = task.convId {
                await finalizeSlotAfterTask(
                    task: task,
                    convId: convId,
                    reserveOverrideSec: reserveOverrideSec,
                    now: now
                )
            }
        }
    }

    private func finalizeSlotAfterTask(
        task: TaskRecord,
        convId: String,
        reserveOverrideSec: TimeInterval?,
        now: Date
    ) async {
        let shouldRetireEphemeral = task.ephemeral && task.phase != .blocked
        let currentSlot = try? await store.loadSlot(accountAlias: task.accountAlias, convId: convId)
        let exceededMaxTurns = config.maxSlotTurns > 0 && (currentSlot?.turns ?? 0) >= config.maxSlotTurns && task.phase != .blocked

        if shouldRetireEphemeral || exceededMaxTurns {
            let reason = shouldRetireEphemeral ? "ephemeral" : "max_turns"
            try? await scheduler.retireSlot(
                accountAlias: task.accountAlias,
                convId: convId,
                outcome: task.phase.rawValue,
                now: now
            )
            emitEvent(CDPEvent(
                event: "daemon.watchdog",
                taskId: nil,
                payload: .object([
                    "kind": .string("slot_retired"),
                    "conv_id": .string(convId),
                    "reason": .string(reason),
                ])
            ))
            scheduleRetiredSlotCleanup(accountAlias: task.accountAlias, convId: convId, reason: reason)
        } else {
            try? await scheduler.releaseSlot(
                accountAlias: task.accountAlias,
                convId: convId,
                outcome: task.phase.rawValue,
                reserveDurationSec: reserveOverrideSec ?? config.reserveDurationSec,
                now: now
            )
        }
    }

    private func scheduleRetiredSlotCleanup(accountAlias: String, convId: String, reason: String) {
        let cleanupId = UUID()
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.performRetiredSlotCleanup(
                cleanupId: cleanupId,
                accountAlias: accountAlias,
                convId: convId,
                reason: reason
            )
        }
        cleanupTasks[cleanupId] = task
    }

    private func performRetiredSlotCleanup(
        cleanupId: UUID,
        accountAlias: String,
        convId: String,
        reason: String
    ) async {
        defer { cleanupTasks.removeValue(forKey: cleanupId) }

        let deadline = Date().addingTimeInterval(max(0.0, config.ephemeralCleanupMaxWaitSec))
        let pollNs = max(20_000_000, UInt64(config.ephemeralCleanupPollIntervalSec * 1_000_000_000))

        while !Task.isCancelled {
            let snapshot = (try? await ax.sidebarSnapshot()) ?? []
            if let item = snapshot.first(where: { $0.convId == convId }) {
                if !item.isBusy && !item.needsAttention {
                    break
                }
            } else {
                // Conversation not visible or already removed; break immediately so autoPrunePool reconciles it.
                break
            }
            if Date() >= deadline {
                break
            }
            try? await Task.sleep(nanoseconds: pollNs)
        }

        guard !Task.isCancelled else { return }

        if let res = try? await scheduler.autoPrunePool(
            keepPerMount: config.autoGcKeepPerMount,
            retiredOnly: true,
            maxDeleteAttempts: config.maxDeleteAttempts,
            accountAlias: accountAlias,
            now: Date()
        ), res.deletedConvIds.contains(convId) {
            emitEvent(CDPEvent(
                event: "daemon.watchdog",
                taskId: nil,
                payload: .object([
                    "kind": .string("slot_gc_deleted"),
                    "conv_id": .string(convId),
                    "reason": .string(reason),
                ])
            ))
        }
    }

    private static func makeTaskStatePayload(
        _ task: TaskRecord,
        blocked: CTPBlocker? = nil
    ) -> JSONValue {
        var payload: [String: JSONValue] = [
            "phase": .string(task.phase.rawValue),
            "protocol_fallback": .bool(task.protocolFallback),
        ]
        if let convId = task.convId {
            payload["conv_id"] = .string(convId)
        }
        if let summary = task.summary {
            payload["summary"] = .string(summary)
        }
        if let error = task.error, let errVal = try? JSONValue.encodeToValue(error) {
            payload["error"] = errVal
        }
        if let blocked, let blockedVal = try? JSONValue.encodeToValue(blocked) {
            payload["blocked"] = blockedVal
        }
        return .object(payload)
    }

    private static func makeTaskStateEvent(
        _ task: TaskRecord,
        blocked: CTPBlocker? = nil
    ) -> CDPEvent {
        CDPEvent(
            event: "task.state",
            taskId: task.taskId,
            payload: makeTaskStatePayload(task, blocked: blocked)
        )
    }

    private static func attachEventId(_ payload: JSONValue, eventId: Int64?) -> JSONValue {
        guard let eventId, case .object(var dict) = payload else {
            return payload
        }
        dict["event_id"] = .int(eventId)
        return .object(dict)
    }

    private func recordTaskStateChange(
        _ task: TaskRecord,
        message: String,
        blocked: CTPBlocker? = nil
    ) async {
        let payload = Self.makeTaskStatePayload(task, blocked: blocked)

        let eventId = try? await store.appendTaskEvent(TaskEventRecord(
            taskId: task.taskId,
            ts: task.updatedAt,
            eventType: "phase.\(task.phase.rawValue)",
            message: message,
            payload: payload
        ))

        emitEvent(CDPEvent(
            event: "task.state",
            taskId: task.taskId,
            payload: Self.attachEventId(payload, eventId: eventId)
        ))
    }

    private func validateSystemReady(_ sys: AXSystemState) throws {
        if !sys.tccTrusted {
            throw CastorError(
                code: .tccDenied,
                message: "Accessibility (TCC) permission not granted",
                remediation: "Grant Accessibility permission to castor in System Settings -> Privacy & Security -> Accessibility"
            )
        }
        if !sys.geminiInstalled {
            throw CastorError(
                code: .geminiNotInstalled,
                message: "Gemini.app is not installed",
                remediation: "Install /Applications/Gemini.app"
            )
        }
        if sys.screenLocked {
            throw CastorError(
                code: .screenLocked,
                message: "macOS screen is locked",
                retryable: true,
                remediation: "Unlock the screen and retry"
            )
        }
        if sys.displayAsleep {
            throw CastorError(
                code: .displayAsleep,
                message: "macOS display is asleep",
                retryable: true,
                remediation: "Wake the display and retry"
            )
        }
        if !sys.geminiRunning {
            throw CastorError(
                code: .geminiNotRunning,
                message: "Gemini.app is not running",
                retryable: true,
                remediation: "Launch Gemini.app and retry"
            )
        }
    }

    private static func asCastorError(_ error: Error) -> CastorError {
        if let castorErr = error as? CastorError {
            return castorErr
        }
        return CastorError(code: .internalError, message: error.localizedDescription)
    }

    private static func generateTaskId() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        let stamp = formatter.string(from: Date())
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        return "\(stamp)-\(suffix)"
    }

    private static func generateNonce() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
    }
}
