import CastorAX
import CastorProtocol
import Darwin
import Foundation
import Testing

private actor ExecutionLog {
    private var entries: [String] = []

    func record(_ label: String) {
        entries.append(label)
    }

    func snapshot() -> [String] {
        entries
    }
}

private actor AsyncGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if opened { return }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for cont in pending {
            cont.resume()
        }
    }
}

@Suite("AXPriorityScheduler, SystemWatchdog & Driver Validation")
struct PrioritySchedulerAndWatchdogTests {
    @Test("HIGH priority operations preempt queued LOW priority operations while preserving FIFO per tier")
    func priorityQueueOrdering() async throws {
        let scheduler = AXPriorityScheduler()
        let log = ExecutionLog()
        let blockerStarted = AsyncGate()
        let releaseBlocker = AsyncGate()

        let blockerTask = Task {
            try await scheduler.schedule(priority: .low) {
                await log.record("blocker")
                await blockerStarted.open()
                await releaseBlocker.wait()
            }
        }

        await blockerStarted.wait()

        // Enqueue mixed LOW and HIGH waiters while blocker holds the scheduler.
        let l1 = Task {
            try await scheduler.schedule(priority: .low) { await log.record("L1") }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        let l2 = Task {
            try await scheduler.schedule(priority: .low) { await log.record("L2") }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        let h1 = Task {
            try await scheduler.schedule(priority: .high) { await log.record("H1") }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        let h2 = Task {
            try await scheduler.schedule(priority: .high) { await log.record("H2") }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        let l3 = Task {
            try await scheduler.schedule(priority: .low) { await log.record("L3") }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        #expect(await scheduler.pendingCount == 5)
        await releaseBlocker.open()

        try await blockerTask.value
        try await h1.value
        try await h2.value
        try await l1.value
        try await l2.value
        try await l3.value

        let order = await log.snapshot()
        #expect(order == ["blocker", "H1", "H2", "L1", "L2", "L3"])
    }

    @Test("Cancelling a queued waiter throws CastorError.cancelled without stalling remaining queue")
    func priorityQueueCancellation() async throws {
        let scheduler = AXPriorityScheduler()
        let log = ExecutionLog()
        let blockerStarted = AsyncGate()
        let releaseBlocker = AsyncGate()

        let blocker = Task {
            try await scheduler.schedule(priority: .low) {
                await log.record("blocker")
                await blockerStarted.open()
                await releaseBlocker.wait()
            }
        }
        await blockerStarted.wait()

        let cancelledTask = Task {
            try await scheduler.schedule(priority: .low) {
                await log.record("should-not-run")
            }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        let survivorTask = Task {
            try await scheduler.schedule(priority: .low) {
                await log.record("survivor")
            }
        }
        try await Task.sleep(nanoseconds: 10_000_000)

        cancelledTask.cancel()
        do {
            try await cancelledTask.value
            Issue.record("Expected cancelledTask to throw CastorError.cancelled")
        } catch let err as CastorError {
            #expect(err.code == .cancelled)
        }

        await releaseBlocker.open()
        try await blocker.value
        try await survivorTask.value

        let order = await log.snapshot()
        #expect(order == ["blocker", "survivor"])
    }

    @Test("SystemWatchdog reads current process RSS and uptime via Darwin proc_pidinfo without shelling out")
    func processMetricsViaDarwin() throws {
        let myPid = getpid()
        let metrics = try #require(SystemWatchdog.processMetrics(pid: myPid))
        #expect(metrics.pid == myPid)
        #expect(metrics.rssBytes > 0)
        #expect(metrics.uptimeSec >= 0)

        #expect(SystemWatchdog.processMetrics(pid: -1) == nil)
        #expect(SystemWatchdog.processMetrics(pid: 999_999) == nil)

        // Executable matching accepts main Gemini binary and rejects helper binaries.
        #expect(SystemWatchdog.matchesGeminiExecutablePath("/Applications/Gemini.app/Contents/MacOS/Gemini"))
        #expect(!SystemWatchdog.matchesGeminiExecutablePath("/Applications/Gemini.app/Contents/Helpers/GeminiAppLauncher.app/Contents/MacOS/GeminiAppLauncher"))
        #expect(!SystemWatchdog.matchesGeminiExecutablePath("/Applications/Gemini.app/Contents/Helpers/crashpad_handler"))
        #expect(!SystemWatchdog.matchesGeminiExecutablePath("/Applications/Gemini.app/Contents/PlugIns/FinderSyncExtension.appex/Contents/MacOS/FinderSyncExtension"))

        // Observer token lifecycle is safe and idempotent.
        let token = SystemWatchdog.observeGeminiTermination { _ in }
        token.cancel()
        token.cancel()
    }

    @Test("GeminiAXDriver validates empty arguments with CastorError.invalidArgs")
    func driverArgumentValidation() async {
        let driver = GeminiAXDriver(environment: [:])

        await #expect(throws: CastorError(code: .invalidArgs, message: "targetDir must not be empty")) {
            _ = try await driver.resolveMount(targetDir: "   ")
        }

        do {
            _ = try await driver.dispatch(
                dir: "",
                mountDir: "",
                prompt: "hi",
                model: nil,
                preferredConvIds: [],
                excludedConvIds: [],
                allowFolderMenu: false
            )
            Issue.record("Expected invalidArgs for empty dir")
        } catch let err as CastorError {
            #expect(err.code == .invalidArgs)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        do {
            _ = try await driver.stopConv(convId: "", waitSec: 1.0)
            Issue.record("Expected invalidArgs for empty convId")
        } catch let err as CastorError {
            #expect(err.code == .invalidArgs)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        do {
            _ = try await driver.renameConv(convId: "c1", title: "  ")
            Issue.record("Expected invalidArgs for empty title")
        } catch let err as CastorError {
            #expect(err.code == .invalidArgs)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        do {
            _ = try await driver.answerConfirmation(convId: "c1", expectTitle: "   ", buttonLabel: "Allow")
            Issue.record("Expected invalidArgs for empty expectTitle")
        } catch let err as CastorError {
            #expect(err.code == .invalidArgs)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        do {
            _ = try await driver.answerConfirmation(convId: "c1", expectTitle: "Allow access?", buttonLabel: "  ")
            Issue.record("Expected invalidArgs for empty buttonLabel")
        } catch let err as CastorError {
            #expect(err.code == .invalidArgs)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("SystemWatchdog.runSafeWakeLoop handles password lock, grace wake, mid-wake abort, debounce, and display sleep")
    func safeWakeLoopStateMachine() {
        let now = 1_700_000_000.0
        let graceFuture = now + 120.0

        // 1. Password lock fast-fail (never calls spawnWake or stopSaver)
        var spawnCount = 0
        var stopCount = 0
        let lockedSnap = ScreenLockSleepSnapshot(
            screenLocked: true,
            displayAsleep: true,
            lockUIShowing: true,
            keybagLockState: 1,
            screenLockedTime: 0,
            screenSaverRunning: true,
            timestamp: now
        )
        let r1: WakeLoopOutcome<String> = SystemWatchdog.runSafeWakeLoop(
            readSnapshot: { lockedSnap },
            getWindow: { "win" },
            spawnWake: { spawnCount += 1 },
            stopSaver: { stopCount += 1 },
            sleepStep: { _ in }
        )
        if case .failed(let ctx) = r1 {
            #expect(ctx.reason == .passwordLocked)
        } else {
            Issue.record("Expected .failed(.passwordLocked)")
        }
        #expect(spawnCount == 0)
        #expect(stopCount == 0)

        // 2. Grace-period wake success (screenSaverRunning + displayAsleep -> spawnWake + stopSaver -> returns window)
        var gracePoll = 0
        var spawn2 = 0
        var stop2 = 0
        var gotWindowOnAsleep = false
        let r2: WakeLoopOutcome<String> = SystemWatchdog.runSafeWakeLoop(
            pollIntervalSec: 0.25,
            readSnapshot: {
                defer { gracePoll += 1 }
                if gracePoll == 0 {
                    return ScreenLockSleepSnapshot(
                        screenLocked: true,
                        displayAsleep: true,
                        lockUIShowing: false,
                        keybagLockState: 3,
                        screenLockedTime: graceFuture,
                        screenSaverRunning: true,
                        timestamp: now
                    )
                }
                if gracePoll == 1 {
                    return ScreenLockSleepSnapshot(
                        screenLocked: true,
                        displayAsleep: false,
                        lockUIShowing: false,
                        keybagLockState: 3,
                        screenLockedTime: graceFuture,
                        screenSaverRunning: true,
                        timestamp: now + 0.25
                    )
                }
                return ScreenLockSleepSnapshot(
                    screenLocked: false,
                    displayAsleep: false,
                    lockUIShowing: false,
                    keybagLockState: 0,
                    screenLockedTime: nil,
                    screenSaverRunning: false,
                    timestamp: now + 0.5
                )
            },
            getWindow: {
                if gracePoll <= 1 {
                    gotWindowOnAsleep = true
                }
                return gracePoll <= 2 ? nil : "gemini-win"
            },
            spawnWake: { spawn2 += 1 },
            stopSaver: { stop2 += 1 },
            sleepStep: { _ in }
        )
        if case .window(let w) = r2 {
            #expect(w == "gemini-win")
        } else {
            Issue.record("Expected .window")
        }
        #expect(spawn2 == 1)
        #expect(stop2 >= 1)
        #expect(!gotWindowOnAsleep)

        // 3. Mid-wake password lock abort triggers onAbort and returns wakeAbortedPasswordLocked
        var poll3 = 0
        var aborted3 = false
        let r3: WakeLoopOutcome<String> = SystemWatchdog.runSafeWakeLoop(
            readSnapshot: {
                defer { poll3 += 1 }
                if poll3 == 0 {
                    return ScreenLockSleepSnapshot(
                        screenLocked: true,
                        displayAsleep: true,
                        lockUIShowing: false,
                        keybagLockState: 3,
                        screenLockedTime: graceFuture,
                        screenSaverRunning: false,
                        timestamp: now
                    )
                }
                return ScreenLockSleepSnapshot(
                    screenLocked: true,
                    displayAsleep: true,
                    lockUIShowing: true,
                    keybagLockState: 1,
                    screenLockedTime: graceFuture,
                    screenSaverRunning: true,
                    timestamp: now + 0.2
                )
            },
            getWindow: { nil },
            spawnWake: {},
            stopSaver: {},
            sleepStep: { _ in },
            onAbort: { aborted3 = true }
        )
        if case .failed(let ctx) = r3 {
            #expect(ctx.reason == .wakeAbortedPasswordLocked)
        } else {
            Issue.record("Expected .failed(.wakeAbortedPasswordLocked)")
        }
        #expect(aborted3)

        // 4. Indeterminate 1.2s debounce: never calls stopSaver while indeterminate; recovers if signal clarifies
        var poll4 = 0
        var stop4 = 0
        let r4: WakeLoopOutcome<String> = SystemWatchdog.runSafeWakeLoop(
            timeoutSec: 5.0,
            indeterminateDebounceSec: 1.2,
            pollIntervalSec: 0.4,
            readSnapshot: {
                defer { poll4 += 1 }
                if poll4 == 0 {
                    return ScreenLockSleepSnapshot(
                        screenLocked: false,
                        displayAsleep: true,
                        lockUIShowing: false,
                        keybagLockState: 0,
                        screenLockedTime: nil,
                        screenSaverRunning: false,
                        timestamp: now
                    )
                }
                if poll4 <= 2 {
                    return ScreenLockSleepSnapshot(
                        screenLocked: true,
                        displayAsleep: false,
                        lockUIShowing: nil,
                        keybagLockState: 3,
                        screenLockedTime: graceFuture,
                        screenSaverRunning: true,
                        timestamp: now + 0.4
                    )
                }
                return ScreenLockSleepSnapshot(
                    screenLocked: false,
                    displayAsleep: false,
                    lockUIShowing: false,
                    keybagLockState: 0,
                    screenLockedTime: nil,
                    screenSaverRunning: false,
                    timestamp: now + 0.8
                )
            },
            getWindow: { "recovered-win" },
            spawnWake: {},
            stopSaver: { stop4 += 1 },
            sleepStep: { _ in }
        )
        if case .window(let w) = r4 {
            #expect(w == "recovered-win")
        } else {
            Issue.record("Expected indeterminate recovery to yield window")
        }
        #expect(stop4 == 0)

        // 4b. Indeterminate past debounce aborts cleanly with wakeAbortedIndeterminate
        var poll4b = 0
        var aborted4b = false
        let r4b: WakeLoopOutcome<String> = SystemWatchdog.runSafeWakeLoop(
            timeoutSec: 5.0,
            indeterminateDebounceSec: 0.5,
            pollIntervalSec: 0.3,
            readSnapshot: {
                defer { poll4b += 1 }
                if poll4b == 0 {
                    return ScreenLockSleepSnapshot(
                        screenLocked: false,
                        displayAsleep: true,
                        lockUIShowing: false,
                        keybagLockState: 0,
                        screenLockedTime: nil,
                        screenSaverRunning: false,
                        timestamp: now
                    )
                }
                return ScreenLockSleepSnapshot(
                    screenLocked: true,
                    displayAsleep: false,
                    lockUIShowing: nil,
                    keybagLockState: 3,
                    screenLockedTime: graceFuture,
                    screenSaverRunning: true,
                    timestamp: now + Double(poll4b) * 0.3
                )
            },
            getWindow: { nil },
            spawnWake: {},
            stopSaver: {},
            sleepStep: { _ in },
            onAbort: { aborted4b = true }
        )
        if case .failed(let ctx) = r4b {
            #expect(ctx.reason == .wakeAbortedIndeterminate)
        } else {
            Issue.record("Expected .failed(.wakeAbortedIndeterminate)")
        }
        #expect(aborted4b)

        // 5. Display asleep gate skips getWindow until displayAsleep == false
        var poll5 = 0
        var getWindowChecksWhenAsleep = 0
        let r5: WakeLoopOutcome<String> = SystemWatchdog.runSafeWakeLoop(
            readSnapshot: {
                defer { poll5 += 1 }
                return ScreenLockSleepSnapshot(
                    screenLocked: false,
                    displayAsleep: poll5 < 2,
                    lockUIShowing: false,
                    keybagLockState: 0,
                    screenLockedTime: nil,
                    screenSaverRunning: false,
                    timestamp: now
                )
            },
            getWindow: {
                if poll5 < 2 {
                    getWindowChecksWhenAsleep += 1
                }
                return "awake-win"
            },
            spawnWake: {},
            stopSaver: {},
            sleepStep: { _ in }
        )
        if case .window(let w) = r5 {
            #expect(w == "awake-win")
        } else {
            Issue.record("Expected .window")
        }
        #expect(getWindowChecksWhenAsleep == 0)
    }

    @Test("SystemWatchdog display sleep assertion ref-counting balances cleanly and clamps at 0")
    func displaySleepAssertionRefCounting() {
        #expect(SystemWatchdog.activeDisplaySleepAssertionCount == 0)
        SystemWatchdog.acquireDisplaySleepAssertion()
        SystemWatchdog.acquireDisplaySleepAssertion()
        #expect(SystemWatchdog.activeDisplaySleepAssertionCount == 2)
        SystemWatchdog.releaseDisplaySleepAssertion()
        #expect(SystemWatchdog.activeDisplaySleepAssertionCount == 1)
        SystemWatchdog.releaseDisplaySleepAssertion()
        #expect(SystemWatchdog.activeDisplaySleepAssertionCount == 0)
        SystemWatchdog.releaseDisplaySleepAssertion()
        #expect(SystemWatchdog.activeDisplaySleepAssertionCount == 0)
    }
}
