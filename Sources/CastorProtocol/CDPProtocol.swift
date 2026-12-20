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
    public var activeUserAlias: String?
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
        activeUserAlias: String?,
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
        self.activeUserAlias = activeUserAlias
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
    public init(accountAlias: String, slots: [SlotRecord]) {
        self.accountAlias = accountAlias
        self.slots = slots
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

    public init(
        dir: String,
        briefText: String,
        model: String? = nil,
        timeoutSec: Double? = nil,
        convTitle: String? = nil,
        allowFolderMenu: Bool? = nil,
        ephemeral: Bool? = nil
    ) {
        self.dir = dir
        self.briefText = briefText
        self.model = model
        self.timeoutSec = timeoutSec
        self.convTitle = convTitle
        self.allowFolderMenu = allowFolderMenu
        self.ephemeral = ephemeral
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

    public init(task: TaskRecord, resultText: String? = nil, receipt: CTPDoneReceipt? = nil, events: [TaskEventRecord] = []) {
        self.task = task
        self.resultText = resultText
        self.receipt = receipt
        self.events = events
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
