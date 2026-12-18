import Foundation

public enum TaskPhase: String, Codable, Sendable, CaseIterable {
    case queued
    case leasing
    case dispatching
    case running
    case needsAttention = "needs_attention"
    case verifying
    case done
    case partial
    case blocked
    case failed
    case cancelled
    case timeout
    case lost

    public var isTerminal: Bool {
        switch self {
        case .done, .partial, .blocked, .failed, .cancelled, .timeout, .lost:
            return true
        case .queued, .leasing, .dispatching, .running, .needsAttention, .verifying:
            return false
        }
    }

    public func canTransition(to next: TaskPhase) -> Bool {
        if self == next { return true }
        if isTerminal { return false }
        switch self {
        case .queued:
            return [.leasing, .failed, .cancelled, .timeout].contains(next)
        case .leasing:
            return [.dispatching, .queued, .failed, .cancelled, .timeout].contains(next)
        case .dispatching:
            return [.running, .needsAttention, .verifying, .done, .failed, .cancelled, .timeout].contains(next)
        case .running:
            return [.needsAttention, .verifying, .done, .partial, .blocked, .failed, .cancelled, .timeout, .lost].contains(next)
        case .needsAttention:
            return [.running, .verifying, .done, .partial, .blocked, .failed, .cancelled, .timeout, .lost].contains(next)
        case .verifying:
            return [.running, .done, .partial, .blocked, .failed, .cancelled, .timeout].contains(next)
        case .done, .partial, .blocked, .failed, .cancelled, .timeout, .lost:
            return false
        }
    }
}

public enum SlotStatus: String, Codable, Sendable, CaseIterable {
    case idle
    case busy
    case needsAttention = "needs_attention"
    case mountMismatch = "mount_mismatch"
    case retired
}

public struct TaskRecord: Codable, Sendable, Equatable {
    public var taskId: String
    public var nonce: String
    public var accountAlias: String
    public var projectDir: String
    public var mountDir: String
    public var convId: String?
    public var convTitle: String?
    public var model: String?
    public var phase: TaskPhase
    public var briefText: String
    public var resultPath: String
    public var mailboxDir: String
    public var summary: String?
    public var error: CastorError?
    public var protocolFallback: Bool
    public var timeoutSec: Double
    public var continueCount: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var finishedAt: Date?

    public init(
        taskId: String,
        nonce: String,
        accountAlias: String,
        projectDir: String,
        mountDir: String,
        convId: String? = nil,
        convTitle: String? = nil,
        model: String? = nil,
        phase: TaskPhase = .queued,
        briefText: String,
        resultPath: String,
        mailboxDir: String,
        summary: String? = nil,
        error: CastorError? = nil,
        protocolFallback: Bool = false,
        timeoutSec: Double = 900,
        continueCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.taskId = taskId
        self.nonce = nonce
        self.accountAlias = accountAlias
        self.projectDir = projectDir
        self.mountDir = mountDir
        self.convId = convId
        self.convTitle = convTitle
        self.model = model
        self.phase = phase
        self.briefText = briefText
        self.resultPath = resultPath
        self.mailboxDir = mailboxDir
        self.summary = summary
        self.error = error
        self.protocolFallback = protocolFallback
        self.timeoutSec = timeoutSec
        self.continueCount = continueCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.finishedAt = finishedAt
    }
}

public struct SlotRecord: Codable, Sendable, Equatable {
    public var accountAlias: String
    public var convId: String
    public var mountDir: String
    public var status: SlotStatus
    public var busyTaskId: String?
    public var turns: Int
    public var reservedUntil: Date?
    public var lastOutcome: String?
    public var deleteAttempts: Int
    public var lastUsedAt: Date
    public var createdAt: Date

    public init(
        accountAlias: String,
        convId: String,
        mountDir: String,
        status: SlotStatus = .idle,
        busyTaskId: String? = nil,
        turns: Int = 0,
        reservedUntil: Date? = nil,
        lastOutcome: String? = nil,
        deleteAttempts: Int = 0,
        lastUsedAt: Date = Date(),
        createdAt: Date = Date()
    ) {
        self.accountAlias = accountAlias
        self.convId = convId
        self.mountDir = mountDir
        self.status = status
        self.busyTaskId = busyTaskId
        self.turns = turns
        self.reservedUntil = reservedUntil
        self.lastOutcome = lastOutcome
        self.deleteAttempts = deleteAttempts
        self.lastUsedAt = lastUsedAt
        self.createdAt = createdAt
    }
}

public struct TaskEventRecord: Codable, Sendable, Equatable {
    public var id: Int64?
    public var taskId: String
    public var ts: Date
    public var eventType: String
    public var message: String
    public var payload: JSONValue?

    public init(
        id: Int64? = nil,
        taskId: String,
        ts: Date = Date(),
        eventType: String,
        message: String,
        payload: JSONValue? = nil
    ) {
        self.id = id
        self.taskId = taskId
        self.ts = ts
        self.eventType = eventType
        self.message = message
        self.payload = payload
    }
}

public struct MetricSample: Codable, Sendable, Equatable {
    public var id: Int64?
    public var ts: Date
    public var op: String
    public var durationMs: Double
    public var ok: Bool
    public var timedOut: Bool

    public init(
        id: Int64? = nil,
        ts: Date = Date(),
        op: String,
        durationMs: Double,
        ok: Bool,
        timedOut: Bool = false
    ) {
        self.id = id
        self.ts = ts
        self.op = op
        self.durationMs = durationMs
        self.ok = ok
        self.timedOut = timedOut
    }
}
