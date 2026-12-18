import CastorProtocol
import Foundation

public actor SlotScheduler {
    private let store: any CastorStoring
    private let ax: any AXDriving
    public let defaultReserveDurationSec: TimeInterval

    public init(
        store: any CastorStoring,
        ax: any AXDriving,
        defaultReserveDurationSec: TimeInterval = 7200
    ) {
        self.store = store
        self.ax = ax
        self.defaultReserveDurationSec = defaultReserveDurationSec
    }

    public func activeAccountAlias() async -> String {
        let state = await ax.systemState()
        return state.activeUserAlias ?? "default"
    }

    public func status(accountAlias: String? = nil) async throws -> PoolStatusResult {
        let alias: String
        if let accountAlias, !accountAlias.isEmpty {
            alias = accountAlias
        } else {
            alias = await activeAccountAlias()
        }
        let slots = try await store.listSlots(accountAlias: alias)
        return PoolStatusResult(accountAlias: alias, slots: slots)
    }

    public func leaseIdleSlot(
        accountAlias: String,
        mountDir: String,
        taskId: String,
        now: Date = Date()
    ) async throws -> SlotRecord? {
        try await store.leaseIdleSlot(
            accountAlias: accountAlias,
            mountDir: CastorPaths.canonicalPath(mountDir),
            taskId: taskId,
            now: now
        )
    }

    public func claimSlotForFollowup(
        accountAlias: String,
        convId: String,
        mountDir: String,
        taskId: String,
        now: Date = Date()
    ) async throws -> SlotRecord? {
        let canonMount = CastorPaths.canonicalPath(mountDir)
        if let existing = try await store.loadSlot(accountAlias: accountAlias, convId: convId) {
            if existing.status == .retired {
                throw CastorError(
                    code: .convUnhealthy,
                    message: "Conversation \(convId) is retired and cannot accept followups",
                    retryable: false
                )
            }
            return try await store.claimSlotForFollowup(
                accountAlias: accountAlias,
                convId: convId,
                taskId: taskId,
                now: now
            )
        }
        // Conversation not yet tracked in store: register it as idle then claim it atomically.
        let seed = SlotRecord(
            accountAlias: accountAlias,
            convId: convId,
            mountDir: canonMount,
            status: .idle,
            busyTaskId: nil,
            turns: 0,
            reservedUntil: nil,
            lastOutcome: nil,
            deleteAttempts: 0,
            lastUsedAt: now,
            createdAt: now
        )
        try await store.upsertSlot(seed)
        return try await store.claimSlotForFollowup(
            accountAlias: accountAlias,
            convId: convId,
            taskId: taskId,
            now: now
        )
    }

    public func registerDispatchedSlot(
        accountAlias: String,
        convId: String,
        mountDir: String,
        taskId: String,
        now: Date = Date()
    ) async throws -> SlotRecord {
        let canonMount = CastorPaths.canonicalPath(mountDir)
        var slot = try await store.loadSlot(accountAlias: accountAlias, convId: convId) ?? SlotRecord(
            accountAlias: accountAlias,
            convId: convId,
            mountDir: canonMount,
            status: .busy,
            busyTaskId: taskId,
            turns: 0,
            reservedUntil: nil,
            lastOutcome: nil,
            deleteAttempts: 0,
            lastUsedAt: now,
            createdAt: now
        )
        slot.mountDir = canonMount
        slot.status = .busy
        slot.busyTaskId = taskId
        slot.turns += 1
        slot.reservedUntil = nil
        slot.lastUsedAt = now
        try await store.upsertSlot(slot)
        return slot
    }

    public func releaseSlot(
        accountAlias: String,
        convId: String,
        outcome: String,
        reserveDurationSec: TimeInterval? = nil,
        now: Date = Date()
    ) async throws {
        try await store.releaseSlot(
            accountAlias: accountAlias,
            convId: convId,
            outcome: outcome,
            reserveDurationSec: reserveDurationSec ?? defaultReserveDurationSec,
            now: now
        )
    }

    public func markSlotStatus(
        accountAlias: String,
        convId: String,
        status: SlotStatus
    ) async throws {
        try await store.markSlotStatus(accountAlias: accountAlias, convId: convId, status: status)
    }

    public func retireSlot(
        accountAlias: String,
        convId: String,
        outcome: String,
        now: Date = Date()
    ) async throws {
        guard var slot = try await store.loadSlot(accountAlias: accountAlias, convId: convId) else {
            return
        }
        slot.status = .retired
        slot.busyTaskId = nil
        slot.reservedUntil = nil
        slot.lastOutcome = outcome
        slot.lastUsedAt = now
        try await store.upsertSlot(slot)
    }

    public func preferredAndExcludedConvIds(
        accountAlias: String,
        mountDir: String,
        leasedConvId: String? = nil,
        now: Date = Date()
    ) async throws -> (preferred: [String], excluded: [String]) {
        let canonMount = CastorPaths.canonicalPath(mountDir)
        let slots = try await store.listSlots(accountAlias: accountAlias)

        var preferred: [String] = []
        var excluded: [String] = []

        if let leasedConvId {
            preferred.append(leasedConvId)
        }

        let reusableIdle = slots
            .filter { slot in
                slot.convId != leasedConvId &&
                slot.status == .idle &&
                CastorPaths.canonicalPath(slot.mountDir) == canonMount &&
                (slot.reservedUntil == nil || slot.reservedUntil! <= now)
            }
            .sorted { $0.lastUsedAt < $1.lastUsedAt }

        for slot in reusableIdle {
            preferred.append(slot.convId)
        }

        for slot in slots {
            if slot.convId == leasedConvId { continue }
            let isReserved = (slot.reservedUntil ?? .distantPast) > now
            let differentMount = CastorPaths.canonicalPath(slot.mountDir) != canonMount
            if slot.status == .busy ||
                slot.status == .needsAttention ||
                slot.status == .retired ||
                slot.status == .mountMismatch ||
                isReserved ||
                differentMount {
                excluded.append(slot.convId)
            }
        }

        return (preferred, excluded)
    }

    public func preparePool(dir: String, count: Int) async throws -> PoolPrepareResult {
        guard !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CastorError(code: .invalidArgs, message: "dir must not be empty")
        }
        guard count > 0 else {
            throw CastorError(code: .invalidArgs, message: "count must be a positive integer")
        }

        let mount = try await ax.resolveMount(targetDir: dir)
        guard mount.folderMode != "unconnected", let rawMountDir = mount.mountDir else {
            throw CastorError(
                code: .unmountedDir,
                message: "Directory is not mounted in Gemini.app: \(dir)",
                remediation: "Connect this folder or a parent folder in Gemini.app first"
            )
        }

        let mountDir = CastorPaths.canonicalPath(rawMountDir)
        let alias: String
        if let activeAlias = mount.activeUserAlias, !activeAlias.isEmpty {
            alias = activeAlias
        } else {
            alias = await activeAccountAlias()
        }

        var createdConvIds: [String] = []
        createdConvIds.reserveCapacity(count)

        for _ in 0..<count {
            let prep = try await ax.preparePoolSlot(dir: mountDir)
            let now = Date()
            let slot = SlotRecord(
                accountAlias: alias,
                convId: prep.convId,
                mountDir: CastorPaths.canonicalPath(prep.mountDir),
                status: .idle,
                busyTaskId: nil,
                turns: 0,
                reservedUntil: nil,
                lastOutcome: "prepared",
                deleteAttempts: 0,
                lastUsedAt: now,
                createdAt: now
            )
            try await store.upsertSlot(slot)
            createdConvIds.append(prep.convId)
        }

        return PoolPrepareResult(mountDir: mountDir, createdConvIds: createdConvIds)
    }

    public func prunePool(
        params: PoolPruneParams,
        accountAlias: String? = nil,
        now: Date = Date()
    ) async throws -> PoolPruneResult {
        guard params.keepPerMount >= 0 else {
            throw CastorError(code: .invalidArgs, message: "keepPerMount must be >= 0")
        }

        let alias: String
        if let accountAlias, !accountAlias.isEmpty {
            alias = accountAlias
        } else {
            alias = await activeAccountAlias()
        }

        let slots = try await store.listSlots(accountAlias: alias)
        let liveSidebar = (try? await ax.sidebarSnapshot()) ?? []
        let liveProtected = Set(
            liveSidebar
                .filter { $0.needsAttention || $0.isBusy }
                .map(\.convId)
        )

        var candidates: [SlotRecord] = []
        if let explicitIds = params.convIds {
            let wanted = Set(explicitIds)
            for slot in slots where wanted.contains(slot.convId) {
                // Never delete needsAttention or busy slots (either in store or live sidebar)
                if slot.status == .needsAttention || slot.status == .busy || liveProtected.contains(slot.convId) {
                    continue
                }
                candidates.append(slot)
            }
        } else {
            var idleByMount: [String: [SlotRecord]] = [:]
            for slot in slots {
                if slot.status == .needsAttention || slot.status == .busy || liveProtected.contains(slot.convId) {
                    continue
                }
                switch slot.status {
                case .retired, .mountMismatch:
                    candidates.append(slot)
                case .idle:
                    let key = CastorPaths.canonicalPath(slot.mountDir)
                    idleByMount[key, default: []].append(slot)
                case .busy, .needsAttention:
                    continue
                }
            }

            for mountKey in idleByMount.keys.sorted() {
                let group = idleByMount[mountKey] ?? []
                // Keep newest (and active-reserved) slots first up to keepPerMount
                let sorted = group.sorted { a, b in
                    let aRes = (a.reservedUntil ?? .distantPast) > now
                    let bRes = (b.reservedUntil ?? .distantPast) > now
                    if aRes != bRes { return aRes }
                    if a.lastUsedAt != b.lastUsedAt { return a.lastUsedAt > b.lastUsedAt }
                    return a.convId < b.convId
                }
                if sorted.count > params.keepPerMount {
                    candidates.append(contentsOf: sorted.dropFirst(params.keepPerMount))
                }
            }
        }

        // Deduplicate preserving deterministic order
        var seen = Set<String>()
        let uniqueCandidates = candidates.filter { seen.insert($0.convId).inserted }
        let candidateIds = uniqueCandidates.map(\.convId)

        if params.dryRun {
            return PoolPruneResult(
                candidateConvIds: candidateIds,
                deletedConvIds: [],
                pendingConvIds: candidateIds
            )
        }

        var deletedIds: [String] = []
        var pendingIds: [String] = []
        let outcome = try await deleteCandidateSlots(uniqueCandidates, accountAlias: alias)
        deletedIds.append(contentsOf: outcome.deleted)
        pendingIds.append(contentsOf: outcome.pending)

        return PoolPruneResult(
            candidateConvIds: candidateIds,
            deletedConvIds: deletedIds,
            pendingConvIds: pendingIds
        )
    }

    public func autoPrunePool(
        keepPerMount: Int,
        retiredOnly: Bool,
        maxDeleteAttempts: Int = 5,
        accountAlias: String? = nil,
        now: Date = Date()
    ) async throws -> PoolPruneResult {
        let effectiveKeep = max(0, keepPerMount)
        let alias: String
        if let accountAlias, !accountAlias.isEmpty {
            alias = accountAlias
        } else {
            alias = await activeAccountAlias()
        }

        let slots = try await store.listSlots(accountAlias: alias)
        var candidates: [SlotRecord] = []
        var idleByMount: [String: [SlotRecord]] = [:]

        for slot in slots {
            switch slot.status {
            case .retired, .mountMismatch:
                if maxDeleteAttempts <= 0 || slot.deleteAttempts < maxDeleteAttempts {
                    candidates.append(slot)
                }
            case .idle:
                if !retiredOnly {
                    let key = CastorPaths.canonicalPath(slot.mountDir)
                    idleByMount[key, default: []].append(slot)
                }
            case .busy, .needsAttention:
                continue
            }
        }

        if !retiredOnly {
            for mountKey in idleByMount.keys.sorted() {
                let group = idleByMount[mountKey] ?? []
                let sorted = group.sorted { a, b in
                    let aRes = (a.reservedUntil ?? .distantPast) > now
                    let bRes = (b.reservedUntil ?? .distantPast) > now
                    if aRes != bRes { return aRes }
                    if a.lastUsedAt != b.lastUsedAt { return a.lastUsedAt > b.lastUsedAt }
                    return a.convId < b.convId
                }
                if sorted.count > effectiveKeep {
                    for slot in sorted.dropFirst(effectiveKeep) {
                        // Never auto-prune idle slots still within their followup reservation window.
                        if (slot.reservedUntil ?? .distantPast) <= now {
                            candidates.append(slot)
                        }
                    }
                }
            }
        }

        var seen = Set<String>()
        let uniqueCandidates = candidates.filter { seen.insert($0.convId).inserted }
        let candidateIds = uniqueCandidates.map(\.convId)

        // Zero-AX fast path when nothing is eligible for GC.
        if uniqueCandidates.isEmpty {
            return PoolPruneResult(candidateConvIds: [], deletedConvIds: [], pendingConvIds: [])
        }

        let liveSidebar = (try? await ax.sidebarSnapshot()) ?? []
        let liveProtected = Set(
            liveSidebar
                .filter { $0.needsAttention || $0.isBusy }
                .map(\.convId)
        )

        var pendingIds: [String] = []
        var deletable: [SlotRecord] = []
        for slot in uniqueCandidates {
            if liveProtected.contains(slot.convId) {
                if slot.status == .retired {
                    pendingIds.append(slot.convId)
                }
            } else {
                deletable.append(slot)
            }
        }

        let outcome = try await deleteCandidateSlots(deletable, accountAlias: alias)
        pendingIds.append(contentsOf: outcome.pending)

        return PoolPruneResult(
            candidateConvIds: candidateIds,
            deletedConvIds: outcome.deleted,
            pendingConvIds: pendingIds
        )
    }

    private func deleteCandidateSlots(
        _ candidates: [SlotRecord],
        accountAlias: String
    ) async throws -> (deleted: [String], pending: [String]) {
        var deletedIds: [String] = []
        var pendingIds: [String] = []

        for var slot in candidates {
            var deleted = false
            var skipAttemptPenalty = false
            do {
                deleted = try await ax.deleteConv(convId: slot.convId)
            } catch let err as CastorError {
                if err.code == .convLost {
                    // Already gone from Gemini.app sidebar; remove cleanly from pool.
                    deleted = true
                } else if err.code == .windowUnavailable, err.details?["skipped_hidden"] == "true" {
                    // Gemini window hidden/minimized: keep retired without burning retry budget.
                    skipAttemptPenalty = true
                }
            } catch {
                deleted = false
            }

            if deleted {
                try await store.markSlotStatus(accountAlias: accountAlias, convId: slot.convId, status: .retired)
                try await store.deleteRetiredSlot(accountAlias: accountAlias, convId: slot.convId)
                deletedIds.append(slot.convId)
            } else {
                slot.status = .retired
                slot.busyTaskId = nil
                slot.reservedUntil = nil
                if !skipAttemptPenalty {
                    slot.deleteAttempts += 1
                }
                try await store.upsertSlot(slot)
                pendingIds.append(slot.convId)
            }
        }

        return (deletedIds, pendingIds)
    }
}
