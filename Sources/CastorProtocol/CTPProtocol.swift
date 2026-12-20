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
    public var briefFile: String?
    public var resultFile: String?
    public var doneFile: String?
    public var instructions: String?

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
        case briefFile = "brief_file"
        case resultFile = "result_file"
        case doneFile = "done_file"
        case instructions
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
        isFollowup: Bool = false,
        briefFile: String? = nil,
        resultFile: String? = nil,
        doneFile: String? = nil,
        instructions: String? = nil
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
        self.briefFile = briefFile
        self.resultFile = resultFile
        self.doneFile = doneFile
        self.instructions = instructions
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

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "progress"
        switch raw {
        case "progress", "step", "update", "info", "working", "running", "status":
            self = .progress
        case "milestone", "checkpoint", "phase", "stage":
            self = .milestone
        case "blocked", "block", "needs_input", "needs_attention", "question", "confirm", "confirmation":
            self = .blocked
        case "heartbeat", "ping", "alive":
            self = .heartbeat
        default:
            self = .progress
        }
    }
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

    enum CodingKeys: String, CodingKey {
        case ts
        case type
        case step
        case pct
        case message
        case blocked
    }

    private enum ExtraKeys: String, CodingKey {
        case stage
        case progress
        case summary
        case text
        case detail
    }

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

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let extra = try decoder.container(keyedBy: ExtraKeys.self)

        if let rawDateStr = try? container.decodeIfPresent(String.self, forKey: .ts) {
            let trimmedDate = rawDateStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = Self.parseFlexibleISO8601(trimmedDate) {
                self.ts = parsed
            } else if let epoch = Double(trimmedDate), epoch.isFinite {
                self.ts = Date(timeIntervalSince1970: epoch)
            } else {
                self.ts = Date()
            }
        } else if let epoch = try? container.decodeIfPresent(Double.self, forKey: .ts), epoch.isFinite {
            self.ts = Date(timeIntervalSince1970: epoch)
        } else {
            self.ts = Date()
        }

        let decodedType: CTPEventType? = try? container.decodeIfPresent(CTPEventType.self, forKey: .type)
        self.type = decodedType ?? .progress

        var rawStep: String? = try? container.decodeIfPresent(String.self, forKey: .step)
        if rawStep == nil {
            rawStep = try? extra.decodeIfPresent(String.self, forKey: .stage)
        }
        let trimmedStep = rawStep?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        self.step = trimmedStep?.isEmpty == true ? nil : trimmedStep

        if let intPct = try? container.decodeIfPresent(Int.self, forKey: .pct) {
            self.pct = max(0, min(100, intPct))
        } else if let dblPct = try? container.decodeIfPresent(Double.self, forKey: .pct), dblPct.isFinite {
            self.pct = max(0, min(100, Int(dblPct.rounded())))
        } else if let intProg = try? extra.decodeIfPresent(Int.self, forKey: .progress) {
            self.pct = max(0, min(100, intProg))
        } else if let dblProg = try? extra.decodeIfPresent(Double.self, forKey: .progress), dblProg.isFinite {
            self.pct = max(0, min(100, Int(dblProg.rounded())))
        } else {
            self.pct = nil
        }

        var rawMsg: String? = try? container.decodeIfPresent(String.self, forKey: .message)
        if rawMsg == nil {
            rawMsg = try? extra.decodeIfPresent(String.self, forKey: .summary)
        }
        if rawMsg == nil {
            rawMsg = try? extra.decodeIfPresent(String.self, forKey: .text)
        }
        if rawMsg == nil {
            rawMsg = try? extra.decodeIfPresent(String.self, forKey: .detail)
        }
        let cleanedMsg = rawMsg?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        if let cleanedMsg, !cleanedMsg.isEmpty {
            self.message = cleanedMsg
        } else if let stepVal = self.step {
            self.message = stepVal
        } else {
            self.message = "Progress update"
        }

        if let blockerObj = try? container.decodeIfPresent(CTPBlocker.self, forKey: .blocked) {
            self.blocked = blockerObj
        } else if let blockerStr = try? container.decodeIfPresent(String.self, forKey: .blocked) {
            let trimmedBlocker = blockerStr.trimmingCharacters(in: .whitespacesAndNewlines)
            self.blocked = trimmedBlocker.isEmpty ? nil : CTPBlocker(kind: "needs_input", message: trimmedBlocker)
        } else {
            self.blocked = nil
        }
    }

    private static func parseFlexibleISO8601(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) {
            return d
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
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

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "ok", "done", "completed", "complete", "success", "succeeded", "finished", "pass", "passed":
            self = .ok
        case "partial", "incomplete", "warn", "warning":
            self = .partial
        case "blocked", "block":
            self = .blocked
        case "needs_input", "needsinput", "needs-input", "needs_attention", "waiting_input", "input_required":
            self = .needsInput
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported CTP/1 done status '\(raw)'"
            )
        }
    }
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

    private enum FallbackKeys: String, CodingKey {
        case taskId
        case message
        case result
        case verdict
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

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallbackContainer = try decoder.container(keyedBy: FallbackKeys.self)

        if let rawProto = try container.decodeIfPresent(String.self, forKey: .protocol) {
            let trimmedProto = rawProto.trimmingCharacters(in: .whitespacesAndNewlines)
            self.`protocol` = trimmedProto.isEmpty ? CTPWire.protocolVersion : trimmedProto
        } else {
            self.`protocol` = CTPWire.protocolVersion
        }

        if let primaryTaskId = try container.decodeIfPresent(String.self, forKey: .taskId) {
            self.taskId = primaryTaskId
        } else {
            self.taskId = try fallbackContainer.decode(String.self, forKey: .taskId)
        }

        self.nonce = try container.decode(String.self, forKey: .nonce)
        self.status = try container.decode(CTPDoneStatus.self, forKey: .status)

        var rawSummary: String? = try? container.decodeIfPresent(String.self, forKey: .summary)
        if rawSummary == nil {
            rawSummary = try? fallbackContainer.decodeIfPresent(String.self, forKey: .message)
        }
        if rawSummary == nil {
            rawSummary = try? fallbackContainer.decodeIfPresent(String.self, forKey: .result)
        }
        if rawSummary == nil {
            rawSummary = try? fallbackContainer.decodeIfPresent(String.self, forKey: .verdict)
        }
        self.summary = rawSummary?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""

        self.changedFiles = try? container.decodeIfPresent([String].self, forKey: .changedFiles)
        self.checks = try? container.decodeIfPresent([CTPCheckResult].self, forKey: .checks)
        self.blocked = try? container.decodeIfPresent(CTPBlocker.self, forKey: .blocked)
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

    public static func nudgeReceiptPrompt(
        relDoneJson: String,
        relResultMd: String,
        taskId: String,
        nonce: String,
        rejectionReason: String? = nil
    ) -> String {
        let header = nudgeReceiptPrompt(relDoneJson: relDoneJson, taskId: taskId, nonce: nonce)
        let cleanedReason = rejectionReason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let reasonClause: String
        if let cleanedReason, !cleanedReason.isEmpty {
            reasonClause = "Previous done.json was rejected (\(cleanedReason)). "
        } else {
            reasonClause = ""
        }
        return "\(header)\n\(reasonClause)Write your clean Markdown report to \(relResultMd), then overwrite \(relDoneJson) with exact JSON: {\"protocol\":\"ctp/1\",\"task_id\":\"\(taskId)\",\"nonce\":\"\(nonce)\",\"status\":\"ok\",\"summary\":\"1-2 sentence summary\"} (status: ok|partial|blocked|needs_input)."
    }
}
