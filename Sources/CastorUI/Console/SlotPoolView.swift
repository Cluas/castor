import CastorProtocol
import SwiftUI

public struct SlotPoolView: View {
    @ObservedObject public var store: ConsoleStore

    public init(store: ConsoleStore) {
        self.store = store
    }

    private var slots: [SlotRecord] {
        store.poolStatus?.slots ?? []
    }

    private var groupedMounts: [(mountDir: String, slots: [SlotRecord])] {
        let grouped = Dictionary(grouping: slots, by: { $0.mountDir })
        return grouped.keys.sorted().map { key in
            let list = (grouped[key] ?? []).sorted { $0.lastUsedAt > $1.lastUsedAt }
            return (mountDir: key, slots: list)
        }
    }

    public var body: some View {
        let _ = store.appLanguage
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerRow
                summaryBentoRow
                actionToolbar

                if let preview = store.prunePreview, !preview.candidateConvIds.isEmpty {
                    prunePreviewBanner(preview)
                }

                if groupedMounts.isEmpty {
                    emptyPoolCard
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groupedMounts, id: \.mountDir) { group in
                            mountGroupSection(mountDir: group.mountDir, slots: group.slots)
                        }
                    }
                }
            }
            .padding(24)
        }
        .confirmationDialog(
            L("Delete Gemini session?", zh: "确认删除该 Gemini 会话？"),
            isPresented: Binding(
                get: { store.pendingDeleteSlot != nil },
                set: { if !$0 { store.pendingDeleteSlot = nil } }
            ),
            presenting: store.pendingDeleteSlot
        ) { slot in
            Button(L("Delete Session", zh: "删除会话"), role: .destructive) {
                store.applyPrune(convIds: [slot.convId])
                store.pendingDeleteSlot = nil
            }
            Button(L("Cancel", zh: "取消"), role: .cancel) {
                store.pendingDeleteSlot = nil
            }
        } message: { slot in
            Text(L(
                "This removes \(ConsoleDisplayFormatter.shortSessionLabel(slot.convId)) from Gemini history and releases the slot.",
                zh: "将从 Gemini 历史记录中移除 \(ConsoleDisplayFormatter.shortSessionLabel(slot.convId)) 并释放该槽位。"
            ))
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Gemini Sessions", zh: "Gemini 会话管理"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text(L(
                    "Manage reusable background chats, prepare sessions in advance, and clear unused history.",
                    zh: "管理可复用的后台会话、提前预热窗口，并自动或手动清理过期历史记录。"
                ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }

            Spacer()

            ConsoleActionButton(L("Refresh", zh: "刷新"), icon: "arrow.clockwise", style: .glass, compact: true) {
                if !store.isSnapshot {
                    Task { @MainActor in
                        await store.refreshAll(quiet: false)
                    }
                }
            }
        }
    }

    private var summaryBentoRow: some View {
        let idleCount = slots.filter { $0.status == .idle }.count
        let busyCount = slots.filter { $0.status == .busy }.count
        let attentionCount = slots.filter { $0.status == .needsAttention || $0.status == .mountMismatch }.count

        return HStack(spacing: 12) {
            poolStatCard(
                title: L("Active Account", zh: "当前账号"),
                value: store.profileDisplayName,
                icon: "person.crop.circle.fill",
                tint: ConsolePalette.indigoGlow
            )
            poolStatCard(
                title: L("Sessions", zh: "会话总数"),
                value: L("\(slots.count) Total", zh: "共 \(slots.count) 个"),
                icon: "square.stack.3d.up.fill",
                tint: ConsolePalette.cyanGlow
            )
            poolStatCard(
                title: L("Status", zh: "运行状态"),
                value: L("\(idleCount) Ready · \(busyCount) Running", zh: "\(idleCount) 就绪 · \(busyCount) 执行中"),
                icon: "bolt.circle.fill",
                tint: ConsolePalette.emerald
            )
            poolStatCard(
                title: L("Attention", zh: "待处理"),
                value: attentionCount == 0 ? L("All Clear", zh: "全部正常") : L("\(attentionCount) Flagged", zh: "\(attentionCount) 项待确认"),
                icon: "exclamationmark.triangle.fill",
                tint: attentionCount > 0 ? ConsolePalette.amber : ConsolePalette.emerald
            )
        }
    }

    private func poolStatCard(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.15)))
                Spacer()
            }
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(ConsolePalette.textMuted)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(1)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    private var actionToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                prepareSlotCard
                cleanUpCard
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 10) {
                prepareSlotCard
                cleanUpCard
            }
        }
    }

    private var prepareSlotCard: some View {
        let dirLabel = store.prepareDir.isEmpty
            ? L("Choose Folder", zh: "选择目录")
            : ConsolePathFormatter.tilde(store.prepareDir)

        return HStack(spacing: 8) {
            Image(systemName: "flame.fill")
                .font(.system(size: 12))
                .foregroundStyle(ConsolePalette.cyanGlow)

            Text(L("Prepare:", zh: "预热："))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textSecondary)

            HStack(spacing: 6) {
                Text(dirLabel)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(minWidth: 112, maxWidth: 220, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.32))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
            )
            .overlay {
                Menu {
                    if store.availableConnectedFolders.isEmpty {
                        Button(L("No connected folders", zh: "暂无已授权目录")) {}
                    } else {
                        ForEach(store.availableConnectedFolders, id: \.self) { folder in
                            Button {
                                store.prepareDir = folder
                            } label: {
                                if store.prepareDir == folder {
                                    Label(ConsolePathFormatter.tilde(folder), systemImage: "checkmark")
                                } else {
                                    Text(ConsolePathFormatter.tilde(folder))
                                }
                            }
                        }
                    }
                } label: {
                    Color.clear
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .accessibilityLabel(dirLabel)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            HStack(spacing: 3) {
                ForEach([1, 2, 3], id: \.self) { count in
                    let selected = store.prepareCount == count
                    Button {
                        store.prepareCount = count
                    } label: {
                        Text("×\(count)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? ConsolePalette.cyanGlow : ConsolePalette.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? ConsolePalette.cyanGlow.opacity(0.16) : Color.white.opacity(0.05))
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .buttonStyle(.plain)
                }
            }

            ConsoleActionButton(
                store.isPreparingSlot ? L("Creating...", zh: "创建中...") : L("Create", zh: "创建"),
                style: .primary,
                compact: true,
                disabled: store.isPreparingSlot || store.prepareDir.isEmpty
            ) {
                store.prepareSlots()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    private var cleanUpCard: some View {
        HStack(spacing: 8) {
            Text(L("Keep per folder:", zh: "每目录保留："))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textSecondary)

            HStack(spacing: 4) {
                Button {
                    store.pruneKeepPerMount = max(0, store.pruneKeepPerMount - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                        .contentShape(Circle())
                }
                .contentShape(Circle())
                .buttonStyle(.plain)

                Text("\(store.pruneKeepPerMount)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .frame(minWidth: 18)

                Button {
                    store.pruneKeepPerMount = min(10, store.pruneKeepPerMount + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                        .contentShape(Circle())
                }
                .contentShape(Circle())
                .buttonStyle(.plain)
            }

            ConsoleActionButton(
                store.isPruning ? L("Checking...", zh: "检查中...") : L("Clean Up", zh: "清理冗余"),
                icon: "trash",
                style: .glass,
                compact: true,
                disabled: store.isPruning
            ) {
                store.previewPrune()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    private func prunePreviewBanner(_ preview: PoolPruneResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(ConsolePalette.amber)

            Text(L(
                "\(preview.candidateConvIds.count) idle session(s) exceed your limit of \(store.pruneKeepPerMount) per folder.",
                zh: "共有 \(preview.candidateConvIds.count) 个闲置会话超出「每目录保留 \(store.pruneKeepPerMount) 个」上限。"
            ))
                .font(.system(size: 12))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(2)

            Spacer()

            ConsoleActionButton(L("Dismiss", zh: "忽略"), style: .glass, compact: true) {
                store.prunePreview = nil
            }

            ConsoleActionButton(
                store.isPruning ? L("Deleting...", zh: "删除中...") : L("Delete Unused", zh: "确认清理"),
                icon: "trash.fill",
                style: .danger,
                compact: true,
                disabled: store.isPruning
            ) {
                store.applyPrune(convIds: nil)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(ConsolePalette.amber.opacity(0.11))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.amber.opacity(0.35), lineWidth: 1))
        )
    }

    private var emptyPoolCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 28))
                .foregroundStyle(ConsolePalette.textMuted)
            Text(L("No active Gemini sessions", zh: "暂无活跃 Gemini 会话"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)
            Text(L(
                "Sessions are created automatically when you run a task, or you can prepare one above.",
                zh: "当你派发任务时会自动创建会话，也可以通过上方「预热」提前创建。"
            ))
                .font(.system(size: 12))
                .foregroundStyle(ConsolePalette.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(36)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    private func mountGroupSection(mountDir: String, slots: [SlotRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(ConsolePathFormatter.tilde(mountDir), systemImage: "folder.fill")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                Spacer()
                Text(L("\(slots.count) session\(slots.count == 1 ? "" : "s")", zh: "\(slots.count) 个会话"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textMuted)
            }

            VStack(spacing: 8) {
                ForEach(slots, id: \.convId) { slot in
                    slotRow(slot)
                }
            }
        }
    }

    private func slotRow(_ slot: SlotRecord) -> some View {
        let tint = slot.status.tintColor
        let statusLabel = slot.status.displayLabel
        let linkedTask = slot.busyTaskId.flatMap { tid in
            store.tasks.first(where: { $0.taskId == tid })
        }
        let linkedTitle: String? = linkedTask.map { task in
            let raw = (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? task.convTitle!
                : task.briefText
            return ConsoleDisplayFormatter.cleanTitle(raw)
        }
        let lastOutcomeText: String? = {
            guard slot.status != .busy, slot.status != .needsAttention else { return nil }
            guard let rawOutcome = ConsoleDisplayFormatter.friendlyLastOutcome(slot.lastOutcome) else { return nil }
            if rawOutcome.caseInsensitiveCompare(statusLabel) == .orderedSame {
                return nil
            }
            return slot.status == .idle ? L("Last: \(rawOutcome)", zh: "上次：\(rawOutcome)") : rawOutcome
        }()

        return HStack(spacing: 12) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .shadow(color: tint.opacity(0.6), radius: 3)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(ConsoleDisplayFormatter.shortSessionLabel(slot.convId))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                        .help(slot.convId)

                    Text(statusLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint.opacity(0.14)))

                    if let lastOutcomeText {
                        Text(lastOutcomeText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(ConsolePalette.textMuted)
                    }
                }

                if let linkedTitle, !linkedTitle.isEmpty {
                    Text(linkedTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                HStack(spacing: 12) {
                    Text(L("\(slot.turns) / 15 turns", zh: "已复用 \(slot.turns) / 15 轮"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textSecondary)

                    if let reservedUntil = slot.reservedUntil {
                        Text(L("Kept for \(ConsoleDurationFormatter.remaining(until: reservedUntil))", zh: "保留窗口：\(ConsoleDurationFormatter.remaining(until: reservedUntil))"))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textMuted)
                    }

                    Text(L("Last used \(ConsoleDurationFormatter.shortTime(slot.lastUsedAt))", zh: "最近使用 \(ConsoleDurationFormatter.shortTime(slot.lastUsedAt))"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textMuted)
                }
            }

            Spacer()

            if let taskId = slot.busyTaskId {
                Button {
                    store.jumpToTask(taskId)
                } label: {
                    HStack(spacing: 4) {
                        Text(L("View Task", zh: "查看任务"))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ConsolePalette.cyanGlow.opacity(0.12)))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .buttonStyle(.plain)
            } else if slot.status != .busy && slot.status != .retired {
                ConsoleActionButton(L("Delete", zh: "删除"), icon: "trash", style: .danger, compact: true, disabled: store.isPruning) {
                    store.pendingDeleteSlot = slot
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }
}
