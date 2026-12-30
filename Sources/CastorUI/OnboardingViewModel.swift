import AppKit
import ApplicationServices
import CastorAX
import CastorMCP
import CastorProtocol
import Foundation
import Security

@MainActor
public final class OnboardingViewModel: ObservableObject {
    @Published public var currentStep: Int
    @Published public var isDraggingApp: Bool = false
    @Published public var tccTrusted: Bool
    @Published public var permissionTier: AXPrimitives.AccessibilityPermissionTier
    @Published public var geminiInstalled: Bool = false
    @Published public var geminiRunning: Bool = false
    @Published public var activeUserAlias: String?
    @Published public var connectedFolders: [String] = []

    @Published public var installLaunchAgent: Bool = true
    @Published public var installCliSymlink: Bool = true
    @Published public var selectedAgents: Set<AgentTarget> = []
    @Published public var detectedAgents: Set<AgentTarget> = []

    @Published public var isInstalling: Bool = false
    @Published public var installDone: Bool = false
    @Published public var installStatusMessage: String?
    @Published public var installErrorMessage: String?
    @Published public var daemonHealthy: Bool = false
    @Published public var daemonPid: Int32?
    @Published public var copiedQuickstart: Bool = false
    @Published public var isResettingTCC: Bool = false
    @Published public var tccResetMessage: String?
    @Published public var tccResetFailed: Bool = false
    @Published public var languagePreference: AppLanguagePreference = CastorLocalization.preference
    @Published public var appLanguage: AppLanguage = CastorLocalization.language
    @Published public var themeRevision: Int = 0
    @Published public var isAppActive: Bool = true

    public let appBundleURL: URL
    public let targetBinaryPath: String
    public let isSnapshot: Bool
    public let isAdHocSigned: Bool
    public let bundleIdentifier: String

    public var onOpenSettingsRequested: (() -> Void)?
    public var onAccessibilityGranted: (() -> Void)?
    public var onOnboardingCompleted: (() -> Void)?

    private var tccPollTimer: Timer?
    private var tccPollTicks: Int = 0
    private var isRefreshingSystemState: Bool = false
    private var appActiveObserver: NSObjectProtocol?
    private var appResignObserver: NSObjectProtocol?
    private var tccDistributedObserver: NSObjectProtocol?
    private var languageObserver: NSObjectProtocol?
    private var themeObserver: NSObjectProtocol?

    public var profileDisplayName: String {
        let _ = appLanguage
        guard let alias = activeUserAlias?.trimmingCharacters(in: .whitespacesAndNewlines),
              !alias.isEmpty else {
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

    public var canAdvanceFromAccessibility: Bool {
        isSnapshot || tccTrusted
    }

    public init(initialStep: Int = 0, isSnapshot: Bool = false) {
        let trusted = AXPrimitives.checkAccessibilityTrustedForGemini()
        let clampedStep = max(0, min(1, initialStep))
        self.currentStep = (isSnapshot || trusted) ? clampedStep : 0
        self.isSnapshot = isSnapshot
        self.tccTrusted = trusted
        if isSnapshot, let envTier = ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_OS_TIER"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() {
            switch envTier {
            case "27.3", "27.3+", "macos27.3", "macos27_3plus":
                self.permissionTier = .macOS27_3Plus
            case "27", "27.0", "27.1", "27.2", "macos27":
                self.permissionTier = .macOS27_0To27_2
            case "26", "legacy", "macos26":
                self.permissionTier = .legacyMacOS26OrEarlier
            default:
                self.permissionTier = AXPrimitives.currentPermissionTier()
            }
        } else {
            self.permissionTier = AXPrimitives.currentPermissionTier()
        }
        self.bundleIdentifier = Bundle.main.bundleIdentifier ?? "dev.castor.app"

        let fm = FileManager.default
        let bundleURL = Bundle.main.bundleURL
        let appsURL = URL(fileURLWithPath: "/Applications/Castor.app", isDirectory: true)
        if bundleURL.pathExtension == "app" {
            self.appBundleURL = bundleURL
            self.targetBinaryPath = bundleURL.appendingPathComponent("Contents/MacOS/castor", isDirectory: false).path
        } else if fm.fileExists(atPath: appsURL.path) {
            self.appBundleURL = appsURL
            self.targetBinaryPath = appsURL.appendingPathComponent("Contents/MacOS/castor", isDirectory: false).path
        } else if let execURL = Bundle.main.executableURL {
            self.appBundleURL = execURL
            self.targetBinaryPath = execURL.path
        } else {
            let fallback = URL(fileURLWithPath: CommandLine.arguments.first ?? "/usr/local/bin/castor")
            self.appBundleURL = fallback
            self.targetBinaryPath = fallback.path
        }

        self.isAdHocSigned = Self.detectAdHocSigned(appBundleURL: self.appBundleURL)

        detectAgents()
        refreshSystemState()
    }

    public func goToStep(_ step: Int) {
        let clamped = max(0, min(1, step))
        if clamped == 1 && !canAdvanceFromAccessibility {
            return
        }
        currentStep = clamped
        if clamped == 1 {
            refreshSystemState()
        }
    }

    public func continueFromAccessibility() {
        goToStep(1)
    }

    public func updateTCCStatus() {
        let nowTrusted = AXPrimitives.checkAccessibilityTrustedForGemini()
        let wasTrusted = tccTrusted
        if nowTrusted != tccTrusted {
            tccTrusted = nowTrusted
        }
        if nowTrusted {
            tccResetMessage = nil
            tccResetFailed = false
            if !wasTrusted {
                onAccessibilityGranted?()
            }
        }
    }

    public func startPollingTCC() {
        guard !isSnapshot else { return }

        tccPollTicks = 0
        if tccPollTimer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.tccPollTicks += 1
                    if self.tccTrusted || self.currentStep != 0 {
                        self.tccPollTimer?.invalidate()
                        self.tccPollTimer = nil
                        return
                    }
                    // Poll every 0.5s for the first 30s, then back off to 2.0s and rely on notifications.
                    if self.tccPollTicks > 60 && (self.tccPollTicks % 4) != 0 {
                        return
                    }
                    self.updateTCCStatus()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            tccPollTimer = timer
        }

        if appActiveObserver == nil {
            appActiveObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isAppActive = true
                    self?.updateTCCStatus()
                }
            }
        }

        if appResignObserver == nil {
            appResignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isAppActive = false
                }
            }
        }

        if tccDistributedObserver == nil {
            tccDistributedObserver = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.accessibility.api"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateTCCStatus()
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    self?.updateTCCStatus()
                }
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
                    self?.themeRevision &+= 1
                }
            }
        }
    }

    public func stopPolling() {
        tccPollTimer?.invalidate()
        tccPollTimer = nil
        if let obs = appActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            appActiveObserver = nil
        }
        if let obs = appResignObserver {
            NotificationCenter.default.removeObserver(obs)
            appResignObserver = nil
        }
        if let obs = tccDistributedObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            tccDistributedObserver = nil
        }
        if let obs = languageObserver {
            NotificationCenter.default.removeObserver(obs)
            languageObserver = nil
        }
        if let obs = themeObserver {
            NotificationCenter.default.removeObserver(obs)
            themeObserver = nil
        }
    }

    public func syncLanguage() {
        languagePreference = CastorLocalization.preference
        appLanguage = CastorLocalization.language
    }

    public func setLanguagePreference(_ newPreference: AppLanguagePreference) {
        CastorLocalization.setPreference(newPreference)
        syncLanguage()
    }

    public func refreshSystemState() {
        let trusted = AXPrimitives.checkAccessibilityTrustedForGemini()
        let installed = SystemWatchdog.isGeminiInstalled()
        let running = SystemWatchdog.runningGeminiPID() != nil
        let alias = AccountBookmarks.resolveActiveUserAlias()
        let folders = AccountBookmarks.readAuthorizedConnectedFolders(activeUserAlias: alias)
        applySystemState(
            tccTrusted: trusted,
            geminiInstalled: installed,
            geminiRunning: running,
            activeUserAlias: alias,
            connectedFolders: folders
        )
    }

    public func refreshSystemStateAsync() {
        guard !isSnapshot, !isRefreshingSystemState else { return }
        isRefreshingSystemState = true
        Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                let installed = SystemWatchdog.isGeminiInstalled()
                let running = SystemWatchdog.runningGeminiPID() != nil
                let alias = AccountBookmarks.resolveActiveUserAlias()
                let folders = AccountBookmarks.readAuthorizedConnectedFolders(activeUserAlias: alias)
                return (installed, running, alias, folders)
            }.value
            guard let self else { return }
            self.isRefreshingSystemState = false
            self.applySystemState(
                tccTrusted: AXPrimitives.checkAccessibilityTrustedForGemini(),
                geminiInstalled: snapshot.0,
                geminiRunning: snapshot.1,
                activeUserAlias: snapshot.2,
                connectedFolders: snapshot.3
            )
        }
    }

    private func applySystemState(
        tccTrusted trusted: Bool,
        geminiInstalled installed: Bool,
        geminiRunning running: Bool,
        activeUserAlias alias: String?,
        connectedFolders folders: [String]
    ) {
        if tccTrusted != trusted { tccTrusted = trusted }
        if geminiInstalled != installed { geminiInstalled = installed }
        if geminiRunning != running { geminiRunning = running }
        if activeUserAlias != alias { activeUserAlias = alias }
        if connectedFolders != folders { connectedFolders = folders }
    }

    public func detectAgents() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var found = Set<AgentTarget>()

        if fm.fileExists(atPath: home.appendingPathComponent(".gemini/config").path) ||
            fm.fileExists(atPath: home.appendingPathComponent(".gemini/antigravity-cli").path) {
            found.insert(.antigravity)
        }
        if fm.fileExists(atPath: home.appendingPathComponent(".claude.json").path) ||
            fm.fileExists(atPath: home.appendingPathComponent(".claude").path) {
            found.insert(.claude)
        }
        if fm.fileExists(atPath: home.appendingPathComponent(".codex").path) {
            found.insert(.codex)
        }
        if fm.fileExists(atPath: home.appendingPathComponent(".cursor").path) {
            found.insert(.cursor)
        }

        detectedAgents = found
        if selectedAgents.isEmpty {
            selectedAgents = found.isEmpty ? [.antigravity, .claude, .codex] : found
        }
    }

    public func openAccessibilitySettings() {
        guard !isSnapshot else { return }
        _ = AXPrimitives.requestAccessibilityPermissionForGemini(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        onOpenSettingsRequested?()
    }

    public func resetStaleTCCEntry() {
        guard !isSnapshot, !isResettingTCC else { return }
        isResettingTCC = true
        tccResetFailed = false
        tccResetMessage = L("Resetting stale Accessibility entry...", zh: "正在重置失效的辅助功能权限记录…")

        let bundleID = bundleIdentifier
        Task { @MainActor [weak self] in
            let exitCode: Int32 = await Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                process.arguments = ["reset", "Accessibility", bundleID]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    _ = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    return process.terminationStatus
                } catch {
                    return -1
                }
            }.value

            guard let self else { return }
            self.isResettingTCC = false
            self.updateTCCStatus()
            if exitCode == 0 {
                self.tccResetFailed = false
                self.tccResetMessage = L(
                    "Stale entry cleared — drag Castor.app onto Settings now.",
                    zh: "旧权限记录已清除，请立即将 Castor.app 拖入「系统设置」。"
                )
            } else {
                self.tccResetFailed = true
                self.tccResetMessage = L(
                    "In Settings, select Castor, click '−' to remove it, then drag Castor.app back in.",
                    zh: "请在系统设置中选中 Castor，点击「−」移除后再重新拖入。"
                )
            }
            self.openAccessibilitySettings()

            try? await Task.sleep(nanoseconds: 250_000_000)
            self.updateTCCStatus()
        }
    }

    private nonisolated static func detectAdHocSigned(appBundleURL: URL) -> Bool {
        var staticCode: SecStaticCode?
        if SecStaticCodeCreateWithPath(appBundleURL as CFURL, [], &staticCode) != errSecSuccess {
            var selfCode: SecCode?
            if SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode {
                _ = SecCodeCopyStaticCode(selfCode, [], &staticCode)
            }
        }
        guard let code = staticCode else { return true }
        var info: CFDictionary?
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard status == errSecSuccess, let dict = info as? [String: Any] else {
            return true
        }
        let flags: UInt32
        if let raw = dict[kSecCodeInfoFlags as String] as? UInt32 {
            flags = raw
        } else if let num = dict[kSecCodeInfoFlags as String] as? NSNumber {
            flags = num.uint32Value
        } else {
            flags = 0
        }
        return (flags & 0x0002) != 0
    }

    public func revealAppInFinder() {
        guard !isSnapshot else { return }
        NSWorkspace.shared.activateFileViewerSelecting([appBundleURL])
    }

    public func openGeminiApp() {
        guard !isSnapshot else { return }
        let url = URL(fileURLWithPath: "/Applications/Gemini.app", isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        }
    }

    public func toggleAgent(_ agent: AgentTarget) {
        if selectedAgents.contains(agent) {
            selectedAgents.remove(agent)
        } else {
            selectedAgents.insert(agent)
        }
    }

    public func copyQuickstartCommand() {
        let cmd = "castor run --dir ~/code/my-app --brief \"Summarize README.md\""
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        copiedQuickstart = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            self?.copiedQuickstart = false
        }
    }

    public func installAndActivate() {
        guard !isInstalling else { return }
        isInstalling = true
        installErrorMessage = nil
        installStatusMessage = L("Starting setup...", zh: "正在准备配置…")

        let binaryPath = targetBinaryPath
        let doLaunchAgent = installLaunchAgent
        let doCliSymlink = installCliSymlink
        let agentsToSetup: [AgentTarget] = [.antigravity, .claude, .codex, .cursor].filter {
            selectedAgents.contains($0)
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var notes: [String] = []

                if doCliSymlink {
                    self.installStatusMessage = L("Installing CLI command...", zh: "正在安装命令行工具…")
                    let cliPath = try await Task.detached(priority: .userInitiated) {
                        try Self.installCliSymlink(to: binaryPath)
                    }.value
                    notes.append(L("CLI ready (\(cliPath))", zh: "命令行已就绪 (\(cliPath))"))
                }

                for agent in agentsToSetup {
                    let displayName = Self.agentDisplayName(agent)
                    self.installStatusMessage = L("Connecting \(displayName)...", zh: "正在接入 \(displayName)…")
                    try await Task.detached(priority: .userInitiated) {
                        _ = try AgentSetup.run(agent: agent, binaryPath: binaryPath)
                    }.value
                    notes.append(L("Connected \(displayName)", zh: "已接入 \(displayName)"))
                }

                if agentsToSetup.isEmpty {
                    try await Task.detached(priority: .userInitiated) {
                        try Self.installWorkerSkillOnly()
                    }.value
                }

                if doLaunchAgent {
                    self.installStatusMessage = L("Starting background service...", zh: "正在启动后台服务…")
                    try await Task.detached(priority: .userInitiated) {
                        _ = try LaunchAgentManager.install(binaryPath: binaryPath)
                    }.value
                    notes.append(L("Background service started", zh: "后台服务已启动"))
                }

                self.installStatusMessage = L("Verifying background service...", zh: "正在验证后台服务…")
                let health = await Self.probeDaemonHealth()
                let localTrusted = AXPrimitives.checkAccessibilityTrustedForGemini()

                self.daemonHealthy = health != nil
                self.daemonPid = health?.pid
                self.tccTrusted = (health?.tccTrusted ?? false) || localTrusted
                self.installDone = true
                if health != nil {
                    notes.append(L("Service ready", zh: "服务已就绪"))
                } else if doLaunchAgent {
                    notes.append(L("Service registered", zh: "服务已注册"))
                }
                self.installStatusMessage = notes.joined(separator: " • ")
                self.isInstalling = false
            } catch {
                self.installErrorMessage = error.localizedDescription
                self.installStatusMessage = nil
                self.isInstalling = false
            }
        }
    }

    private nonisolated static func installCliSymlink(to binaryPath: String) throws -> String {
        let fm = FileManager.default
        let binDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin", isDirectory: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        let linkURL = binDir.appendingPathComponent("castor", isDirectory: false)
        if fm.fileExists(atPath: linkURL.path) || (try? fm.attributesOfItem(atPath: linkURL.path)) != nil {
            try fm.removeItem(at: linkURL)
        }
        try fm.createSymbolicLink(at: linkURL, withDestinationURL: URL(fileURLWithPath: binaryPath))
        return linkURL.path
    }

    private nonisolated static func agentDisplayName(_ agent: AgentTarget) -> String {
        switch agent {
        case .antigravity: return "Antigravity CLI"
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .cursor: return "Cursor"
        case .all: return "All Agents"
        }
    }

    private nonisolated static func installWorkerSkillOnly() throws {
        _ = try AgentSetup.ensureWorkerSkillInstalled()
    }

    private nonisolated static func probeDaemonHealth() async -> DaemonHealthResult? {
        let client = UnixSocketClient(socketURL: CastorPaths.socketPath())
        for _ in 0..<12 {
            if let health: DaemonHealthResult = try? await client.callTyped(method: "daemon.health", timeoutSec: 1.5) {
                return health
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }
}
