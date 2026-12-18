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

    public let appBundleURL: URL
    public let targetBinaryPath: String
    public let isSnapshot: Bool
    public let isAdHocSigned: Bool
    public let bundleIdentifier: String

    public var onOpenSettingsRequested: (() -> Void)?
    public var onAccessibilityGranted: (() -> Void)?
    public var onOnboardingCompleted: (() -> Void)?

    private var tccPollTimer: Timer?
    private var appActiveObserver: NSObjectProtocol?
    private var tccDistributedObserver: NSObjectProtocol?

    public var profileDisplayName: String {
        guard let alias = activeUserAlias?.trimmingCharacters(in: .whitespacesAndNewlines),
              !alias.isEmpty else {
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

    public var canAdvanceFromAccessibility: Bool {
        isSnapshot || tccTrusted
    }

    public init(initialStep: Int = 0, isSnapshot: Bool = false) {
        let trusted = AXIsProcessTrusted()
        let clampedStep = max(0, min(1, initialStep))
        self.currentStep = (isSnapshot || trusted) ? clampedStep : 0
        self.isSnapshot = isSnapshot
        self.tccTrusted = trusted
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
        let nowTrusted = AXIsProcessTrusted()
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

        if tccPollTimer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateTCCStatus()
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
                    self?.updateTCCStatus()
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
    }

    public func stopPolling() {
        tccPollTimer?.invalidate()
        tccPollTimer = nil
        if let obs = appActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            appActiveObserver = nil
        }
        if let obs = tccDistributedObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            tccDistributedObserver = nil
        }
    }

    public func refreshSystemState() {
        tccTrusted = AXIsProcessTrusted()
        geminiInstalled = SystemWatchdog.isGeminiInstalled()
        geminiRunning = SystemWatchdog.runningGeminiPID() != nil
        let alias = AccountBookmarks.resolveActiveUserAlias()
        activeUserAlias = alias
        connectedFolders = AccountBookmarks.readAuthorizedConnectedFolders(activeUserAlias: alias)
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
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        onOpenSettingsRequested?()
    }

    public func resetStaleTCCEntry() {
        guard !isSnapshot, !isResettingTCC else { return }
        isResettingTCC = true
        tccResetFailed = false
        tccResetMessage = "Resetting stale Accessibility entry..."

        let bundleID = bundleIdentifier
        Task.detached(priority: .userInitiated) { [weak self] in
            let exitCode: Int32 = {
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
            }()

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isResettingTCC = false
                self.updateTCCStatus()
                if exitCode == 0 {
                    self.tccResetFailed = false
                    self.tccResetMessage = "Stale entry cleared — drag Castor.app onto Settings now."
                } else {
                    self.tccResetFailed = true
                    self.tccResetMessage = "In Settings, select Castor, click '−' to remove it, then drag Castor.app back in."
                }
                self.openAccessibilitySettings()
            }

            try? await Task.sleep(nanoseconds: 250_000_000)
            await MainActor.run { [weak self] in
                self?.updateTCCStatus()
            }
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
        return (flags & 0x0002) != 0 || (dict[kSecCodeInfoTeamIdentifier as String] == nil)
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
        let cmd = "castor doctor && castor run --dir ~/code/x --ephemeral --brief \"Summarize README.md\""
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
        installStatusMessage = "Starting setup..."

        let binaryPath = targetBinaryPath
        let doLaunchAgent = installLaunchAgent
        let doCliSymlink = installCliSymlink
        let agentsToSetup: [AgentTarget] = [.antigravity, .claude, .codex, .cursor].filter {
            selectedAgents.contains($0)
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                var notes: [String] = []

                if doCliSymlink {
                    await MainActor.run { self?.installStatusMessage = "Linking ~/.local/bin/castor..." }
                    let cliPath = try Self.installCliSymlink(to: binaryPath)
                    notes.append("CLI linked (\(cliPath))")
                }

                for agent in agentsToSetup {
                    await MainActor.run { self?.installStatusMessage = "Configuring \(agent.rawValue)..." }
                    _ = try AgentSetup.run(agent: agent, binaryPath: binaryPath)
                    notes.append("Configured \(agent.rawValue)")
                }

                if agentsToSetup.isEmpty {
                    try Self.installWorkerSkillOnly()
                }

                if doLaunchAgent {
                    await MainActor.run { self?.installStatusMessage = "Installing LaunchAgent..." }
                    _ = try LaunchAgentManager.install(binaryPath: binaryPath)
                    notes.append("LaunchAgent started")
                }

                await MainActor.run { self?.installStatusMessage = "Checking daemon health..." }
                let health = await Self.probeDaemonHealth()
                let localTrusted = AXIsProcessTrusted()

                await MainActor.run {
                    guard let self else { return }
                    self.daemonHealthy = health != nil
                    self.daemonPid = health?.pid
                    self.tccTrusted = (health?.tccTrusted ?? false) || localTrusted
                    self.installDone = true
                    if let health {
                        notes.append("Daemon online (PID \(health.pid), TCC: \(health.tccTrusted ? "trusted" : "pending"))")
                    } else if doLaunchAgent {
                        notes.append("LaunchAgent registered (waiting for socket)")
                    }
                    self.installStatusMessage = notes.joined(separator: " • ")
                    self.isInstalling = false
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.installErrorMessage = error.localizedDescription
                    self.installStatusMessage = nil
                    self.isInstalling = false
                }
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

    private nonisolated static func installWorkerSkillOnly() throws {
        let fm = FileManager.default
        let workerDest = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/skills/castor-worker/SKILL.md", isDirectory: false)
        try fm.createDirectory(at: workerDest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let resURL = Bundle.main.resourceURL?
            .appendingPathComponent("skills/castor-worker/SKILL.md", isDirectory: false),
           let content = try? String(contentsOf: resURL, encoding: .utf8), !content.isEmpty {
            try content.write(to: workerDest, atomically: true, encoding: .utf8)
        }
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
