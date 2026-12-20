import AppKit
import ApplicationServices
import CastorAX
import CastorMCP
import CastorProtocol
import Foundation

@MainActor
public final class NewTaskDraft: ObservableObject {
    @Published public var dir: String = ""
    @Published public var briefText: String = ""
    @Published public var convTitle: String = ""
    @Published public var model: String = ""
    @Published public var timeoutMinutes: Int = 15
    @Published public var ephemeral: Bool = true
    @Published public var mountResolution: MountResolveResult?
    @Published public var isResolvingMount: Bool = false
    @Published public var isSubmitting: Bool = false
    @Published public var submitError: String?

    public init() {}
}

@MainActor
public final class ConsoleStore: ObservableObject {
    public enum ConsoleTab: String, CaseIterable, Sendable {
        case tasks
        case pool
        case integrations

        public var title: String {
            switch self {
            case .tasks: return L("Tasks", zh: "任务")
            case .pool: return L("Sessions", zh: "会话")
            case .integrations: return L("Integrations", zh: "系统集成")
            }
        }

        public var iconName: String {
            switch self {
            case .tasks: return "tray.full.fill"
            case .pool: return "square.stack.3d.up.fill"
            case .integrations: return "slider.horizontal.3"
            }
        }
    }

    public enum LANSnippetFormat: String, CaseIterable, Sendable {
        case mcpJSON
        case codexTOML
        case curlTest

        public var label: String {
            switch self {
            case .mcpJSON: return "Claude / Cursor"
            case .codexTOML: return "Codex CLI"
            case .curlTest: return "curl"
            }
        }
    }

    public enum TaskFilter: String, CaseIterable, Sendable {
        case all
        case active
        case done
        case issues

        public var label: String {
            switch self {
            case .all: return L("All", zh: "全部")
            case .active: return L("Active", zh: "进行中")
            case .done: return L("Done", zh: "已完成")
            case .issues: return L("Issues", zh: "异常")
            }
        }
    }

    public enum DetailTab: String, CaseIterable, Sendable {
        case output
        case timeline
    }

    // Navigation & view state
    public static let fallbackModelOptions: [String] = ["Pro", "Thinking", "Fast"]

    @Published public var selectedTab: ConsoleTab
    @Published public var hoveredTab: ConsoleTab? = nil
    @Published public var isBriefExpanded: Bool = false
    @Published public var showRawOutput: Bool = false
    @Published public var showTechnicalTimeline: Bool = false
    @Published public var availableModels: [String] = ConsoleStore.fallbackModelOptions
    @Published public var currentGeminiModel: String? = nil
    @Published public var isLoadingModels: Bool = false
    @Published public var taskFilter: TaskFilter = .all
    @Published public var searchQuery: String = ""
    @Published public var selectedTaskId: String?
    @Published public var selectedDetailTab: DetailTab = .output
    @Published public var showNewTaskSheet: Bool = false
    @Published public var composerText: String = ""
    @Published public var isSendingComposer: Bool = false
    @Published public var copiedTextFeedback: String?
    @Published public var hoveredTaskId: String? = nil
    @Published public var pendingDeleteSlot: SlotRecord? = nil
    @Published public var showUninstallConfirmation: Bool = false
    @Published public var toastMessage: String?
    @Published public var toastIsError: Bool = false
    @Published public var languagePreference: AppLanguagePreference = CastorLocalization.preference
    @Published public var appLanguage: AppLanguage = CastorLocalization.language

    // Live daemon / tasks / pool state
    @Published public var daemonConnected: Bool = false
    @Published public var daemonHealth: DaemonHealthResult?
    @Published public var localTCCTrusted: Bool = AXIsProcessTrusted()
    @Published public var tasks: [TaskRecord] = []
    @Published public var selectedTaskDetail: TaskDetailResult?
    @Published public var poolStatus: PoolStatusResult?
    @Published public var isRefreshing: Bool = false
    @Published public var isManagingDaemon: Bool = false

    // Pool management state
    @Published public var prepareDir: String = ""
    @Published public var prepareCount: Int = 1
    @Published public var isPreparingSlot: Bool = false
    @Published public var pruneKeepPerMount: Int = 2
    @Published public var prunePreview: PoolPruneResult?
    @Published public var isPruning: Bool = false

    // LAN gateway state
    @Published public var lanStatus: LANStatusResult?
    @Published public var isUpdatingLAN: Bool = false
    @Published public var lanPortDraft: String = "17890"
    @Published public var lanShowToken: Bool = false
    @Published public var lanSnippetFormat: LANSnippetFormat = .mcpJSON

    public let newTaskDraft = NewTaskDraft()
    public let onboardingViewModel: OnboardingViewModel
    public let updater: CastorUpdater
    public let isSnapshot: Bool

    public var onStatusSummaryChanged: ((_ activeCount: Int, _ daemonOnline: Bool, _ tccTrusted: Bool) -> Void)?
    public var onOpenOnboardingRequested: (() -> Void)?
    public var onHideToMenuBarRequested: (() -> Void)?

    private var refreshTimer: Timer?
    private var currentPollingIntervalSec: TimeInterval = 0
    private var subscribeTask: Task<Void, Never>?
    private var eventDebounceTask: Task<Void, Never>?
    private var mountResolveTask: Task<Void, Never>?
    private var toastClearTask: Task<Void, Never>?
    private var copyClearTask: Task<Void, Never>?
    private var languageObserver: NSObjectProtocol?
    private var isStarted = false
    private var lastSystemStateRefreshAt: Date = .distantPast
    public private(set) var isConsoleVisible: Bool = true

    public init(
        initialTab: ConsoleTab = .tasks,
        openNewTask: Bool = false,
        isSnapshot: Bool = false
    ) {
        self.selectedTab = initialTab
        self.showNewTaskSheet = openNewTask
        self.isSnapshot = isSnapshot
        self.onboardingViewModel = OnboardingViewModel(initialStep: 1, isSnapshot: isSnapshot)
        self.updater = CastorUpdater(isSnapshot: isSnapshot)

        let folders = onboardingViewModel.connectedFolders
        if let firstFolder = folders.first {
            self.newTaskDraft.dir = firstFolder
            self.prepareDir = firstFolder
        }
    }

    // MARK: - Computed Helpers

    public var filteredTasks: [TaskRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return tasks.filter { task in
            let matchesFilter: Bool = {
                switch taskFilter {
                case .all:
                    return true
                case .active:
                    return !task.phase.isTerminal
                case .done:
                    return task.phase == .done
                case .issues:
                    return task.phase.isIssue
                }
            }()
            guard matchesFilter else { return false }
            guard !query.isEmpty else { return true }
            let hay = [
                task.taskId,
                task.convTitle ?? "",
                task.briefText,
                task.projectDir,
                task.summary ?? "",
            ].joined(separator: "\n").lowercased()
            return hay.contains(query)
        }
    }

    public var activeTaskCount: Int {
        tasks.filter { !$0.phase.isTerminal }.count
    }

    public var selectedTaskRecord: TaskRecord? {
        if let detail = selectedTaskDetail, detail.task.taskId == selectedTaskId {
            return detail.task
        }
        guard let selectedTaskId else { return nil }
        return tasks.first(where: { $0.taskId == selectedTaskId })
    }

    public var availableConnectedFolders: [String] {
        if let fromHealth = daemonHealth?.connectedFolders, !fromHealth.isEmpty {
            return fromHealth
        }
        return onboardingViewModel.connectedFolders
    }

    public var effectiveTCCTrusted: Bool {
        if isSnapshot { return true }
        return (daemonHealth?.tccTrusted ?? false) || localTCCTrusted
    }

    public var profileDisplayName: String {
        let _ = appLanguage
        let alias = daemonHealth?.activeUserAlias ?? onboardingViewModel.activeUserAlias
        guard let alias = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty else {
            return L("Not signed in", zh: "未登录")
        }
        if alias.lowercased().hasPrefix("user") {
            let suffix = String(alias.dropFirst(4))
            if !suffix.isEmpty, Int(suffix) != nil {
                return L("Account \(suffix)", zh: "账号 \(suffix)")
            }
        }
        return alias.contains("@") ? alias : L("Signed in", zh: "已登录")
    }

    // MARK: - Lifecycle & Live Event Stream

    public func start() {
        guard !isSnapshot, !isStarted else { return }
        isStarted = true

        updateRefreshTimerCadence()

        if subscribeTask == nil {
            subscribeTask = Task.detached(priority: .utility) { [weak self] in
                await Self.runSubscriptionLoop(store: self)
            }
        }

        if languageObserver == nil {
            languageObserver = NotificationCenter.default.addObserver(
                forName: CastorLocalization.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncLanguage()
                }
            }
        }

        updater.start()

        Task { @MainActor [weak self] in
            await self?.refreshAll(quiet: false)
            self?.refreshAvailableModels(forceRefresh: false)
        }
    }

    public func stop() {
        isStarted = false
        updater.stop()
        if let obs = languageObserver {
            NotificationCenter.default.removeObserver(obs)
            languageObserver = nil
        }
        refreshTimer?.invalidate()
        refreshTimer = nil
        currentPollingIntervalSec = 0
        eventDebounceTask?.cancel()
        eventDebounceTask = nil
        subscribeTask?.cancel()
        subscribeTask = nil
        mountResolveTask?.cancel()
        mountResolveTask = nil
    }

    public func setConsoleVisible(_ visible: Bool) {
        guard !isSnapshot, isConsoleVisible != visible else { return }
        isConsoleVisible = visible
        updateRefreshTimerCadence()
        if visible && isStarted {
            Task { @MainActor [weak self] in
                await self?.refreshAll(quiet: true)
            }
        }
    }

    private func effectivePollingInterval() -> TimeInterval {
        if !isConsoleVisible {
            return 20.0
        }
        return activeTaskCount > 0 ? 2.5 : 8.0
    }

    private func updateRefreshTimerCadence() {
        guard isStarted, !isSnapshot else { return }
        let target = effectivePollingInterval()
        if refreshTimer != nil, abs(currentPollingIntervalSec - target) < 0.1 {
            return
        }
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: target, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAll(quiet: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
        currentPollingIntervalSec = target
    }

    public func syncLanguage() {
        languagePreference = CastorLocalization.preference
        appLanguage = CastorLocalization.language
        onboardingViewModel.syncLanguage()
    }

    public func setLanguagePreference(_ newPreference: AppLanguagePreference) {
        CastorLocalization.setPreference(newPreference)
        syncLanguage()
    }

    private nonisolated static func runSubscriptionLoop(store: ConsoleStore?) async {
        var backoffNs: UInt64 = 1_000_000_000
        while !Task.isCancelled {
            let client = UnixSocketClient(socketURL: CastorPaths.socketPath())
            do {
                try await client.subscribe(taskId: nil) { event in
                    await MainActor.run {
                        store?.handleDaemonEvent(event)
                    }
                }
                backoffNs = 1_000_000_000
            } catch {
                try? await Task.sleep(nanoseconds: backoffNs)
                backoffNs = min(5_000_000_000, backoffNs * 2)
            }
        }
    }

    private func handleDaemonEvent(_ event: CDPEvent) {
        if Task.isCancelled { return }
        eventDebounceTask?.cancel()
        eventDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.refreshAll(quiet: true)
        }
    }

    private func shouldUpdateHealth(_ existing: DaemonHealthResult?, with incoming: DaemonHealthResult) -> Bool {
        guard let existing else { return true }
        if existing.daemonVersion != incoming.daemonVersion ||
            existing.pid != incoming.pid ||
            existing.tccTrusted != incoming.tccTrusted ||
            existing.activeTaskCount != incoming.activeTaskCount ||
            existing.idleSlotCount != incoming.idleSlotCount ||
            existing.connectedFolders != incoming.connectedFolders ||
            existing.activeUserAlias != incoming.activeUserAlias ||
            existing.geminiInstalled != incoming.geminiInstalled ||
            existing.geminiRunning != incoming.geminiRunning ||
            existing.displayAsleep != incoming.displayAsleep ||
            existing.screenLocked != incoming.screenLocked {
            return true
        }
        if isConsoleVisible && selectedTab == .integrations && abs(existing.uptimeSec - incoming.uptimeSec) >= 1.0 {
            return true
        }
        return false
    }

    // MARK: - Refresh RPCs

    public func refreshAll(quiet: Bool = false) async {
        guard !isSnapshot else { return }
        if !quiet { isRefreshing = true }
        defer { if !quiet { isRefreshing = false } }

        let socketURL = CastorPaths.socketPath()

        if !isConsoleVisible && quiet {
            let health: DaemonHealthResult? = await Task.detached(priority: .utility) {
                let client = UnixSocketClient(socketURL: socketURL)
                return try? await client.callTyped(
                    method: "daemon.health",
                    timeoutSec: 2.0
                )
            }.value

            let trustedNow = AXIsProcessTrusted()
            if localTCCTrusted != trustedNow {
                localTCCTrusted = trustedNow
            }
            applyDaemonHealth(health, trustedNow: trustedNow)
            updateRefreshTimerCadence()
            onStatusSummaryChanged?(
                health?.activeTaskCount ?? activeTaskCount,
                daemonConnected,
                effectiveTCCTrusted
            )
            return
        }

        let currentSelectedId = selectedTaskId
        let shouldFetchLAN = (!quiet || selectedTab == .integrations || lanStatus == nil)

        let snapshot = await Task.detached(priority: .userInitiated) {
            let client = UnixSocketClient(socketURL: socketURL)
            async let healthReq: DaemonHealthResult? = try? client.callTyped(
                method: "daemon.health",
                timeoutSec: 2.0
            )
            async let tasksReq: TaskListResult? = try? client.callTyped(
                method: "task.list",
                params: TaskListParams(includeFinished: true, limit: 100),
                timeoutSec: 3.0
            )
            async let poolReq: PoolStatusResult? = try? client.callTyped(
                method: "pool.status",
                timeoutSec: 3.0
            )
            async let lanReq: LANStatusResult? = shouldFetchLAN
                ? (try? client.callTyped(method: "lan.status", timeoutSec: 2.0))
                : nil

            let health = await healthReq
            let list = await tasksReq
            let pool = await poolReq
            let lan = await lanReq

            var detail: TaskDetailResult?
            if let currentSelectedId {
                detail = try? await client.callTyped(
                    method: "task.get",
                    params: TaskGetParams(taskId: currentSelectedId),
                    timeoutSec: 3.0
                )
            }
            return (health, list, pool, detail, lan)
        }.value

        let trustedNow = AXIsProcessTrusted()
        if localTCCTrusted != trustedNow {
            localTCCTrusted = trustedNow
        }

        let now = Date()
        if !quiet || selectedTab == .integrations || now.timeIntervalSince(lastSystemStateRefreshAt) >= 30.0 {
            lastSystemStateRefreshAt = now
            onboardingViewModel.refreshSystemStateAsync()
        }

        applyDaemonHealth(snapshot.0, trustedNow: trustedNow)

        if let list = snapshot.1 {
            if tasks != list.tasks {
                tasks = list.tasks
            }
            if let sel = selectedTaskId {
                if !tasks.contains(where: { $0.taskId == sel }) {
                    selectedTaskId = tasks.first?.taskId
                    selectedTaskDetail = nil
                }
            } else {
                selectedTaskId = tasks.first?.taskId
            }
        }

        if let pool = snapshot.2, poolStatus != pool {
            poolStatus = pool
        }

        if let lan = snapshot.4 {
            applyLANStatus(lan)
        }

        if let detail = snapshot.3, detail.task.taskId == selectedTaskId {
            if selectedTaskDetail != detail {
                selectedTaskDetail = detail
            }
        } else if let newSel = selectedTaskId,
                  selectedTaskDetail?.task.taskId != newSel,
                  snapshot.0 != nil {
            await refreshSelectedTaskDetail()
        }

        if prepareDir.isEmpty, let first = availableConnectedFolders.first {
            prepareDir = first
        }
        if newTaskDraft.dir.isEmpty, let first = availableConnectedFolders.first {
            newTaskDraft.dir = first
            resolveDraftMount()
        }

        updateRefreshTimerCadence()
        onStatusSummaryChanged?(
            activeTaskCount,
            daemonConnected,
            effectiveTCCTrusted
        )
    }

    private func applyDaemonHealth(_ health: DaemonHealthResult?, trustedNow: Bool) {
        if let health {
            if !daemonConnected { daemonConnected = true }
            if shouldUpdateHealth(daemonHealth, with: health) {
                daemonHealth = health
            }
            if !onboardingViewModel.daemonHealthy { onboardingViewModel.daemonHealthy = true }
            if onboardingViewModel.daemonPid != health.pid { onboardingViewModel.daemonPid = health.pid }
            let mergedTCC = health.tccTrusted || trustedNow
            if onboardingViewModel.tccTrusted != mergedTCC { onboardingViewModel.tccTrusted = mergedTCC }
        } else {
            if daemonConnected { daemonConnected = false }
            if daemonHealth != nil { daemonHealth = nil }
            if onboardingViewModel.daemonHealthy { onboardingViewModel.daemonHealthy = false }
            if onboardingViewModel.daemonPid != nil { onboardingViewModel.daemonPid = nil }
        }
    }

    public func refreshSelectedTaskDetail() async {
        guard !isSnapshot, let taskId = selectedTaskId else { return }
        let socketURL = CastorPaths.socketPath()
        let detail: TaskDetailResult? = await Task.detached(priority: .userInitiated) {
            let client = UnixSocketClient(socketURL: socketURL)
            return try? await client.callTyped(
                method: "task.get",
                params: TaskGetParams(taskId: taskId),
                timeoutSec: 3.0
            )
        }.value

        if let detail, detail.task.taskId == selectedTaskId, selectedTaskDetail != detail {
            selectedTaskDetail = detail
        }
    }

    public func selectTab(_ tab: ConsoleTab) {
        selectedTab = tab
        if !isSnapshot {
            Task { @MainActor [weak self] in
                await self?.refreshAll(quiet: true)
            }
        }
    }

    public func selectTask(_ taskId: String) {
        if selectedTaskId != taskId {
            selectedTaskId = taskId
            composerText = ""
            isBriefExpanded = false
            showTechnicalTimeline = false
            selectedTaskDetail = nil
        }
        Task { @MainActor [weak self] in
            await self?.refreshSelectedTaskDetail()
        }
    }

    public func jumpToTask(_ taskId: String) {
        selectedTab = .tasks
        taskFilter = .all
        searchQuery = ""
        selectTask(taskId)
    }

    // MARK: - Task Dispatch & Interventions

    public func openNewTaskComposer() {
        selectedTab = .tasks
        if newTaskDraft.dir.isEmpty, let first = availableConnectedFolders.first {
            newTaskDraft.dir = first
        }
        newTaskDraft.submitError = nil
        showNewTaskSheet = true
        resolveDraftMount()
        refreshAvailableModels(forceRefresh: false)
    }

    public func prefillRunAgain(from task: TaskRecord) {
        newTaskDraft.dir = task.projectDir
        newTaskDraft.briefText = task.briefText
        newTaskDraft.convTitle = task.convTitle ?? ""
        newTaskDraft.model = ConsoleDisplayFormatter.cleanModelName(task.model) ?? ""
        newTaskDraft.timeoutMinutes = max(1, Int((task.timeoutSec / 60.0).rounded()))
        newTaskDraft.ephemeral = task.ephemeral
        newTaskDraft.submitError = nil
        selectedTab = .tasks
        showNewTaskSheet = true
        resolveDraftMount()
        refreshAvailableModels(forceRefresh: false)
    }

    public func refreshAvailableModels(forceRefresh: Bool = false) {
        guard !isSnapshot else { return }
        if isLoadingModels && !forceRefresh { return }

        isLoadingModels = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            let fetched: ModelListResult? = await Task.detached(priority: .userInitiated) {
                let client = UnixSocketClient(socketURL: socketURL)
                return try? await client.callTyped(
                    method: "models.list",
                    params: ModelListParams(refresh: forceRefresh),
                    timeoutSec: 12.0
                )
            }.value

            guard let self else { return }
            self.isLoadingModels = false

            if let fetched {
                let cleaned = fetched.models.compactMap { ConsoleDisplayFormatter.cleanModelName($0) }
                var deduped: [String] = []
                var seenLower = Set<String>()
                for item in cleaned {
                    let key = item.lowercased()
                    if seenLower.insert(key).inserted {
                        deduped.append(item)
                    }
                }
                self.availableModels = deduped.isEmpty ? Self.fallbackModelOptions : deduped
                self.currentGeminiModel = ConsoleDisplayFormatter.cleanModelName(fetched.currentModel)
            } else if self.availableModels.isEmpty {
                self.availableModels = Self.fallbackModelOptions
            }
        }
    }

    public func chooseDirectoryWithPanel() {
        guard !isSnapshot else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("Select Workspace", zh: "选择工作目录")
        let trimmed = newTaskDraft.dir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = CastorPaths.canonicalPath(trimmed)
            if FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            newTaskDraft.dir = url.path
            resolveDraftMount()
        }
    }

    public func resolveDraftMount() {
        guard !isSnapshot else { return }
        let rawDir = newTaskDraft.dir.trimmingCharacters(in: .whitespacesAndNewlines)
        mountResolveTask?.cancel()
        guard !rawDir.isEmpty else {
            newTaskDraft.mountResolution = nil
            newTaskDraft.isResolvingMount = false
            return
        }

        newTaskDraft.isResolvingMount = true
        let socketURL = CastorPaths.socketPath()
        mountResolveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let resolved: MountResolveResult? = await Task.detached(priority: .userInitiated) {
                let client = UnixSocketClient(socketURL: socketURL)
                return try? await client.callTyped(
                    method: "mount.resolve",
                    params: MountResolveParams(dir: rawDir),
                    timeoutSec: 2.5
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.newTaskDraft.mountResolution = resolved
            self.newTaskDraft.isResolvingMount = false
        }
    }

    public func submitNewTask() {
        guard !isSnapshot, !newTaskDraft.isSubmitting else { return }
        let dir = newTaskDraft.dir.trimmingCharacters(in: .whitespacesAndNewlines)
        let brief = newTaskDraft.briefText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else {
            newTaskDraft.submitError = L("Please choose a project directory.", zh: "请先选择项目文件夹。")
            return
        }
        guard !brief.isEmpty else {
            newTaskDraft.submitError = L("Please enter task instructions.", zh: "请输入任务说明。")
            return
        }

        let title = newTaskDraft.convTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = newTaskDraft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let timeoutSec = Double(max(1, newTaskDraft.timeoutMinutes) * 60)
        let ephemeral = newTaskDraft.ephemeral

        newTaskDraft.isSubmitting = true
        newTaskDraft.submitError = nil
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let result: TaskSubmitResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "task.submit",
                        params: TaskSubmitParams(
                            dir: dir,
                            briefText: brief,
                            model: model.isEmpty ? nil : model,
                            timeoutSec: timeoutSec,
                            convTitle: title.isEmpty ? nil : title,
                            allowFolderMenu: false,
                            ephemeral: ephemeral
                        ),
                        timeoutSec: 15.0
                    )
                }.value

                guard let self else { return }
                self.newTaskDraft.isSubmitting = false
                self.newTaskDraft.briefText = ""
                self.newTaskDraft.convTitle = ""
                self.showNewTaskSheet = false
                self.selectedTab = .tasks
                self.taskFilter = .all
                self.selectedTaskId = result.task.taskId
                self.showToast(L("Task started", zh: "任务已提交后台执行"))
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.newTaskDraft.isSubmitting = false
                self.newTaskDraft.submitError = Self.describeError(error)
            }
        }
    }

    public func sendComposerAction() {
        guard !isSnapshot, !isSendingComposer, let task = selectedTaskRecord else { return }
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        isSendingComposer = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                if !task.phase.isTerminal {
                    let _: JSONValue = try await Task.detached(priority: .userInitiated) {
                        let client = UnixSocketClient(socketURL: socketURL)
                        return try await client.callTyped(
                            method: "task.steer",
                            params: TaskSteerParams(taskId: task.taskId, text: text),
                            timeoutSec: 15.0
                        )
                    }.value
                    guard let self else { return }
                    self.composerText = ""
                    self.isSendingComposer = false
                    self.showToast(L("Guidance sent", zh: "纠偏指令已发送"))
                    await self.refreshAll(quiet: true)
                } else if let convId = task.convId, !task.ephemeral {
                    let result: TaskSubmitResult = try await Task.detached(priority: .userInitiated) {
                        let client = UnixSocketClient(socketURL: socketURL)
                        return try await client.callTyped(
                            method: "task.followup",
                            params: TaskFollowupParams(convId: convId, dir: task.projectDir, text: text),
                            timeoutSec: 15.0
                        )
                    }.value
                    guard let self else { return }
                    self.composerText = ""
                    self.isSendingComposer = false
                    self.selectedTaskId = result.task.taskId
                    self.showToast(L("Follow-up sent", zh: "追问已发送"))
                    await self.refreshAll(quiet: true)
                } else {
                    self?.isSendingComposer = false
                }
            } catch {
                guard let self else { return }
                self.isSendingComposer = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func cancelSelectedTask() {
        guard !isSnapshot, let task = selectedTaskRecord, !task.phase.isTerminal else { return }
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let _: JSONValue = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "task.cancel",
                        params: TaskCancelParams(taskId: task.taskId),
                        timeoutSec: 10.0
                    )
                }.value
                guard let self else { return }
                self.showToast(L("Task cancelled", zh: "任务已取消"))
                await self.refreshAll(quiet: true)
            } catch {
                self?.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    // MARK: - Pool Actions

    public func prepareSlots() {
        guard !isSnapshot, !isPreparingSlot else { return }
        let dir = prepareDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else {
            showToast(L("Select a connected directory first.", zh: "请先选择一个已授权目录。"), isError: true)
            return
        }
        let count = max(1, min(3, prepareCount))
        isPreparingSlot = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let res: PoolPrepareResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "pool.prepare",
                        params: PoolPrepareParams(dir: dir, count: count),
                        timeoutSec: 45.0
                    )
                }.value
                guard let self else { return }
                self.isPreparingSlot = false
                let dirName = ConsolePathFormatter.shortName(res.mountDir)
                self.showToast(L(
                    "Created \(res.createdConvIds.count) session(s) for \(dirName)",
                    zh: "已为 \(dirName) 预热 \(res.createdConvIds.count) 个会话"
                ))
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isPreparingSlot = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func previewPrune() {
        guard !isSnapshot, !isPruning else { return }
        isPruning = true
        let keep = max(0, pruneKeepPerMount)
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let res: PoolPruneResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "pool.prune",
                        params: PoolPruneParams(keepPerMount: keep, dryRun: true, convIds: nil),
                        timeoutSec: 15.0
                    )
                }.value
                guard let self else { return }
                self.isPruning = false
                self.prunePreview = res
                if res.candidateConvIds.isEmpty {
                    self.showToast(L("Everything is tidy — no idle sessions to clean up.", zh: "当前很整洁，暂无需要清理的闲置会话。"))
                } else {
                    self.showToast(L(
                        "Found \(res.candidateConvIds.count) idle session(s) ready to remove.",
                        zh: "检测到 \(res.candidateConvIds.count) 个可清理的闲置会话。"
                    ))
                }
            } catch {
                guard let self else { return }
                self.isPruning = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func applyPrune(convIds: [String]? = nil) {
        guard !isSnapshot, !isPruning else { return }
        isPruning = true
        let keep = max(0, pruneKeepPerMount)
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let res: PoolPruneResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "pool.prune",
                        params: PoolPruneParams(keepPerMount: keep, dryRun: false, convIds: convIds),
                        timeoutSec: 45.0
                    )
                }.value
                guard let self else { return }
                self.isPruning = false
                self.prunePreview = nil
                let deletedCount = res.deletedConvIds.count
                let pendingCount = res.pendingConvIds.count
                self.showToast(L(
                    "Removed \(deletedCount) session(s)\(pendingCount == 0 ? "" : " (\(pendingCount) pending)")",
                    zh: "已清理 \(deletedCount) 个会话\(pendingCount == 0 ? "" : "（\(pendingCount) 个待确认）")"
                ))
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isPruning = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    // MARK: - Daemon & System Helpers

    public func startOrRestartDaemon() {
        guard !isSnapshot, !isManagingDaemon else { return }
        isManagingDaemon = true
        let binaryPath = onboardingViewModel.targetBinaryPath

        Task { @MainActor [weak self] in
            do {
                let msg = try await Task.detached(priority: .userInitiated) {
                    try LaunchAgentManager.install(binaryPath: binaryPath)
                }.value
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard let self else { return }
                self.isManagingDaemon = false
                self.showToast(L("Background service is running", zh: "后台服务已启动运行"))
                _ = msg
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isManagingDaemon = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func uninstallDaemon() {
        guard !isSnapshot, !isManagingDaemon else { return }
        isManagingDaemon = true

        Task { @MainActor [weak self] in
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try LaunchAgentManager.uninstall()
                }.value
                guard let self else { return }
                self.isManagingDaemon = false
                self.showToast(L("Background service stopped", zh: "后台服务已停止"))
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isManagingDaemon = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    // MARK: - LAN Gateway Actions

    private func applyLANStatus(_ status: LANStatusResult) {
        let portChanged = lanStatus?.config.port != status.config.port
        if lanStatus != status {
            lanStatus = status
        }
        if portChanged || lanPortDraft.isEmpty {
            lanPortDraft = String(status.config.port)
        }
    }

    public var lanEffectivePort: UInt16 {
        lanStatus?.listeningPort ?? lanStatus?.config.port ?? 17890
    }

    public var lanEndpointURL: String {
        let port = lanEffectivePort
        if lanStatus?.config.bindMode == .loopbackOnly {
            return "http://127.0.0.1:\(port)/mcp"
        }
        if let ip = lanStatus?.lanAddresses.first, !ip.isEmpty {
            return "http://\(ip):\(port)/mcp"
        }
        if let host = lanStatus?.hostname, !host.isEmpty {
            let normalizedHost = host.contains(".") ? host : "\(host).local"
            return "http://\(normalizedHost):\(port)/mcp"
        }
        return "http://127.0.0.1:\(port)/mcp"
    }

    public func lanClientSnippet(format: LANSnippetFormat) -> String {
        let endpoint = lanEndpointURL
        let rawToken = lanStatus?.config.token ?? ""
        let tokenDisplay = rawToken.isEmpty ? "<YOUR_CASTOR_TOKEN>" : rawToken

        switch format {
        case .mcpJSON:
            return """
            {
              "mcpServers": {
                "castor": {
                  "type": "http",
                  "url": "\(endpoint)",
                  "headers": {
                    "Authorization": "Bearer \(tokenDisplay)"
                  }
                }
              }
            }
            """
        case .codexTOML:
            return """
            [mcp_servers.castor]
            url = "\(endpoint)"
            bearer_token = "\(tokenDisplay)"
            """
        case .curlTest:
            return "curl -sS -X POST '\(endpoint)' -H 'Authorization: Bearer \(tokenDisplay)' -H 'Content-Type: application/json' -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}'"
        }
    }

    public func setLANEnabled(_ enabled: Bool) {
        updateLAN(LANUpdateParams(enabled: enabled), successToast: enabled
            ? L("LAN Access enabled", zh: "已开启局域网共享")
            : L("LAN Access disabled", zh: "已关闭局域网共享"))
    }

    public func setLANBindMode(_ mode: LANBindMode) {
        updateLAN(LANUpdateParams(bindMode: mode), successToast: mode == .loopbackOnly
            ? L("Bound to localhost only", zh: "已切换为仅本机回环监听")
            : L("Bound to all LAN interfaces", zh: "已切换为局域网网卡监听"))
    }

    public func applyLANPort() {
        let trimmed = lanPortDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(trimmed), port >= 1024 else {
            showToast(L("Port must be between 1024 and 65535", zh: "端口号须在 1024 到 65535 之间"), isError: true)
            if let existing = lanStatus?.config.port {
                lanPortDraft = String(existing)
            }
            return
        }
        updateLAN(LANUpdateParams(port: port), successToast: L("LAN port set to \(port)", zh: "局域网端口已设为 \(port)"))
    }

    public func toggleLANAllowedFolder(_ folder: String) {
        var current = lanStatus?.config.allowedFolders ?? []
        let canon = LANConfigStore.normalizeFolderRoot(folder)
        if let idx = current.firstIndex(where: { LANConfigStore.normalizeFolderRoot($0) == canon }) {
            current.remove(at: idx)
        } else {
            current.append(canon)
        }
        let currentDefault = lanStatus?.config.defaultWorkspaceDir.map(LANConfigStore.normalizeFolderRoot)
        let shouldClearDefault = (currentDefault == canon && !current.contains(where: { LANConfigStore.normalizeFolderRoot($0) == canon }))
        updateLAN(
            LANUpdateParams(
                allowedFolders: current,
                clearDefaultWorkspace: shouldClearDefault ? true : nil
            ),
            successToast: L("Updated LAN allowed folders", zh: "已更新局域网允许目录")
        )
    }

    public func setLANDefaultWorkspace(_ folder: String?) {
        if let folder, !folder.isEmpty {
            updateLAN(
                LANUpdateParams(defaultWorkspaceDir: folder),
                successToast: L("Default LAN workspace updated", zh: "已设置默认局域网工作区")
            )
        } else {
            updateLAN(
                LANUpdateParams(clearDefaultWorkspace: true),
                successToast: L("Default LAN workspace cleared", zh: "已清除默认局域网工作区")
            )
        }
    }

    public func rotateLANToken() {
        updateLAN(
            LANUpdateParams(rotateToken: true),
            successToast: L("Generated a new LAN access token", zh: "已轮换新的局域网访问令牌")
        )
    }

    private func updateLAN(_ params: LANUpdateParams, successToast: String) {
        guard !isSnapshot, !isUpdatingLAN else { return }
        isUpdatingLAN = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let updated: LANStatusResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "lan.update",
                        params: params,
                        timeoutSec: 15.0
                    )
                }.value
                guard let self else { return }
                self.isUpdatingLAN = false
                self.applyLANStatus(updated)
                if let err = updated.lastError, !err.isEmpty {
                    self.showToast(err, isError: true)
                } else {
                    self.showToast(successToast)
                }
            } catch {
                guard let self else { return }
                self.isUpdatingLAN = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func copyText(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedTextFeedback = label
        copyClearTask?.cancel()
        copyClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !Task.isCancelled {
                self?.copiedTextFeedback = nil
            }
        }
    }

    public func revealPath(_ path: String) {
        guard !isSnapshot else { return }
        let url = URL(fileURLWithPath: CastorPaths.canonicalPath(path))
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            showToast(L(
                "File not found on disk: \(ConsolePathFormatter.tilde(path))",
                zh: "未在磁盘上找到文件：\(ConsolePathFormatter.tilde(path))"
            ), isError: true)
        }
    }

    public func showToast(_ message: String, isError: Bool = false) {
        toastMessage = message
        toastIsError = isError
        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }

    private static func describeError(_ error: Error) -> String {
        if let castorErr = error as? CastorError {
            return "\(castorErr.message)\(castorErr.remediation.map { " — \($0)" } ?? "")"
        }
        return error.localizedDescription
    }

    // MARK: - Deterministic Snapshot Demo Store (Offscreen Visual QA)

    public static func makeSnapshotStore(tab: ConsoleTab, showNewTask: Bool = false) -> ConsoleStore {
        let store = ConsoleStore(initialTab: tab, openNewTask: showNewTask, isSnapshot: true)
        let isZH = CastorLocalization.language == .zhHans
        let now = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let codeCastor = "\(home)/code/castor"
        let codeGeminiDock = "\(home)/code/geminidock"

        store.daemonConnected = true
        store.localTCCTrusted = true
        store.daemonHealth = DaemonHealthResult(
            daemonVersion: CastorVersion.current,
            pid: 54985,
            uptimeSec: 3820,
            tccTrusted: true,
            geminiInstalled: true,
            geminiRunning: true,
            screenLocked: false,
            displayAsleep: false,
            activeUserAlias: "user1",
            connectedFolders: ["\(home)/code", codeGeminiDock],
            activeTaskCount: 1,
            idleSlotCount: 2
        )

        let runningTask = TaskRecord(
            taskId: "tsk_8f2a9c01",
            nonce: "n1",
            accountAlias: "user1",
            projectDir: codeCastor,
            mountDir: "\(home)/code",
            convId: "c_01JCASTORRUN",
            convTitle: isZH ? "为 API 客户端补充请求缓存" : "Add caching to API client",
            model: "gemini-4-pro",
            phase: .running,
            briefText: isZH
                ? "排查 HTTP 重试链路，并为只读响应增加 60 秒内存缓存。"
                : "Review HTTP retry paths and cache read-only responses for 60 seconds.",
            resultPath: "\(home)/Library/Application Support/castor/results/tsk_8f2a9c01.md",
            mailboxDir: "/tmp/mailbox/tsk_8f2a9c01",
            summary: isZH
                ? "已为 GET 请求补充内存缓存，正在运行测试套件。"
                : "Added in-memory cache for GET requests; running test suite now.",
            ephemeral: true,
            timeoutSec: 900,
            createdAt: now.addingTimeInterval(-84),
            updatedAt: now.addingTimeInterval(-4)
        )

        let doneTask = TaskRecord(
            taskId: "tsk_4d19e3b2",
            nonce: "n2",
            accountAlias: "user1",
            projectDir: codeGeminiDock,
            mountDir: codeGeminiDock,
            convId: "c_01JCASTOR992",
            convTitle: isZH ? "性能审计与冷启动耗时分析" : "Audit app performance & startup",
            model: "Pro",
            phase: .done,
            briefText: isZH
                ? "剖析冷启动延迟瓶颈，并给出重点优化项与预期耗时收益。"
                : "Profile cold startup latency and recommend top improvements with estimated savings.",
            resultPath: "\(home)/Library/Application Support/castor/results/tsk_4d19e3b2.md",
            mailboxDir: "/tmp/mailbox/tsk_4d19e3b2",
            summary: isZH
                ? "共定位 **3 处**冷启动性能瓶颈，预计可将启动耗时降低 **420ms**。"
                : "Found 3 startup bottlenecks and estimated a **420ms** reduction in launch time.",
            ephemeral: false,
            timeoutSec: 600,
            createdAt: now.addingTimeInterval(-420),
            updatedAt: now.addingTimeInterval(-392),
            finishedAt: now.addingTimeInterval(-392)
        )

        let attentionTask = TaskRecord(
            taskId: "tsk_2c07a114",
            nonce: "n3",
            accountAlias: "user1",
            projectDir: codeCastor,
            mountDir: "\(home)/code",
            convId: "c_01JCASTORATT",
            convTitle: isZH ? "执行发布版签名检查" : "Run release build checks",
            phase: .needsAttention,
            briefText: isZH
                ? "编译签名版 macOS 应用包并校验代码签名。"
                : "Build the signed macOS app bundle and verify code signing.",
            resultPath: "\(home)/Library/Application Support/castor/results/tsk_2c07a114.md",
            mailboxDir: "/tmp/mailbox/tsk_2c07a114",
            summary: isZH
                ? "正在等待 Gemini 中的工具权限确认。"
                : "Waiting for tool approval in Gemini.",
            ephemeral: false,
            timeoutSec: 900,
            createdAt: now.addingTimeInterval(-190),
            updatedAt: now.addingTimeInterval(-30)
        )

        store.tasks = [runningTask, attentionTask, doneTask]
        store.selectedTaskId = doneTask.taskId
        store.selectedTaskDetail = TaskDetailResult(
            task: doneTask,
            resultText: isZH
                ? """
                ## 性能审计报告

                - **延迟加载插件扫描**：在应用启动阶段将 `WorkspaceScanner.load()` 移至后台队列。
                - **增量语法高亮**：大段代码块在首帧渲染完成后再分片解析高亮。
                - **图标资源预热**：将 `AppIcon` 图标资源一次加载并跨视图复用。

                | 优化领域 | 当前耗时 | 优化目标 |
                | :--- | :--- | :--- |
                | 冷启动耗时 | `780 ms` | `360 ms` |
                | 页签切换 | `95 ms` | `< 16 ms` |
                | 闲置内存 | `142 MB` | `88 MB` |

                > 提示：优先落地前两项改造，无需改动对外接口即可将冷启动延迟缩短一半以上。

                ```bash
                swift build -c release && swift test
                ```
                """
                : """
                ## Performance Audit

                - **Defer Plugin Scan**: Move `WorkspaceScanner.load()` off the main thread during launch.
                - **Lazy Syntax Highlighting**: Parse large code blocks incrementally after the first paint.
                - **Asset Warmup**: Preload `AppIcon` assets once and reuse across views.

                | Area | Current | Target |
                | :--- | :--- | :--- |
                | Cold Launch | `780 ms` | `360 ms` |
                | Tab Switch | `95 ms` | `< 16 ms` |
                | Idle Memory | `142 MB` | `88 MB` |

                > Tip: Applying the top two fixes reduces cold startup latency by more than half with zero API changes.

                ```bash
                swift build -c release && swift test
                ```
                """,
            events: [
                TaskEventRecord(id: 1, taskId: doneTask.taskId, ts: now.addingTimeInterval(-420), eventType: "phase.queued", message: "Task queued"),
                TaskEventRecord(id: 2, taskId: doneTask.taskId, ts: now.addingTimeInterval(-419), eventType: "phase.leasing", message: "Leasing conversation slot"),
                TaskEventRecord(id: 3, taskId: doneTask.taskId, ts: now.addingTimeInterval(-416), eventType: "phase.running", message: "Dispatched to conversation sidebar.conversation.c_01JCASTOR992"),
                TaskEventRecord(id: 4, taskId: doneTask.taskId, ts: now.addingTimeInterval(-400), eventType: "task.nudge", message: "Sent CTP/1 nudge for missing done.json"),
                TaskEventRecord(id: 5, taskId: doneTask.taskId, ts: now.addingTimeInterval(-392), eventType: "phase.done", message: "Completed startup audit in 28.0s"),
            ]
        )

        store.poolStatus = PoolStatusResult(
            accountAlias: "user1",
            slots: [
                SlotRecord(
                    accountAlias: "user1",
                    convId: "c_01JCASTORRUN",
                    mountDir: "\(home)/code",
                    status: .busy,
                    busyTaskId: runningTask.taskId,
                    turns: 2,
                    reservedUntil: now.addingTimeInterval(6500),
                    lastOutcome: "active",
                    lastUsedAt: now.addingTimeInterval(-4),
                    createdAt: now.addingTimeInterval(-800)
                ),
                SlotRecord(
                    accountAlias: "user1",
                    convId: "c_01JCASTORATT",
                    mountDir: "\(home)/code",
                    status: .needsAttention,
                    busyTaskId: attentionTask.taskId,
                    turns: 4,
                    reservedUntil: now.addingTimeInterval(4200),
                    lastOutcome: "tool_confirm",
                    lastUsedAt: now.addingTimeInterval(-30),
                    createdAt: now.addingTimeInterval(-1900)
                ),
                SlotRecord(
                    accountAlias: "user1",
                    convId: "c_01JCASTOR992",
                    mountDir: codeGeminiDock,
                    status: .idle,
                    busyTaskId: nil,
                    turns: 3,
                    reservedUntil: now.addingTimeInterval(5100),
                    lastOutcome: "done",
                    lastUsedAt: now.addingTimeInterval(-392),
                    createdAt: now.addingTimeInterval(-3600)
                ),
            ]
        )

        store.availableModels = ["Pro", "Thinking", "Fast"]
        store.currentGeminiModel = "Pro"
        store.newTaskDraft.dir = "~/code/castor"
        store.newTaskDraft.model = "Pro"
        store.newTaskDraft.briefText = isZH
            ? "检查 UnixSocketClient 的错误处理边界，并补全缺失的单元测试用例。"
            : "Audit error handling in UnixSocketClient and add missing unit test coverage."
        store.newTaskDraft.mountResolution = MountResolveResult(
            targetDir: codeCastor,
            folderMode: "parent",
            mountDir: "\(home)/code",
            activeUserAlias: "user1",
            connectedFolders: ["\(home)/code", codeGeminiDock]
        )

        store.onboardingViewModel.tccTrusted = true
        store.onboardingViewModel.daemonHealthy = true
        store.onboardingViewModel.daemonPid = 54985
        store.onboardingViewModel.activeUserAlias = "user1"
        store.onboardingViewModel.connectedFolders = ["\(home)/code", codeGeminiDock]
        store.lanStatus = LANStatusResult(
            config: LANConfig(
                enabled: false,
                port: 17890,
                bindMode: .allInterfaces,
                token: "",
                allowedFolders: ["\(home)/code"],
                defaultWorkspaceDir: nil,
                advertiseBonjour: true
            ),
            running: false,
            listeningPort: nil,
            lanAddresses: ["192.0.2.10"],
            hostname: "mac-studio.local",
            activeSessionCount: 0
        )
        store.updater.state = .upToDate(checkedAt: now)

        return store
    }
}
