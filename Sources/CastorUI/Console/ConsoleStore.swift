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
            case .tasks: return "Tasks"
            case .pool: return "Slot Pool"
            case .integrations: return "Integrations"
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

    public enum TaskFilter: String, CaseIterable, Sendable {
        case all
        case active
        case done
        case issues

        public var label: String {
            switch self {
            case .all: return "All"
            case .active: return "Active"
            case .done: return "Done"
            case .issues: return "Issues"
            }
        }
    }

    public enum DetailTab: String, CaseIterable, Sendable {
        case output
        case timeline
    }

    // Navigation & view state
    @Published public var selectedTab: ConsoleTab
    @Published public var hoveredTab: ConsoleTab? = nil
    @Published public var isBriefExpanded: Bool = false
    @Published public var taskFilter: TaskFilter = .all
    @Published public var searchQuery: String = ""
    @Published public var selectedTaskId: String?
    @Published public var selectedDetailTab: DetailTab = .output
    @Published public var showNewTaskSheet: Bool = false
    @Published public var composerText: String = ""
    @Published public var isSendingComposer: Bool = false
    @Published public var copiedTextFeedback: String?
    @Published public var toastMessage: String?
    @Published public var toastIsError: Bool = false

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

    public let newTaskDraft = NewTaskDraft()
    public let onboardingViewModel: OnboardingViewModel
    public let isSnapshot: Bool

    public var onStatusSummaryChanged: ((_ activeCount: Int, _ daemonOnline: Bool, _ tccTrusted: Bool) -> Void)?
    public var onOpenOnboardingRequested: (() -> Void)?

    private var refreshTimer: Timer?
    private var subscribeTask: Task<Void, Never>?
    private var mountResolveTask: Task<Void, Never>?
    private var toastClearTask: Task<Void, Never>?
    private var copyClearTask: Task<Void, Never>?
    private var isStarted = false

    public init(
        initialTab: ConsoleTab = .tasks,
        openNewTask: Bool = false,
        isSnapshot: Bool = false
    ) {
        self.selectedTab = initialTab
        self.showNewTaskSheet = openNewTask
        self.isSnapshot = isSnapshot
        self.onboardingViewModel = OnboardingViewModel(initialStep: 1, isSnapshot: isSnapshot)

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
        let alias = daemonHealth?.activeUserAlias ?? onboardingViewModel.activeUserAlias
        guard let alias = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty else {
            return "Not signed in"
        }
        if alias.lowercased().hasPrefix("user") {
            let suffix = String(alias.dropFirst(4))
            if !suffix.isEmpty, Int(suffix) != nil {
                return "Profile \(suffix) (\(alias))"
            }
        }
        return "Signed in (\(alias))"
    }

    // MARK: - Lifecycle & Live Event Stream

    public func start() {
        guard !isSnapshot, !isStarted else { return }
        isStarted = true

        if refreshTimer == nil {
            let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.refreshAll(quiet: true)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        }

        if subscribeTask == nil {
            subscribeTask = Task.detached(priority: .utility) { [weak self] in
                await Self.runSubscriptionLoop(store: self)
            }
        }

        Task { @MainActor [weak self] in
            await self?.refreshAll(quiet: false)
        }
    }

    public func stop() {
        isStarted = false
        refreshTimer?.invalidate()
        refreshTimer = nil
        subscribeTask?.cancel()
        subscribeTask = nil
        mountResolveTask?.cancel()
        mountResolveTask = nil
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
        Task { @MainActor [weak self] in
            await self?.refreshAll(quiet: true)
        }
    }

    // MARK: - Refresh RPCs

    public func refreshAll(quiet: Bool = false) async {
        guard !isSnapshot else { return }
        if !quiet { isRefreshing = true }
        defer { if !quiet { isRefreshing = false } }

        let currentSelectedId = selectedTaskId
        let socketURL = CastorPaths.socketPath()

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

            let health = await healthReq
            let list = await tasksReq
            let pool = await poolReq

            var detail: TaskDetailResult?
            if let currentSelectedId {
                detail = try? await client.callTyped(
                    method: "task.get",
                    params: TaskGetParams(taskId: currentSelectedId),
                    timeoutSec: 3.0
                )
            }
            return (health, list, pool, detail)
        }.value

        localTCCTrusted = AXIsProcessTrusted()
        onboardingViewModel.refreshSystemState()

        if let health = snapshot.0 {
            daemonConnected = true
            daemonHealth = health
            onboardingViewModel.daemonHealthy = true
            onboardingViewModel.daemonPid = health.pid
            onboardingViewModel.tccTrusted = health.tccTrusted || localTCCTrusted
        } else {
            daemonConnected = false
            daemonHealth = nil
            onboardingViewModel.daemonHealthy = false
            onboardingViewModel.daemonPid = nil
        }

        if let list = snapshot.1 {
            tasks = list.tasks
            if let sel = selectedTaskId {
                if !tasks.contains(where: { $0.taskId == sel }) {
                    selectedTaskId = tasks.first?.taskId
                    selectedTaskDetail = nil
                }
            } else {
                selectedTaskId = tasks.first?.taskId
            }
        }

        if let pool = snapshot.2 {
            poolStatus = pool
        }

        if let detail = snapshot.3, detail.task.taskId == selectedTaskId {
            selectedTaskDetail = detail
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

        onStatusSummaryChanged?(
            activeTaskCount,
            daemonConnected,
            effectiveTCCTrusted
        )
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

        if let detail, detail.task.taskId == selectedTaskId {
            selectedTaskDetail = detail
        }
    }

    public func selectTab(_ tab: ConsoleTab) {
        selectedTab = tab
        if !isSnapshot {
            NSApp.keyWindow?.makeFirstResponder(nil)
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
    }

    public func prefillRunAgain(from task: TaskRecord) {
        newTaskDraft.dir = task.projectDir
        newTaskDraft.briefText = task.briefText
        newTaskDraft.convTitle = task.convTitle ?? ""
        newTaskDraft.model = task.model ?? ""
        newTaskDraft.timeoutMinutes = max(1, Int((task.timeoutSec / 60.0).rounded()))
        newTaskDraft.ephemeral = task.ephemeral
        newTaskDraft.submitError = nil
        selectedTab = .tasks
        showNewTaskSheet = true
        resolveDraftMount()
    }

    public func chooseDirectoryWithPanel() {
        guard !isSnapshot else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Workspace"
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
            newTaskDraft.submitError = "Please choose a project directory."
            return
        }
        guard !brief.isEmpty else {
            newTaskDraft.submitError = "Please enter task instructions."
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
                self.showToast("Dispatched \(result.task.taskId)")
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
                    self.showToast("Steer instruction sent")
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
                    self.showToast("Follow-up dispatched (\(result.task.taskId))")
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
                self.showToast("Cancelled \(task.taskId)")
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
            showToast("Select a connected directory first.", isError: true)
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
                self.showToast("Prepared \(res.createdConvIds.count) slot(s) on \(ConsolePathFormatter.shortName(res.mountDir))")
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
                    self.showToast("Pool is clean — 0 excess idle slots found.")
                } else {
                    self.showToast("Found \(res.candidateConvIds.count) candidate slot(s) to prune.")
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
                self.showToast("Deleted \(res.deletedConvIds.count) slot(s)\(res.pendingConvIds.isEmpty ? "" : " (\(res.pendingConvIds.count) queued)")")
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
                self.showToast("Daemon ready: \(ConsolePathFormatter.shortName(binaryPath))")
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
                self.showToast("LaunchAgent unloaded and removed")
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isManagingDaemon = false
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
            showToast("File not found on disk: \(ConsolePathFormatter.tilde(path))", isError: true)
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
        let now = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let codeCastor = "\(home)/code/castor"
        let codeGeminiDock = "\(home)/code/geminidock"

        store.daemonConnected = true
        store.localTCCTrusted = true
        store.daemonHealth = DaemonHealthResult(
            daemonVersion: "0.1.0",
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
            convTitle: "Implement SQLite auto-GC",
            model: "gemini-4-pro",
            phase: .running,
            briefText: "Audit TaskSupervisor and implement background slot GC preserving keepPerMount=2.",
            resultPath: "\(home)/Library/Application Support/castor/results/tsk_8f2a9c01.md",
            mailboxDir: "/tmp/mailbox/tsk_8f2a9c01",
            summary: "Worker mounted ~/code, updated schema v2 migration, running verification suite.",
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
            convTitle: "Summarize architecture docs",
            phase: .done,
            briefText: "Read ARCHITECTURE.md and summarize CDP/1 vs CTP/1 boundaries.",
            resultPath: "\(home)/Library/Application Support/castor/results/tsk_4d19e3b2.md",
            mailboxDir: "/tmp/mailbox/tsk_4d19e3b2",
            summary: "Summarized control-plane CDP/1 vs worker CTP/1 protocol boundaries in 5 bullet points.",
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
            convTitle: "Run release packaging script",
            phase: .needsAttention,
            briefText: "Run ./scripts/package-dmg.sh and verify codesign strict check.",
            resultPath: "\(home)/Library/Application Support/castor/results/tsk_2c07a114.md",
            mailboxDir: "/tmp/mailbox/tsk_2c07a114",
            summary: "Waiting for tool confirmation in Gemini.app.",
            ephemeral: false,
            timeoutSec: 900,
            createdAt: now.addingTimeInterval(-190),
            updatedAt: now.addingTimeInterval(-30)
        )

        store.tasks = [runningTask, attentionTask, doneTask]
        store.selectedTaskId = doneTask.taskId
        store.selectedTaskDetail = TaskDetailResult(
            task: doneTask,
            resultText: """
            ### Architecture Summary

            - **CDP/1 (Host ↔ Daemon)**: Strict typed JSON-RPC over 0600 AF_UNIX socket (`daemon.sock`), supporting 12 methods + `task.subscribe` event stream.
            - **CTP/1 (Daemon ↔ Worker)**: File-based mailbox protocol (`manifest.json`, `inbox.md`, `done.json`) so Gemini Workers communicate cleanly without touching Accessibility.
            - **Single-TCC Boundary**: Only `dev.castor.daemon` inside `/Applications/Castor.app` holds `AXUIElement` permissions; CLI, MCP, and Console UI remain unprivileged clients.
            """,
            events: [
                TaskEventRecord(id: 1, taskId: doneTask.taskId, ts: now.addingTimeInterval(-420), eventType: "queued", message: "Accepted from CLI client"),
                TaskEventRecord(id: 2, taskId: doneTask.taskId, ts: now.addingTimeInterval(-419), eventType: "leasing", message: "Leased reusable slot c_01JCASTOR992"),
                TaskEventRecord(id: 3, taskId: doneTask.taskId, ts: now.addingTimeInterval(-416), eventType: "running", message: "Dispatched CTP/1 brief via GeminiAXDriver"),
                TaskEventRecord(id: 4, taskId: doneTask.taskId, ts: now.addingTimeInterval(-392), eventType: "done", message: "Receipt validated cleanly (28.0s)"),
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

        store.newTaskDraft.dir = codeCastor
        store.newTaskDraft.briefText = "Audit error handling in UnixSocketClient and add missing unit test coverage."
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

        return store
    }
}
