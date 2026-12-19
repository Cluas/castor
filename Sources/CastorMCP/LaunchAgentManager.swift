import Foundation
import Darwin
import CastorProtocol

public enum LaunchAgentManager {
    public static func plistXML(
        binaryPath: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        let logsDir = CastorPaths.logsDir(environment: environment).path
        let stdoutLog = "\(logsDir)/daemon.stdout.log"
        let stderrLog = "\(logsDir)/daemon.stderr.log"

        var envBlock = ""
        if let castorHome = environment["CASTOR_HOME"], !castorHome.isEmpty {
            envBlock = """
                <key>EnvironmentVariables</key>
                <dict>
                    <key>CASTOR_HOME</key>
                    <string>\(escapeXML(castorHome))</string>
                </dict>

            """
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(escapeXML(CastorPaths.launchAgentLabel))</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(escapeXML(binaryPath))</string>
                <string>daemon</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>LimitLoadToSessionType</key>
            <string>Aqua</string>
        \(envBlock)    <key>StandardOutPath</key>
            <string>\(escapeXML(stdoutLog))</string>
            <key>StandardErrorPath</key>
            <string>\(escapeXML(stderrLog))</string>
        </dict>
        </plist>
        """
    }

    public static func install(
        binaryPath: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        dryRun: Bool = false
    ) throws -> String {
        let resolvedBinary = CastorPaths.canonicalPath(binaryPath)
        let plistURL = CastorPaths.launchAgentPath(home: home)
        let xml = plistXML(binaryPath: resolvedBinary, environment: environment)
        let uid = getuid()
        let domain = "gui/\(uid)"

        if dryRun {
            return """
            [dry-run] Would write LaunchAgent plist to \(plistURL.path)
            [dry-run] Binary: \(resolvedBinary) daemon
            [dry-run] Would run: launchctl bootout \(domain)/\(CastorPaths.launchAgentLabel)
            [dry-run] Would run: launchctl bootstrap \(domain) \(plistURL.path)
            """
        }

        try CastorPaths.ensureHomeDirectories(environment: environment)
        _ = try? AgentSetup.ensureWorkerSkillInstalled(home: home)
        let fm = FileManager.default
        let launchAgentsDir = plistURL.deletingLastPathComponent()
        try fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
        try xml.write(to: plistURL, atomically: true, encoding: .utf8)

        _ = runLaunchctl(["bootout", "\(domain)/\(CastorPaths.launchAgentLabel)"])
        usleep(250_000)
        var bootStatus = runLaunchctl(["bootstrap", domain, plistURL.path])
        if bootStatus.exitCode != 0 {
            usleep(500_000)
            bootStatus = runLaunchctl(["bootstrap", domain, plistURL.path])
        }
        if bootStatus.exitCode != 0 {
            throw CastorError(
                code: .internalError,
                message: "launchctl bootstrap failed (exit=\(bootStatus.exitCode)): \(bootStatus.output)",
                remediation: "Try running `launchctl bootstrap \(domain) \(plistURL.path)` manually or start foreground with `castor daemon`."
            )
        }

        return "Installed and bootstrapped LaunchAgent \(CastorPaths.launchAgentLabel) at \(plistURL.path) (binary: \(resolvedBinary))."
    }

    public static func uninstall(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        dryRun: Bool = false
    ) throws -> String {
        let plistURL = CastorPaths.launchAgentPath(home: home)
        let uid = getuid()
        let domain = "gui/\(uid)"

        if dryRun {
            return """
            [dry-run] Would run: launchctl bootout \(domain)/\(CastorPaths.launchAgentLabel)
            [dry-run] Would remove: \(plistURL.path)
            """
        }

        _ = runLaunchctl(["bootout", "\(domain)/\(CastorPaths.launchAgentLabel)"])
        let fm = FileManager.default
        if fm.fileExists(atPath: plistURL.path) {
            try fm.removeItem(at: plistURL)
        }
        return "Uninstalled LaunchAgent \(CastorPaths.launchAgentLabel) (\(plistURL.path))."
    }

    private static func runLaunchctl(_ args: [String]) -> (exitCode: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (process.terminationStatus, text)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    private static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
