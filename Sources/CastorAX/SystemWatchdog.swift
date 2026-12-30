import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import IOKit.pwr_mgt

public struct ScreenLockSleepSnapshot: Sendable, Equatable {
    public static let gracePasswordSafetyMarginSec: Double = 5.0

    public let screenLocked: Bool
    public let displayAsleep: Bool
    public let lockUIShowing: Bool?
    public let keybagLockState: Int32?
    public let screenLockedTime: Double?
    public let screenSaverRunning: Bool
    public let timestamp: Double

    public init(
        screenLocked: Bool,
        displayAsleep: Bool,
        lockUIShowing: Bool?,
        keybagLockState: Int32?,
        screenLockedTime: Double?,
        screenSaverRunning: Bool,
        timestamp: Double = Date().timeIntervalSince1970
    ) {
        self.screenLocked = screenLocked
        self.displayAsleep = displayAsleep
        self.lockUIShowing = lockUIShowing
        self.keybagLockState = keybagLockState
        self.screenLockedTime = screenLockedTime
        self.screenSaverRunning = screenSaverRunning
        self.timestamp = timestamp
    }

    public var graceRemainingSec: Int? {
        guard screenLocked, let lockedTime = screenLockedTime, lockedTime > 0 else { return nil }
        return max(0, Int(floor(lockedTime - timestamp)))
    }

    /// Definitive password-required signals (excluding transient nil values during grace-lock transitions).
    public var definitivePasswordLockDetail: String? {
        guard screenLocked else { return nil }
        if lockUIShowing == true {
            return "锁屏密码界面已显示"
        }
        if let state = keybagLockState, !(state == 0 || state == 2 || state == 3) {
            return "Keybag 处于需密码状态"
        }
        if let lockedTime = screenLockedTime {
            if lockedTime <= 0 {
                return "宽限时间无效"
            }
            if timestamp + Self.gracePasswordSafetyMarginSec >= lockedTime {
                return "宽限期已到期或为立即锁屏"
            }
        }
        return nil
    }

    public var indeterminateDetail: String? {
        guard screenLocked else { return nil }
        if lockUIShowing == nil { return "无法读取锁屏界面状态" }
        if keybagLockState == nil { return "无法读取 Keybag 状态" }
        if screenLockedTime == nil { return "宽限时间缺失" }
        return nil
    }

    /// Strict fail-safe check: returns true on any confirmed password lock OR missing diagnostic signal.
    public var isPasswordRequiredFailSafe: Bool {
        guard screenLocked else { return false }
        return definitivePasswordLockDetail != nil || indeterminateDetail != nil
    }
}

public enum MainWindowUnavailableReason: String, Sendable, Equatable {
    case passwordLocked = "password_locked"
    case wakeAbortedPasswordLocked = "wake_aborted_password_locked"
    case wakeAbortedIndeterminate = "wake_aborted_indeterminate"
    case wakeTimeoutScreenLocked = "wake_timeout_screen_locked"
    case wakeTimeoutDisplayAsleep = "wake_timeout_display_asleep"
    case wakeTimeoutNoWindow = "wake_timeout_no_window"
    case noMainWindow = "no_main_window"
}

public struct MainWindowFailureContext: Sendable, Equatable {
    public let reason: MainWindowUnavailableReason
    public let snapshot: ScreenLockSleepSnapshot
    public let detail: String?

    public init(reason: MainWindowUnavailableReason, snapshot: ScreenLockSleepSnapshot, detail: String? = nil) {
        self.reason = reason
        self.snapshot = snapshot
        self.detail = detail
    }
}

public enum WakeLoopOutcome<Window> {
    case window(Window)
    case failed(MainWindowFailureContext)
}

private typealias MKBGetDeviceLockStateFn = @convention(c) (CFDictionary?) -> Int32
private typealias NotifyRegisterCheckFn = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<Int32>) -> UInt32
private typealias NotifyGetStateFn = @convention(c) (Int32, UnsafeMutablePointer<UInt64>) -> UInt32
private typealias NotifyCancelFn = @convention(c) (Int32) -> UInt32
private typealias SACScreenSaverIsRunningFn = @convention(c) () -> Int32
private typealias SACScreenSaverStopNowFn = @convention(c) () -> Void

private enum LockStateBridge {
    static let mkbGetDeviceLockState: MKBGetDeviceLockStateFn? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MobileKeyBag.framework/MobileKeyBag", RTLD_LAZY),
              let sym = dlsym(handle, "MKBGetDeviceLockState") else {
            return nil
        }
        return unsafeBitCast(sym, to: MKBGetDeviceLockStateFn.self)
    }()

    nonisolated(unsafe) static let loginFrameworkHandle: UnsafeMutableRawPointer? = {
        dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY)
    }()

    static let sacScreenSaverIsRunning: SACScreenSaverIsRunningFn? = {
        guard let handle = loginFrameworkHandle,
              let sym = dlsym(handle, "SACScreenSaverIsRunning") else {
            return nil
        }
        return unsafeBitCast(sym, to: SACScreenSaverIsRunningFn.self)
    }()

    static let sacScreenSaverStopNow: SACScreenSaverStopNowFn? = {
        guard let handle = loginFrameworkHandle,
              let sym = dlsym(handle, "SACScreenSaverStopNow") else {
            return nil
        }
        return unsafeBitCast(sym, to: SACScreenSaverStopNowFn.self)
    }()

    nonisolated(unsafe) static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    static let notifyRegisterCheck: NotifyRegisterCheckFn? = {
        guard let sym = dlsym(rtldDefault, "notify_register_check") else { return nil }
        return unsafeBitCast(sym, to: NotifyRegisterCheckFn.self)
    }()
    static let notifyGetState: NotifyGetStateFn? = {
        guard let sym = dlsym(rtldDefault, "notify_get_state") else { return nil }
        return unsafeBitCast(sym, to: NotifyGetStateFn.self)
    }()
    static let notifyCancel: NotifyCancelFn? = {
        guard let sym = dlsym(rtldDefault, "notify_cancel") else { return nil }
        return unsafeBitCast(sym, to: NotifyCancelFn.self)
    }()
}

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
    public static let wakeCaffeinateDurationSec: Int = 8
    public static let wakePollTimeoutSec: Double = 6.0
    public static let wakeFallbackStopSaverDelaySec: Double = 0.6
    public static let wakeStopSaverRetryIntervalSec: Double = 0.8
    public static let wakeMaxStopSaverAttempts: Int = 3
    public static let wakePollIntervalMs: UInt32 = 150
    public static let wakeTransientIndeterminateMaxSec: Double = 1.2

    private static let displaySleepAssertionName = "dev.castor.daemon.prevent-idle-display-sleep"
    private static let displaySleepAssertionLock = NSLock()
    private nonisolated(unsafe) static var displaySleepAssertionID: IOPMAssertionID = 0
    private nonisolated(unsafe) static var displaySleepAssertionRefCount: Int = 0

    public static func isScreenLocked() -> Bool {
        readScreenLockSleepSnapshot().screenLocked
    }

    public static func isDisplayAsleep() -> Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    public static func isScreenSaverRunning() -> Bool {
        guard let fn = LockStateBridge.sacScreenSaverIsRunning else { return false }
        return fn() != 0
    }

    public static func getKeybagLockState() -> Int32? {
        guard let fn = LockStateBridge.mkbGetDeviceLockState else { return nil }
        return fn(nil)
    }

    public static func isScreenLockUIShowing() -> Bool? {
        guard let registerCheck = LockStateBridge.notifyRegisterCheck,
              let getState = LockStateBridge.notifyGetState,
              let cancel = LockStateBridge.notifyCancel else {
            return nil
        }
        var token: Int32 = 0
        let regStatus = "com.apple.sessionagent.screenLockUIIsShowing".withCString { cName in
            registerCheck(cName, &token)
        }
        guard regStatus == 0 else { return nil }
        defer { _ = cancel(token) }
        var state: UInt64 = 0
        guard getState(token, &state) == 0 else { return nil }
        return state != 0
    }

    /// Reads CGSessionCopyCurrentDictionary atomically so screenLocked and screenLockedTime cannot tear.
    public static func readScreenLockSleepSnapshot(
        now: Double = Date().timeIntervalSince1970
    ) -> ScreenLockSleepSnapshot {
        let dict = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked: Bool = {
            guard let dict else { return false }
            if let b = dict["CGSSessionScreenIsLocked"] as? Bool { return b }
            if let n = dict["CGSSessionScreenIsLocked"] as? NSNumber { return n.boolValue }
            return false
        }()
        let lockedTime: Double? = {
            guard let dict, let raw = dict["CGSSessionScreenLockedTime"] else { return nil }
            if let d = raw as? Double { return d }
            if let i = raw as? Int { return Double(i) }
            if let n = raw as? NSNumber { return n.doubleValue }
            return nil
        }()
        return ScreenLockSleepSnapshot(
            screenLocked: locked,
            displayAsleep: isDisplayAsleep(),
            lockUIShowing: isScreenLockUIShowing(),
            keybagLockState: getKeybagLockState(),
            screenLockedTime: lockedTime,
            screenSaverRunning: isScreenSaverRunning(),
            timestamp: now
        )
    }

    public static func isPasswordRequired() -> Bool {
        readScreenLockSleepSnapshot().isPasswordRequiredFailSafe
    }

    public static func stopScreenSaverIfSafe() {
        let snap = readScreenLockSleepSnapshot()
        guard !snap.isPasswordRequiredFailSafe, let fn = LockStateBridge.sacScreenSaverStopNow else { return }
        fn()
    }

    /// Reference-counted scoped assertion preventing display sleep only while AX operations are running.
    @discardableResult
    public static func acquireDisplaySleepAssertion() -> Bool {
        displaySleepAssertionLock.lock()
        defer { displaySleepAssertionLock.unlock() }
        if displaySleepAssertionRefCount > 0 {
            displaySleepAssertionRefCount += 1
            return true
        }
        var assertionID: IOPMAssertionID = 0
        let ret = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            displaySleepAssertionName as CFString,
            &assertionID
        )
        if ret == kIOReturnSuccess {
            displaySleepAssertionID = assertionID
            displaySleepAssertionRefCount = 1
            return true
        }
        return false
    }

    public static func releaseDisplaySleepAssertion() {
        displaySleepAssertionLock.lock()
        defer { displaySleepAssertionLock.unlock() }
        guard displaySleepAssertionRefCount > 0 else { return }
        displaySleepAssertionRefCount -= 1
        if displaySleepAssertionRefCount == 0 {
            _ = IOPMAssertionRelease(displaySleepAssertionID)
            displaySleepAssertionID = 0
        }
    }

    public static var activeDisplaySleepAssertionCount: Int {
        displaySleepAssertionLock.lock()
        defer { displaySleepAssertionLock.unlock() }
        return displaySleepAssertionRefCount
    }

    public static func spawnCaffeinateWake(seconds: Int = wakeCaffeinateDurationSec) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        p.arguments = ["-u", "-t", String(max(1, seconds))]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    /// Pure fail-safe wake state machine usable in both production and deterministic unit tests.
    public static func runSafeWakeLoop<Window>(
        timeoutSec: Double = wakePollTimeoutSec,
        fallbackStopSaverDelaySec: Double = wakeFallbackStopSaverDelaySec,
        indeterminateDebounceSec: Double = wakeTransientIndeterminateMaxSec,
        pollIntervalSec: Double = Double(wakePollIntervalMs) / 1000.0,
        stopSaverRetryIntervalSec: Double = wakeStopSaverRetryIntervalSec,
        maxStopSaverAttempts: Int = wakeMaxStopSaverAttempts,
        maxPollIterations: Int? = nil,
        readSnapshot: () -> ScreenLockSleepSnapshot,
        getWindow: () -> Window?,
        spawnWake: () -> Void,
        stopSaver: () -> Void,
        sleepStep: (Double) -> Void,
        onAbort: () -> Void = {}
    ) -> WakeLoopOutcome<Window> {
        let initialSnap = readSnapshot()
        if initialSnap.isPasswordRequiredFailSafe {
            return .failed(MainWindowFailureContext(
                reason: .passwordLocked,
                snapshot: initialSnap,
                detail: initialSnap.definitivePasswordLockDetail ?? initialSnap.indeterminateDetail
            ))
        }
        if !initialSnap.screenLocked && !initialSnap.displayAsleep {
            if let mw = getWindow() {
                return .window(mw)
            }
            return .failed(MainWindowFailureContext(
                reason: .noMainWindow,
                snapshot: initialSnap,
                detail: nil
            ))
        }

        spawnWake()
        var stopSaverAttempts = 0
        var lastStopSaverTs: Double? = nil
        var triedFallbackStopSaver = false
        if initialSnap.screenLocked &&
            !initialSnap.isPasswordRequiredFailSafe &&
            initialSnap.screenSaverRunning &&
            !initialSnap.displayAsleep {
            stopSaver()
            stopSaverAttempts = 1
            lastStopSaverTs = initialSnap.timestamp
        }

        let safeTimeoutSec = (timeoutSec.isFinite && timeoutSec >= 0) ? timeoutSec : wakePollTimeoutSec
        let safeFallbackSec = (fallbackStopSaverDelaySec.isFinite && fallbackStopSaverDelaySec >= 0) ? fallbackStopSaverDelaySec : wakeFallbackStopSaverDelaySec
        let safeDebounceSec = (indeterminateDebounceSec.isFinite && indeterminateDebounceSec >= 0) ? indeterminateDebounceSec : wakeTransientIndeterminateMaxSec
        let safeRetryIntervalSec = (stopSaverRetryIntervalSec.isFinite && stopSaverRetryIntervalSec >= 0) ? stopSaverRetryIntervalSec : wakeStopSaverRetryIntervalSec
        let safeMaxStopAttempts = max(0, maxStopSaverAttempts)

        let startTs = initialSnap.timestamp
        let fallbackStopAt = startTs + safeFallbackSec
        let deadline = startTs + safeTimeoutSec
        var indeterminateSince: Double? = nil
        var iterations = 0

        while true {
            let snap = readSnapshot()
            if !snap.screenLocked && !snap.displayAsleep {
                indeterminateSince = nil
                if let mw = getWindow() {
                    return .window(mw)
                }
            } else if !snap.screenLocked {
                indeterminateSince = nil
            } else {
                if let definitiveDetail = snap.definitivePasswordLockDetail {
                    onAbort()
                    return .failed(MainWindowFailureContext(
                        reason: .wakeAbortedPasswordLocked,
                        snapshot: snap,
                        detail: definitiveDetail
                    ))
                }
                if let indetDetail = snap.indeterminateDetail {
                    if let since = indeterminateSince {
                        if snap.timestamp < since {
                            indeterminateSince = snap.timestamp
                        } else if snap.timestamp - since >= safeDebounceSec {
                            onAbort()
                            return .failed(MainWindowFailureContext(
                                reason: .wakeAbortedIndeterminate,
                                snapshot: snap,
                                detail: indetDetail
                            ))
                        }
                    } else {
                        indeterminateSince = snap.timestamp
                    }
                } else {
                    indeterminateSince = nil
                    if stopSaverAttempts < safeMaxStopAttempts {
                        if snap.screenSaverRunning {
                            let readyToStop = !snap.displayAsleep || snap.timestamp >= fallbackStopAt
                            let throttlePassed = lastStopSaverTs.map {
                                snap.timestamp >= $0 && (snap.timestamp - $0) >= safeRetryIntervalSec
                            } ?? true
                            if readyToStop && throttlePassed {
                                stopSaver()
                                stopSaverAttempts += 1
                                lastStopSaverTs = snap.timestamp
                            }
                        } else if !triedFallbackStopSaver && stopSaverAttempts == 0 && snap.timestamp >= fallbackStopAt {
                            stopSaver()
                            stopSaverAttempts += 1
                            triedFallbackStopSaver = true
                            lastStopSaverTs = snap.timestamp
                        }
                    }
                }
            }
            iterations += 1
            if snap.timestamp >= deadline {
                break
            }
            if let maxIter = maxPollIterations, iterations >= maxIter {
                break
            }
            sleepStep(pollIntervalSec)
        }

        let finalSnap = readSnapshot()
        if !finalSnap.screenLocked && !finalSnap.displayAsleep, let mw = getWindow() {
            return .window(mw)
        }
        if let definitiveDetail = finalSnap.definitivePasswordLockDetail {
            onAbort()
            return .failed(MainWindowFailureContext(
                reason: .wakeAbortedPasswordLocked,
                snapshot: finalSnap,
                detail: definitiveDetail
            ))
        }
        if let indetDetail = finalSnap.indeterminateDetail {
            onAbort()
            return .failed(MainWindowFailureContext(
                reason: .wakeAbortedIndeterminate,
                snapshot: finalSnap,
                detail: indetDetail
            ))
        }
        if finalSnap.screenLocked {
            return .failed(MainWindowFailureContext(
                reason: .wakeTimeoutScreenLocked,
                snapshot: finalSnap,
                detail: nil
            ))
        }
        if finalSnap.displayAsleep {
            return .failed(MainWindowFailureContext(
                reason: .wakeTimeoutDisplayAsleep,
                snapshot: finalSnap,
                detail: nil
            ))
        }
        return .failed(MainWindowFailureContext(
            reason: .wakeTimeoutNoWindow,
            snapshot: finalSnap,
            detail: nil
        ))
    }

    @discardableResult
    public static func wakeDisplayIfAsleep() -> Bool {
        let snap = readScreenLockSleepSnapshot()
        guard !snap.isPasswordRequiredFailSafe, (snap.screenLocked || snap.displayAsleep) else { return false }
        spawnCaffeinateWake(seconds: 2)
        return true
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
