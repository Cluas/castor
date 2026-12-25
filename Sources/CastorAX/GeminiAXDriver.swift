import AppKit
import ApplicationServices
import CastorProtocol
import Foundation

public enum AXOperationPriority: Int, Sendable, Comparable {
    case low = 0
    case high = 1

    public static func < (lhs: AXOperationPriority, rhs: AXOperationPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Serializes AX operations with strict HIGH-before-LOW priority dequeuing and FIFO ordering within each tier.
public actor AXPriorityScheduler {
    private enum WaiterContinuation {
        case throwing(CheckedContinuation<Void, Error>)
        case nonThrowing(CheckedContinuation<Void, Never>)

        func resumeSuccess() {
            switch self {
            case .throwing(let c): c.resume()
            case .nonThrowing(let c): c.resume()
            }
        }

        func resumeCancelled() {
            switch self {
            case .throwing(let c):
                c.resume(throwing: CastorError(
                    code: .cancelled,
                    message: "AX operation cancelled while queued",
                    retryable: true
                ))
            case .nonThrowing(let c):
                c.resume()
            }
        }
    }

    private struct Waiter {
        let id: UInt64
        let continuation: WaiterContinuation
    }

    private var isBusy = false
    private var nextWaiterId: UInt64 = 1
    private var highWaiters: [Waiter] = []
    private var lowWaiters: [Waiter] = []

    public init() {}

    public func schedule<T: Sendable>(
        priority: AXOperationPriority,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire(priority: priority)
        defer { release() }
        return try await operation()
    }

    public func scheduleNonThrowing<T: Sendable>(
        priority: AXOperationPriority,
        operation: @Sendable () async -> T
    ) async -> T {
        await acquireNonThrowing(priority: priority)
        defer { release() }
        return await operation()
    }

    public var pendingCount: Int {
        highWaiters.count + lowWaiters.count
    }

    private func acquire(priority: AXOperationPriority) async throws {
        if Task.isCancelled {
            throw CastorError(
                code: .cancelled,
                message: "AX operation cancelled before start",
                retryable: true
            )
        }
        if !isBusy {
            isBusy = true
            return
        }
        let waiterId = nextWaiterId
        nextWaiterId += 1

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CastorError(
                        code: .cancelled,
                        message: "AX operation cancelled while queued",
                        retryable: true
                    ))
                    return
                }
                let waiter = Waiter(id: waiterId, continuation: .throwing(cont))
                switch priority {
                case .high:
                    highWaiters.append(waiter)
                case .low:
                    lowWaiters.append(waiter)
                }
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterId)
            }
        }
    }

    private func acquireNonThrowing(priority: AXOperationPriority) async {
        if !isBusy {
            isBusy = true
            return
        }
        let waiterId = nextWaiterId
        nextWaiterId += 1

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let waiter = Waiter(id: waiterId, continuation: .nonThrowing(cont))
            switch priority {
            case .high:
                highWaiters.append(waiter)
            case .low:
                lowWaiters.append(waiter)
            }
        }
    }

    private func cancelWaiter(id: UInt64) {
        if let idx = highWaiters.firstIndex(where: { $0.id == id }) {
            let removed = highWaiters.remove(at: idx)
            removed.continuation.resumeCancelled()
            return
        }
        if let idx = lowWaiters.firstIndex(where: { $0.id == id }) {
            let removed = lowWaiters.remove(at: idx)
            removed.continuation.resumeCancelled()
        }
    }

    private func release() {
        if !highWaiters.isEmpty {
            let next = highWaiters.removeFirst()
            next.continuation.resumeSuccess()
            return
        }
        if !lowWaiters.isEmpty {
            let next = lowWaiters.removeFirst()
            next.continuation.resumeSuccess()
            return
        }
        isBusy = false
    }
}

public final actor GeminiAXDriver: AXDriving {
    private let environment: [String: String]
    private let scheduler: AXPriorityScheduler
    private let axQueue: DispatchQueue

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
        self.scheduler = AXPriorityScheduler()
        self.axQueue = DispatchQueue(label: "dev.castor.ax.worker", qos: .userInitiated)
    }

    private func runAX<T: Sendable>(
        priority: AXOperationPriority,
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await scheduler.schedule(priority: priority) { [axQueue] in
            try await withCheckedThrowingContinuation { continuation in
                axQueue.async {
                    do {
                        continuation.resume(returning: try work())
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private func runAXNonThrowing<T: Sendable>(
        priority: AXOperationPriority,
        _ work: @escaping @Sendable () -> T
    ) async -> T {
        await scheduler.scheduleNonThrowing(priority: priority) { [axQueue] in
            await withCheckedContinuation { continuation in
                axQueue.async {
                    continuation.resume(returning: work())
                }
            }
        }
    }

    // MARK: - AXDriving (HIGH Priority)

    public func systemState() async -> AXSystemState {
        let env = environment
        return await runAXNonThrowing(priority: .high) {
            let trusted = AXPrimitives.checkAccessibilityTrustedForGemini()
            let installed = SystemWatchdog.isGeminiInstalled()
            let pid = SystemWatchdog.runningGeminiPID()
            let running = (pid != nil)
            let metrics = pid.flatMap { SystemWatchdog.processMetrics(pid: $0) }
            let locked = SystemWatchdog.isScreenLocked()
            let asleep = SystemWatchdog.isDisplayAsleep()
            let alias = AccountBookmarks.resolveActiveUserAlias(environment: env)
            let connected = AccountBookmarks.readAuthorizedConnectedFolders(
                activeUserAlias: alias,
                environment: env
            )
            return AXSystemState(
                tccTrusted: trusted,
                geminiInstalled: installed,
                geminiRunning: running,
                geminiPid: pid,
                geminiUptimeSec: metrics?.uptimeSec,
                geminiRssBytes: metrics?.rssBytes,
                screenLocked: locked,
                displayAsleep: asleep,
                activeUserAlias: alias,
                connectedFolders: connected
            )
        }
    }

    public func resolveMount(targetDir: String) async throws -> MountResolveResult {
        let trimmed = targetDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "targetDir must not be empty")
        }
        return AccountBookmarks.resolveMount(targetDir: trimmed, environment: environment)
    }

    public func sidebarSnapshot() async throws -> [SidebarConvSnapshot] {
        try await runAX(priority: .high) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            let snapshot = AXPrimitives.captureDesktopSnapshot(
                geminiPID: geminiPID,
                axApp: axApp,
                mw: AXPrimitives.getMainWindow(axApp)
            )
            defer {
                AXPrimitives.restoreDesktopIfFocusStolen(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
            }
            guard AXPrimitives.ensureSidebarVisible(axApp),
                  let mw = AXPrimitives.getMainWindow(axApp) else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口或侧边栏")
            }
            let items = AXPrimitives.listSidebarConversations(mw)
            let hasStop = AXPrimitives.axFindInContent(mw, maxDepth: 18, pred: {
                AXPrimitives.axString($0, "AXIdentifier") == "stop_button"
            }) != nil
            return items.map { item in
                let sel = AXPrimitives.isElementOrRowSelected(item.element)
                let isSelected = sel.btnSelected || sel.btnValueSelected || sel.parentRowSelected
                let sidebarBusy = AXPrimitives.isSidebarItemBusy(item.desc)
                let needsAttention = AXPrimitives.isSidebarItemNeedsAttention(item.desc)
                return SidebarConvSnapshot(
                    convId: item.id,
                    titleDesc: item.desc,
                    isBusy: sidebarBusy || (isSelected && hasStop),
                    needsAttention: needsAttention,
                    isSelected: isSelected
                )
            }
        }
    }

    public func stopConv(convId: String, waitSec: Double) async throws -> Bool {
        let targetConvId = convId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetConvId.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "convId must not be empty")
        }
        let effectiveWait = waitSec > 0 ? waitSec : 10.0

        return try await runAX(priority: .high) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            let snapshot = AXPrimitives.captureDesktopSnapshot(
                geminiPID: geminiPID,
                axApp: axApp,
                mw: AXPrimitives.getMainWindow(axApp)
            )
            defer {
                AXPrimitives.restoreDesktopIfFocusStolen(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
            }
            guard AXPrimitives.ensureSidebarVisible(axApp),
                  AXPrimitives.getMainWindow(axApp) != nil else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口或侧边栏，无法停止会话")
            }

            let search = AXPrimitives.findSidebarConversationWithScroll(axApp, convId: targetConvId)
            defer {
                _ = AXPrimitives.restoreSidebarScrollPosition(
                    axApp,
                    scrollBefore: search.scrollBefore,
                    didScroll: search.scrolled
                )
            }

            guard let foundItem = search.item else {
                throw CastorError(
                    code: .convLost,
                    message: "侧边栏未找到会话 \(targetConvId)，无法停止",
                    retryable: false
                )
            }

            let btnNow = foundItem.element
            let sel0 = AXPrimitives.isElementOrRowSelected(btnNow)
            if !(sel0.btnSelected || sel0.btnValueSelected || sel0.parentRowSelected) {
                AXPrimitives.axPress(btnNow)
                let selected = AXPrimitives.waitUntil(timeoutSec: AXTuning.convSwitchTimeoutSec) {
                    guard let mw = AXPrimitives.getMainWindow(axApp),
                          let current = AXPrimitives.findSidebarConversationById(mw, convId: targetConvId) else {
                        return false
                    }
                    let state = AXPrimitives.isElementOrRowSelected(current.element)
                    return state.btnSelected || state.btnValueSelected || state.parentRowSelected
                }
                guard selected else {
                    throw CastorError(
                        code: .convUnhealthy,
                        message: "未确认已切到目标会话 \(targetConvId)",
                        retryable: true
                    )
                }
            }

            guard let mw = AXPrimitives.getMainWindow(axApp) else {
                throw Self.windowUnavailableError("切换会话后主窗口句柄失效")
            }

            let stopDepth = 18
            let stopBtn = AXPrimitives.axFindInContent(mw, maxDepth: stopDepth, pred: {
                AXPrimitives.axString($0, "AXIdentifier") == "stop_button"
            })
            let descBefore = AXPrimitives.axString(btnNow, kAXDescriptionAttribute)
            if stopBtn == nil && !AXPrimitives.isSidebarItemBusy(descBefore) {
                return true
            }
            if let sbtn = stopBtn {
                let perr = AXPrimitives.axPress(sbtn)
                if perr != .success {
                    throw CastorError(
                        code: .internalError,
                        message: "点击 stop_button 失败（AXError \(perr.rawValue)）",
                        retryable: true
                    )
                }
            }

            return AXPrimitives.waitUntil(timeoutSec: effectiveWait, intervalMs: 200) {
                guard let wNow = AXPrimitives.getMainWindow(axApp) else { return false }
                let hasStopNow = AXPrimitives.axFindInContent(wNow, maxDepth: stopDepth, pred: {
                    AXPrimitives.axString($0, "AXIdentifier") == "stop_button"
                }) != nil
                let descNow = AXPrimitives.axString(btnNow, kAXDescriptionAttribute)
                return !hasStopNow && !AXPrimitives.isSidebarItemBusy(descNow)
            }
        }
    }

    public func allowToolOrBackupConfirmation(convId: String) async throws -> AXAttentionActionResult {
        let targetConvId = convId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetConvId.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "convId must not be empty")
        }

        return try await runAX(priority: .high) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            let snapshot = AXPrimitives.captureDesktopSnapshot(
                geminiPID: geminiPID,
                axApp: axApp,
                mw: AXPrimitives.getMainWindow(axApp)
            )
            defer {
                AXPrimitives.restoreDesktopIfFocusStolen(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
            }
            guard AXPrimitives.ensureSidebarVisible(axApp),
                  AXPrimitives.getMainWindow(axApp) != nil else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口或侧边栏")
            }

            let search = AXPrimitives.findSidebarConversationWithScroll(axApp, convId: targetConvId)
            defer {
                _ = AXPrimitives.restoreSidebarScrollPosition(
                    axApp,
                    scrollBefore: search.scrollBefore,
                    didScroll: search.scrolled
                )
            }

            guard let item = search.item else {
                throw CastorError(
                    code: .convLost,
                    message: "侧边栏未找到会话 \(targetConvId)",
                    retryable: false
                )
            }

            let sel = AXPrimitives.isElementOrRowSelected(item.element)
            let alreadySelected = sel.btnSelected || sel.btnValueSelected || sel.parentRowSelected
            if !alreadySelected {
                AXPrimitives.axPress(item.element)
                _ = AXPrimitives.waitUntil(timeoutSec: AXTuning.convSwitchTimeoutSec) {
                    guard let w = AXPrimitives.getMainWindow(axApp),
                          let cur = AXPrimitives.findSidebarConversationById(w, convId: targetConvId) else {
                        return false
                    }
                    let state = AXPrimitives.isElementOrRowSelected(cur.element)
                    return state.btnSelected || state.btnValueSelected || state.parentRowSelected
                }
                usleep(100_000)
            }

            guard let window = AXPrimitives.getMainWindow(axApp) else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口")
            }

            var toolAllowed: String? = AXPrimitives.allowToolConfirmation(window)
            var backupSkipped = false
            if toolAllowed == nil {
                backupSkipped = AXPrimitives.dismissBackupLimitCardIfPresent(axApp, waitTimeoutSec: 0.0)
            }
            if toolAllowed != nil || backupSkipped {
                usleep(150_000)
                if toolAllowed == nil, let w2 = AXPrimitives.getMainWindow(axApp) {
                    toolAllowed = AXPrimitives.allowToolConfirmation(w2)
                }
            }

            var stillNeedsAttention = false
            if let wNow = AXPrimitives.getMainWindow(axApp) {
                if AXPrimitives.findBackupLimitContinueButton(wNow) != nil {
                    stillNeedsAttention = true
                } else if let cur = AXPrimitives.findSidebarConversationById(wNow, convId: targetConvId) {
                    let descNeeds = AXPrimitives.isSidebarItemNeedsAttention(cur.desc)
                    stillNeedsAttention = descNeeds && toolAllowed == nil && !backupSkipped
                }
            }

            return AXAttentionActionResult(
                convId: targetConvId,
                toolAllowed: toolAllowed,
                backupSkipped: backupSkipped,
                stillNeedsAttention: stillNeedsAttention
            )
        }
    }

    public func inspectComposerDraft(includeText: Bool) async throws -> AXDraftInfo {
        try await runAX(priority: .high) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            guard let mw = AXPrimitives.getMainWindow(axApp) else {
                throw Self.windowUnavailableError("未找到 Gemini 主窗口")
            }
            let contentRoot = AXPrimitives.findContentContainer(mw) ?? mw
            let composer = AXPrimitives.findComposerTextArea(contentRoot) ??
                (!CFEqual(contentRoot, mw) ? AXPrimitives.findComposerTextArea(mw) : nil)
            let hasComposer = (composer != nil)
            let draftRaw = composer.map { AXPrimitives.axString($0, kAXValueAttribute) } ?? ""
            let draftTrimmed = draftRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasDraft = !draftTrimmed.isEmpty
            return AXDraftInfo(
                composerReady: hasComposer,
                hasDraft: hasDraft,
                draftLength: draftTrimmed.count,
                draftText: (includeText && hasDraft) ? draftRaw : nil
            )
        }
    }

    public func readModel() async throws -> String? {
        try await runAX(priority: .high) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            guard AXPrimitives.getMainWindow(axApp) != nil else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口，无法读取模型档位")
            }
            return AXPrimitives.readCurrentModelName(axApp)
        }
    }

    public func listModels() async throws -> AXModelsResult {
        try await runAX(priority: .high) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            guard AXPrimitives.getMainWindow(axApp) != nil else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口，无法获取模型列表")
            }
            let result = AXPrimitives.listAvailableModels(axApp)
            return AXModelsResult(models: result.models, currentModel: result.currentModel)
        }
    }

    // MARK: - AXDriving (LOW Priority)

    public func dispatch(
        dir: String,
        mountDir: String,
        prompt: String,
        model: String?,
        preferredConvIds: [String],
        excludedConvIds: [String],
        allowFolderMenu: Bool
    ) async throws -> AXDispatchResult {
        let trimmedDir = dir.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDir.isEmpty, !trimmedPrompt.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "dispatch requires non-empty dir and prompt")
        }
        let absDir = AccountBookmarks.canonicalPath(trimmedDir)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: absDir, isDirectory: &isDir), isDir.boolValue else {
            throw CastorError(code: .invalidArgs, message: "目标项目文件夹不存在：\(absDir)")
        }

        let env = environment
        let targetModel = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let excludedSet = Set(excludedConvIds)

        return try await runAX(priority: .low) {
            try Self.requireTCC()

            let connected = AccountBookmarks.readAuthorizedConnectedFolders(environment: env)
            let resolvedMount: String
            let trimmedMount = mountDir.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedMount.isEmpty {
                resolvedMount = AccountBookmarks.canonicalPath(trimmedMount)
            } else if let best = AccountBookmarks.findBestConnectedRoot(targetCanonical: absDir, roots: connected) {
                resolvedMount = best
            } else {
                throw CastorError(
                    code: .unmountedDir,
                    message: "目标目录 \(absDir) 不在任何已连接父目录内。",
                    retryable: false,
                    remediation: "请先在 Gemini「设置 -> 任务 -> 关联的文件夹」添加父目录，再执行 pool prepare。"
                )
            }

            let geminiPID = try Self.ensureGeminiRunning()
            let axApp = AXUIElementCreateApplication(geminiPID)
            let mw = try Self.ensureMainWindow(axApp, geminiPID: geminiPID)
            let dispatchSnapshot = AXPrimitives.captureDesktopSnapshot(geminiPID: geminiPID, axApp: axApp, mw: mw)
            defer {
                AXPrimitives.restoreDesktopIfFocusStolen(snapshot: dispatchSnapshot, geminiPID: geminiPID, axApp: axApp)
            }
            AXPrimitives.dismissStaleDialogs(axApp)

            let reuse = Self.selectReusableMountedConversation(
                axApp,
                mountCanonical: resolvedMount,
                preferredConvIds: preferredConvIds,
                excludedConvIds: excludedSet,
                maxUnregisteredScan: allowFolderMenu ? AXTuning.maxReuseScanCandidates : AXTuning.maxStrictReuseScanCandidates,
                environment: env
            )

            if reuse.ok, let cid = reuse.convId {
                let finalModel = try Self.applyModelIfRequested(axApp, targetModel: targetModel)
                let backupSkipped = try Self.inputAndSendPromptBackground(axApp, prompt: prompt)
                return AXDispatchResult(
                    convId: cid,
                    mountDir: resolvedMount,
                    mode: "reuse",
                    modelUsed: finalModel.isEmpty ? nil : finalModel,
                    backupSkipped: backupSkipped
                )
            }

            guard allowFolderMenu else {
                let allBusy = !preferredConvIds.isEmpty && reuse.preferredBusyCount > 0
                var details: [String: String] = [
                    "mount_dir": resolvedMount,
                    "pool_all_busy": allBusy ? "true" : "false",
                    "skipped_busy_count": "\(reuse.skippedBusyCount)",
                ]
                if !reuse.invalidRegisteredConvIds.isEmpty {
                    details["invalid_convs"] = reuse.invalidRegisteredConvIds.joined(separator: ",")
                }
                throw CastorError(
                    code: .poolExhausted,
                    message: reuse.error ?? "未找到可复用的空闲已挂载会话",
                    retryable: allBusy,
                    remediation: "请执行 pool prepare 预建会话槽位，或等待忙碌槽位空闲。",
                    details: details
                )
            }

            // Explicit new_menu path: capture desktop state and restore immediately after folder menu closes.
            let beforeIds = Set(AXPrimitives.listSidebarConversations(mw).map { $0.id })
            let snapshot = AXPrimitives.captureDesktopSnapshot(geminiPID: geminiPID, axApp: axApp, mw: mw)
            var restored = false
            func ensureRestored() {
                if !restored {
                    restored = true
                    _ = AXPrimitives.restoreDesktopAfterFolderMenu(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
                }
            }
            defer { ensureRestored() }

            let newTask = Self.startNewTask(
                axApp,
                mw,
                expectedMountCanonical: resolvedMount,
                authorizedFolders: connected
            )
            guard newTask.ok else {
                ensureRestored()
                throw CastorError(
                    code: .windowUnavailable,
                    message: "未能新建对话或切换到 Gemini 任务模式",
                    retryable: true
                )
            }

            let mountedDir: String
            if newTask.alreadyMounted {
                mountedDir = resolvedMount
                ensureRestored()
            } else {
                let conn = Self.connectFolderViaMenu(
                    axApp,
                    targetDir: absDir,
                    preferredMountDir: resolvedMount,
                    environment: env
                )
                ensureRestored()

                guard conn.ok else {
                    let code: CastorErrorCode = (conn.mode == "unconnected") ? .unmountedDir : .windowUnavailable
                    throw CastorError(
                        code: code,
                        message: conn.error ?? "连接项目文件夹失败",
                        retryable: code != .unmountedDir
                    )
                }
                mountedDir = conn.mountDir
            }

            let finalModel = try Self.applyModelIfRequested(axApp, targetModel: targetModel)
            let backupSkipped = try Self.inputAndSendPromptBackground(axApp, prompt: prompt)

            var newCid = ""
            _ = AXPrimitives.waitUntil(timeoutSec: 3.0, intervalMs: 120) {
                guard let w2 = AXPrimitives.getMainWindow(axApp) else { return false }
                if let added = AXPrimitives.listSidebarConversations(w2).first(where: { !beforeIds.contains($0.id) }) {
                    newCid = added.id
                    return true
                }
                return false
            }
            if newCid.isEmpty, let w2 = AXPrimitives.getMainWindow(axApp) {
                if let selItem = AXPrimitives.listSidebarConversations(w2).first(where: {
                    let s = AXPrimitives.isElementOrRowSelected($0.element)
                    return s.btnSelected || s.btnValueSelected || s.parentRowSelected
                }) {
                    newCid = selItem.id
                }
            }
            guard !newCid.isEmpty else {
                throw CastorError(
                    code: .convLost,
                    message: "任务已发送，但未在侧边栏识别到新建会话 ID",
                    retryable: false
                )
            }

            return AXDispatchResult(
                convId: newCid,
                mountDir: mountedDir,
                mode: "new_menu",
                modelUsed: finalModel.isEmpty ? nil : finalModel,
                backupSkipped: backupSkipped
            )
        }
    }

    public func continueConv(
        convId: String,
        mountDir: String,
        prompt: String,
        model: String?
    ) async throws -> AXContinueResult {
        let targetConvId = convId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMount = mountDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetConvId.isEmpty, !trimmedMount.isEmpty, !trimmedPrompt.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "continueConv requires non-empty convId, mountDir, and prompt")
        }

        let mountCanonical = AccountBookmarks.canonicalPath(trimmedMount)
        let targetModel = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let env = environment

        return try await runAX(priority: .low) {
            try Self.requireTCC()
            let geminiPID = try Self.requireRunningGemini()
            let axApp = AXUIElementCreateApplication(geminiPID)
            let snapshot = AXPrimitives.captureDesktopSnapshot(
                geminiPID: geminiPID,
                axApp: axApp,
                mw: AXPrimitives.getMainWindow(axApp)
            )
            defer {
                AXPrimitives.restoreDesktopIfFocusStolen(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
            }
            guard AXPrimitives.ensureSidebarVisible(axApp),
                  AXPrimitives.getMainWindow(axApp) != nil else {
                throw Self.windowUnavailableError("未能读取 Gemini 主窗口或侧边栏，无法续跑")
            }
            AXPrimitives.dismissStaleDialogs(axApp)

            let search = AXPrimitives.findSidebarConversationWithScroll(axApp, convId: targetConvId)
            defer {
                _ = AXPrimitives.restoreSidebarScrollPosition(
                    axApp,
                    scrollBefore: search.scrollBefore,
                    didScroll: search.scrolled
                )
            }

            guard let foundItem = search.item else {
                throw CastorError(
                    code: .convLost,
                    message: "防串话护栏拦截：侧边栏未找到本件租用的会话 \(targetConvId)",
                    retryable: false
                )
            }

            let btnNow = foundItem.element
            let descNow = AXPrimitives.axString(btnNow, kAXDescriptionAttribute)
            if AXPrimitives.isSidebarItemNeedsAttention(descNow) {
                return AXContinueResult(
                    convId: targetConvId,
                    sent: false,
                    alreadyInProgress: false,
                    needsAttention: true
                )
            }
            if AXPrimitives.isSidebarItemBusy(descNow) {
                return AXContinueResult(
                    convId: targetConvId,
                    sent: false,
                    alreadyInProgress: true,
                    needsAttention: false
                )
            }

            let allConnected = AccountBookmarks.readAuthorizedConnectedFolders(environment: env)
            let pressErr = AXPrimitives.axPress(btnNow)
            if pressErr != .success {
                let alreadySelected: Bool
                if let wNow = AXPrimitives.getMainWindow(axApp) {
                    alreadySelected = AXPrimitives.isSidebarConversationAlreadySelected(
                        btnNow,
                        convId: targetConvId,
                        window: wNow,
                        mountCanonical: mountCanonical,
                        allConnected: allConnected
                    )
                } else {
                    alreadySelected = false
                }
                if !alreadySelected {
                    throw CastorError(
                        code: .convUnhealthy,
                        message: "后台切换到会话 \(targetConvId) 失败（AXError \(pressErr.rawValue)）",
                        retryable: true
                    )
                }
            }

            let settled = AXPrimitives.waitUntil(timeoutSec: AXTuning.convSwitchTimeoutSec, intervalMs: 60) {
                guard let w2 = AXPrimitives.getMainWindow(axApp) else { return false }
                return AXPrimitives.findComposerTextArea(w2) != nil
            }
            guard settled else {
                throw CastorError(
                    code: .convUnhealthy,
                    message: "切换到会话 \(targetConvId) 后等待输入框就绪超时",
                    retryable: true
                )
            }
            usleep(120_000)

            guard let wCheck = AXPrimitives.getMainWindow(axApp) else {
                throw Self.windowUnavailableError("切换会话后主窗口句柄失效")
            }

            if AXPrimitives.axFindInContent(wCheck, maxDepth: 18, pred: {
                AXPrimitives.axString($0, "AXIdentifier") == "stop_button"
            }) != nil {
                return AXContinueResult(
                    convId: targetConvId,
                    sent: false,
                    alreadyInProgress: true,
                    needsAttention: false
                )
            }

            if AXPrimitives.findBackupLimitContinueButton(wCheck) != nil {
                if AXPrimitives.dismissBackupLimitCardIfPresent(axApp, waitTimeoutSec: 0.0) {
                    return AXContinueResult(
                        convId: targetConvId,
                        sent: false,
                        alreadyInProgress: true,
                        needsAttention: false,
                        backupSkipped: true
                    )
                }
            }

            if !AXPrimitives.conversationMatchesMountDir(wCheck, mountCanonical: mountCanonical, allConnected: allConnected) {
                throw CastorError(
                    code: .convUnhealthy,
                    message: "防串话护栏拦截：会话 \(targetConvId) 目录标签不匹配或非 Castor 自动化会话（\(mountCanonical)），拒绝发送续跑提示",
                    retryable: false
                )
            }

            if !AXPrimitives.isConversationIdleAndReady(wCheck) {
                throw CastorError(
                    code: .convUnhealthy,
                    message: "会话 \(targetConvId) 当前输入框不可用，无法发送续跑提示",
                    retryable: true
                )
            }

            let finalModel = try Self.applyModelIfRequested(axApp, targetModel: targetModel)
            let backupSkipped = try Self.inputAndSendPromptBackground(axApp, prompt: prompt)

            return AXContinueResult(
                convId: targetConvId,
                sent: true,
                alreadyInProgress: false,
                needsAttention: false,
                backupSkipped: backupSkipped,
                modelUsed: finalModel.isEmpty ? nil : finalModel
            )
        }
    }

    public func preparePoolSlot(dir: String) async throws -> AXPrepareResult {
        let trimmedDir = dir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDir.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "preparePoolSlot requires non-empty dir")
        }
        let absDir = AccountBookmarks.canonicalPath(trimmedDir)
        let env = environment

        return try await runAX(priority: .low) {
            try Self.requireTCC()
            let connected = AccountBookmarks.readAuthorizedConnectedFolders(environment: env)
            guard let bestRoot = AccountBookmarks.findBestConnectedRoot(targetCanonical: absDir, roots: connected) else {
                throw CastorError(
                    code: .unmountedDir,
                    message: "目录 \(absDir) 未在 Gemini 已连接目录中，请先在 Gemini 设置里添加后再建槽。",
                    retryable: false
                )
            }

            let geminiPID = try Self.ensureGeminiRunning()
            let axApp = AXUIElementCreateApplication(geminiPID)
            let mw = try Self.ensureMainWindow(axApp, geminiPID: geminiPID)
            let prepareSnapshot = AXPrimitives.captureDesktopSnapshot(geminiPID: geminiPID, axApp: axApp, mw: mw)
            defer {
                AXPrimitives.restoreDesktopIfFocusStolen(snapshot: prepareSnapshot, geminiPID: geminiPID, axApp: axApp)
            }
            AXPrimitives.dismissStaleDialogs(axApp)

            let beforeIds = Set(AXPrimitives.listSidebarConversations(mw).map { $0.id })
            let snapshot = AXPrimitives.captureDesktopSnapshot(geminiPID: geminiPID, axApp: axApp, mw: mw)
            var restored = false
            func ensureRestored() {
                if !restored {
                    restored = true
                    _ = AXPrimitives.restoreDesktopAfterFolderMenu(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
                }
            }
            defer { ensureRestored() }

            let newTask = Self.startNewTask(
                axApp,
                mw,
                expectedMountCanonical: bestRoot,
                authorizedFolders: connected
            )
            guard newTask.ok else {
                ensureRestored()
                throw CastorError(
                    code: .windowUnavailable,
                    message: "未能新建对话或切换到任务模式",
                    retryable: true
                )
            }

            if newTask.alreadyMounted {
                ensureRestored()
            } else {
                let conn = Self.connectFolderViaMenu(
                    axApp,
                    targetDir: bestRoot,
                    preferredMountDir: bestRoot,
                    environment: env
                )
                ensureRestored()

                guard conn.ok else {
                    let code: CastorErrorCode = (conn.mode == "unconnected") ? .unmountedDir : .windowUnavailable
                    throw CastorError(
                        code: code,
                        message: conn.error ?? "挂载父目录失败",
                        retryable: code != .unmountedDir
                    )
                }
            }

            let initPrompt = "[castor-pool] 初始化后台复用会话槽位（mount=\(bestRoot)），请只回复 OK，不要修改任何文件。"
            _ = try Self.inputAndSendPromptBackground(axApp, prompt: initPrompt)

            var newConvId = ""
            _ = AXPrimitives.waitUntil(timeoutSec: 5.0, intervalMs: 120) {
                guard let w2 = AXPrimitives.getMainWindow(axApp) else { return false }
                let items = AXPrimitives.listSidebarConversations(w2)
                if let added = items.first(where: { !beforeIds.contains($0.id) }) {
                    newConvId = added.id
                    return true
                }
                return false
            }

            guard !newConvId.isEmpty else {
                throw CastorError(
                    code: .convLost,
                    message: "预建槽位已发送初始化消息，但未能在侧边栏捕获新会话 ID",
                    retryable: true
                )
            }

            let idleWaitSec: Double = {
                if let raw = env[GeminiConstants.envPrepareIdleWaitSec],
                   let val = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                   val >= 0.0 {
                    return val
                }
                return 25.0
            }()

            var slotIdleReady = false
            if idleWaitSec > 0.0 {
                usleep(350_000)
                slotIdleReady = AXPrimitives.waitUntil(timeoutSec: idleWaitSec, intervalMs: 250) {
                    guard let w3 = AXPrimitives.getMainWindow(axApp),
                          let item = AXPrimitives.findSidebarConversationById(w3, convId: newConvId) else {
                        return false
                    }
                    if AXPrimitives.isSidebarItemBusyOrNeedsAttention(item.desc) { return false }
                    let sel = AXPrimitives.isElementOrRowSelected(item.element)
                    let isSelected = sel.btnSelected || sel.btnValueSelected || sel.parentRowSelected
                    if isSelected {
                        if AXPrimitives.axFindInContent(w3, maxDepth: 18, pred: {
                            AXPrimitives.axString($0, "AXIdentifier") == "stop_button"
                        }) != nil {
                            return false
                        }
                    }
                    return true
                }
            }

            return AXPrepareResult(
                convId: newConvId,
                mountDir: bestRoot,
                idleReady: slotIdleReady
            )
        }
    }

    public func deleteConv(convId: String) async throws -> Bool {
        let targetConvId = convId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetConvId.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "deleteConv requires non-empty convId")
        }

        return try await runAX(priority: .low) {
            try Self.mutateSidebarConversation(convId: targetConvId, isDelete: true, newTitle: nil)
        }
    }

    public func renameConv(convId: String, title: String) async throws -> Bool {
        let targetConvId = convId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetConvId.isEmpty, !trimmedTitle.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "renameConv requires non-empty convId and title")
        }

        return try await runAX(priority: .low) {
            try Self.mutateSidebarConversation(convId: targetConvId, isDelete: false, newTitle: trimmedTitle)
        }
    }

    public func restartGeminiApp() async throws {
        try await runAX(priority: .low) {
            try Self.requireGeminiInstalled()
            if let pid = SystemWatchdog.runningGeminiPID() {
                _ = SystemWatchdog.terminateGeminiProcess(pid: pid, force: false)
                let exited = AXPrimitives.waitUntil(timeoutSec: 8.0, intervalMs: 150) {
                    SystemWatchdog.runningGeminiPID() == nil
                }
                if !exited, let stillRunningPID = SystemWatchdog.runningGeminiPID() {
                    _ = SystemWatchdog.terminateGeminiProcess(pid: stillRunningPID, force: true)
                    _ = AXPrimitives.waitUntil(timeoutSec: 4.0, intervalMs: 150) {
                        SystemWatchdog.runningGeminiPID() == nil
                    }
                }
            }

            // Always pass -g (background) and -j (hidden) so restarting never steals focus.
            _ = SystemWatchdog.runProcess("/usr/bin/open", ["-g", "-j", "-a", GeminiConstants.appPath])
            let launched = AXPrimitives.waitUntil(timeoutSec: AXTuning.appLaunchTimeoutSec, intervalMs: 250) {
                SystemWatchdog.runningGeminiPID() != nil
            }
            guard launched else {
                throw CastorError(
                    code: .geminiNotRunning,
                    message: "重启后未能启动 /Applications/Gemini.app",
                    retryable: true
                )
            }
            usleep(800_000)
        }
    }

    // MARK: - Internal AX Execution Helpers (Called strictly on axQueue)

    private static func requireTCC() throws {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else {
            throw CastorError(
                code: .tccDenied,
                message: "缺少 macOS 辅助功能权限：请在「系统设置 -> 隐私与安全性 -> 辅助功能」授权当前程序后重试。",
                retryable: false,
                remediation: "打开系统设置 -> 隐私与安全性 -> 辅助功能，启用 Castor / 当前终端权限（macOS 27.3+ 可仅授权控制 Gemini.app）。"
            )
        }
    }

    private static func requireGeminiInstalled() throws {
        guard SystemWatchdog.isGeminiInstalled() else {
            throw CastorError(
                code: .geminiNotInstalled,
                message: "未安装 /Applications/Gemini.app",
                retryable: false,
                remediation: "请先安装 Gemini.app 至 /Applications/Gemini.app。"
            )
        }
    }

    private static func requireRunningGemini() throws -> pid_t {
        try requireGeminiInstalled()
        guard let pid = SystemWatchdog.runningGeminiPID() else {
            throw CastorError(
                code: .geminiNotRunning,
                message: "Gemini.app 未运行",
                retryable: true,
                remediation: "请启动 Gemini.app 或调用后台启动。"
            )
        }
        return pid
    }

    private static func ensureGeminiRunning() throws -> pid_t {
        try requireGeminiInstalled()
        if let pid = SystemWatchdog.runningGeminiPID() {
            return pid
        }
        // Strictly background (-g) and hidden (-j) launch.
        _ = SystemWatchdog.runProcess("/usr/bin/open", ["-g", "-j", "-a", GeminiConstants.appPath])
        _ = AXPrimitives.waitUntil(timeoutSec: AXTuning.appLaunchTimeoutSec, intervalMs: 250) {
            SystemWatchdog.runningGeminiPID() != nil
        }
        usleep(800_000)
        guard let pid = SystemWatchdog.runningGeminiPID() else {
            throw CastorError(
                code: .geminiNotRunning,
                message: "无法启动或连接 /Applications/Gemini.app",
                retryable: true
            )
        }
        return pid
    }

    private static func windowUnavailableError(_ fallback: String) -> CastorError {
        if SystemWatchdog.isScreenLocked() {
            return CastorError(
                code: .screenLocked,
                message: "\(fallback)（macOS 当前处于锁屏状态，WindowServer 不会向 AXUIElement 暴露主窗口）",
                retryable: true,
                remediation: "请解锁屏幕，或保持桌面未锁屏后重试。"
            )
        }
        if SystemWatchdog.isDisplayAsleep() {
            return CastorError(
                code: .displayAsleep,
                message: "\(fallback)（macOS 显示器当前处于休眠/息屏状态）",
                retryable: true,
                remediation: "请唤醒屏幕或运行 caffeinate -dimsu 后重试。"
            )
        }
        return CastorError(
            code: .windowUnavailable,
            message: fallback,
            retryable: true
        )
    }

    private static func ensureMainWindow(
        _ axApp: AXUIElement,
        geminiPID: pid_t
    ) throws -> AXUIElement {
        if let mw = AXPrimitives.getMainWindow(axApp) { return mw }

        if SystemWatchdog.isScreenLocked() {
            throw windowUnavailableError("Gemini.app 已运行但未能获取主窗口")
        }

        if SystemWatchdog.isDisplayAsleep() {
            SystemWatchdog.wakeDisplayIfAsleep()
            let woke = AXPrimitives.waitUntil(timeoutSec: 2.0, intervalMs: 100) {
                AXPrimitives.getMainWindow(axApp) != nil
            }
            if woke, let mw = AXPrimitives.getMainWindow(axApp) {
                return mw
            }
        }

        let wasHidden = SystemWatchdog.isGeminiHidden(pid: geminiPID, axApp: axApp)
        var snapshot = AXPrimitives.captureDesktopSnapshot(geminiPID: geminiPID, axApp: axApp, mw: nil)
        snapshot.geminiPrevState = wasHidden ? "hidden" : "minimized"
        defer {
            AXPrimitives.restoreDesktopIfFocusStolen(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
        }
        var created = false
        if let mb = AXPrimitives.asAXUIElement(AXPrimitives.axAttr(axApp, kAXMenuBarAttribute)) {
            let openTitles = Set(["打开应用", "Open App", "Open Gemini"])
            if let openItem = AXPrimitives.axFind(mb, maxDepth: 4, pred: {
                openTitles.contains(AXPrimitives.axString($0, kAXTitleAttribute))
            }) {
                AXPrimitives.axPress(openItem)
                created = AXPrimitives.waitUntil(timeoutSec: AXTuning.windowAppearTimeoutSec, intervalMs: 120) {
                    AXPrimitives.getMainWindow(axApp) != nil
                }
            }
        }
        if !created {
            _ = SystemWatchdog.runProcess("/usr/bin/open", ["-g", "googlegemini://newchat"])
            created = AXPrimitives.waitUntil(timeoutSec: 8.0, intervalMs: 150) {
                AXPrimitives.getMainWindow(axApp) != nil
            }
        }
        guard let mw = AXPrimitives.getMainWindow(axApp) else {
            throw windowUnavailableError("Gemini.app 已运行但未能获取主窗口")
        }
        if wasHidden {
            _ = AXUIElementSetAttributeValue(axApp, kAXHiddenAttribute as CFString, kCFBooleanTrue)
        } else {
            _ = AXUIElementSetAttributeValue(mw, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        }
        return AXPrimitives.getMainWindow(axApp) ?? mw
    }

    private static func applyModelIfRequested(_ axApp: AXUIElement, targetModel: String) throws -> String {
        let current = AXPrimitives.readCurrentModelName(axApp) ?? ""
        if targetModel.isEmpty {
            return current
        }
        let mRes = AXPrimitives.selectModelIfNeeded(axApp, targetModel: targetModel)
        if !mRes.ok {
            var details: [String: String] = ["target_model": targetModel]
            if !mRes.availableModels.isEmpty {
                details["available_models"] = mRes.availableModels.joined(separator: ",")
            }
            throw CastorError(
                code: .modelUnavailable,
                message: mRes.error ?? "切换模型失败",
                retryable: false,
                details: details
            )
        }
        return mRes.currentModel
    }

    private struct ReuseSelectionOutcome {
        var ok: Bool
        var convId: String?
        var skippedBusyCount: Int
        var preferredBusyCount: Int
        var invalidRegisteredConvIds: [String]
        var error: String?
    }

    private static func selectReusableMountedConversation(
        _ axApp: AXUIElement,
        mountCanonical: String,
        preferredConvIds: [String],
        excludedConvIds: Set<String>,
        maxUnregisteredScan: Int = AXTuning.maxReuseScanCandidates,
        environment: [String: String]
    ) -> ReuseSelectionOutcome {
        guard AXPrimitives.ensureSidebarVisible(axApp),
              let mw = AXPrimitives.getMainWindow(axApp) else {
            return ReuseSelectionOutcome(
                ok: false,
                convId: nil,
                skippedBusyCount: 0,
                preferredBusyCount: 0,
                invalidRegisteredConvIds: [],
                error: "未能展开或读取 Gemini 侧边栏会话列表"
            )
        }

        let mountBase = URL(fileURLWithPath: mountCanonical).lastPathComponent
        let allConnected = AccountBookmarks.readAuthorizedConnectedFolders(environment: environment)
        let allItems = AXPrimitives.listSidebarConversations(mw)
        var byId: [String: SidebarConvItem] = [:]
        for it in allItems { byId[it.id] = it }

        var skippedBusy = 0
        var preferredBusy = 0
        var invalidRegistered: [String] = []
        var orderedCandidates: [(item: SidebarConvItem, registered: Bool)] = []
        var seen: Set<String> = []

        for cid in preferredConvIds {
            if excludedConvIds.contains(cid) { continue }
            guard let it = byId[cid] else { continue }
            if AXPrimitives.isSidebarItemBusyOrNeedsAttention(it.desc) {
                skippedBusy += 1
                preferredBusy += 1
                continue
            }
            orderedCandidates.append((it, true))
            seen.insert(cid)
        }

        var extraCount = 0
        for it in allItems {
            if seen.contains(it.id) || excludedConvIds.contains(it.id) { continue }
            if AXPrimitives.isSidebarItemBusyOrNeedsAttention(it.desc) {
                skippedBusy += 1
                continue
            }
            orderedCandidates.append((it, false))
            seen.insert(it.id)
            extraCount += 1
            if extraCount >= maxUnregisteredScan { break }
        }

        func trySelectAndVerifyCandidate(
            candId: String,
            btnNow: AXUIElement,
            window wNow: AXUIElement,
            registered: Bool
        ) -> Bool {
            if AXPrimitives.isSidebarItemBusyOrNeedsAttention(AXPrimitives.axString(btnNow, kAXDescriptionAttribute)) {
                skippedBusy += 1
                if registered { preferredBusy += 1 }
                return false
            }
            let preSel = AXPrimitives.isElementOrRowSelected(btnNow)
            let alreadyMountedHere = (preSel.btnSelected || preSel.btnValueSelected || preSel.parentRowSelected) &&
                AXPrimitives.findComposerTextArea(wNow) != nil
            if !alreadyMountedHere {
                let pressErr = AXPrimitives.axPress(btnNow)
                if pressErr != .success {
                    let alreadySelected = AXPrimitives.isSidebarConversationAlreadySelected(
                        btnNow,
                        convId: candId,
                        window: wNow,
                        mountCanonical: mountCanonical,
                        allConnected: allConnected
                    )
                    if !alreadySelected { return false }
                }

                let settled = AXPrimitives.waitUntil(timeoutSec: AXTuning.convSwitchTimeoutSec, intervalMs: 60) {
                    guard let w2 = AXPrimitives.getMainWindow(axApp),
                          AXPrimitives.findComposerTextArea(w2) != nil else { return false }
                    if let curBtn = AXPrimitives.findSidebarConversationById(w2, convId: candId) {
                        let st = AXPrimitives.isElementOrRowSelected(curBtn.element)
                        return st.btnSelected || st.btnValueSelected || st.parentRowSelected
                    }
                    return false
                }
                if !settled { return false }
                usleep(120_000)
            }

            guard let wCheck = AXPrimitives.getMainWindow(axApp) else { return false }
            if !AXPrimitives.isConversationIdleAndReady(wCheck) {
                skippedBusy += 1
                if registered { preferredBusy += 1 }
                return false
            }
            if registered {
                if AXPrimitives.hasExactFolderChip(wCheck, expectedName: mountBase) {
                    return true
                }
                invalidRegistered.append(candId)
                return false
            }
            return AXPrimitives.conversationMatchesMountDir(wCheck, mountCanonical: mountCanonical, allConnected: allConnected)
        }

        for cand in orderedCandidates {
            guard let wNow = AXPrimitives.getMainWindow(axApp),
                  let btnNow = AXPrimitives.findSidebarConversationById(wNow, convId: cand.item.id)?.element else {
                continue
            }
            if trySelectAndVerifyCandidate(candId: cand.item.id, btnNow: btnNow, window: wNow, registered: cand.registered) {
                return ReuseSelectionOutcome(
                    ok: true,
                    convId: cand.item.id,
                    skippedBusyCount: skippedBusy,
                    preferredBusyCount: preferredBusy,
                    invalidRegisteredConvIds: invalidRegistered,
                    error: nil
                )
            }
        }

        // Off-screen scroll lookup for up to 3 preferredConvIds, always restoring sidebar scroll position.
        let offscreenPreferred = preferredConvIds.filter { !excludedConvIds.contains($0) && !seen.contains($0) }
        if !offscreenPreferred.isEmpty {
            let origScrollPos = AXPrimitives.readSidebarScrollPos(mw)
            var didAnyScroll = false
            defer {
                _ = AXPrimitives.restoreSidebarScrollPosition(
                    axApp,
                    scrollBefore: origScrollPos,
                    didScroll: didAnyScroll
                )
            }
            for cid in offscreenPreferred.prefix(AXTuning.maxOffscreenReuseScrollChecks) {
                let search = AXPrimitives.findSidebarConversationWithScroll(axApp, convId: cid)
                if search.scrolled { didAnyScroll = true }
                guard let item = search.item, let wNow = AXPrimitives.getMainWindow(axApp) else { continue }
                if trySelectAndVerifyCandidate(candId: cid, btnNow: item.element, window: wNow, registered: true) {
                    return ReuseSelectionOutcome(
                        ok: true,
                        convId: cid,
                        skippedBusyCount: skippedBusy,
                        preferredBusyCount: preferredBusy,
                        invalidRegisteredConvIds: invalidRegistered,
                        error: nil
                    )
                }
            }
        }

        let invalidHint = invalidRegistered.isEmpty ? "" : "，已登记槽位目录不匹配 \(invalidRegistered.count) 个"
        return ReuseSelectionOutcome(
            ok: false,
            convId: nil,
            skippedBusyCount: skippedBusy,
            preferredBusyCount: preferredBusy,
            invalidRegisteredConvIds: invalidRegistered,
            error: "未找到已挂载 \(mountCanonical) 的空闲可复用会话（忙碌 \(skippedBusy) 个\(invalidHint)）。"
        )
    }

    private struct NewTaskOutcome {
        var ok: Bool
        var alreadyMounted: Bool
    }

    private static func startNewTask(
        _ axApp: AXUIElement,
        _ mw: AXUIElement,
        expectedMountCanonical: String? = nil,
        authorizedFolders: [String] = []
    ) -> NewTaskOutcome {
        var triggered = false
        if let mb = AXPrimitives.asAXUIElement(AXPrimitives.axAttr(axApp, kAXMenuBarAttribute)) {
            let titles = Set(["发起新对话", "New Chat", "New chat"])
            if let item = AXPrimitives.axFind(mb, maxDepth: 4, pred: {
                titles.contains(AXPrimitives.axString($0, kAXTitleAttribute))
            }) {
                if AXPrimitives.axPress(item) == .success { triggered = true }
            }
        }
        if !triggered {
            if let btn = AXPrimitives.axFind(mw, maxDepth: 12, pred: { el in
                guard AXPrimitives.axString(el, kAXRoleAttribute) == "AXButton" else { return false }
                let d = AXPrimitives.axString(el, kAXDescriptionAttribute)
                return d == "发起新对话" || d == "New chat" || d == "New Chat"
            }) {
                if AXPrimitives.axPress(btn) == .success { triggered = true }
            }
        }
        if !triggered { return NewTaskOutcome(ok: false, alreadyMounted: false) }

        let ready = AXPrimitives.waitUntil(timeoutSec: AXTuning.windowAppearTimeoutSec, intervalMs: 80) {
            guard let curWin = AXPrimitives.getMainWindow(axApp) else { return false }
            return AXPrimitives.isInTaskMode(curWin) ||
                   AXPrimitives.axFindInContent(curWin, maxDepth: 15, pred: {
                       AXPrimitives.axString($0, "AXIdentifier") == "chat-input-mode-assign"
                   }) != nil
        }
        if !ready { return NewTaskOutcome(ok: false, alreadyMounted: false) }

        guard let curWin = AXPrimitives.getMainWindow(axApp) else {
            return NewTaskOutcome(ok: false, alreadyMounted: false)
        }
        if !AXPrimitives.isInTaskMode(curWin) {
            if let taskBtn = AXPrimitives.axFindInContent(curWin, maxDepth: 15, pred: {
                AXPrimitives.axString($0, "AXIdentifier") == "chat-input-mode-assign"
            }) {
                AXPrimitives.axPress(taskBtn)
            } else if let mb = AXPrimitives.asAXUIElement(AXPrimitives.axAttr(axApp, kAXMenuBarAttribute)),
                      let swItem = AXPrimitives.axFind(mb, maxDepth: 4, pred: {
                          let t = AXPrimitives.axString($0, kAXTitleAttribute)
                          return t == "切换到任务" || t.lowercased().contains("switch to task")
                      }) {
                AXPrimitives.axPress(swItem)
            }
            let switched = AXPrimitives.waitUntil(timeoutSec: AXTuning.modeSwitchTimeoutSec, intervalMs: 80) {
                guard let w = AXPrimitives.getMainWindow(axApp) else { return false }
                return AXPrimitives.isInTaskMode(w)
            }
            if !switched { return NewTaskOutcome(ok: false, alreadyMounted: false) }
        }

        _ = AXPrimitives.waitUntil(timeoutSec: AXTuning.taskFolderChipSettleSec, intervalMs: 50) {
            guard let w2 = AXPrimitives.getMainWindow(axApp) else { return false }
            return AXPrimitives.hasRemoveFolderButton(w2) || AXPrimitives.findFolderButton(w2) != nil
        }

        if let w = AXPrimitives.getMainWindow(axApp) {
            if let expectedMount = expectedMountCanonical,
               AccountBookmarks.canKeepPreattachedFolderChip(
                   expectedMountCanonical: expectedMount,
                   authorizedFolders: authorizedFolders
               ),
               AXPrimitives.hasExactFolderChip(w, expectedName: URL(fileURLWithPath: expectedMount).lastPathComponent) {
                return NewTaskOutcome(ok: true, alreadyMounted: true)
            }

            if let rmBtn = AXPrimitives.axFindInContent(w, maxDepth: 15, pred: { el in
                guard AXPrimitives.axString(el, kAXRoleAttribute) == "AXButton" else { return false }
                let h = AXPrimitives.axString(el, kAXHelpAttribute)
                let d = AXPrimitives.axString(el, kAXDescriptionAttribute)
                return h == "移除此选择" || h == "Remove this selection" || (d == "移除" && h.contains("选择"))
            }) {
                AXPrimitives.axPress(rmBtn)
                _ = AXPrimitives.waitUntil(timeoutSec: 2.0, intervalMs: 60) {
                    guard let w2 = AXPrimitives.getMainWindow(axApp) else { return false }
                    return AXPrimitives.findFolderButton(w2) != nil
                }
            }
        }
        return NewTaskOutcome(ok: true, alreadyMounted: false)
    }

    private struct FolderConnectOutcome {
        var ok: Bool
        var mode: String
        var mountDir: String
        var error: String?
    }

    private static func withBackgroundFolderMenu<T>(
        _ axApp: AXUIElement,
        _ handler: (AXUIElement, [AXUIElement]) -> (result: T, keepOpenForOpenPanel: Bool)
    ) -> (ok: Bool, value: T?, error: String?) {
        guard let mw = AXPrimitives.getMainWindow(axApp) else {
            return (false, nil, "未找到 Gemini 主窗口")
        }
        guard let folderBtn = AXPrimitives.findFolderButton(mw) else {
            return (false, nil, "未在任务模式界面找到「文件夹」按钮")
        }

        let sem = DispatchSemaphore(value: 0)
        let btnBox = UncheckedAXBox(element: folderBtn)
        DispatchQueue.global(qos: .userInteractive).async {
            AXUIElementSetMessagingTimeout(btnBox.element, AXTuning.folderMenuPressTimeoutSec)
            _ = AXUIElementPerformAction(btnBox.element, kAXPressAction as CFString)
            sem.signal()
        }

        var foundMenu: AXUIElement? = nil
        var items: [AXUIElement] = []
        let appeared = AXPrimitives.waitUntil(
            timeoutSec: AXTuning.folderMenuAppearTimeoutSec,
            intervalMs: AXTuning.menuPollIntervalMs
        ) {
            guard let w = AXPrimitives.getMainWindow(axApp) else { return false }
            var menus: [AXUIElement] = []
            AXPrimitives.axFindAll(w, maxDepth: 15, pred: {
                AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenu"
            }, out: &menus)
            for m in menus {
                var curItems: [AXUIElement] = []
                AXPrimitives.axFindAll(m, maxDepth: 8, pred: {
                    AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenuItem"
                }, out: &curItems)
                let hasFolderContent = curItems.contains { it in
                    !AXPrimitives.axString(it, kAXValueAttribute).isEmpty ||
                    AXPrimitives.axString(it, "AXIdentifier") == "performAction"
                }
                if hasFolderContent {
                    foundMenu = m
                    items = curItems
                    return true
                }
            }
            return false
        }

        guard appeared, let menu = foundMenu else {
            if let w = AXPrimitives.getMainWindow(axApp),
               let staleMenu = AXPrimitives.axFind(w, maxDepth: 15, pred: {
                   AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenu"
               }) {
                AXPrimitives.axCancel(staleMenu)
            }
            _ = sem.wait(timeout: .now() + AXTuning.menuCloseWaitSec)
            return (false, nil, "点击「文件夹」按钮后未出现已填充的文件夹菜单(AXMenu)")
        }

        let (val, keepOpen) = handler(menu, items)
        if !keepOpen {
            if let w = AXPrimitives.getMainWindow(axApp),
               let stillMenu = AXPrimitives.axFind(w, maxDepth: 15, pred: {
                   AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenu"
               }) {
                AXPrimitives.axCancel(stillMenu)
            }
        }
        _ = sem.wait(timeout: .now() + AXTuning.menuCloseWaitSec)
        return (true, val, nil)
    }

    private static func handleAllowSheetIfPresent(
        _ axApp: AXUIElement,
        expectedBase: String
    ) -> (ok: Bool, error: String?) {
        var sheetEl: AXUIElement? = nil
        _ = AXPrimitives.waitUntil(timeoutSec: 3.0, intervalMs: 60) {
            guard let w = AXPrimitives.getMainWindow(axApp) else { return false }
            if AXPrimitives.hasSelectedFolderChip(w, expectedName: expectedBase) { return true }
            if let sh = AXPrimitives.axFind(w, maxDepth: 4, pred: {
                AXPrimitives.axString($0, kAXRoleAttribute) == "AXSheet"
            }) {
                sheetEl = sh
                return true
            }
            return false
        }

        if let sheet = sheetEl {
            var texts: [AXUIElement] = []
            AXPrimitives.axFindAll(sheet, maxDepth: 5, pred: {
                AXPrimitives.axString($0, kAXRoleAttribute) == "AXStaticText"
            }, out: &texts)
            let msg = texts.map { AXPrimitives.axString($0, kAXValueAttribute) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            if let allowBtn = AXPrimitives.axFind(sheet, maxDepth: 6, pred: { el in
                let id = AXPrimitives.axString(el, "AXIdentifier")
                let d = AXPrimitives.axString(el, kAXDescriptionAttribute)
                return (id == "action-button-1" && (d == "允许" || d == "Allow")) || d == "允许" || d == "Allow"
            }) {
                AXPrimitives.axPress(allowBtn)
                _ = AXPrimitives.waitUntil(timeoutSec: 3.0, intervalMs: 60) {
                    guard let w = AXPrimitives.getMainWindow(axApp) else { return false }
                    return AXPrimitives.hasSelectedFolderChip(w, expectedName: expectedBase)
                }
            } else {
                if let okAlertBtn = AXPrimitives.axFind(sheet, maxDepth: 6, pred: {
                    AXPrimitives.axString($0, kAXRoleAttribute) == "AXButton"
                }) {
                    AXPrimitives.axPress(okAlertBtn)
                }
                return (false, "Gemini 拒绝挂载该文件夹：\(msg.isEmpty ? "未知弹窗提示" : msg)")
            }
        }

        guard let finalW = AXPrimitives.getMainWindow(axApp),
              AXPrimitives.hasSelectedFolderChip(finalW, expectedName: expectedBase) else {
            return (false, "选择文件夹「\(expectedBase)」后界面未确认挂载")
        }
        return (true, nil)
    }

    private static func connectFolderViaMenu(
        _ axApp: AXUIElement,
        targetDir: String,
        preferredMountDir: String?,
        environment: [String: String]
    ) -> FolderConnectOutcome {
        let targetCanonical = AccountBookmarks.canonicalPath(targetDir)
        let authorizedSet = Set(AccountBookmarks.readAuthorizedConnectedFolders(environment: environment))

        struct MenuPick {
            var matchedPath: String?
            var pressErr: AXError = .failure
            var availablePaths: [String] = []
        }

        let menuRes = withBackgroundFolderMenu(axApp) { menu, items -> (MenuPick, Bool) in
            var pathToItem: [(path: String, item: AXUIElement)] = []
            for it in items {
                let val = AXPrimitives.axString(it, kAXValueAttribute)
                if val.isEmpty { continue }
                let canon = AccountBookmarks.canonicalPath(val)
                pathToItem.append((canon, it))
            }

            var chosen: (path: String, item: AXUIElement)? = nil
            if let pref = preferredMountDir, !pref.isEmpty {
                let prefCanon = AccountBookmarks.canonicalPath(pref)
                chosen = pathToItem.first(where: { $0.path == prefCanon })
            }
            if chosen == nil {
                let candidates = pathToItem.filter { pair in
                    guard AccountBookmarks.isPath(targetCanonical, under: pair.path) else { return false }
                    if !authorizedSet.isEmpty {
                        return authorizedSet.contains(pair.path)
                    }
                    return pair.path == targetCanonical
                }
                chosen = candidates.max(by: { $0.path.count < $1.path.count })
            }

            if let pick = chosen {
                let err = AXPrimitives.axPress(pick.item)
                return (MenuPick(matchedPath: pick.path, pressErr: err, availablePaths: pathToItem.map { $0.path }), true)
            } else {
                AXPrimitives.axCancel(menu)
                return (MenuPick(matchedPath: nil, pressErr: .failure, availablePaths: pathToItem.map { $0.path }), false)
            }
        }

        guard menuRes.ok, let pick = menuRes.value else {
            return FolderConnectOutcome(ok: false, mode: "", mountDir: "", error: menuRes.error)
        }

        guard let matchedPath = pick.matchedPath else {
            let targetAuthorized = AccountBookmarks.findBestConnectedRoot(
                targetCanonical: targetCanonical,
                roots: Array(authorizedSet)
            ) != nil
            let authList = authorizedSet.sorted().joined(separator: ", ")
            let menuList = pick.availablePaths.joined(separator: ", ")
            if targetAuthorized && pick.availablePaths.isEmpty {
                return FolderConnectOutcome(
                    ok: false,
                    mode: "menu_empty",
                    mountDir: "",
                    error: "目标目录 \(targetCanonical) 已在授权列表中（\(authList)），但文件夹菜单为空（未就绪）。"
                )
            }
            if targetAuthorized {
                return FolderConnectOutcome(
                    ok: false,
                    mode: "menu_mismatch",
                    mountDir: "",
                    error: "目标目录 \(targetCanonical) 已在授权列表中（\(authList)），但文件夹菜单未出现匹配项（\(menuList)）。"
                )
            }
            return FolderConnectOutcome(
                ok: false,
                mode: "unconnected",
                mountDir: "",
                error: "目标目录 \(targetCanonical) 不在任何已连接父目录内（已授权：\(authList.isEmpty ? "无" : authList)）。"
            )
        }

        if pick.pressErr != .success {
            return FolderConnectOutcome(
                ok: false,
                mode: "",
                mountDir: matchedPath,
                error: "点选文件夹菜单项失败（AXError \(pick.pressErr.rawValue)）"
            )
        }

        let mountBase = URL(fileURLWithPath: matchedPath).lastPathComponent
        let confirm = handleAllowSheetIfPresent(axApp, expectedBase: mountBase)
        if !confirm.ok {
            return FolderConnectOutcome(ok: false, mode: "", mountDir: matchedPath, error: confirm.error)
        }

        let mode = (matchedPath == targetCanonical) ? "exact" : "parent"
        return FolderConnectOutcome(ok: true, mode: mode, mountDir: matchedPath, error: nil)
    }

    /// Writes prompt via AXValue and clicks `send_button` AT MOST ONCE to prevent duplicate submissions (`MAYBE_SENT`).
    private static func inputAndSendPromptBackground(_ axApp: AXUIElement, prompt: String) throws -> Bool {
        guard let mw = AXPrimitives.getMainWindow(axApp),
              let ta = AXPrimitives.findComposerTextArea(mw) else {
            throw CastorError(
                code: .convUnhealthy,
                message: "未找到任务输入框(AXTextArea)",
                retryable: true
            )
        }

        var writeOk = false
        for _ in 0..<2 {
            let err = AXUIElementSetAttributeValue(ta, kAXValueAttribute as CFString, prompt as CFTypeRef)
            usleep(180_000)
            let readback = AXPrimitives.axString(ta, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
            if err == .success && !readback.isEmpty {
                writeOk = true
                break
            }
            usleep(150_000)
        }
        guard writeOk else {
            throw CastorError(
                code: .convUnhealthy,
                message: "后台通过 AXValue 向 Gemini 任务输入框写入提示词失败",
                retryable: true
            )
        }

        let hasSend = AXPrimitives.waitUntil(timeoutSec: AXTuning.sendEnableTimeoutSec, intervalMs: 60) {
            guard let w = AXPrimitives.getMainWindow(axApp),
                  let sb = AXPrimitives.axFindInContent(w, maxDepth: 18, pred: {
                      AXPrimitives.axString($0, "AXIdentifier") == "send_button"
                  }) else {
                return false
            }
            return AXPrimitives.axBool(sb, kAXEnabledAttribute) ?? false
        }

        guard hasSend,
              let w = AXPrimitives.getMainWindow(axApp),
              let sendBtn = AXPrimitives.axFindInContent(w, maxDepth: 18, pred: {
                  AXPrimitives.axString($0, "AXIdentifier") == "send_button"
              }) else {
            throw CastorError(
                code: .convUnhealthy,
                message: "未找到可用的发送按钮(send_button)",
                retryable: true
            )
        }

        func verifySubmitted(timeout: Double) -> Bool {
            AXPrimitives.waitUntil(timeoutSec: timeout, intervalMs: 100) {
                guard let w2 = AXPrimitives.getMainWindow(axApp) else { return false }
                if AXPrimitives.axFindInContent(w2, maxDepth: 18, pred: {
                    AXPrimitives.axString($0, "AXIdentifier") == "stop_button"
                }) != nil {
                    return true
                }
                if let ta2 = AXPrimitives.findComposerTextArea(w2) {
                    let v = AXPrimitives.axString(ta2, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
                    if v.isEmpty { return true }
                } else {
                    return true
                }
                return false
            }
        }

        // Single send press only — never double-click send.
        AXPrimitives.axPress(sendBtn)

        var backupSkipped = false
        usleep(400_000)
        if AXPrimitives.dismissBackupLimitCardIfPresent(axApp, waitTimeoutSec: 0.0) {
            backupSkipped = true
        } else if let wOnb = AXPrimitives.getMainWindow(axApp),
                  let contBtn = AXPrimitives.axFindInContent(wOnb, maxDepth: 15, pred: { el in
                      guard AXPrimitives.axString(el, kAXRoleAttribute) == "AXButton" else { return false }
                      let id = AXPrimitives.axString(el, "AXIdentifier")
                      let d = AXPrimitives.axString(el, kAXDescriptionAttribute)
                      return id == "tab_stop_继续" || id == "tab_stop_Continue" || d == "继续" || d == "Continue"
                  }) {
            AXPrimitives.axPress(contBtn)
            usleep(450_000)
        }

        let submitted = verifySubmitted(timeout: AXTuning.submitVerifyHalfTimeoutSec * 2)
        guard submitted else {
            throw CastorError(
                code: .maybeSent,
                message: "后台点击发送按钮后输入框未清空，任务可能已发出（MAYBE_SENT），为避免重复发送不再重试",
                retryable: false,
                details: ["backup_skipped": backupSkipped ? "true" : "false"]
            )
        }

        if !backupSkipped && AXPrimitives.dismissBackupLimitCardIfPresent(
            axApp,
            waitTimeoutSec: AXTuning.backupPromptPostDispatchWaitSec
        ) {
            backupSkipped = true
        }
        return backupSkipped
    }

    private static func mutateSidebarConversation(
        convId: String,
        isDelete: Bool,
        newTitle: String?
    ) throws -> Bool {
        try requireTCC()
        let opLabel = isDelete ? "删除" : "重命名"
        let geminiPID = try requireRunningGemini()
        let axApp = AXUIElementCreateApplication(geminiPID)

        // Guard against hidden or minimized windows to prevent macOS deferred AXSheet popups.
        if SystemWatchdog.isGeminiHidden(pid: geminiPID, axApp: axApp) {
            throw CastorError(
                code: .windowUnavailable,
                message: "Gemini.app 当前处于最小化或隐藏状态，跳过\(opLabel)以避免 macOS 滞后弹出 AXSheet",
                retryable: true,
                details: ["skipped_hidden": "true"]
            )
        }
        if let mwPre = AXPrimitives.getMainWindow(axApp),
           AXPrimitives.axBool(mwPre, kAXMinimizedAttribute) == true {
            throw CastorError(
                code: .windowUnavailable,
                message: "Gemini.app 当前处于最小化或隐藏状态，跳过\(opLabel)以避免 macOS 滞后弹出 AXSheet",
                retryable: true,
                details: ["skipped_hidden": "true"]
            )
        }

        let snapshot = AXPrimitives.captureDesktopSnapshot(
            geminiPID: geminiPID,
            axApp: axApp,
            mw: AXPrimitives.getMainWindow(axApp)
        )
        defer {
            AXPrimitives.restoreDesktopIfFocusStolen(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
        }

        guard AXPrimitives.ensureSidebarVisible(axApp),
              AXPrimitives.getMainWindow(axApp) != nil else {
            throw windowUnavailableError("未能读取 Gemini 主窗口或侧边栏，无法\(opLabel)会话")
        }
        AXPrimitives.dismissStaleDialogs(axApp)

        let search = AXPrimitives.findSidebarConversationWithScroll(axApp, convId: convId)
        defer {
            _ = AXPrimitives.restoreSidebarScrollPosition(
                axApp,
                scrollBefore: search.scrollBefore,
                didScroll: search.scrolled
            )
        }

        guard let foundItem = search.item else {
            throw CastorError(
                code: .convLost,
                message: "侧边栏未找到会话 \(convId)，无法\(opLabel)",
                retryable: false
            )
        }
        let btnNow = foundItem.element

        func findRenameMenuItem(_ menu: AXUIElement) -> AXUIElement? {
            var items: [AXUIElement] = []
            AXPrimitives.axFindAll(menu, maxDepth: AXTuning.renameMenuItemDepth, pred: {
                AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenuItem"
            }, out: &items)
            for it in items {
                let t = AXPrimitives.axString(it, kAXTitleAttribute)
                let d = AXPrimitives.axString(it, kAXDescriptionAttribute)
                if AXPrimitives.isRenameMenuItem(title: t, desc: d) {
                    return it
                }
            }
            return nil
        }

        func findOpenContextMenu() -> AXUIElement? {
            if let parent = AXPrimitives.axParent(btnNow) {
                for child in AXPrimitives.axChildren(parent) where AXPrimitives.axString(child, kAXRoleAttribute) == "AXMenu" {
                    let mid = AXPrimitives.axString(child, "AXIdentifier")
                    let hasRename = findRenameMenuItem(child) != nil
                    let fw = Double(AXPrimitives.axFrame(child)?.size.width ?? 0)
                    if AXPrimitives.isMatchingConversationContextMenu(
                        menuId: mid,
                        hasRenameItem: hasRename,
                        frameWidth: fw,
                        targetConvId: convId,
                        inTargetCell: true
                    ) {
                        return child
                    }
                }
            }
            if let mw = AXPrimitives.getMainWindow(axApp) {
                var menus: [AXUIElement] = []
                AXPrimitives.axFindAll(mw, maxDepth: AXTuning.renameMenuScanDepth, pred: {
                    AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenu"
                }, out: &menus)
                for m in menus {
                    let mid = AXPrimitives.axString(m, "AXIdentifier")
                    let hasRename = findRenameMenuItem(m) != nil
                    let fw = Double(AXPrimitives.axFrame(m)?.size.width ?? 0)
                    if AXPrimitives.isMatchingConversationContextMenu(
                        menuId: mid,
                        hasRenameItem: hasRename,
                        frameWidth: fw,
                        targetConvId: convId,
                        inTargetCell: false
                    ) {
                        return m
                    }
                }
            }
            for child in AXPrimitives.axChildren(axApp) {
                if AXPrimitives.axString(child, kAXRoleAttribute) == "AXMenu" {
                    let mid = AXPrimitives.axString(child, "AXIdentifier")
                    let hasRename = findRenameMenuItem(child) != nil
                    let fw = Double(AXPrimitives.axFrame(child)?.size.width ?? 0)
                    if AXPrimitives.isMatchingConversationContextMenu(
                        menuId: mid,
                        hasRenameItem: hasRename,
                        frameWidth: fw,
                        targetConvId: convId,
                        inTargetCell: false
                    ) {
                        return child
                    }
                }
                var subMenus: [AXUIElement] = []
                AXPrimitives.axFindAll(child, maxDepth: AXTuning.renameMenuItemDepth, pred: {
                    AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenu"
                }, out: &subMenus)
                for m in subMenus {
                    let mid = AXPrimitives.axString(m, "AXIdentifier")
                    let hasRename = findRenameMenuItem(m) != nil
                    let fw = Double(AXPrimitives.axFrame(m)?.size.width ?? 0)
                    if AXPrimitives.isMatchingConversationContextMenu(
                        menuId: mid,
                        hasRenameItem: hasRename,
                        frameWidth: fw,
                        targetConvId: convId,
                        inTargetCell: false
                    ) {
                        return m
                    }
                }
            }
            return nil
        }

        func findSidebarMoreButton(_ convBtn: AXUIElement) -> AXUIElement? {
            var cur: AXUIElement? = convBtn
            for _ in 0..<AXTuning.renameParentMaxHops {
                guard let parent = cur.flatMap({ AXPrimitives.axParent($0) }) else { break }
                let role = AXPrimitives.axString(parent, kAXRoleAttribute)
                if role == "AXOutline" || role == "AXScrollArea" { break }
                var candidates: [AXUIElement] = []
                AXPrimitives.axFindAll(parent, maxDepth: AXTuning.renameParentMaxHops, pred: { el in
                    if CFEqual(el, convBtn) { return false }
                    let r = AXPrimitives.axString(el, kAXRoleAttribute)
                    if r == "AXMenuButton" { return true }
                    guard r == "AXButton" else { return false }
                    let id = AXPrimitives.axString(el, "AXIdentifier").lowercased()
                    let desc = AXPrimitives.axString(el, kAXDescriptionAttribute).lowercased()
                    let title = AXPrimitives.axString(el, kAXTitleAttribute).lowercased()
                    let help = AXPrimitives.axString(el, kAXHelpAttribute).lowercased()
                    let all = "\(id) \(desc) \(title) \(help)"
                    return all.contains("more") || all.contains("menu") || all.contains("options") ||
                           all.contains("ellipsis") || all.contains("更多") || all.contains("选项") || all.contains("菜单")
                }, out: &candidates)
                if let first = candidates.first {
                    return first
                }
                cur = parent
            }
            return nil
        }

        var openedMenu: AXUIElement? = nil
        for _ in 0..<2 where openedMenu == nil {
            if let moreBtn = findSidebarMoreButton(btnNow) {
                _ = AXPrimitives.axPress(moreBtn)
                _ = AXPrimitives.waitUntil(
                    timeoutSec: AXTuning.renameMenuAppearTimeoutSec,
                    intervalMs: AXTuning.renamePollIntervalMs
                ) {
                    openedMenu = findOpenContextMenu()
                    return openedMenu != nil
                }
            }
            if openedMenu == nil {
                _ = AXUIElementPerformAction(btnNow, kAXShowMenuAction as CFString)
                _ = AXPrimitives.waitUntil(
                    timeoutSec: AXTuning.renameMenuAppearTimeoutSec,
                    intervalMs: AXTuning.renamePollIntervalMs
                ) {
                    openedMenu = findOpenContextMenu()
                    return openedMenu != nil
                }
            }
            if openedMenu == nil, let parent = AXPrimitives.axParent(btnNow) {
                _ = AXUIElementPerformAction(parent, kAXShowMenuAction as CFString)
                _ = AXPrimitives.waitUntil(
                    timeoutSec: AXTuning.renameMenuAppearTimeoutSec,
                    intervalMs: AXTuning.renamePollIntervalMs
                ) {
                    openedMenu = findOpenContextMenu()
                    return openedMenu != nil
                }
            }
        }

        guard let menu = openedMenu else {
            throw CastorError(
                code: .convUnhealthy,
                message: "未能打开侧边栏会话菜单（未找到更多菜单按钮且 AXShowMenu 未弹出菜单）",
                retryable: true
            )
        }

        if isDelete {
            var deleteItem: AXUIElement? = nil
            var menuItems: [AXUIElement] = []
            AXPrimitives.axFindAll(menu, maxDepth: AXTuning.renameMenuItemDepth, pred: {
                AXPrimitives.axString($0, kAXRoleAttribute) == "AXMenuItem"
            }, out: &menuItems)
            for it in menuItems {
                let t = AXPrimitives.axString(it, kAXTitleAttribute)
                let d = AXPrimitives.axString(it, kAXDescriptionAttribute)
                if AXPrimitives.isDeleteMenuItem(title: t, desc: d) {
                    deleteItem = it
                    break
                }
            }
            guard let delItem = deleteItem else {
                _ = AXPrimitives.axCancel(menu)
                throw CastorError(
                    code: .convUnhealthy,
                    message: "侧边栏会话菜单未找到「删除/Delete」菜单项，已取消不盲点",
                    retryable: false
                )
            }
            let pressDelErr = AXPrimitives.axPress(delItem)
            if pressDelErr != .success {
                _ = AXPrimitives.axCancel(menu)
                throw CastorError(
                    code: .internalError,
                    message: "点击删除菜单项失败（AXError \(pressDelErr.rawValue)）",
                    retryable: true
                )
            }

            func rowGone() -> Bool {
                var roleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(btnNow, kAXRoleAttribute as CFString, &roleRef) == .invalidUIElement {
                    guard let mw = AXPrimitives.getMainWindow(axApp) else { return false }
                    return !AXPrimitives.listSidebarConversations(mw).contains(where: { $0.id == convId })
                }
                guard let mw = AXPrimitives.getMainWindow(axApp) else { return false }
                let rows = AXPrimitives.listSidebarConversations(mw)
                return !rows.isEmpty && !rows.contains(where: { $0.id == convId })
            }

            func findDeleteConfirm() -> AXUIElement? {
                var roots: [AXUIElement] = AXPrimitives.axChildren(axApp).filter {
                    AXPrimitives.axString($0, kAXRoleAttribute) == "AXWindow"
                }
                if let mw = AXPrimitives.getMainWindow(axApp) { roots.insert(mw, at: 0) }
                for root in roots {
                    var containers: [AXUIElement] = []
                    AXPrimitives.axFindAll(root, maxDepth: AXTuning.renameMenuScanDepth, pred: {
                        let r = AXPrimitives.axString($0, kAXRoleAttribute)
                        let sr = AXPrimitives.axString($0, kAXSubroleAttribute)
                        return r == "AXSheet" || r == "AXDialog" || r == "AXPopover" ||
                               sr == "AXDialog" || sr == "AXSystemDialog"
                    }, out: &containers)
                    if AXPrimitives.axString(root, kAXSubroleAttribute) == "AXDialog" {
                        containers.append(root)
                    }
                    for c in containers {
                        if let b = AXPrimitives.axFind(c, maxDepth: AXTuning.renameMenuItemDepth, pred: {
                            guard AXPrimitives.axString($0, kAXRoleAttribute) == "AXButton" else { return false }
                            return AXPrimitives.isDeleteConfirmButton(
                                id: AXPrimitives.axString($0, "AXIdentifier"),
                                title: AXPrimitives.axString($0, kAXTitleAttribute),
                                desc: AXPrimitives.axString($0, kAXDescriptionAttribute),
                                enabled: AXPrimitives.axBool($0, kAXEnabledAttribute)
                            )
                        }) { return b }
                    }
                }
                return nil
            }

            var confirmPressed = false
            _ = AXPrimitives.waitUntil(
                timeoutSec: AXTuning.renameFieldAppearTimeoutSec,
                intervalMs: AXTuning.renamePollIntervalMs
            ) {
                if rowGone() { return true }
                if let b = findDeleteConfirm(), AXPrimitives.axPress(b) == .success {
                    confirmPressed = true
                    return true
                }
                return false
            }

            let gone = AXPrimitives.waitUntil(
                timeoutSec: AXTuning.deleteGoneWaitSec,
                intervalMs: AXTuning.renamePollIntervalMs
            ) { rowGone() }
            if !gone {
                AXPrimitives.dismissStaleDialogs(axApp)
                throw CastorError(
                    code: .internalError,
                    message: confirmPressed ? "已确认删除但侧栏仍显示该会话" : "点击删除后未找到确认按钮，会话仍在",
                    retryable: true
                )
            }
            return true
        }

        // Rename path
        guard let title = newTitle, !title.isEmpty else {
            _ = AXPrimitives.axCancel(menu)
            throw CastorError(code: .invalidArgs, message: "renameConv requires non-empty title")
        }

        guard let renameItem = findRenameMenuItem(menu) else {
            _ = AXPrimitives.axCancel(menu)
            throw CastorError(
                code: .convUnhealthy,
                message: "侧边栏会话菜单未找到「重命名/Rename」菜单项，已取消不盲点",
                retryable: false
            )
        }

        let pressRenameErr = AXPrimitives.axPress(renameItem)
        if pressRenameErr != .success {
            _ = AXPrimitives.axCancel(menu)
            throw CastorError(
                code: .internalError,
                message: "点击重命名菜单项失败（AXError \(pressRenameErr.rawValue)）",
                retryable: true
            )
        }

        func findRenameSheetOrDialog() -> AXUIElement? {
            if let mw = AXPrimitives.getMainWindow(axApp),
               let sheet = AXPrimitives.axFind(mw, maxDepth: AXTuning.renameMenuScanDepth, pred: {
                   let r = AXPrimitives.axString($0, kAXRoleAttribute)
                   return r == "AXSheet" || r == "AXDialog" || r == "AXPopover"
               }) {
                return sheet
            }
            for win in AXPrimitives.axWindows(axApp) {
                let sub = AXPrimitives.axString(win, kAXSubroleAttribute)
                let role = AXPrimitives.axString(win, kAXRoleAttribute)
                if sub == "AXDialog" || sub == "AXSystemDialog" || role == "AXSheet" || role == "AXDialog" {
                    return win
                }
            }
            return nil
        }

        func dismissRenameDialogIfPresent() {
            guard let sheet = findRenameSheetOrDialog() else { return }
            if let cancelBtn = AXPrimitives.axFind(sheet, maxDepth: AXTuning.renameMenuScanDepth, pred: {
                guard AXPrimitives.axString($0, kAXRoleAttribute) == "AXButton" else { return false }
                let id = AXPrimitives.axString($0, "AXIdentifier").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let t = AXPrimitives.axString($0, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let d = AXPrimitives.axString($0, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if id == "tab_stop_取消" || id == "tab_stop_cancel" { return true }
                return t == "取消" || t == "cancel" || d == "取消" || d == "cancel"
            }) {
                _ = AXPrimitives.axPress(cancelBtn)
                return
            }
            _ = AXPrimitives.axCancel(sheet)
        }

        var renameContainer: AXUIElement? = nil
        var renameField: AXUIElement? = nil
        _ = AXPrimitives.waitUntil(
            timeoutSec: AXTuning.renameFieldAppearTimeoutSec,
            intervalMs: AXTuning.renamePollIntervalMs
        ) {
            if let sheet = findRenameSheetOrDialog(),
               let tf = AXPrimitives.axFind(sheet, maxDepth: AXTuning.renameMenuScanDepth, pred: {
                   let r = AXPrimitives.axString($0, kAXRoleAttribute)
                   return r == "AXTextField" || r == "AXTextArea"
               }) {
                renameContainer = sheet
                renameField = tf
                return true
            }
            if let mw = AXPrimitives.getMainWindow(axApp),
               let area = AXPrimitives.findSidebarScrollArea(mw),
               let tf = AXPrimitives.axFind(area, maxDepth: AXTuning.renameMenuScanDepth, pred: {
                   AXPrimitives.axString($0, kAXRoleAttribute) == "AXTextField"
               }) {
                renameContainer = area
                renameField = tf
                return true
            }
            return false
        }

        guard let tf = renameField else {
            dismissRenameDialogIfPresent()
            throw CastorError(
                code: .convUnhealthy,
                message: "点击重命名后未找到标题输入框(AXTextField)，已自动尝试关闭残留弹窗",
                retryable: true
            )
        }

        let setErr = AXUIElementSetAttributeValue(tf, kAXValueAttribute as CFString, title as CFTypeRef)
        if setErr != .success {
            dismissRenameDialogIfPresent()
            throw CastorError(
                code: .internalError,
                message: "写入重命名标题失败（AXError \(setErr.rawValue)）",
                retryable: true
            )
        }
        usleep(120_000)

        var confirmed = false
        if let container = renameContainer,
           let confirmBtn = AXPrimitives.axFind(container, maxDepth: AXTuning.renameMenuScanDepth, pred: {
               guard AXPrimitives.axString($0, kAXRoleAttribute) == "AXButton" else { return false }
               return AXPrimitives.isRenameConfirmButton(
                   id: AXPrimitives.axString($0, "AXIdentifier"),
                   title: AXPrimitives.axString($0, kAXTitleAttribute),
                   desc: AXPrimitives.axString($0, kAXDescriptionAttribute),
                   enabled: AXPrimitives.axBool($0, kAXEnabledAttribute)
               )
           }) {
            if AXPrimitives.axPress(confirmBtn) == .success {
                confirmed = true
            }
        }
        if !confirmed {
            if AXUIElementPerformAction(tf, kAXConfirmAction as CFString) == .success {
                confirmed = true
            }
        }
        guard confirmed else {
            dismissRenameDialogIfPresent()
            throw CastorError(
                code: .internalError,
                message: "未能确认提交重命名标题（未找到确认按钮且 AXConfirm 失败）",
                retryable: true
            )
        }

        _ = AXPrimitives.waitUntil(
            timeoutSec: AXTuning.renameConfirmWaitSec,
            intervalMs: AXTuning.renamePollIntervalMs
        ) {
            guard let mw = AXPrimitives.getMainWindow(axApp) else { return false }
            if let current = AXPrimitives.findSidebarConversationById(mw, convId: convId) {
                if current.desc.contains(title) ||
                   AXPrimitives.axString(current.element, kAXTitleAttribute).contains(title) {
                    return true
                }
            }
            let stillSheet = AXPrimitives.axFind(mw, maxDepth: AXTuning.renameMenuItemDepth, pred: {
                AXPrimitives.axString($0, kAXRoleAttribute) == "AXSheet"
            }) != nil
            return !stillSheet
        }
        return true
    }
}
