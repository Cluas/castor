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
    }
}
