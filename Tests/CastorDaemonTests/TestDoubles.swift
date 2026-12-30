import CastorDaemon
import CastorProtocol
import Darwin
import Foundation

// MARK: - InMemoryStore (CastorStoring test double)

actor InMemoryStore: CastorStoring {
    private var tasks: [String: TaskRecord] = [:]
    private var events: [String: [TaskEventRecord]] = [:]
    private var nextEventId: Int64 = 1
    private var slots: [String: SlotRecord] = [:] // key: "\(accountAlias)::\(convId)"
    private var metrics: [MetricSample] = []
    private var nextMetricId: Int64 = 1

    private func slotKey(_ accountAlias: String, _ convId: String) -> String {
        "\(accountAlias)::\(convId)"
    }

    func saveTask(_ task: TaskRecord) async throws {
        tasks[task.taskId] = task
    }

    func loadTask(taskId: String) async throws -> TaskRecord? {
        tasks[taskId]
    }

    func listTasks(includeTerminal: Bool, limit: Int) async throws -> [TaskRecord] {
        let filtered = tasks.values.filter { includeTerminal || !$0.phase.isTerminal }
        let sorted = filtered.sorted { $0.createdAt > $1.createdAt }
        return Array(sorted.prefix(max(0, limit)))
    }

    @discardableResult
    func appendTaskEvent(_ event: TaskEventRecord) async throws -> Int64 {
        var copy = event
        let assignedId = nextEventId
        copy.id = assignedId
        nextEventId += 1
        events[event.taskId, default: []].append(copy)
        return assignedId
    }

    func listTaskEvents(taskId: String, limit: Int) async throws -> [TaskEventRecord] {
        let list = events[taskId] ?? []
        if list.count <= limit { return list }
        return Array(list.suffix(limit))
    }

    func upsertSlot(_ slot: SlotRecord) async throws {
        slots[slotKey(slot.accountAlias, slot.convId)] = slot
    }

    func loadSlot(accountAlias: String, convId: String) async throws -> SlotRecord? {
        slots[slotKey(accountAlias, convId)]
    }

    func listSlots(accountAlias: String?) async throws -> [SlotRecord] {
        let all = Array(slots.values)
        if let accountAlias {
            return all.filter { $0.accountAlias == accountAlias }.sorted { $0.convId < $1.convId }
        }
        return all.sorted { $0.convId < $1.convId }
    }

    func leaseIdleSlot(accountAlias: String, mountDir: String, taskId: String, now: Date) async throws -> SlotRecord? {
        let canonMount = CastorPaths.canonicalPath(mountDir)
        let eligible = slots.values
            .filter { slot in
                slot.accountAlias == accountAlias &&
                CastorPaths.canonicalPath(slot.mountDir) == canonMount &&
                slot.status == .idle &&
                (slot.reservedUntil == nil || slot.reservedUntil! <= now)
            }
            .sorted { $0.lastUsedAt < $1.lastUsedAt }

        guard var chosen = eligible.first else { return nil }
        chosen.status = .busy
        chosen.busyTaskId = taskId
        chosen.reservedUntil = nil
        chosen.lastUsedAt = now
        slots[slotKey(chosen.accountAlias, chosen.convId)] = chosen
        return chosen
    }

    func claimSlotForFollowup(accountAlias: String, convId: String, taskId: String, now: Date) async throws -> SlotRecord? {
        let key = slotKey(accountAlias, convId)
        guard var slot = slots[key] else { return nil }
        if slot.status == .busy && slot.busyTaskId != taskId {
            return nil
        }
        if slot.status == .retired {
            return nil
        }
        slot.status = .busy
        slot.busyTaskId = taskId
        slot.reservedUntil = nil
        slot.lastUsedAt = now
        slot.turns += 1
        slots[key] = slot
        return slot
    }

    func releaseSlot(
        accountAlias: String,
        convId: String,
        outcome: String,
        reserveDurationSec: TimeInterval,
        now: Date
    ) async throws {
        let key = slotKey(accountAlias, convId)
        guard var slot = slots[key] else { return }
        slot.status = .idle
        slot.busyTaskId = nil
        slot.lastOutcome = outcome
        slot.lastUsedAt = now
        slot.reservedUntil = reserveDurationSec > 0 ? now.addingTimeInterval(reserveDurationSec) : nil
        slots[key] = slot
    }

    func markSlotStatus(accountAlias: String, convId: String, status: SlotStatus) async throws {
        let key = slotKey(accountAlias, convId)
        guard var slot = slots[key] else { return }
        slot.status = status
        if status != .busy {
            slot.busyTaskId = nil
        }
        slots[key] = slot
    }

    func deleteRetiredSlot(accountAlias: String, convId: String) async throws {
        let key = slotKey(accountAlias, convId)
        if let slot = slots[key], slot.status == .retired {
            slots.removeValue(forKey: key)
        }
    }

    func recordMetric(_ sample: MetricSample) async throws {
        var copy = sample
        copy.id = nextMetricId
        nextMetricId += 1
        metrics.append(copy)
    }

    func recentMetrics(op: String, limit: Int) async throws -> [MetricSample] {
        let matching = metrics.filter { $0.op == op }
        return Array(matching.suffix(max(0, limit)))
    }

    func pruneOldRecords(olderThan: Date) async throws {
        tasks = tasks.filter { !$0.value.phase.isTerminal || $0.value.updatedAt >= olderThan }
        metrics = metrics.filter { $0.ts >= olderThan }
    }
}

// MARK: - MockAXDriver (AXDriving test double)

actor MockAXDriver: AXDriving {
    struct DispatchCall: Sendable {
        let dir: String
        let mountDir: String
        let prompt: String
        let model: String?
        let preferredConvIds: [String]
        let excludedConvIds: [String]
        let allowFolderMenu: Bool
    }

    struct ContinueCall: Sendable {
        let convId: String
        let mountDir: String
        let prompt: String
        let model: String?
    }

    var state: AXSystemState
    var sidebarConvs: [String: SidebarConvSnapshot] = [:]
    var nextConvCounter: Int = 1

    var sidebarSnapshotCount: Int = 0
    var dispatchCalls: [DispatchCall] = []
    var continueCalls: [ContinueCall] = []
    var stopCalls: [String] = []
    var prepareCalls: [String] = []
    var deleteCalls: [String] = []
    var renameCalls: [(convId: String, title: String)] = []
    var attentionCalls: [String] = []
    var answerCalls: [(convId: String, expectTitle: String, buttonLabel: String)] = []
    var restartCount: Int = 0

    var dispatchErrorQueue: [CastorError] = []
    var continueErrorQueue: [CastorError] = []
    var attentionBehavior: (@Sendable (String) -> AXAttentionActionResult)?
    var answerBehavior: (@Sendable (String, String, String) -> Bool)?
    var draftInfo = AXDraftInfo(composerReady: true, hasDraft: false, draftLength: 0, draftText: nil)
    var deleteFailConvIds: Set<String> = []
    var deleteBehavior: (@Sendable (String) async throws -> Bool)?
    var currentModel: String? = "Neon"
    var availableModels: [String] = ["Pro", "Thinking", "Fast"]
    var listModelsError: Error? = nil
    var listModelsCallCount: Int = 0
    var onContinueHook: (@Sendable (ContinueCall) -> AXContinueResult)?
    var foldersByAccount: [String: [String]] = [:]
    var switchAccountCalls: [(targetAlias: String, preferredFingerprint: String?, preferredIndex: Int?)] = []
    var switchAccountError: Error? = nil

    init(connectedFolders: [String] = [], activeUserAlias: String = "tester", storedUserAliases: [String] = []) {
        let canonicalFolders = connectedFolders.map { CastorPaths.canonicalPath($0) }
        let aliases = storedUserAliases.isEmpty ? [activeUserAlias] : storedUserAliases
        self.foldersByAccount = [activeUserAlias: canonicalFolders]
        self.state = AXSystemState(
            tccTrusted: true,
            geminiInstalled: true,
            geminiRunning: true,
            geminiPid: 4242,
            geminiUptimeSec: 600,
            geminiRssBytes: 300 * 1024 * 1024,
            screenLocked: false,
            displayAsleep: false,
            activeUserAlias: activeUserAlias,
            storedUserAliases: aliases,
            connectedFolders: canonicalFolders
        )
    }

    func configureMultiAccount(
        activeAlias: String,
        storedAliases: [String],
        foldersByAccount: [String: [String]],
        switchError: Error? = nil
    ) {
        var canonMap: [String: [String]] = [:]
        for (k, v) in foldersByAccount {
            canonMap[k] = v.map { CastorPaths.canonicalPath($0) }
        }
        self.foldersByAccount = canonMap
        self.switchAccountError = switchError
        self.state.activeUserAlias = activeAlias
        self.state.storedUserAliases = storedAliases
        self.state.connectedFolders = canonMap[activeAlias] ?? []
    }

    func setAvailableModels(_ models: [String], current: String? = nil, error: Error? = nil) {
        self.availableModels = models
        if let current {
            self.currentModel = current
        }
        self.listModelsError = error
    }

    func setSystemState(_ newState: AXSystemState) {
        self.state = newState
    }

    func updateSystemState(_ mutate: @Sendable (inout AXSystemState) -> Void) {
        mutate(&self.state)
    }

    func setSidebarConv(_ snap: SidebarConvSnapshot) {
        sidebarConvs[snap.convId] = snap
    }

    func removeSidebarConv(_ convId: String) {
        sidebarConvs.removeValue(forKey: convId)
    }

    func setDraftInfo(_ info: AXDraftInfo) {
        self.draftInfo = info
    }

    func enqueueDispatchErrors(_ errors: [CastorError]) {
        self.dispatchErrorQueue.append(contentsOf: errors)
    }

    func enqueueContinueErrors(_ errors: [CastorError]) {
        self.continueErrorQueue.append(contentsOf: errors)
    }

    func setAttentionBehavior(_ handler: (@Sendable (String) -> AXAttentionActionResult)?) {
        self.attentionBehavior = handler
    }

    func setOnContinueHook(_ handler: (@Sendable (ContinueCall) -> AXContinueResult)?) {
        self.onContinueHook = handler
    }

    func setDeleteFailConvIds(_ ids: Set<String>) {
        self.deleteFailConvIds = ids
    }

    func setDeleteBehavior(_ handler: (@Sendable (String) async throws -> Bool)?) {
        self.deleteBehavior = handler
    }

    func resetSidebarSnapshotCount() {
        sidebarSnapshotCount = 0
    }

    // MARK: AXDriving conformance

    func systemState() async -> AXSystemState {
        state
    }

    func resolveMount(targetDir: String) async throws -> MountResolveResult {
        let canon = CastorPaths.canonicalPath(targetDir)
        let folders = state.connectedFolders.map { CastorPaths.canonicalPath($0) }

        if folders.contains(canon) {
            return MountResolveResult(
                targetDir: canon,
                folderMode: "exact",
                mountDir: canon,
                activeUserAlias: state.activeUserAlias,
                connectedFolders: folders
            )
        }
        // Longest matching parent
        let parents = folders
            .filter { folder in
                let prefix = folder.hasSuffix("/") ? folder : folder + "/"
                return canon.hasPrefix(prefix)
            }
            .sorted { $0.count > $1.count }

        if let best = parents.first {
            return MountResolveResult(
                targetDir: canon,
                folderMode: "parent",
                mountDir: best,
                activeUserAlias: state.activeUserAlias,
                connectedFolders: folders
            )
        }

        return MountResolveResult(
            targetDir: canon,
            folderMode: "unconnected",
            mountDir: nil,
            activeUserAlias: state.activeUserAlias,
            connectedFolders: folders
        )
    }

    func sidebarSnapshot() async throws -> [SidebarConvSnapshot] {
        sidebarSnapshotCount += 1
        return Array(sidebarConvs.values).sorted { $0.convId < $1.convId }
    }

    func dispatch(
        dir: String,
        mountDir: String,
        prompt: String,
        model: String?,
        preferredConvIds: [String],
        excludedConvIds: [String],
        allowFolderMenu: Bool
    ) async throws -> AXDispatchResult {
        dispatchCalls.append(DispatchCall(
            dir: dir,
            mountDir: mountDir,
            prompt: prompt,
            model: model,
            preferredConvIds: preferredConvIds,
            excludedConvIds: excludedConvIds,
            allowFolderMenu: allowFolderMenu
        ))

        if !dispatchErrorQueue.isEmpty {
            throw dispatchErrorQueue.removeFirst()
        }

        let excluded = Set(excludedConvIds)
        let convId: String
        let mode: String
        if let reuse = preferredConvIds.first(where: { !excluded.contains($0) }) {
            convId = reuse
            mode = "reuse"
        } else {
            guard allowFolderMenu else {
                throw CastorError(code: .poolExhausted, message: "No idle slots available and allowFolderMenu=false")
            }
            convId = "conv-\(nextConvCounter)"
            nextConvCounter += 1
            mode = "new_menu"
        }

        sidebarConvs[convId] = SidebarConvSnapshot(
            convId: convId,
            titleDesc: "Task \(convId)",
            isBusy: true,
            needsAttention: false,
            isSelected: true
        )

        return AXDispatchResult(
            convId: convId,
            mountDir: CastorPaths.canonicalPath(mountDir),
            mode: mode,
            modelUsed: model ?? currentModel,
            backupSkipped: false
        )
    }

    func continueConv(convId: String, mountDir: String, prompt: String, model: String?) async throws -> AXContinueResult {
        let call = ContinueCall(convId: convId, mountDir: mountDir, prompt: prompt, model: model)
        continueCalls.append(call)

        if !continueErrorQueue.isEmpty {
            throw continueErrorQueue.removeFirst()
        }

        if let hook = onContinueHook {
            return hook(call)
        }

        if var snap = sidebarConvs[convId] {
            snap.isBusy = true
            sidebarConvs[convId] = snap
        } else {
            sidebarConvs[convId] = SidebarConvSnapshot(
                convId: convId,
                titleDesc: "Task \(convId)",
                isBusy: true,
                needsAttention: false,
                isSelected: true
            )
        }
        return AXContinueResult(
            convId: convId,
            sent: true,
            alreadyInProgress: false,
            needsAttention: false,
            backupSkipped: false,
            modelUsed: model ?? currentModel
        )
    }

    func stopConv(convId: String, waitSec: Double) async throws -> Bool {
        stopCalls.append(convId)
        if var snap = sidebarConvs[convId] {
            snap.isBusy = false
            snap.needsAttention = false
            sidebarConvs[convId] = snap
        }
        return true
    }

    func preparePoolSlot(dir: String) async throws -> AXPrepareResult {
        prepareCalls.append(dir)
        let convId = "pool-\(nextConvCounter)"
        nextConvCounter += 1
        sidebarConvs[convId] = SidebarConvSnapshot(
            convId: convId,
            titleDesc: "Prepared \(convId)",
            isBusy: false,
            needsAttention: false,
            isSelected: false
        )
        return AXPrepareResult(convId: convId, mountDir: CastorPaths.canonicalPath(dir), idleReady: true)
    }

    func deleteConv(convId: String) async throws -> Bool {
        deleteCalls.append(convId)
        if let behavior = deleteBehavior {
            let deleted = try await behavior(convId)
            if deleted {
                sidebarConvs.removeValue(forKey: convId)
            }
            return deleted
        }
        if deleteFailConvIds.contains(convId) {
            return false
        }
        sidebarConvs.removeValue(forKey: convId)
        return true
    }

    func renameConv(convId: String, title: String) async throws -> Bool {
        renameCalls.append((convId, title))
        if var snap = sidebarConvs[convId] {
            snap.titleDesc = title
            sidebarConvs[convId] = snap
        }
        return true
    }

    func allowToolOrBackupConfirmation(convId: String) async throws -> AXAttentionActionResult {
        attentionCalls.append(convId)
        if let behavior = attentionBehavior {
            let res = behavior(convId)
            if !res.stillNeedsAttention, var snap = sidebarConvs[convId] {
                snap.needsAttention = false
                snap.isBusy = true
                sidebarConvs[convId] = snap
            }
            return res
        }
        if var snap = sidebarConvs[convId] {
            snap.needsAttention = false
            snap.isBusy = true
            sidebarConvs[convId] = snap
        }
        return AXAttentionActionResult(convId: convId, toolAllowed: "run_shell", backupSkipped: false, stillNeedsAttention: false)
    }

    func setAnswerBehavior(_ fn: (@Sendable (String, String, String) -> Bool)?) {
        answerBehavior = fn
    }

    func answerConfirmation(convId: String, expectTitle: String, buttonLabel: String) async throws -> Bool {
        answerCalls.append((convId: convId, expectTitle: expectTitle, buttonLabel: buttonLabel))
        if let behavior = answerBehavior {
            let ok = behavior(convId, expectTitle, buttonLabel)
            if ok, var snap = sidebarConvs[convId] {
                snap.needsAttention = false
                snap.isBusy = true
                sidebarConvs[convId] = snap
            }
            return ok
        }
        if var snap = sidebarConvs[convId] {
            snap.needsAttention = false
            snap.isBusy = true
            sidebarConvs[convId] = snap
        }
        return true
    }

    func inspectComposerDraft(includeText: Bool) async throws -> AXDraftInfo {
        if includeText {
            return draftInfo
        }
        return AXDraftInfo(
            composerReady: draftInfo.composerReady,
            hasDraft: draftInfo.hasDraft,
            draftLength: draftInfo.draftLength,
            draftText: nil
        )
    }

    func readModel() async throws -> String? {
        currentModel
    }

    func listModels() async throws -> AXModelsResult {
        listModelsCallCount += 1
        if let listModelsError {
            throw listModelsError
        }
        return AXModelsResult(models: availableModels, currentModel: currentModel)
    }

    func restartGeminiApp() async throws {
        restartCount += 1
        state.geminiRunning = true
        state.geminiUptimeSec = 1
        state.geminiRssBytes = 200 * 1024 * 1024
    }

    func allAccountConnectedFolders() async -> [String: [String]] {
        if !foldersByAccount.isEmpty {
            return foldersByAccount
        }
        guard let alias = state.activeUserAlias else { return [:] }
        return [alias: state.connectedFolders]
    }

    func inspectAccountMenu() async throws -> [AXAccountMenuEntry] {
        let active = state.activeUserAlias
        return state.storedUserAliases.enumerated().map { idx, alias in
            let email = "\(alias)@example.com"
            return AXAccountMenuEntry(
                index: idx,
                fingerprint: AccountsConfigStore.fingerprint(forMenuLabel: email),
                label: email,
                isActiveInMenu: alias == active
            )
        }
    }

    func switchAccount(
        targetAlias: String,
        preferredFingerprint: String?,
        preferredIndex: Int?
    ) async throws -> AXAccountSwitchResult {
        switchAccountCalls.append((targetAlias, preferredFingerprint, preferredIndex))
        if let err = switchAccountError {
            throw err
        }
        let prev = state.activeUserAlias
        state.activeUserAlias = targetAlias
        state.connectedFolders = foldersByAccount[targetAlias] ?? []
        return AXAccountSwitchResult(
            switched: prev != targetAlias,
            previousAlias: prev,
            activeAlias: targetAlias,
            message: "Switched to \(targetAlias)",
            discoveredEntries: state.storedUserAliases.enumerated().map { idx, alias in
                let email = "\(alias)@example.com"
                return AXAccountMenuEntry(
                    index: idx,
                    fingerprint: AccountsConfigStore.fingerprint(forMenuLabel: email),
                    label: email,
                    isActiveInMenu: alias == targetAlias
                )
            }
        )
    }
}

// MARK: - Lightweight POSIX AF_UNIX Test Client

final class TestUnixClient: @unchecked Sendable {
    let fd: Int32
    private var readBuf = Data()

    init(socketURL: URL) throws {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw CastorError(code: .daemonUnavailable, message: "socket() failed")
        }
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(socketURL.path.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for i in 0..<bytes.count {
                    dst[i] = bytes[i]
                }
            }
        }
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            let err = String(cString: strerror(errno))
            Darwin.close(fd)
            throw CastorError(code: .daemonUnavailable, message: "connect() failed: \(err)")
        }
        self.fd = fd
    }

    deinit {
        Darwin.close(fd)
    }

    func send(_ request: CDPRequest) throws {
        let line = try CDPFrame.request(request).encodeLine()
        try line.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, base.advanced(by: off), raw.count - off)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw CastorError(code: .internalError, message: "write failed")
                }
                off += n
            }
        }
    }

    func readFrame(timeoutMs: Int32 = 5000) throws -> CDPFrame {
        while true {
            if let nl = readBuf.firstIndex(of: 0x0A) {
                let line = Data(readBuf[readBuf.startIndex..<nl])
                readBuf.removeSubrange(readBuf.startIndex...nl)
                return try CDPFrame.decode(line: line)
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = Darwin.poll(&pfd, 1, timeoutMs)
            if pr == 0 {
                throw CastorError(code: .timeout, message: "Timed out waiting for CDP frame")
            }
            if pr < 0 {
                if errno == EINTR { continue }
                throw CastorError(code: .internalError, message: "poll failed")
            }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 {
                throw CastorError(code: .daemonUnavailable, message: "EOF from socket")
            }
            readBuf.append(contentsOf: chunk[0..<n])
        }
    }

    func rpc(method: String, params: JSONValue? = nil, id: String = UUID().uuidString) throws -> CDPResponse {
        try send(CDPRequest(id: id, method: method, params: params))
        let frame = try readFrame()
        guard case .response(let resp) = frame else {
            throw CastorError(code: .internalError, message: "Expected response frame")
        }
        return resp
    }
}

// MARK: - Temp Directory Helpers

func makeTempTestDir(prefix: String = "cd") throws -> URL {
    let shortId = UUID().uuidString.prefix(8).lowercased()
    let url = URL(fileURLWithPath: "/tmp/\(prefix)-\(shortId)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func waitUntil(
    timeoutSec: Double = 5.0,
    pollMs: UInt64 = 20,
    _ predicate: () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSec)
    while Date() < deadline {
        if await predicate() {
            return true
        }
        try? await Task.sleep(nanoseconds: pollMs * 1_000_000)
    }
    return await predicate()
}
