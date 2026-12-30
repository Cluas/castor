import Foundation

public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var intValue: Int64? {
        switch self {
        case .int(let v): return v
        case .double(let d): return Int64(d)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    public static func encodeToValue<T: Encodable>(_ value: T, encoder: JSONEncoder = CDPCodec.encoder) throws -> JSONValue {
        let data = try encoder.encode(value)
        return try CDPCodec.decoder.decode(JSONValue.self, from: data)
    }

    public func decode<T: Decodable>(_ type: T.Type, decoder: JSONDecoder = CDPCodec.decoder) throws -> T {
        let data = try CDPCodec.encoder.encode(self)
        return try decoder.decode(type, from: data)
    }
}

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.typeMismatch(
                JSONValue.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }
}

public enum CDPCodec {
    public static let protocolVersion = "cdp/1"

    public static var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.withoutEscapingSlashes]
        return enc
    }

    public static var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}

public struct CDPRequest: Codable, Sendable, Equatable {
    public var cdp: String
    public var id: String
    public var method: String
    public var params: JSONValue?

    public init(cdp: String = CDPCodec.protocolVersion, id: String, method: String, params: JSONValue? = nil) {
        self.cdp = cdp
        self.id = id
        self.method = method
        self.params = params
    }
}

public struct CDPResponse: Codable, Sendable, Equatable {
    public var cdp: String
    public var id: String
    public var result: JSONValue?
    public var error: CastorError?

    public init(cdp: String = CDPCodec.protocolVersion, id: String, result: JSONValue? = nil, error: CastorError? = nil) {
        self.cdp = cdp
        self.id = id
        self.result = result
        self.error = error
    }
}

public struct CDPEvent: Codable, Sendable, Equatable {
    public var cdp: String
    public var event: String
    public var taskId: String?
    public var payload: JSONValue

    enum CodingKeys: String, CodingKey {
        case cdp
        case event
        case taskId = "task_id"
        case payload
    }

    public init(cdp: String = CDPCodec.protocolVersion, event: String, taskId: String? = nil, payload: JSONValue) {
        self.cdp = cdp
        self.event = event
        self.taskId = taskId
        self.payload = payload
    }
}

public enum CDPFrame: Sendable, Equatable {
    case request(CDPRequest)
    case response(CDPResponse)
    case event(CDPEvent)

    public static func decode(line: Data) throws -> CDPFrame {
        let raw = try CDPCodec.decoder.decode(JSONValue.self, from: line)
        if raw["method"] != nil {
            return .request(try CDPCodec.decoder.decode(CDPRequest.self, from: line))
        }
        if raw["event"] != nil {
            return .event(try CDPCodec.decoder.decode(CDPEvent.self, from: line))
        }
        return .response(try CDPCodec.decoder.decode(CDPResponse.self, from: line))
    }

    public func encodeLine() throws -> Data {
        var data: Data
        switch self {
        case .request(let req): data = try CDPCodec.encoder.encode(req)
        case .response(let resp): data = try CDPCodec.encoder.encode(resp)
        case .event(let ev): data = try CDPCodec.encoder.encode(ev)
        }
        data.append(0x0A)
        return data
    }
}

// MARK: - Typed RPC Payloads

public struct DaemonHealthResult: Codable, Sendable, Equatable {
    public var daemonVersion: String
    public var pid: Int32
    public var uptimeSec: Double
    public var tccTrusted: Bool
    public var geminiInstalled: Bool
    public var geminiRunning: Bool
    public var screenLocked: Bool
    public var displayAsleep: Bool
    public var passwordRequired: Bool?
    public var keybagLockState: Int?
    public var graceRemainingSec: Int?
    public var screenSaverRunning: Bool?
    public var activeUserAlias: String?
    public var activeUserNickname: String?
    public var accountCount: Int?
    public var pendingAccountSwitch: PendingAccountSwitch?
    public var connectedFolders: [String]
    public var activeTaskCount: Int
    public var idleSlotCount: Int
    public var lanRunning: Bool?
    public var lanPort: UInt16?

    public init(
        daemonVersion: String,
        pid: Int32,
        uptimeSec: Double,
        tccTrusted: Bool,
        geminiInstalled: Bool,
        geminiRunning: Bool,
        screenLocked: Bool,
        displayAsleep: Bool,
        passwordRequired: Bool? = nil,
        keybagLockState: Int? = nil,
        graceRemainingSec: Int? = nil,
        screenSaverRunning: Bool? = nil,
        activeUserAlias: String?,
        activeUserNickname: String? = nil,
        accountCount: Int? = nil,
        pendingAccountSwitch: PendingAccountSwitch? = nil,
        connectedFolders: [String],
        activeTaskCount: Int,
        idleSlotCount: Int,
        lanRunning: Bool? = nil,
        lanPort: UInt16? = nil
    ) {
        self.daemonVersion = daemonVersion
        self.pid = pid
        self.uptimeSec = uptimeSec
        self.tccTrusted = tccTrusted
        self.geminiInstalled = geminiInstalled
        self.geminiRunning = geminiRunning
        self.screenLocked = screenLocked
        self.displayAsleep = displayAsleep
        self.passwordRequired = passwordRequired
        self.keybagLockState = keybagLockState
        self.graceRemainingSec = graceRemainingSec
        self.screenSaverRunning = screenSaverRunning
        self.activeUserAlias = activeUserAlias
        self.activeUserNickname = activeUserNickname
        self.accountCount = accountCount
        self.pendingAccountSwitch = pendingAccountSwitch
        self.connectedFolders = connectedFolders
        self.activeTaskCount = activeTaskCount
        self.idleSlotCount = idleSlotCount
        self.lanRunning = lanRunning
        self.lanPort = lanPort
    }
}

public struct MountResolveParams: Codable, Sendable, Equatable {
    public var dir: String
    public init(dir: String) { self.dir = dir }
}

public struct MountResolveResult: Codable, Sendable, Equatable {
    public var targetDir: String
    public var folderMode: String // "exact" | "parent" | "unconnected"
    public var mountDir: String?
    public var activeUserAlias: String?
    public var connectedFolders: [String]

    public init(
        targetDir: String,
        folderMode: String,
        mountDir: String?,
        activeUserAlias: String?,
        connectedFolders: [String]
    ) {
        self.targetDir = targetDir
        self.folderMode = folderMode
        self.mountDir = mountDir
        self.activeUserAlias = activeUserAlias
        self.connectedFolders = connectedFolders
    }
}

public struct PoolStatusResult: Codable, Sendable, Equatable {
    public var accountAlias: String
    public var slots: [SlotRecord]
    public var accounts: [AccountInfo]?
    public var pendingAccountSwitch: PendingAccountSwitch?

    public init(
        accountAlias: String,
        slots: [SlotRecord],
        accounts: [AccountInfo]? = nil,
        pendingAccountSwitch: PendingAccountSwitch? = nil
    ) {
        self.accountAlias = accountAlias
        self.slots = slots
        self.accounts = accounts
        self.pendingAccountSwitch = pendingAccountSwitch
    }
}

public struct PoolPrepareParams: Codable, Sendable, Equatable {
    public var dir: String
    public var count: Int
    public init(dir: String, count: Int = 1) {
        self.dir = dir
        self.count = count
    }
}

public struct PoolPrepareResult: Codable, Sendable, Equatable {
    public var mountDir: String
    public var createdConvIds: [String]
    public init(mountDir: String, createdConvIds: [String]) {
        self.mountDir = mountDir
        self.createdConvIds = createdConvIds
    }
}

public struct PoolPruneParams: Codable, Sendable, Equatable {
    public var keepPerMount: Int
    public var dryRun: Bool
    public var convIds: [String]?
    public init(keepPerMount: Int = 3, dryRun: Bool = true, convIds: [String]? = nil) {
        self.keepPerMount = keepPerMount
        self.dryRun = dryRun
        self.convIds = convIds
    }
}

public struct PoolPruneResult: Codable, Sendable, Equatable {
    public var candidateConvIds: [String]
    public var deletedConvIds: [String]
    public var pendingConvIds: [String]
    public init(candidateConvIds: [String], deletedConvIds: [String], pendingConvIds: [String]) {
        self.candidateConvIds = candidateConvIds
        self.deletedConvIds = deletedConvIds
        self.pendingConvIds = pendingConvIds
    }
}

public struct TaskSubmitParams: Codable, Sendable, Equatable {
    public var dir: String
    public var briefText: String
    public var model: String?
    public var timeoutSec: Double?
    public var convTitle: String?
    public var allowFolderMenu: Bool?
    public var ephemeral: Bool?
    public var account: String?

    public init(
        dir: String,
        briefText: String,
        model: String? = nil,
        timeoutSec: Double? = nil,
        convTitle: String? = nil,
        allowFolderMenu: Bool? = nil,
        ephemeral: Bool? = nil,
        account: String? = nil
    ) {
        self.dir = dir
        self.briefText = briefText
        self.model = model
        self.timeoutSec = timeoutSec
        self.convTitle = convTitle
        self.allowFolderMenu = allowFolderMenu
        self.ephemeral = ephemeral
        self.account = account
    }
}

public struct TaskSubmitResult: Codable, Sendable, Equatable {
    public var task: TaskRecord
    public init(task: TaskRecord) { self.task = task }
}

public struct TaskFollowupParams: Codable, Sendable, Equatable {
    public var convId: String
    public var dir: String
    public var text: String
    public var model: String?
    public var timeoutSec: Double?

    public init(convId: String, dir: String, text: String, model: String? = nil, timeoutSec: Double? = nil) {
        self.convId = convId
        self.dir = dir
        self.text = text
        self.model = model
        self.timeoutSec = timeoutSec
    }
}

public struct TaskSteerParams: Codable, Sendable, Equatable {
    public var taskId: String
    public var text: String
    public init(taskId: String, text: String) {
        self.taskId = taskId
        self.text = text
    }
}

public struct TaskCancelParams: Codable, Sendable, Equatable {
    public var taskId: String
    public init(taskId: String) { self.taskId = taskId }
}

public struct TaskGetParams: Codable, Sendable, Equatable {
    public var taskId: String
    public init(taskId: String) { self.taskId = taskId }
}

public struct TaskDetailResult: Codable, Sendable, Equatable {
    public var task: TaskRecord
    public var resultText: String?
    public var receipt: CTPDoneReceipt?
    public var events: [TaskEventRecord]
    public var pendingConfirmation: PendingConfirmation?
    public var confirmations: [ConfirmationAuditEntry]

    enum CodingKeys: String, CodingKey {
        case task
        case resultText
        case receipt
        case events
        case pendingConfirmation
        case confirmations
    }

    public init(
        task: TaskRecord,
        resultText: String? = nil,
        receipt: CTPDoneReceipt? = nil,
        events: [TaskEventRecord] = [],
        pendingConfirmation: PendingConfirmation? = nil,
        confirmations: [ConfirmationAuditEntry] = []
    ) {
        self.task = task
        self.resultText = resultText
        self.receipt = receipt
        self.events = events
        self.pendingConfirmation = pendingConfirmation
        self.confirmations = confirmations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        task = try c.decode(TaskRecord.self, forKey: .task)
        resultText = try c.decodeIfPresent(String.self, forKey: .resultText)
        receipt = try c.decodeIfPresent(CTPDoneReceipt.self, forKey: .receipt)
        events = try c.decodeIfPresent([TaskEventRecord].self, forKey: .events) ?? []
        pendingConfirmation = try c.decodeIfPresent(PendingConfirmation.self, forKey: .pendingConfirmation)
        confirmations = try c.decodeIfPresent([ConfirmationAuditEntry].self, forKey: .confirmations) ?? []
    }
}

public struct TaskRespondParams: Codable, Sendable, Equatable {
    public var taskId: String
    public var choice: String
    public var confirmationId: String?
    public var source: String?

    public init(taskId: String, choice: String, confirmationId: String? = nil, source: String? = nil) {
        self.taskId = taskId
        self.choice = choice
        self.confirmationId = confirmationId
        self.source = source
    }
}

public struct TaskRespondResult: Codable, Sendable, Equatable {
    public var taskId: String
    public var choice: String
    public var button: String?
    public var title: String?
    public var answered: Bool
    public var remembered: [String]
    public var notRemembered: [String]
    public var message: String

    public init(
        taskId: String,
        choice: String,
        button: String? = nil,
        title: String? = nil,
        answered: Bool,
        remembered: [String] = [],
        notRemembered: [String] = [],
        message: String
    ) {
        self.taskId = taskId
        self.choice = choice
        self.button = button
        self.title = title
        self.answered = answered
        self.remembered = remembered
        self.notRemembered = notRemembered
        self.message = message
    }
}

public struct ApprovalsListResult: Codable, Sendable, Equatable {
    public var filePath: String
    public var folders: [FolderApprovalRule]

    public init(filePath: String, folders: [FolderApprovalRule]) {
        self.filePath = filePath
        self.folders = folders
    }
}

public struct ApprovalAddParams: Codable, Sendable, Equatable {
    public var path: String
    public var source: String?

    public init(path: String, source: String? = nil) {
        self.path = path
        self.source = source
    }
}

public struct ApprovalAddResult: Codable, Sendable, Equatable {
    public var ok: Bool
    public var path: String?
    public var message: String
    public var folders: [FolderApprovalRule]

    public init(ok: Bool, path: String? = nil, message: String, folders: [FolderApprovalRule]) {
        self.ok = ok
        self.path = path
        self.message = message
        self.folders = folders
    }
}

public struct ApprovalRevokeParams: Codable, Sendable, Equatable {
    public var path: String

    public init(path: String) {
        self.path = path
    }
}

public struct ApprovalRevokeResult: Codable, Sendable, Equatable {
    public var revoked: Bool
    public var path: String
    public var folders: [FolderApprovalRule]

    public init(revoked: Bool, path: String, folders: [FolderApprovalRule]) {
        self.revoked = revoked
        self.path = path
        self.folders = folders
    }
}

public struct TaskListParams: Codable, Sendable, Equatable {
    public var includeFinished: Bool
    public var limit: Int
    public init(includeFinished: Bool = false, limit: Int = 50) {
        self.includeFinished = includeFinished
        self.limit = limit
    }
}

public struct TaskListResult: Codable, Sendable, Equatable {
    public var tasks: [TaskRecord]
    public init(tasks: [TaskRecord]) { self.tasks = tasks }
}

public struct TaskSubscribeParams: Codable, Sendable, Equatable {
    public var taskId: String?
    public init(taskId: String? = nil) { self.taskId = taskId }
}

public struct ModelListParams: Codable, Sendable, Equatable {
    public var refresh: Bool?

    public init(refresh: Bool? = nil) {
        self.refresh = refresh
    }
}

public struct ModelListResult: Codable, Sendable, Equatable {
    public var models: [String]
    public var currentModel: String?
    public var source: String

    enum CodingKeys: String, CodingKey {
        case models
        case currentModel = "current_model"
        case source
    }

    public init(models: [String], currentModel: String? = nil, source: String) {
        self.models = models
        self.currentModel = currentModel
        self.source = source
    }
}

// MARK: - Multi-Account & Routing Payloads

public struct AccountInfo: Codable, Sendable, Equatable, Identifiable {
    public var alias: String
    public var nickname: String
    public var email: String?
    public var customNickname: String?
    public var isActive: Bool
    public var status: String // "active" | "ready" | "busy" | "cooldown"
    public var cooldownUntil: Date?
    public var cooldownReason: String?
    public var authorizedFolders: [String]
    public var activeTaskCount: Int
    public var idleSlotCount: Int
    public var menuMapped: Bool
    public var avatarPath: String?

    public var id: String { alias }

    public init(
        alias: String,
        nickname: String,
        email: String? = nil,
        customNickname: String? = nil,
        isActive: Bool,
        status: String,
        cooldownUntil: Date? = nil,
        cooldownReason: String? = nil,
        authorizedFolders: [String] = [],
        activeTaskCount: Int = 0,
        idleSlotCount: Int = 0,
        menuMapped: Bool = false,
        avatarPath: String? = nil
    ) {
        self.alias = alias
        self.nickname = nickname
        self.email = email
        self.customNickname = customNickname
        self.isActive = isActive
        self.status = status
        self.cooldownUntil = cooldownUntil
        self.cooldownReason = cooldownReason
        self.authorizedFolders = authorizedFolders
        self.activeTaskCount = activeTaskCount
        self.idleSlotCount = idleSlotCount
        self.menuMapped = menuMapped
        self.avatarPath = avatarPath
    }
}

public struct AccountListParams: Codable, Sendable, Equatable {
    public var syncLabels: Bool?

    public init(syncLabels: Bool? = nil) {
        self.syncLabels = syncLabels
    }
}

public struct PendingAccountSwitch: Codable, Sendable, Equatable {
    public var fromAlias: String
    public var targetAlias: String
    public var queuedAt: Date
    public var reason: String

    public init(fromAlias: String, targetAlias: String, queuedAt: Date = Date(), reason: String = "") {
        self.fromAlias = fromAlias
        self.targetAlias = targetAlias
        self.queuedAt = queuedAt
        self.reason = reason
    }
}

public struct AccountsListResult: Codable, Sendable, Equatable {
    public var activeAlias: String?
    public var accounts: [AccountInfo]
    public var routes: [AccountRouteRule]
    public var autoRouteSwitchEnabled: Bool
    public var adaptiveFailoverEnabled: Bool
    public var minSwitchCooldownSec: Double
    public var pendingSwitch: PendingAccountSwitch?
    public var configFilePath: String

    public init(
        activeAlias: String?,
        accounts: [AccountInfo],
        routes: [AccountRouteRule],
        autoRouteSwitchEnabled: Bool,
        adaptiveFailoverEnabled: Bool,
        minSwitchCooldownSec: Double,
        pendingSwitch: PendingAccountSwitch? = nil,
        configFilePath: String
    ) {
        self.activeAlias = activeAlias
        self.accounts = accounts
        self.routes = routes
        self.autoRouteSwitchEnabled = autoRouteSwitchEnabled
        self.adaptiveFailoverEnabled = adaptiveFailoverEnabled
        self.minSwitchCooldownSec = minSwitchCooldownSec
        self.pendingSwitch = pendingSwitch
        self.configFilePath = configFilePath
    }
}

public struct AccountSwitchParams: Codable, Sendable, Equatable {
    public var account: String
    public var waitForIdle: Bool?
    public var reason: String?

    public init(account: String, waitForIdle: Bool? = true, reason: String? = nil) {
        self.account = account
        self.waitForIdle = waitForIdle
        self.reason = reason
    }
}

public struct AccountSwitchResult: Codable, Sendable, Equatable {
    public var switched: Bool
    public var queued: Bool
    public var fromAlias: String?
    public var targetAlias: String
    public var targetNickname: String
    public var message: String
    public var pendingSwitch: PendingAccountSwitch?

    public init(
        switched: Bool,
        queued: Bool,
        fromAlias: String?,
        targetAlias: String,
        targetNickname: String,
        message: String,
        pendingSwitch: PendingAccountSwitch? = nil
    ) {
        self.switched = switched
        self.queued = queued
        self.fromAlias = fromAlias
        self.targetAlias = targetAlias
        self.targetNickname = targetNickname
        self.message = message
        self.pendingSwitch = pendingSwitch
    }
}

public struct AccountNicknameParams: Codable, Sendable, Equatable {
    public var alias: String
    public var nickname: String

    public init(alias: String, nickname: String) {
        self.alias = alias
        self.nickname = nickname
    }
}

public struct AccountPolicyParams: Codable, Sendable, Equatable {
    public var autoRouteSwitchEnabled: Bool?
    public var adaptiveFailoverEnabled: Bool?
    public var minSwitchCooldownSec: Double?

    public init(
        autoRouteSwitchEnabled: Bool? = nil,
        adaptiveFailoverEnabled: Bool? = nil,
        minSwitchCooldownSec: Double? = nil
    ) {
        self.autoRouteSwitchEnabled = autoRouteSwitchEnabled
        self.adaptiveFailoverEnabled = adaptiveFailoverEnabled
        self.minSwitchCooldownSec = minSwitchCooldownSec
    }
}

public struct AccountRouteAddParams: Codable, Sendable, Equatable {
    public var pattern: String
    public var accountAlias: String

    public init(pattern: String, accountAlias: String) {
        self.pattern = pattern
        self.accountAlias = accountAlias
    }
}

public struct AccountRouteUpdateParams: Codable, Sendable, Equatable {
    public var id: String
    public var accountAlias: String

    public init(id: String, accountAlias: String) {
        self.id = id
        self.accountAlias = accountAlias
    }
}

public struct AccountRouteRemoveParams: Codable, Sendable, Equatable {
    public var id: String

    public init(id: String) {
        self.id = id
    }
}
