import Foundation

// MARK: - Persistence Contract

public protocol CastorStoring: Sendable {
    func saveTask(_ task: TaskRecord) async throws
    func loadTask(taskId: String) async throws -> TaskRecord?
    func listTasks(includeTerminal: Bool, limit: Int) async throws -> [TaskRecord]
    @discardableResult
    func appendTaskEvent(_ event: TaskEventRecord) async throws -> Int64
    func listTaskEvents(taskId: String, limit: Int) async throws -> [TaskEventRecord]

    func upsertSlot(_ slot: SlotRecord) async throws
    func loadSlot(accountAlias: String, convId: String) async throws -> SlotRecord?
    func listSlots(accountAlias: String?) async throws -> [SlotRecord]
    func leaseIdleSlot(accountAlias: String, mountDir: String, taskId: String, now: Date) async throws -> SlotRecord?
    func claimSlotForFollowup(accountAlias: String, convId: String, taskId: String, now: Date) async throws -> SlotRecord?
    func releaseSlot(accountAlias: String, convId: String, outcome: String, reserveDurationSec: TimeInterval, now: Date) async throws
    func markSlotStatus(accountAlias: String, convId: String, status: SlotStatus) async throws
    func deleteRetiredSlot(accountAlias: String, convId: String) async throws

    func recordMetric(_ sample: MetricSample) async throws
    func recentMetrics(op: String, limit: Int) async throws -> [MetricSample]
    func pruneOldRecords(olderThan: Date) async throws
}

// MARK: - AX Driver Contract

public struct SidebarConvSnapshot: Codable, Sendable, Equatable {
    public var convId: String
    public var titleDesc: String
    public var isBusy: Bool
    public var needsAttention: Bool
    public var isSelected: Bool

    public init(convId: String, titleDesc: String, isBusy: Bool, needsAttention: Bool, isSelected: Bool) {
        self.convId = convId
        self.titleDesc = titleDesc
        self.isBusy = isBusy
        self.needsAttention = needsAttention
        self.isSelected = isSelected
    }
}

public struct ConfirmationCard: Codable, Sendable, Equatable {
    public var kind: String // "folder_access" | "tool" | "unknown"
    public var title: String
    public var body: String
    public var names: [String]
    public var buttons: [String]

    public init(
        kind: String,
        title: String,
        body: String = "",
        names: [String] = [],
        buttons: [String] = []
    ) {
        self.kind = kind
        self.title = title
        self.body = body
        self.names = names
        self.buttons = buttons
    }
}

public struct PendingConfirmation: Codable, Sendable, Equatable {
    public var id: String
    public var kind: String
    public var title: String
    public var body: String
    public var names: [String]
    public var paths: [String: String]
    public var buttons: [String]
    public var options: [String]
    public var askedAt: Date

    public init(
        id: String,
        kind: String,
        title: String,
        body: String = "",
        names: [String] = [],
        paths: [String: String] = [:],
        buttons: [String] = [],
        options: [String] = [],
        askedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.names = names
        self.paths = paths
        self.buttons = buttons
        self.options = options
        self.askedAt = askedAt
    }
}

public struct ConfirmationAuditEntry: Codable, Sendable, Equatable {
    public var title: String
    public var choice: String
    public var button: String
    public var by: String
    public var paths: [String]
    public var remembered: [String]
    public var notRemembered: [String]
    public var unexpectedNewFolders: [String]
    public var at: Date

    public init(
        title: String,
        choice: String,
        button: String,
        by: String,
        paths: [String] = [],
        remembered: [String] = [],
        notRemembered: [String] = [],
        unexpectedNewFolders: [String] = [],
        at: Date = Date()
    ) {
        self.title = title
        self.choice = choice
        self.button = button
        self.by = by
        self.paths = paths
        self.remembered = remembered
        self.notRemembered = notRemembered
        self.unexpectedNewFolders = unexpectedNewFolders
        self.at = at
    }
}

public struct FolderApprovalRule: Codable, Sendable, Equatable {
    public var path: String
    public var addedAt: Date
    public var source: String

    public init(path: String, addedAt: Date = Date(), source: String = "") {
        self.path = path
        self.addedAt = addedAt
        self.source = source
    }
}

public struct AXSystemState: Codable, Sendable, Equatable {
    public var tccTrusted: Bool
    public var geminiInstalled: Bool
    public var geminiRunning: Bool
    public var geminiPid: Int32?
    public var geminiUptimeSec: Double?
    public var geminiRssBytes: UInt64?
    public var screenLocked: Bool
    public var displayAsleep: Bool
    public var passwordRequired: Bool?
    public var keybagLockState: Int?
    public var graceRemainingSec: Int?
    public var screenSaverRunning: Bool?
    public var activeUserAlias: String?
    public var storedUserAliases: [String]
    public var connectedFolders: [String]

    public init(
        tccTrusted: Bool,
        geminiInstalled: Bool,
        geminiRunning: Bool,
        geminiPid: Int32? = nil,
        geminiUptimeSec: Double? = nil,
        geminiRssBytes: UInt64? = nil,
        screenLocked: Bool,
        displayAsleep: Bool,
        passwordRequired: Bool? = nil,
        keybagLockState: Int? = nil,
        graceRemainingSec: Int? = nil,
        screenSaverRunning: Bool? = nil,
        activeUserAlias: String? = nil,
        storedUserAliases: [String] = [],
        connectedFolders: [String] = []
    ) {
        self.tccTrusted = tccTrusted
        self.geminiInstalled = geminiInstalled
        self.geminiRunning = geminiRunning
        self.geminiPid = geminiPid
        self.geminiUptimeSec = geminiUptimeSec
        self.geminiRssBytes = geminiRssBytes
        self.screenLocked = screenLocked
        self.displayAsleep = displayAsleep
        self.passwordRequired = passwordRequired
        self.keybagLockState = keybagLockState
        self.graceRemainingSec = graceRemainingSec
        self.screenSaverRunning = screenSaverRunning
        self.activeUserAlias = activeUserAlias
        self.storedUserAliases = storedUserAliases
        self.connectedFolders = connectedFolders
    }
}

public struct AXDispatchResult: Codable, Sendable, Equatable {
    public var convId: String
    public var mountDir: String
    public var mode: String // "reuse" | "new_menu"
    public var modelUsed: String?
    public var backupSkipped: Bool

    public init(convId: String, mountDir: String, mode: String, modelUsed: String? = nil, backupSkipped: Bool = false) {
        self.convId = convId
        self.mountDir = mountDir
        self.mode = mode
        self.modelUsed = modelUsed
        self.backupSkipped = backupSkipped
    }
}

public struct AXContinueResult: Codable, Sendable, Equatable {
    public var convId: String
    public var sent: Bool
    public var alreadyInProgress: Bool
    public var needsAttention: Bool
    public var backupSkipped: Bool
    public var modelUsed: String?

    public init(
        convId: String,
        sent: Bool,
        alreadyInProgress: Bool = false,
        needsAttention: Bool = false,
        backupSkipped: Bool = false,
        modelUsed: String? = nil
    ) {
        self.convId = convId
        self.sent = sent
        self.alreadyInProgress = alreadyInProgress
        self.needsAttention = needsAttention
        self.backupSkipped = backupSkipped
        self.modelUsed = modelUsed
    }
}

public struct AXPrepareResult: Codable, Sendable, Equatable {
    public var convId: String
    public var mountDir: String
    public var idleReady: Bool

    public init(convId: String, mountDir: String, idleReady: Bool) {
        self.convId = convId
        self.mountDir = mountDir
        self.idleReady = idleReady
    }
}

public struct AXAttentionActionResult: Codable, Sendable, Equatable {
    public var convId: String
    public var toolAllowed: String?
    public var backupSkipped: Bool
    public var stillNeedsAttention: Bool
    public var confirmation: ConfirmationCard?
    public var confirmationAnswered: Bool?

    public init(
        convId: String,
        toolAllowed: String? = nil,
        backupSkipped: Bool = false,
        stillNeedsAttention: Bool = false,
        confirmation: ConfirmationCard? = nil,
        confirmationAnswered: Bool? = nil
    ) {
        self.convId = convId
        self.toolAllowed = toolAllowed
        self.backupSkipped = backupSkipped
        self.stillNeedsAttention = stillNeedsAttention
        self.confirmation = confirmation
        self.confirmationAnswered = confirmationAnswered
    }
}

public struct AXDraftInfo: Codable, Sendable, Equatable {
    public var composerReady: Bool
    public var hasDraft: Bool
    public var draftLength: Int
    public var draftText: String?

    public init(composerReady: Bool, hasDraft: Bool, draftLength: Int, draftText: String? = nil) {
        self.composerReady = composerReady
        self.hasDraft = hasDraft
        self.draftLength = draftLength
        self.draftText = draftText
    }
}

public struct AXModelsResult: Codable, Sendable, Equatable {
    public var models: [String]
    public var currentModel: String?

    public init(models: [String], currentModel: String? = nil) {
        self.models = models
        self.currentModel = currentModel
    }
}

public struct AXAccountMenuEntry: Codable, Sendable, Equatable {
    public var index: Int
    public var fingerprint: String
    public var label: String?
    public var isActiveInMenu: Bool

    public init(
        index: Int,
        fingerprint: String,
        label: String? = nil,
        isActiveInMenu: Bool = false
    ) {
        self.index = index
        self.fingerprint = fingerprint
        self.label = label
        self.isActiveInMenu = isActiveInMenu
    }
}

public struct AXAccountSwitchResult: Codable, Sendable, Equatable {
    public var switched: Bool
    public var previousAlias: String?
    public var activeAlias: String?
    public var message: String
    public var discoveredEntries: [AXAccountMenuEntry]

    public init(
        switched: Bool,
        previousAlias: String?,
        activeAlias: String?,
        message: String,
        discoveredEntries: [AXAccountMenuEntry] = []
    ) {
        self.switched = switched
        self.previousAlias = previousAlias
        self.activeAlias = activeAlias
        self.message = message
        self.discoveredEntries = discoveredEntries
    }
}

public protocol AXDriving: Sendable {
    func systemState() async -> AXSystemState
    func resolveMount(targetDir: String) async throws -> MountResolveResult
    func allAccountConnectedFolders() async -> [String: [String]]
    func inspectAccountMenu() async throws -> [AXAccountMenuEntry]
    func switchAccount(targetAlias: String, preferredFingerprint: String?, preferredIndex: Int?) async throws -> AXAccountSwitchResult
    func sidebarSnapshot() async throws -> [SidebarConvSnapshot]
    func dispatch(
        dir: String,
        mountDir: String,
        prompt: String,
        model: String?,
        preferredConvIds: [String],
        excludedConvIds: [String],
        allowFolderMenu: Bool
    ) async throws -> AXDispatchResult
    func continueConv(convId: String, mountDir: String, prompt: String, model: String?) async throws -> AXContinueResult
    func stopConv(convId: String, waitSec: Double) async throws -> Bool
    func preparePoolSlot(dir: String) async throws -> AXPrepareResult
    func deleteConv(convId: String) async throws -> Bool
    func renameConv(convId: String, title: String) async throws -> Bool
    func allowToolOrBackupConfirmation(convId: String) async throws -> AXAttentionActionResult
    func answerConfirmation(convId: String, expectTitle: String, buttonLabel: String) async throws -> Bool
    func inspectComposerDraft(includeText: Bool) async throws -> AXDraftInfo
    func readModel() async throws -> String?
    func listModels() async throws -> AXModelsResult
    func restartGeminiApp() async throws
}

public extension AXDriving {
    func allAccountConnectedFolders() async -> [String: [String]] {
        let sys = await systemState()
        guard let alias = sys.activeUserAlias, !alias.isEmpty else { return [:] }
        return [alias: sys.connectedFolders]
    }

    func inspectAccountMenu() async throws -> [AXAccountMenuEntry] {
        []
    }

    func switchAccount(targetAlias: String, preferredFingerprint: String?, preferredIndex: Int?) async throws -> AXAccountSwitchResult {
        throw CastorError(
            code: .internalError,
            message: "Account switching is not implemented by this AX driver"
        )
    }
}
