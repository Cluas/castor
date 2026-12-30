import CastorProtocol
import Foundation

public enum TaskWaitTrigger: String, Sendable, CaseIterable, Equatable, Hashable {
    case progress
    case needsAttention = "needs_attention"
    case state
    case terminal
    case all

    public static let defaultSet: Set<TaskWaitTrigger> = [.progress, .needsAttention, .terminal]

    public static func parseCSV(_ raw: String) throws -> Set<TaskWaitTrigger> {
        let parts = raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else {
            throw CastorError(code: .invalidArgs, message: "--on requires at least one event trigger")
        }
        var result = Set<TaskWaitTrigger>()
        for part in parts {
            switch part {
            case "progress":
                result.insert(.progress)
            case "needs_attention", "needs-attention", "attention", "blocked":
                result.insert(.needsAttention)
            case "state", "phase":
                result.insert(.state)
            case "terminal", "done":
                result.insert(.terminal)
            case "all":
                result.insert(.all)
            default:
                throw CastorError(
                    code: .invalidArgs,
                    message: "Unknown --on trigger '\(part)'. Expected: progress, needs_attention, state, terminal, all"
                )
            }
        }
        return result
    }
}

public struct TaskWaitResult: Codable, Sendable, Equatable {
    public var wakeReason: String
    public var taskId: String
    public var eventId: Int64
    public var phase: TaskPhase
    public var isTerminal: Bool
    public var event: TaskEventRecord?
    public var summary: String?
    public var convId: String?
    public var projectDir: String
    public var elapsedSec: Double
    public var recentEvents: [TaskEventRecord]
    public var resultText: String?
    public var receipt: CTPDoneReceipt?
    public var error: CastorError?
    public var nextCommand: String?

    public init(
        wakeReason: String,
        taskId: String,
        eventId: Int64,
        phase: TaskPhase,
        isTerminal: Bool,
        event: TaskEventRecord? = nil,
        summary: String? = nil,
        convId: String? = nil,
        projectDir: String,
        elapsedSec: Double,
        recentEvents: [TaskEventRecord] = [],
        resultText: String? = nil,
        receipt: CTPDoneReceipt? = nil,
        error: CastorError? = nil,
        nextCommand: String? = nil
    ) {
        self.wakeReason = wakeReason
        self.taskId = taskId
        self.eventId = eventId
        self.phase = phase
        self.isTerminal = isTerminal
        self.event = event
        self.summary = summary
        self.convId = convId
        self.projectDir = projectDir
        self.elapsedSec = elapsedSec
        self.recentEvents = recentEvents
        self.resultText = resultText
        self.receipt = receipt
        self.error = error
        self.nextCommand = nextCommand
    }
}

public enum TaskWaiter {
    public static func waitLocal(
        client: any CDPClientProtocol,
        taskId: String,
        afterEventId: Int64 = 0,
        triggers: Set<TaskWaitTrigger> = TaskWaitTrigger.defaultSet,
        timeoutSec: Double = 300.0
    ) async throws -> TaskWaitResult {
        let clampedTimeout = max(0.05, timeoutSec)
        let effectiveTriggers = triggers.isEmpty ? TaskWaitTrigger.defaultSet : triggers

        // Subscribe before fetching task.get so live events arriving between the DB snapshot
        // and stream setup are never dropped.
        let (eventStream, continuation) = AsyncStream<CDPEvent>.makeStream()
        let subTask = Task {
            do {
                try await client.subscribe(taskId: taskId) { ev in
                    continuation.yield(ev)
                }
            } catch {
                // Handled below via task.get / timeout fallback
            }
            continuation.finish()
        }
        defer {
            subTask.cancel()
            continuation.finish()
        }

        // Allow subscription socket registration before snapshotting initial DB events.
        try? await Task.sleep(nanoseconds: 25_000_000)

        let initial: TaskDetailResult = try await client.callTyped(
            method: "task.get",
            params: TaskGetParams(taskId: taskId),
            timeoutSec: 15.0
        )

        if let immediate = checkPersistedMatch(
            detail: initial,
            afterEventId: afterEventId,
            triggers: effectiveTriggers
        ) {
            return immediate
        }

        if initial.task.phase.isTerminal && afterEventId == 0 {
            return makeResult(
                wakeReason: initial.task.phase == .blocked ? "needs_attention" : "terminal",
                detail: initial,
                matchedEvent: initial.events.last,
                fallbackEventId: initial.events.last?.id ?? afterEventId
            )
        }

        let timedOut = LockedFlag()
        let deadlineNs = UInt64(clampedTimeout * 1_000_000_000)
        let waitBox = WaitTaskBox()

        await withTaskGroup(of: Void.self) { group in
            let consumer = Task {
                for await ev in eventStream {
                    if Task.isCancelled { break }
                    if let evId = ev.payload["event_id"]?.intValue, evId <= afterEventId {
                        continue
                    }
                    if matchesLiveCDPEvent(ev, triggers: effectiveTriggers) {
                        waitBox.cancelAll()
                        break
                    }
                }
            }
            waitBox.setConsumer(consumer)

            let timer = Task {
                try? await Task.sleep(nanoseconds: deadlineNs)
                if !Task.isCancelled {
                    timedOut.setTrue()
                    waitBox.cancelAll()
                }
            }
            waitBox.setTimer(timer)

            group.addTask { await consumer.value }
            group.addTask { await timer.value }
            _ = await group.next()
            waitBox.cancelAll()
            group.cancelAll()
        }

        try Task.checkCancellation()

        let latest: TaskDetailResult = try await client.callTyped(
            method: "task.get",
            params: TaskGetParams(taskId: taskId),
            timeoutSec: 15.0
        )

        if let matched = checkPersistedMatch(
            detail: latest,
            afterEventId: afterEventId,
            triggers: effectiveTriggers
        ) {
            return matched
        }

        let maxSeenId = max(afterEventId, latest.events.compactMap(\.id).max() ?? 0)
        if !timedOut.isSet && latest.task.phase.isTerminal {
            let reason = (latest.task.phase == .blocked && effectiveTriggers.contains(.needsAttention))
                ? "needs_attention"
                : "terminal"
            return makeResult(
                wakeReason: reason,
                detail: latest,
                matchedEvent: latest.events.last,
                fallbackEventId: maxSeenId
            )
        }

        return makeResult(
            wakeReason: "timeout",
            detail: latest,
            matchedEvent: latest.events.last,
            fallbackEventId: maxSeenId
        )
    }

    public static func waitRemote(
        baseURL: URL,
        token: String,
        taskId: String,
        afterEventId: Int64 = 0,
        triggers: Set<TaskWaitTrigger> = TaskWaitTrigger.defaultSet,
        timeoutSec: Double = 300.0
    ) async throws -> TaskWaitResult {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw CastorError(code: .invalidArgs, message: "Invalid remote URL: \(baseURL.absoluteString)")
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        if basePath.hasSuffix("/mcp") {
            components.path = String(basePath.dropLast(4)) + "/events"
        } else if basePath.hasSuffix("/events") {
            components.path = basePath
        } else {
            components.path = basePath + "/events"
        }

        let onCSV = triggers.map(\.rawValue).sorted().joined(separator: ",")
        components.queryItems = [
            URLQueryItem(name: "task_id", value: taskId),
            URLQueryItem(name: "after_event", value: String(afterEventId)),
            URLQueryItem(name: "on", value: onCSV),
            URLQueryItem(name: "once", value: "1"),
            URLQueryItem(name: "timeout", value: String(max(0.1, timeoutSec))),
        ]
        guard let targetURL = components.url else {
            throw CastorError(code: .invalidArgs, message: "Failed to build remote /events URL")
        }

        var req = URLRequest(url: targetURL)
        req.httpMethod = "GET"
        req.timeoutInterval = max(10.0, timeoutSec + 10.0)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw CastorError(code: .internalError, message: "Invalid response from remote Castor host")
        }
        guard (200...299).contains(http.statusCode) else {
            let decodedError: String? = (try? CDPCodec.decoder.decode(JSONValue.self, from: data))?["error"]?.stringValue
            let fallbackError: String? = String(data: data, encoding: .utf8)
            let errText = decodedError ?? fallbackError ?? "HTTP \(http.statusCode)"
            let code: CastorErrorCode = http.statusCode == 404 ? .notFound : (http.statusCode == 400 ? .invalidArgs : .internalError)
            throw CastorError(code: code, message: "Remote wait failed (\(http.statusCode)): \(errText)")
        }

        return try CDPCodec.decoder.decode(TaskWaitResult.self, from: data)
    }

    // MARK: - Event Matching

    public static func matchReason(for record: TaskEventRecord, triggers: Set<TaskWaitTrigger>) -> String? {
        let type = record.eventType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch type {
        case "ctp.heartbeat":
            return triggers.contains(.all) ? "progress" : nil

        case "ctp.blocked", "phase.needs_attention", "phase.blocked", "confirmation.requested":
            if triggers.contains(.needsAttention) || triggers.contains(.all) {
                return "needs_attention"
            }
            if type == "phase.blocked" && triggers.contains(.terminal) {
                return "terminal"
            }
            return nil

        case "phase.done", "phase.partial", "phase.failed", "phase.timeout", "phase.lost", "phase.cancelled":
            return (triggers.contains(.terminal) || triggers.contains(.all)) ? "terminal" : nil

        case "ctp.progress", "ctp.milestone", "attention.handled", "task.resumed_after_restart",
             "confirmation.auto_allowed", "confirmation.answered":
            return (triggers.contains(.progress) || triggers.contains(.all)) ? "progress" : nil

        case "phase.queued", "phase.leasing", "phase.dispatching", "phase.running", "phase.verifying",
             "task.nudge", "ctp.receipt_rejected", "task.steer", "task.steer_warning", "confirmation.stale":
            return (triggers.contains(.state) || triggers.contains(.all)) ? "state" : nil

        default:
            return triggers.contains(.all) ? "state" : nil
        }
    }

    public static func matchesLiveCDPEvent(_ ev: CDPEvent, triggers: Set<TaskWaitTrigger>) -> Bool {
        switch ev.event {
        case "task.progress":
            let type = ev.payload["type"]?.stringValue?.lowercased() ?? ""
            if type == "blocked" || ev.payload["needs_attention"]?.boolValue == true {
                return triggers.contains(.needsAttention) || triggers.contains(.all)
            }
            if type == "heartbeat" {
                return triggers.contains(.all)
            }
            if type == "nudge" {
                return triggers.contains(.state) || triggers.contains(.all)
            }
            return triggers.contains(.progress) || triggers.contains(.all)

        case "task.state":
            let phaseStr = ev.payload["phase"]?.stringValue ?? ""
            let phase = TaskPhase(rawValue: phaseStr)
            if phase == .needsAttention {
                return triggers.contains(.needsAttention) || triggers.contains(.state) || triggers.contains(.all)
            }
            if phase == .blocked {
                return triggers.contains(.needsAttention) || triggers.contains(.terminal) || triggers.contains(.all)
            }
            if phase?.isTerminal == true {
                return triggers.contains(.terminal) || triggers.contains(.all)
            }
            return triggers.contains(.state) || triggers.contains(.all)

        default:
            return triggers.contains(.all)
        }
    }

    private static func checkPersistedMatch(
        detail: TaskDetailResult,
        afterEventId: Int64,
        triggers: Set<TaskWaitTrigger>
    ) -> TaskWaitResult? {
        let unread = detail.events.filter { ($0.id ?? 0) > afterEventId }
        guard !unread.isEmpty else { return nil }

        // Prefer newest unread event matching triggers (terminal & needs_attention naturally sort last cleanly)
        for record in unread.reversed() {
            if let reason = matchReason(for: record, triggers: triggers) {
                return makeResult(
                    wakeReason: reason,
                    detail: detail,
                    matchedEvent: record,
                    fallbackEventId: max(afterEventId, record.id ?? 0)
                )
            }
        }
        return nil
    }

    private static func makeResult(
        wakeReason: String,
        detail: TaskDetailResult,
        matchedEvent: TaskEventRecord?,
        fallbackEventId: Int64
    ) -> TaskWaitResult {
        let task = detail.task
        let end = task.finishedAt ?? Date()
        let elapsed = max(0, end.timeIntervalSince(task.createdAt))
        let maxEventId = max(fallbackEventId, detail.events.compactMap(\.id).max() ?? 0)
        let resolvedEventId = matchedEvent?.id ?? maxEventId
        let nonHeartbeat = detail.events.filter { $0.eventType.lowercased() != "ctp.heartbeat" }
        let recent = Array(nonHeartbeat.suffix(8))
        let nextCmd = task.phase.isTerminal
            ? nil
            : "castor wait \(task.taskId) --after-event \(resolvedEventId) --json"

        return TaskWaitResult(
            wakeReason: wakeReason,
            taskId: task.taskId,
            eventId: resolvedEventId,
            phase: task.phase,
            isTerminal: task.phase.isTerminal,
            event: matchedEvent,
            summary: task.summary,
            convId: task.convId,
            projectDir: task.projectDir,
            elapsedSec: (elapsed * 10).rounded() / 10,
            recentEvents: recent,
            resultText: task.phase.isTerminal ? detail.resultText : nil,
            receipt: task.phase.isTerminal ? detail.receipt : nil,
            error: task.error,
            nextCommand: nextCmd
        )
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func setTrue() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

private final class WaitTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var consumer: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    func setConsumer(_ t: Task<Void, Never>) {
        lock.lock()
        consumer = t
        lock.unlock()
    }

    func setTimer(_ t: Task<Void, Never>) {
        lock.lock()
        timer = t
        lock.unlock()
    }

    func cancelAll() {
        lock.lock()
        let c = consumer
        let t = timer
        consumer = nil
        timer = nil
        lock.unlock()
        c?.cancel()
        t?.cancel()
    }
}
