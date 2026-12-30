import Foundation

public enum CastorPaths {
    public static let launchAgentLabel = "dev.castor.daemon"

    public static func homeDir(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let raw = environment["CASTOR_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return URL(fileURLWithPath: canonicalPath(raw), isDirectory: true)
        }
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("castor", isDirectory: true)
        return appSupport
    }

    public static func socketPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        homeDir(environment: environment).appendingPathComponent("daemon.sock", isDirectory: false)
    }

    public static func dbPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        homeDir(environment: environment).appendingPathComponent("state.db", isDirectory: false)
    }

    public static func lanConfigPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        homeDir(environment: environment).appendingPathComponent("lan.json", isDirectory: false)
    }

    public static func logsDir(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        homeDir(environment: environment).appendingPathComponent("logs", isDirectory: true)
    }

    public static func avatarsDir(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        homeDir(environment: environment).appendingPathComponent("avatars", isDirectory: true)
    }

    public static func launchAgentPath(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(launchAgentLabel).plist", isDirectory: false)
    }

    public static func taskMailboxDir(projectDir: String, taskId: String) -> URL {
        URL(fileURLWithPath: canonicalPath(projectDir), isDirectory: true)
            .appendingPathComponent(".castor", isDirectory: true)
            .appendingPathComponent("tasks", isDirectory: true)
            .appendingPathComponent(taskId, isDirectory: true)
    }

    public static func ensureHomeDirectories(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let fm = FileManager.default
        let home = homeDir(environment: environment)
        let logs = logsDir(environment: environment)
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        try fm.createDirectory(at: logs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: logs.path)
    }

    public static func canonicalPath(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if s == "~" {
            s = home
        } else if s.hasPrefix("~/") {
            s = home + String(s.dropFirst(1))
        }
        if let resolved = realpath(s, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        var url = URL(fileURLWithPath: s).standardizedFileURL
        var trailing: [String] = []
        while url.path != "/" {
            if let resolved = realpath(url.path, nil) {
                defer { free(resolved) }
                var base = URL(fileURLWithPath: String(cString: resolved))
                for comp in trailing.reversed() {
                    base.appendPathComponent(comp)
                }
                return base.standardizedFileURL.path
            }
            trailing.append(url.lastPathComponent)
            url.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: s).standardizedFileURL.resolvingSymlinksInPath().path
    }
}
