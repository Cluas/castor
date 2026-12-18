import Foundation

public struct CTPTaskManifest: Codable, Sendable, Equatable {
    public var `protocol`: String
    public var taskId: String
    public var nonce: String
    public var projectDir: String
    public var mountDir: String
    public var createdAt: Date
    public var timeoutSec: Double
    public var model: String?
    public var isFollowup: Bool

    enum CodingKeys: String, CodingKey {
        case `protocol`
        case taskId = "task_id"
        case nonce
        case projectDir = "project_dir"
        case mountDir = "mount_dir"
        case createdAt = "created_at"
        case timeoutSec = "timeout_sec"
        case model
        case isFollowup = "is_followup"
    }

    public init(
        `protocol`: String = CTPWire.protocolVersion,
        taskId: String,
        nonce: String,
        projectDir: String,
        mountDir: String,
        createdAt: Date = Date(),
        timeoutSec: Double,
        model: String? = nil,
        isFollowup: Bool = false
    ) {
        self.`protocol` = `protocol`
        self.taskId = taskId
        self.nonce = nonce
        self.projectDir = projectDir
        self.mountDir = mountDir
        self.createdAt = createdAt
        self.timeoutSec = timeoutSec
        self.model = model
        self.isFollowup = isFollowup
    }
}

public enum CTPInboxKind: String, Codable, Sendable {
    case followup
    case steer
    case answer
    case cancel
}

public struct CTPInboxEntry: Codable, Sendable, Equatable {
    public var ts: Date
    public var kind: CTPInboxKind
    public var nonce: String
    public var text: String

    public init(ts: Date = Date(), kind: CTPInboxKind, nonce: String, text: String) {
        self.ts = ts
        self.kind = kind
        self.nonce = nonce
        self.text = text
    }
}

public enum CTPEventType: String, Codable, Sendable {
    case progress
    case milestone
    case blocked
    case heartbeat
}

public struct CTPBlocker: Codable, Sendable, Equatable {
    public var kind: String
    public var message: String
    public var suggestedCommand: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case message
        case suggestedCommand = "suggested_command"
    }

    public init(kind: String, message: String, suggestedCommand: String? = nil) {
        self.kind = kind
        self.message = message
        self.suggestedCommand = suggestedCommand
    }
}

public struct CTPEventEntry: Codable, Sendable, Equatable {
    public var ts: Date
    public var type: CTPEventType
    public var step: String?
    public var pct: Int?
    public var message: String
    public var blocked: CTPBlocker?

    public init(
        ts: Date = Date(),
        type: CTPEventType,
        step: String? = nil,
        pct: Int? = nil,
        message: String,
        blocked: CTPBlocker? = nil
    ) {
        self.ts = ts
        self.type = type
        self.step = step
        self.pct = pct
        self.message = message
        self.blocked = blocked
    }
}

public struct CTPCheckResult: Codable, Sendable, Equatable {
    public var cmd: String
    public var exitCode: Int
    public var summary: String

    enum CodingKeys: String, CodingKey {
        case cmd
        case exitCode = "exit_code"
        case summary
    }

    public init(cmd: String, exitCode: Int, summary: String) {
        self.cmd = cmd
        self.exitCode = exitCode
        self.summary = summary
    }
}

public enum CTPDoneStatus: String, Codable, Sendable {
    case ok
    case partial
    case blocked
    case needsInput = "needs_input"
}

public struct CTPDoneReceipt: Codable, Sendable, Equatable {
    public var `protocol`: String
    public var taskId: String
    public var nonce: String
    public var status: CTPDoneStatus
    public var summary: String
    public var changedFiles: [String]?
    public var checks: [CTPCheckResult]?
    public var blocked: CTPBlocker?

    enum CodingKeys: String, CodingKey {
        case `protocol`
        case taskId = "task_id"
        case nonce
        case status
        case summary
        case changedFiles = "changed_files"
        case checks
        case blocked
    }

    public init(
        `protocol`: String = CTPWire.protocolVersion,
        taskId: String,
        nonce: String,
        status: CTPDoneStatus,
        summary: String,
        changedFiles: [String]? = nil,
        checks: [CTPCheckResult]? = nil,
        blocked: CTPBlocker? = nil
    ) {
        self.`protocol` = `protocol`
        self.taskId = taskId
        self.nonce = nonce
        self.status = status
        self.summary = summary
        self.changedFiles = changedFiles
        self.checks = checks
        self.blocked = blocked
    }
}

public enum CTPWire {
    public static let protocolVersion = "ctp/1"

    public static func dispatchPrompt(relTaskJson: String, nonce: String, isFollowup: Bool = false) -> String {
        let key = isFollowup ? "followup" : "task"
        return "CTP/1 \(key)=\(relTaskJson) nonce=\(nonce)"
    }

    public static func steerPrompt(relInboxJsonl: String, nonce: String) -> String {
        return "CTP/1 steer=\(relInboxJsonl) nonce=\(nonce)"
    }

    public static func nudgeReceiptPrompt(relDoneJson: String, taskId: String, nonce: String) -> String {
        return "CTP/1 nudge=\(relDoneJson) task_id=\(taskId) nonce=\(nonce)"
    }
}
