import AppKit
import ApplicationServices
import CastorAX
import CastorMCP
import CastorProtocol
import Foundation
import SwiftUI

@MainActor
public final class NewTaskDraft: ObservableObject {
    @Published public var dir: String = ""
    @Published public var briefText: String = ""
    @Published public var convTitle: String = ""
    @Published public var model: String = ""
    @Published public var account: String = "auto"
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
        case routing
        case pool
        case integrations
        case settings

        public var title: String {
            switch self {
            case .tasks: return L("Tasks", zh: "任务")
            case .routing: return L("Routing", zh: "账号路由")
            case .pool: return L("Sessions", zh: "会话")
            case .integrations: return L("Integrations", zh: "系统集成")
            case .settings: return L("Settings", zh: "设置")
            }
        }

        public var toolbarLabel: String {
            switch self {
            case .tasks: return L("Tasks", zh: "任务")
            case .routing: return L("Routing", zh: "账号路由")
            case .pool: return L("Sessions", zh: "会话")
            case .integrations: return L("Agents", zh: "客户端集成")
            case .settings: return L("Settings", zh: "设置")
            }
        }

        public var iconName: String {
            switch self {
            case .tasks: return "tray.full"
            case .routing: return "arrow.triangle.branch"
            case .pool: return "square.stack.3d.up"
            case .integrations: return "slider.horizontal.3"
            case .settings: return "gearshape"
            }
        }
    }

    public enum PrefsTab: String, CaseIterable, Sendable {
        case general
        case permissions
        case lan
        case updates

        public static func parse(_ raw: String) -> PrefsTab? {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "general":
                return .general
            case "permissions", "folders", "trust", "security":
                return .permissions
            case "lan", "network", "sharing":
                return .lan
            case "updates", "about":
                return .updates
            default:
                return nil
            }
        }

        public var title: String {
            switch self {
            case .general: return L("General", zh: "常规")
            case .permissions: return L("Permissions", zh: "权限与安全")
            case .lan: return L("Network & Sharing", zh: "网络与共享")
            case .updates: return L("About", zh: "关于与更新")
            }
        }

        public var subtitle: String {
            switch self {
            case .general:
                return L("Appearance, theme palette, language & background service", zh: "外观主题、界面语言与后台守护服务")
            case .permissions:
                return L("Accessibility access, Gemini desktop & trusted workspaces", zh: "辅助功能权限、Gemini 桌面端与受信任工作目录")
            case .lan:
                return L("LAN HTTP MCP gateway, access token & shared workspaces", zh: "局域网 HTTP MCP 网关、访问令牌与共享目录")
            case .updates:
                return L("Version info, automatic updates & upgrade channels", zh: "版本信息、自动更新与安装渠道")
            }
        }

        public var iconName: String {
            switch self {
            case .general: return "gearshape"
            case .permissions: return "checkmark.shield"
            case .lan: return "network"
            case .updates: return "info.circle"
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
        case attention
        case active
        case done
        case issues

        public var label: String {
            switch self {
            case .all: return L("All", zh: "全部")
            case .attention: return L("Needs Attention", zh: "待确认")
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
    @Published public var selectedPrefsTab: PrefsTab = .general
    @Published public var settingsExpanded: Bool = false
    @Published public var sidebarCollapsed: Bool = false
    @Published public var hoveredTab: ConsoleTab? = nil
    @Published public var hoveredPrefsTab: PrefsTab? = nil
    @Published public var hoveredThemePreset: AppThemePreset? = nil
    @Published public var settingsGearSpinCount: Int = 0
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
    @Published public var isComposingNewTask: Bool = false
    @Published public var showActivityDrawer: Bool = false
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
    @Published public var appearancePreference: AppAppearancePreference = CastorTheme.appearancePreference
    @Published public var themePreset: AppThemePreset = CastorTheme.themePreset
    @Published public var themeRevision: Int = 0

    // Live daemon / tasks / pool state
    @Published public var daemonConnected: Bool = false
    @Published public var daemonHealth: DaemonHealthResult?
    @Published public var localTCCTrusted: Bool = AXPrimitives.checkAccessibilityTrustedForGemini()
    @Published public var tasks: [TaskRecord] = []
    @Published public var selectedTaskDetail: TaskDetailResult?
    @Published public var poolStatus: PoolStatusResult?
    @Published public var accountsList: AccountsListResult?
    @Published public var localDetectedAliases: [String] = []
    @Published public var showAllAccountsTasks: Bool = false
    @Published public var showAccountPopover: Bool = false
    @Published public var showCommandPalette: Bool = false
    @Published public var commandPaletteQuery: String = ""
    @Published public var isSwitchingAccount: Bool = false
    @Published public var pendingSwitchPromptAlias: String? = nil
    @Published public var isUpdatingAccountsConfig: Bool = false
    @Published public var editingAccountAlias: String? = nil
    @Published public var accountNicknameDrafts: [String: String] = [:]
    @Published public var newRoutePattern: String = ""
    @Published public var newRouteAccount: String = ""
    @Published public var isRefreshing: Bool = false
    @Published public var isManagingDaemon: Bool = false

    // Pool management state
    @Published public var prepareDir: String = ""
    @Published public var prepareCount: Int = 1
    @Published public var isPreparingSlot: Bool = false
    @Published public var showPreparePopover: Bool = false
    @Published public var showCleanPolicyPopover: Bool = false
    @Published public var pruneKeepPerMount: Int = 2
    @Published public var prunePreview: PoolPruneResult?
    @Published public var isPruning: Bool = false

    // LAN gateway state
    @Published public var lanStatus: LANStatusResult?
    @Published public var isUpdatingLAN: Bool = false
    @Published public var lanPortDraft: String = "17890"
    @Published public var lanShowToken: Bool = false
    @Published public var lanSnippetFormat: LANSnippetFormat = .mcpJSON

    // Confirmation relay & trusted folders state
    @Published public var folderApprovals: [FolderApprovalRule] = []
    @Published public var isRespondingConfirmation: Bool = false
    @Published public var isUpdatingApprovals: Bool = false

    public let newTaskDraft = NewTaskDraft()
    public let onboardingViewModel: OnboardingViewModel
    public let updater: CastorUpdater
    public let isSnapshot: Bool

    public var onStatusSummaryChanged: ((_ activeCount: Int, _ daemonOnline: Bool, _ tccTrusted: Bool) -> Void)?
    public var onOpenOnboardingRequested: (() -> Void)?
    public var onOpenSettingsRequested: ((PrefsTab?) -> Void)?
    public var onHideToMenuBarRequested: (() -> Void)?

    private func animate(_ animation: Animation, _ body: () -> Void) {
        if isSnapshot {
            body()
        } else {
            withAnimation(animation, body)
        }
    }

    public func toggleSidebar() {
        animate(ConsoleMotion.sidebar) {
            sidebarCollapsed.toggle()
        }
    }

    public func selectPrefsTab(_ tab: PrefsTab) {
        animate(ConsoleMotion.navGlide) {
            selectedPrefsTab = tab
        }
    }

    public func openSettings(_ tab: PrefsTab = .general) {
        animate(ConsoleMotion.navSubOpen) {
            selectedPrefsTab = tab
            sidebarCollapsed = false
            selectedTab = .settings
            settingsExpanded = true
            settingsGearSpinCount &+= 1
        }
        onOpenSettingsRequested?(tab)
    }

    private var refreshTimer: Timer?
    private var currentPollingIntervalSec: TimeInterval = 0
    private var subscribeTask: Task<Void, Never>?
    private var eventDebounceTask: Task<Void, Never>?
    private var mountResolveTask: Task<Void, Never>?
    private var toastClearTask: Task<Void, Never>?
    private var copyClearTask: Task<Void, Never>?
    private var languageObserver: NSObjectProtocol?
    private var themeObserver: NSObjectProtocol?
    private var isStarted = false
    private var lastSystemStateRefreshAt: Date = .distantPast
    public private(set) var isConsoleVisible: Bool = true

    public init(
        initialTab: ConsoleTab = .tasks,
        openNewTask: Bool = false,
        isSnapshot: Bool = false
    ) {
        self.selectedTab = initialTab
        self.settingsExpanded = (initialTab == .settings)
        self.showNewTaskSheet = false
        self.isComposingNewTask = openNewTask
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
        let hasMultipleAccounts = (accountsList?.accounts.count ?? 0) > 1
        let activeAlias = activeAccountAlias

        return tasks.filter { task in
            if hasMultipleAccounts, !showAllAccountsTasks, let activeAlias {
                if !task.accountAlias.isEmpty, task.accountAlias != activeAlias {
                    return false
                }
            }
            let matchesFilter: Bool = {
                switch taskFilter {
                case .all:
                    return true
                case .attention:
                    return task.phase == .needsAttention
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

    public var attentionTaskCount: Int {
        tasks.filter { $0.phase == .needsAttention }.count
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

    public var activeAccountAlias: String? {
        accountsList?.activeAlias ?? daemonHealth?.activeUserAlias ?? onboardingViewModel.activeUserAlias
    }

    public var activeAccountInfo: AccountInfo? {
        guard let accounts = accountsList?.accounts, !accounts.isEmpty else { return nil }
        return accounts.first(where: { $0.isActive })
            ?? accounts.first(where: { $0.alias == activeAccountAlias })
    }

    public func displayName(for alias: String) -> String {
        if let acct = accountsList?.accounts.first(where: { $0.alias == alias }) {
            let trimmed = acct.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            if let email = acct.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                return email
            }
        }
        return Self.fallbackAccountLabel(for: alias)
    }

    private static func fallbackAccountLabel(for alias: String) -> String {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("user") {
            let suffix = String(trimmed.dropFirst(4))
            if !suffix.isEmpty, Int(suffix) != nil {
                return L("Account \(suffix)", zh: "账号 \(suffix)")
            }
        }
        return trimmed.contains("@") ? trimmed : (trimmed.isEmpty ? L("Account", zh: "账号") : trimmed)
    }

    public func matchedAccountRoute(for dir: String) -> AccountRouteRule? {
        let trimmed = dir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let routes = accountsList?.routes, !routes.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let canonical = CastorPaths.canonicalPath(expanded)
        return AccountsConfigStore.matchRoute(forDir: canonical, routes: routes)
    }

    public var profileDisplayName: String {
        let _ = appLanguage
        if let nick = activeAccountInfo?.nickname.trimmingCharacters(in: .whitespacesAndNewlines), !nick.isEmpty {
            return nick
        }
        if let nick = daemonHealth?.activeUserNickname?.trimmingCharacters(in: .whitespacesAndNewlines), !nick.isEmpty {
            return nick
        }
        let alias = activeAccountAlias
        guard let alias = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty else {
            return L("Not signed in", zh: "未登录")
        }
        return Self.fallbackAccountLabel(for: alias)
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

        if themeObserver == nil {
            themeObserver = NotificationCenter.default.addObserver(
                forName: CastorTheme.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncTheme()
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
        if let obs = themeObserver {
            NotificationCenter.default.removeObserver(obs)
            themeObserver = nil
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

    public func syncTheme() {
        animate(ConsoleMotion.theme) {
            appearancePreference = CastorTheme.appearancePreference
            themePreset = CastorTheme.themePreset
            themeRevision &+= 1
        }
        CastorTheme.applyToApplication()
    }

    public func setAppearancePreference(_ preference: AppAppearancePreference) {
        CastorTheme.setAppearancePreference(preference)
        syncTheme()
    }

    public func setThemePreset(_ preset: AppThemePreset) {
        CastorTheme.setThemePreset(preset)
        syncTheme()
    }

    public func toggleLightDarkAppearance() {
        let next: AppAppearancePreference = {
            switch appearancePreference {
            case .dark:
                return .light
            case .light:
                return .dark
            case .system:
                let isDarkNow = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDarkNow ? .light : .dark
            }
        }()
        setAppearancePreference(next)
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
            existing.activeUserNickname != incoming.activeUserNickname ||
            existing.accountCount != incoming.accountCount ||
            existing.pendingAccountSwitch != incoming.pendingAccountSwitch ||
            existing.geminiInstalled != incoming.geminiInstalled ||
            existing.geminiRunning != incoming.geminiRunning ||
            existing.displayAsleep != incoming.displayAsleep ||
            existing.screenLocked != incoming.screenLocked ||
            existing.passwordRequired != incoming.passwordRequired ||
            existing.keybagLockState != incoming.keybagLockState ||
            existing.screenSaverRunning != incoming.screenSaverRunning {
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
            let (health, trustedNow): (DaemonHealthResult?, Bool) = await Task.detached(priority: .utility) {
                let client = UnixSocketClient(socketURL: socketURL)
                let h: DaemonHealthResult? = try? await client.callTyped(
                    method: "daemon.health",
                    timeoutSec: 2.0
                )
                let trusted = AXPrimitives.checkAccessibilityTrustedForGemini()
                return (h, trusted)
            }.value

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
        let shouldFetchApprovals = (!quiet || selectedTab == .integrations)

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
            async let accountsReq: AccountsListResult? = try? client.callTyped(
                method: "account.list",
                timeoutSec: 2.0
            )
            async let lanReq: LANStatusResult? = shouldFetchLAN
                ? (try? client.callTyped(method: "lan.status", timeoutSec: 2.0))
                : nil
            async let approvalsReq: ApprovalsListResult? = shouldFetchApprovals
                ? (try? client.callTyped(method: "approvals.list", timeoutSec: 2.0))
                : nil

            let health = await healthReq
            let list = await tasksReq
            let pool = await poolReq
            let accounts = await accountsReq
            let lan = await lanReq
            let approvals = await approvalsReq

            var detail: TaskDetailResult?
            if let currentSelectedId {
                detail = try? await client.callTyped(
                    method: "task.get",
                    params: TaskGetParams(taskId: currentSelectedId),
                    timeoutSec: 3.0
                )
            }
            let trusted = AXPrimitives.checkAccessibilityTrustedForGemini()
            let localAliases: [String] = accounts == nil ? AccountBookmarks.resolveStoredUserAliases() : []
            return (health, list, pool, detail, lan, approvals, accounts, trusted, localAliases)
        }.value

        let trustedNow = snapshot.7
        if localTCCTrusted != trustedNow {
            localTCCTrusted = trustedNow
        }

        let now = Date()
        if !quiet || now.timeIntervalSince(lastSystemStateRefreshAt) >= 30.0 {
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

        if let accounts = snapshot.6 {
            if accountsList != accounts {
                accountsList = accounts
            }
            if let active = accounts.activeAlias {
                onboardingViewModel.activeUserAlias = active
            }
            if !localDetectedAliases.isEmpty {
                localDetectedAliases = []
            }
        } else {
            if accountsList != nil {
                accountsList = nil
            }
            if localDetectedAliases != snapshot.8 {
                localDetectedAliases = snapshot.8
            }
        }

        if let lan = snapshot.4 {
            applyLANStatus(lan)
        }

        if let approvals = snapshot.5, folderApprovals != approvals.folders {
            folderApprovals = approvals.folders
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
        let targetExpanded = (tab == .settings)
        let motion: Animation = {
            if targetExpanded && !settingsExpanded { return ConsoleMotion.navSubOpen }
            if !targetExpanded && settingsExpanded { return ConsoleMotion.navSubClose }
            return ConsoleMotion.navGlide
        }()
        animate(motion) {
            selectedTab = tab
            settingsExpanded = targetExpanded
            if tab == .settings {
                settingsGearSpinCount &+= 1
            }
        }
        if !isSnapshot {
            Task { @MainActor [weak self] in
                await self?.refreshAll(quiet: true)
            }
        }
    }

    public func toggleOrOpenSettings() {
        if selectedTab == .settings {
            let willExpand = !settingsExpanded
            animate(willExpand ? ConsoleMotion.navSubOpen : ConsoleMotion.navSubClose) {
                settingsExpanded = willExpand
                settingsGearSpinCount &+= 1
            }
            if !isSnapshot {
                Task { @MainActor [weak self] in
                    await self?.refreshAll(quiet: true)
                }
            }
        } else {
            selectTab(.settings)
        }
    }

    public func selectTask(_ taskId: String) {
        animate(ConsoleMotion.page) {
            isComposingNewTask = false
            if selectedTaskId != taskId {
                selectedTaskId = taskId
                composerText = ""
                isBriefExpanded = false
                showTechnicalTimeline = false
                showActivityDrawer = false
                selectedTaskDetail = nil
            }
        }
        Task { @MainActor [weak self] in
            await self?.refreshSelectedTaskDetail()
        }
    }

    public func jumpToTask(_ taskId: String) {
        animate(settingsExpanded ? ConsoleMotion.navSubClose : ConsoleMotion.navGlide) {
            selectedTab = .tasks
            settingsExpanded = false
            taskFilter = .all
            searchQuery = ""
        }
        selectTask(taskId)
    }

    // MARK: - Task Dispatch & Interventions

    public func openNewTaskComposer() {
        if newTaskDraft.dir.isEmpty, let first = availableConnectedFolders.first {
            newTaskDraft.dir = first
        }
        newTaskDraft.submitError = nil
        animate(settingsExpanded ? ConsoleMotion.navSubClose : ConsoleMotion.page) {
            selectedTab = .tasks
            settingsExpanded = false
            selectedTaskId = nil
            isComposingNewTask = true
            showNewTaskSheet = false
        }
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
        let selectedAccount = newTaskDraft.account.trimmingCharacters(in: .whitespacesAndNewlines)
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
                            ephemeral: ephemeral,
                            account: (selectedAccount.isEmpty || selectedAccount == "auto") ? nil : selectedAccount
                        ),
                        timeoutSec: 15.0
                    )
                }.value

                guard let self else { return }
                self.newTaskDraft.isSubmitting = false
                self.newTaskDraft.briefText = ""
                self.newTaskDraft.convTitle = ""
                self.showNewTaskSheet = false
                self.isComposingNewTask = false
                self.showActivityDrawer = false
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

    // MARK: - Multi-Account & Routing RPCs

    public func refreshAccounts(syncLabels: Bool = false) async {
        guard !isSnapshot else { return }
        let socketURL = CastorPaths.socketPath()
        let result: AccountsListResult? = await Task.detached(priority: .userInitiated) {
            let client = UnixSocketClient(socketURL: socketURL)
            return try? await client.callTyped(
                method: "account.list",
                params: syncLabels ? AccountListParams(syncLabels: true) : nil,
                timeoutSec: syncLabels ? 8.0 : 3.0
            )
        }.value
        if let result {
            if accountsList != result {
                accountsList = result
            }
            if let active = result.activeAlias {
                onboardingViewModel.activeUserAlias = active
            }
            if syncLabels {
                let countWithEmail = result.accounts.filter { ($0.email?.isEmpty == false) }.count
                showToast(
                    countWithEmail > 0
                        ? L("Synced \(countWithEmail) account name(s) from Gemini", zh: "已从 Gemini 同步 \(countWithEmail) 个账号邮箱")
                        : L("Refreshed accounts", zh: "已刷新账号列表")
                )
            }
        }
    }

    public func requestAccountSwitch(
        targetAlias: String,
        waitForIdle: Bool = true,
        reason: String? = "console_manual"
    ) {
        guard !isSnapshot, !isSwitchingAccount else { return }
        isSwitchingAccount = true
        pendingSwitchPromptAlias = nil
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let result: AccountSwitchResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "account.switch",
                        params: AccountSwitchParams(
                            account: targetAlias,
                            waitForIdle: waitForIdle,
                            reason: reason
                        ),
                        timeoutSec: 25.0
                    )
                }.value
                guard let self else { return }
                self.isSwitchingAccount = false
                if result.switched {
                    self.showAccountPopover = false
                    self.showToast(L(
                        "Switched to \(result.targetNickname)",
                        zh: "已切换至 \(result.targetNickname)"
                    ))
                } else if result.queued {
                    self.showAccountPopover = false
                    self.showToast(L(
                        "Queued switch to \(result.targetNickname) after active tasks finish",
                        zh: "已加入排期：当前任务完成后自动切换至 \(result.targetNickname)"
                    ))
                } else {
                    self.showToast(result.message, isError: true)
                }
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isSwitchingAccount = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func cancelPendingAccountSwitch() {
        guard !isSnapshot, !isSwitchingAccount else { return }
        isSwitchingAccount = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let updated: AccountsListResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(method: "account.cancelSwitch", timeoutSec: 10.0)
                }.value
                guard let self else { return }
                self.isSwitchingAccount = false
                self.accountsList = updated
                self.showToast(L("Pending account switch cancelled", zh: "已取消待执行的账号切换"))
            } catch {
                guard let self else { return }
                self.isSwitchingAccount = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func saveAccountNickname(alias: String, nickname: String) {
        updateAccountsConfig(
            method: "account.setNickname",
            params: AccountNicknameParams(alias: alias, nickname: nickname),
            successToast: L("Updated account nickname", zh: "已更新账号别名")
        )
    }

    public func updateAccountPolicy(
        autoRouteSwitchEnabled: Bool? = nil,
        adaptiveFailoverEnabled: Bool? = nil,
        minSwitchCooldownSec: Double? = nil
    ) {
        updateAccountsConfig(
            method: "account.setPolicy",
            params: AccountPolicyParams(
                autoRouteSwitchEnabled: autoRouteSwitchEnabled,
                adaptiveFailoverEnabled: adaptiveFailoverEnabled,
                minSwitchCooldownSec: minSwitchCooldownSec
            ),
            successToast: L("Updated account policy", zh: "已更新切换策略")
        )
    }

    public func addAccountRoute(pattern: String, accountAlias: String) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast(L("Please select or enter a folder path", zh: "请选择或填写项目目录路径"), isError: true)
            return
        }
        updateAccountsConfig(
            method: "account.addRoute",
            params: AccountRouteAddParams(pattern: trimmed, accountAlias: accountAlias),
            successToast: L("Added folder route", zh: "已添加目录路由规则")
        )
    }

    public func updateAccountRoute(id: String, accountAlias: String) {
        updateAccountsConfig(
            method: "account.updateRoute",
            params: AccountRouteUpdateParams(id: id, accountAlias: accountAlias),
            successToast: L("Updated folder route", zh: "已更新目录路由规则")
        )
    }

    public func removeAccountRoute(id: String) {
        updateAccountsConfig(
            method: "account.removeRoute",
            params: AccountRouteRemoveParams(id: id),
            successToast: L("Removed folder route", zh: "已移除目录路由规则")
        )
    }

    private func updateAccountsConfig<P: Encodable & Sendable>(
        method: String,
        params: P,
        successToast: String
    ) {
        guard !isSnapshot, !isUpdatingAccountsConfig else { return }
        isUpdatingAccountsConfig = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let updated: AccountsListResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: method,
                        params: params,
                        timeoutSec: 10.0
                    )
                }.value
                guard let self else { return }
                self.isUpdatingAccountsConfig = false
                self.accountsList = updated
                self.showToast(successToast)
            } catch {
                guard let self else { return }
                self.isUpdatingAccountsConfig = false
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

    // MARK: - Interactive Confirmation Relay & Trusted Folders

    public func respondToSelectedConfirmation(choice: String) {
        guard !isSnapshot,
              let detail = selectedTaskDetail,
              let pending = detail.pendingConfirmation else { return }
        let taskId = detail.task.taskId
        let confirmationId = pending.id
        isRespondingConfirmation = true
        let socketURL = CastorPaths.socketPath()

        Task { @MainActor [weak self] in
            do {
                let res: TaskRespondResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "task.respond",
                        params: TaskRespondParams(
                            taskId: taskId,
                            choice: choice,
                            confirmationId: confirmationId,
                            source: "console"
                        ),
                        timeoutSec: 30.0
                    )
                }.value
                guard let self else { return }
                self.isRespondingConfirmation = false
                if res.answered {
                    if !res.remembered.isEmpty {
                        self.showToast(L(
                            "Allowed & trusted: \(res.remembered.map { ConsolePathFormatter.shortName($0) }.joined(separator: ", "))",
                            zh: "已放行并设为始终允许：\(res.remembered.map { ConsolePathFormatter.shortName($0) }.joined(separator: ", "))"
                        ))
                    } else {
                        self.showToast(L("Confirmation submitted (\(choice))", zh: "已提交确认选择（\(choice)）"))
                    }
                } else {
                    self.showToast(res.message, isError: true)
                }
                await self.refreshAll(quiet: true)
            } catch {
                guard let self else { return }
                self.isRespondingConfirmation = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func chooseAndAddFolderApproval() {
        guard !isSnapshot else { return }
        let panel = NSOpenPanel()
        panel.title = L("Select Trusted Folder for Auto-Approval", zh: "选择要加入「始终允许」的项目目录")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            addFolderApproval(path: url.path)
        }
    }

    public func addFolderApproval(path: String) {
        guard !isSnapshot else { return }
        isUpdatingApprovals = true
        let socketURL = CastorPaths.socketPath()
        let canonical = CastorPaths.canonicalPath(path)

        Task { @MainActor [weak self] in
            do {
                let res: ApprovalAddResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "approvals.add",
                        params: ApprovalAddParams(path: canonical, source: "console"),
                        timeoutSec: 15.0
                    )
                }.value
                guard let self else { return }
                self.isUpdatingApprovals = false
                self.folderApprovals = res.folders
                self.showToast(
                    res.ok ? L("Added trusted folder: \(ConsolePathFormatter.shortName(res.path ?? canonical))", zh: "已添加信任目录：\(ConsolePathFormatter.shortName(res.path ?? canonical))") : res.message,
                    isError: !res.ok
                )
            } catch {
                guard let self else { return }
                self.isUpdatingApprovals = false
                self.showToast(Self.describeError(error), isError: true)
            }
        }
    }

    public func revokeFolderApproval(path: String) {
        guard !isSnapshot else { return }
        isUpdatingApprovals = true
        let socketURL = CastorPaths.socketPath()
        let canonical = CastorPaths.canonicalPath(path)

        Task { @MainActor [weak self] in
            do {
                let res: ApprovalRevokeResult = try await Task.detached(priority: .userInitiated) {
                    let client = UnixSocketClient(socketURL: socketURL)
                    return try await client.callTyped(
                        method: "approvals.revoke",
                        params: ApprovalRevokeParams(path: canonical),
                        timeoutSec: 15.0
                    )
                }.value
                guard let self else { return }
                self.isUpdatingApprovals = false
                self.folderApprovals = res.folders
                self.showToast(
                    res.revoked
                        ? L("Revoked trusted folder: \(ConsolePathFormatter.shortName(res.path))", zh: "已撤销信任目录：\(ConsolePathFormatter.shortName(res.path))")
                        : L("Folder not found in trusted rules", zh: "信任目录规则中未找到该路径"),
                    isError: !res.revoked
                )
            } catch {
                guard let self else { return }
                self.isUpdatingApprovals = false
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
        animate(ConsoleMotion.overlay) {
            toastMessage = message
            toastIsError = isError
        }
        toastClearTask?.cancel()
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            if !Task.isCancelled {
                self?.animate(ConsoleMotion.overlay) {
                    self?.toastMessage = nil
                }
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
        if ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_SIDEBAR_COLLAPSED"] == "1" {
            store.sidebarCollapsed = true
        }
        if let prefsEnv = ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_PREFS_TAB"],
           let parsedPrefs = PrefsTab.parse(prefsEnv) {
            store.selectedPrefsTab = parsedPrefs
            store.selectedTab = .settings
        }
        store.settingsExpanded = (store.selectedTab == .settings)
            && (ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_SETTINGS_COLLAPSED"] != "1")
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
            passwordRequired: false,
            keybagLockState: 0,
            graceRemainingSec: nil,
            screenSaverRunning: false,
            activeUserAlias: "user1",
            activeUserNickname: isZH ? "个人主号" : "Personal Pro",
            accountCount: 3,
            pendingAccountSwitch: nil,
            connectedFolders: ["\(home)/code", codeGeminiDock],
            activeTaskCount: 1,
            idleSlotCount: 2
        )
        store.accountsList = AccountsListResult(
            activeAlias: "user1",
            accounts: [
                AccountInfo(
                    alias: "user1",
                    nickname: isZH ? "个人主号" : "Personal Pro",
                    email: "personal@example.com",
                    customNickname: isZH ? "个人主号" : "Personal Pro",
                    isActive: true,
                    status: "active",
                    authorizedFolders: ["\(home)/code", codeGeminiDock],
                    activeTaskCount: 1,
                    idleSlotCount: 2,
                    menuMapped: true
                ),
                AccountInfo(
                    alias: "user2",
                    nickname: isZH ? "工作室 Pro" : "Work Studio",
                    email: "studio@example.com",
                    customNickname: isZH ? "工作室 Pro" : "Work Studio",
                    isActive: false,
                    status: "ready",
                    authorizedFolders: [codeCastor, "\(home)/workspace"],
                    activeTaskCount: 0,
                    idleSlotCount: 3,
                    menuMapped: true
                ),
                AccountInfo(
                    alias: "user3",
                    nickname: isZH ? "研究备用号" : "Research Backup",
                    email: "research@example.com",
                    customNickname: isZH ? "研究备用号" : "Research Backup",
                    isActive: false,
                    status: "cooldown",
                    cooldownUntil: now.addingTimeInterval(920),
                    cooldownReason: isZH ? "额度冷却中（自动保护）" : "Rate limit cooldown",
                    authorizedFolders: ["\(home)/experiments"],
                    activeTaskCount: 0,
                    idleSlotCount: 1,
                    menuMapped: true
                ),
            ],
            routes: [
                AccountRouteRule(id: "rt_castor", pattern: "~/code/castor", accountAlias: "user2", addedAt: now.addingTimeInterval(-86400)),
                AccountRouteRule(id: "rt_geminidock", pattern: "~/code/geminidock", accountAlias: "user1", addedAt: now.addingTimeInterval(-43200)),
            ],
            autoRouteSwitchEnabled: true,
            adaptiveFailoverEnabled: true,
            minSwitchCooldownSec: 15.0,
            pendingSwitch: nil,
            configFilePath: "\(home)/.castor/accounts.json"
        )
        store.folderApprovals = [
            FolderApprovalRule(path: codeCastor, addedAt: now.addingTimeInterval(-7200), source: "console"),
            FolderApprovalRule(path: "\(home)/.cargo", addedAt: now.addingTimeInterval(-1800), source: "task tsk_2c07a114"),
        ]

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
        let snapSelectAttention = ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_TASK"] == "attention"
        if snapSelectAttention {
            store.selectedTaskId = attentionTask.taskId
            store.selectedTaskDetail = TaskDetailResult(
                task: attentionTask,
                events: [
                    TaskEventRecord(id: 1, taskId: attentionTask.taskId, ts: now.addingTimeInterval(-190), eventType: "phase.queued", message: "Task queued"),
                    TaskEventRecord(id: 2, taskId: attentionTask.taskId, ts: now.addingTimeInterval(-186), eventType: "phase.running", message: "Dispatched to conversation sidebar.conversation.c_01JCASTORATT"),
                    TaskEventRecord(
                        id: 3,
                        taskId: attentionTask.taskId,
                        ts: now.addingTimeInterval(-30),
                        eventType: "confirmation.requested",
                        message: "Confirmation required [q1]: Allow access to .cargo, .rustup?"
                    ),
                ],
                pendingConfirmation: PendingConfirmation(
                    id: "q1",
                    kind: "folder_access",
                    title: "Allow access to .cargo, .rustup?",
                    body: isZH
                        ? "Gemini 请求读取上述目录以继续执行构建校验。"
                        : "Gemini requests read access to these folders to verify the build.",
                    names: [".cargo", ".rustup"],
                    paths: [".cargo": "\(home)/.cargo", ".rustup": ""],
                    buttons: ["Cancel", "Allow"],
                    options: ["allow", "always", "deny"],
                    askedAt: now.addingTimeInterval(-30)
                )
            )
            return store
        }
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

        if ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_EMPTY"] == "1" {
            store.tasks = []
            store.selectedTaskId = nil
            store.selectedTaskDetail = nil
            store.isComposingNewTask = true
            store.newTaskDraft.briefText = ""
        } else if showNewTask {
            store.isComposingNewTask = true
            store.selectedTaskId = nil
            store.showNewTaskSheet = false
        }

        return store
    }
}
