import AppKit
import ApplicationServices
import CastorAX
import CastorMCP
import CastorProtocol
import Foundation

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

    public let appBundleURL: URL
    public let targetBinaryPath: String
    public let isSnapshot: Bool

    private var tccPollTimer: Timer?

    public init(initialStep: Int = 0, isSnapshot: Bool = false) {
        self.currentStep = max(0, min(2, initialStep))
        self.isSnapshot = isSnapshot
        self.tccTrusted = AXIsProcessTrusted()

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

        detectAgents()
        refreshSystemState()
    }

    public func startPollingTCC() {
        guard !isSnapshot, tccPollTimer == nil else { return }
        tccPollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let nowTrusted = AXIsProcessTrusted()
                if nowTrusted != self.tccTrusted {
                    self.tccTrusted = nowTrusted
                }
            }
        }
    }

    public func stopPolling() {
        tccPollTimer?.invalidate()
        tccPollTimer = nil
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

    public func installAndActivate() {
        guard !isInstalling else { return }
        isInstalling = true
        installErrorMessage = nil
        installStatusMessage = "Installing..."

        let binaryPath = targetBinaryPath
        let doLaunchAgent = installLaunchAgent
        let doCliSymlink = installCliSymlink
        let agentsToSetup: [AgentTarget] = [.antigravity, .claude, .codex, .cursor].filter {
            selectedAgents.contains($0)
        }

        Task {
            do {
                var notes: [String] = []

                if doCliSymlink {
                    let cliPath = try Self.installCliSymlink(to: binaryPath)
                    notes.append("CLI linked at \(cliPath)")
                }

                for agent in agentsToSetup {
                    _ = try AgentSetup.run(agent: agent, binaryPath: binaryPath)
                    notes.append("Configured \(agent.rawValue)")
                }

                if agentsToSetup.isEmpty {
                    // Always keep castor-worker skill updated even if no host MCP agent was checked.
                    _ = try AgentSetup.run(agent: .antigravity, binaryPath: binaryPath, dryRun: true)
                    try Self.installWorkerSkillOnly()
                }

                if doLaunchAgent {
                    _ = try LaunchAgentManager.install(binaryPath: binaryPath)
                    notes.append("LaunchAgent started")
                }

                let health = await Self.probeDaemonHealth()
                self.daemonHealthy = health != nil
                self.daemonPid = health?.pid
                self.installDone = true
                if let health {
                    notes.append("Daemon online (PID \(health.pid), TCC: \(health.tccTrusted ? "trusted" : "pending"))")
                }
                self.installStatusMessage = notes.joined(separator: " • ")
            } catch {
                self.installErrorMessage = error.localizedDescription
                self.installStatusMessage = nil
            }
            self.isInstalling = false
        }
    }

    private static func installCliSymlink(to binaryPath: String) throws -> String {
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

    private static func installWorkerSkillOnly() throws {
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

    private static func probeDaemonHealth() async -> DaemonHealthResult? {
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
