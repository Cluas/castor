import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

public struct ProcessMetrics: Sendable, Equatable {
    public let pid: Int32
    public let rssBytes: UInt64
    public let startDate: Date
    public let uptimeSec: Double

    public init(pid: Int32, rssBytes: UInt64, startDate: Date, uptimeSec: Double) {
        self.pid = pid
        self.rssBytes = rssBytes
        self.startDate = startDate
        self.uptimeSec = uptimeSec
    }
}

public final class WorkspaceObserverToken: @unchecked Sendable {
    private let lock = NSLock()
    private var observer: NSObjectProtocol?

    internal init(observer: NSObjectProtocol) {
        self.observer = observer
    }

    public func cancel() {
        lock.lock()
        let obs = observer
        observer = nil
        lock.unlock()
        if let obs {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    deinit {
        cancel()
    }
}

public enum SystemWatchdog {
    public static func isScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool { return locked }
        if let num = dict["CGSSessionScreenIsLocked"] as? NSNumber { return num.boolValue }
        return false
    }

    public static func isDisplayAsleep() -> Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    @discardableResult
    public static func wakeDisplayIfAsleep() -> Bool {
        guard !isScreenLocked(), isDisplayAsleep() else { return false }
        return runProcess("/usr/bin/caffeinate", ["-u", "-t", "2"]) == 0
    }

    public static let geminiExecutablePath = "\(GeminiConstants.appPath)/Contents/MacOS/Gemini"

    public static func matchesGeminiExecutablePath(_ path: String) -> Bool {
        path == geminiExecutablePath
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var pathBuf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        guard len > 0 else { return nil }
        let boundedCount = min(Int(len), pathBuf.count)
        let nulIndex = pathBuf[..<boundedCount].firstIndex(of: 0) ?? boundedCount
        let bytes = pathBuf[..<nulIndex].map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func isGeminiInstalled() -> Bool {
        FileManager.default.fileExists(atPath: GeminiConstants.appPath)
    }

    public static func runningGeminiApp() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: GeminiConstants.bundleID).first
    }

    /// Resolves the running Gemini.app PID across both Aqua and Background LaunchServices sessions.
    public static func runningGeminiPID() -> pid_t? {
        if let app = runningGeminiApp() {
            return app.processIdentifier
        }
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return nil }

        var pids = [pid_t](repeating: 0, count: Int(estimated) + 128)
        let bufferBytes = Int32(pids.count * MemoryLayout<pid_t>.stride)
        let filled = proc_listallpids(&pids, bufferBytes)
        guard filled > 0 else { return nil }

        let count = min(Int(filled), pids.count)
        for idx in 0..<count {
            let pid = pids[idx]
            guard pid > 0, let path = executablePath(for: pid) else { continue }
            if matchesGeminiExecutablePath(path) {
                return pid
            }
        }
        return nil
    }

    public static func isGeminiHidden(pid: pid_t, axApp: AXUIElement? = nil) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid) {
            return app.isHidden
        }
        if let axApp {
            return AXPrimitives.axBool(axApp, kAXHiddenAttribute) == true
        }
        return false
    }

    @discardableResult
    public static func terminateGeminiProcess(pid: pid_t, force: Bool) -> Bool {
        if let app = NSRunningApplication(processIdentifier: pid) {
            return force ? app.forceTerminate() : app.terminate()
        }
        guard let path = executablePath(for: pid),
              matchesGeminiExecutablePath(path) else {
            return false
        }
        return Darwin.kill(pid, force ? SIGKILL : SIGTERM) == 0
    }

    /// Reads resident memory (RSS) and process start time directly via Darwin `proc_pidinfo` / `proc_pid_rusage`.
    public static func processMetrics(pid: Int32, now: Date = Date()) -> ProcessMetrics? {
        guard pid > 0 else { return nil }

        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let bsdRet = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)
        guard bsdRet == bsdSize else { return nil }

        let startEpoch = Double(bsdInfo.pbi_start_tvsec) + Double(bsdInfo.pbi_start_tvusec) / 1_000_000.0
        let startDate = Date(timeIntervalSince1970: startEpoch)
        let uptimeSec = max(0.0, now.timeIntervalSince(startDate))

        var rssBytes: UInt64 = 0
        var rusage = rusage_info_v4()
        let rusageRet: Int32 = withUnsafeMutablePointer(to: &rusage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rPtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rPtr)
            }
        }
        if rusageRet == 0 {
            rssBytes = rusage.ri_resident_size
        } else {
            var taskInfo = proc_taskinfo()
            let taskSize = Int32(MemoryLayout<proc_taskinfo>.stride)
            if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskSize) == taskSize {
                rssBytes = taskInfo.pti_resident_size
            }
        }

        return ProcessMetrics(
            pid: pid,
            rssBytes: rssBytes,
            startDate: startDate,
            uptimeSec: uptimeSec
        )
    }

    /// Subscribes to `NSWorkspace.didTerminateApplicationNotification` filtered to Gemini.app.
    public static func observeGeminiTermination(
        onTerminate: @escaping @Sendable (_ pid: Int32) -> Void
    ) -> WorkspaceObserverToken {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: nil
        ) { notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == GeminiConstants.bundleID else {
                return
            }
            onTerminate(app.processIdentifier)
        }
        return WorkspaceObserverToken(observer: observer)
    }

    @discardableResult
    internal static func runProcess(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        } catch {
            return -1
        }
    }
}
