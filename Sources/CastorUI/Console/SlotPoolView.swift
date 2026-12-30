import CastorProtocol
import SwiftUI

internal struct SlotPoolView: View {
    @ObservedObject var store: ConsoleStore

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        let slots = store.poolStatus?.slots ?? []
        let readyCount = slots.filter { $0.status == .idle }.count
        let busyCount = slots.filter { $0.status == .busy || $0.status == .needsAttention }.count

        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                // Magpie header bar
                HStack(spacing: 10) {
                    Text(L("SESSIONS", zh: "会话池"))
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(ConsolePalette.textSecondary)

                    Circle()
                        .fill(busyCount > 0 ? ConsolePalette.accent : ConsolePalette.success)
                        .frame(width: 6.5, height: 6.5)

                    Text(
                        slots.isEmpty
                            ? L("no warm sessions", zh: "暂无预热会话")
                            : L("\(readyCount) ready · \(busyCount) active · \(slots.count) total", zh: "\(readyCount) 空闲 · \(busyCount) 运行中 · 共 \(slots.count) 个")
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textMuted)

                    Spacer()

                    Button {
                        store.showPreparePopover.toggle()
                    } label: {
                        ConsoleFlatMenuChip(
                            icon: "plus",
                            label: store.isPreparingSlot ? L("Preparing…", zh: "预热中…") : L("Prepare", zh: "预热"),
                            hasChevron: false
                        )
                    }
                    .buttonStyle(ConsolePressButtonStyle())
                    .popover(isPresented: $store.showPreparePopover, arrowEdge: .bottom) {
                        preparePopoverContent
                    }

                    Menu {
                        Section(L("Keep Latest per Folder", zh: "每个目录保留最新会话数")) {
                            ForEach([1, 2, 3, 5], id: \.self) { keep in
                                Button {
                                    store.pruneKeepPerMount = keep
                                } label: {
                                    if store.pruneKeepPerMount == keep {
                                        Label(L("Keep \(keep)", zh: "保留 \(keep) 个"), systemImage: "checkmark")
                                    } else {
                                        Text(L("Keep \(keep)", zh: "保留 \(keep) 个"))
                                    }
                                }
                            }
                        }
                        Divider()
                        Button(L("Preview Cleanable Sessions", zh: "预览可清理会话")) {
                            store.previewPrune()
                        }
                        Button(L("Clean Old Sessions Now", zh: "立即清理旧会话")) {
                            store.applyPrune(convIds: nil)
                        }
                    } label: {
                        ConsoleFlatMenuChip(
                            icon: "sparkles",
                            label: store.isPruning ? L("Cleaning…", zh: "清理中…") : L("Clean Up", zh: "清理"),
                            hasChevron: true
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                if let preview = store.prunePreview, !preview.candidateConvIds.isEmpty {
                    prunePreviewBanner(preview)
                }

                VStack(spacing: 0) {
                    if slots.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 26, weight: .light))
                                .foregroundStyle(ConsolePalette.textMuted)
                            Text(L("No warm sessions yet", zh: "暂无预热会话"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(ConsolePalette.textPrimary)
                            Text(
                                L(
                                    "Castor automatically spins up and reuses Gemini sessions as tasks run, or you can warm one ahead of time.",
                                    zh: "Castor 会在派发任务时自动创建并复用 Gemini 会话，也可以点击右上角「+ 预热」提前准备。"
                                )
                            )
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 52)
                    } else {
                        ForEach(Array(slots.enumerated()), id: \.element.convId) { idx, slot in
                            slotRow(slot)
                            if idx + 1 < slots.count {
                                ConsoleHairline()
                                    .padding(.leading, 44)
                            }
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(ConsolePalette.elevatedSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                        )
                )
            }
            .frame(maxWidth: 900, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(ConsolePalette.detailCanvas)
        .alert(
            L("Delete Session?", zh: "确认清理该会话？"),
            isPresented: Binding(
                get: { store.pendingDeleteSlot != nil },
                set: { if !$0 { store.pendingDeleteSlot = nil } }
            ),
            presenting: store.pendingDeleteSlot
        ) { slot in
            Button(L("Cancel", zh: "取消"), role: .cancel) {
                store.pendingDeleteSlot = nil
            }
            Button(L("Delete", zh: "删除"), role: .destructive) {
                store.applyPrune(convIds: [slot.convId])
                store.pendingDeleteSlot = nil
            }
        } message: { slot in
            Text(
                L(
                    "Remove \(ConsoleDisplayFormatter.shortSessionLabel(slot.convId)) from Gemini to free workspace memory.",
                    zh: "将从 Gemini 中移除 \(ConsoleDisplayFormatter.shortSessionLabel(slot.convId))，释放会话内存。"
                )
            )
        }
    }

    private var preparePopoverContent: some View {
        let folders = store.availableConnectedFolders
        let effectiveDir = store.prepareDir.isEmpty ? (folders.first ?? "") : store.prepareDir

        return VStack(alignment: .leading, spacing: 10) {
            Text(L("Warm Gemini Session", zh: "预热 Gemini 会话"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)

            VStack(alignment: .leading, spacing: 4) {
                Text(L("Folder", zh: "目标目录"))
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)

                if folders.isEmpty {
                    TextField("~/code/project", text: $store.prepareDir)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                } else {
                    Menu {
                        ForEach(folders, id: \.self) { folder in
                            Button(ConsolePathFormatter.tilde(folder)) {
                                store.prepareDir = folder
                            }
                        }
                    } label: {
                        ConsoleFlatMenuChip(
                            icon: "folder",
                            label: effectiveDir.isEmpty ? L("Choose folder", zh: "选择目录") : ConsolePathFormatter.shortName(effectiveDir),
                            hasChevron: true
                        )
                    }
                    .menuStyle(.borderlessButton)
                }
            }

            HStack {
                Text(L("Count", zh: "数量"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer()
                Stepper("\(store.prepareCount)", value: $store.prepareCount, in: 1...3)
                    .font(.system(size: 12, design: .monospaced))
                    .fixedSize()
            }

            HStack(spacing: 8) {
                Spacer()
                ConsoleActionButton(L("Cancel", zh: "取消"), style: .secondary, compact: true) {
                    store.showPreparePopover = false
                }
                ConsoleActionButton(
                    L("Prepare", zh: "开始预热"),
                    style: .primary,
                    compact: true,
                    disabled: effectiveDir.isEmpty || store.isPreparingSlot
                ) {
                    if store.prepareDir.isEmpty {
                        store.prepareDir = effectiveDir
                    }
                    store.showPreparePopover = false
                    store.prepareSlots()
                }
            }
        }
        .padding(14)
        .frame(width: 260)
        .background(ConsolePopoverBackdrop(isSnapshot: store.isSnapshot))
    }

    private func prunePreviewBanner(_ preview: PoolPruneResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(ConsolePalette.accent)
            Text(
                L(
                    "\(preview.candidateConvIds.count) idle session(s) can be cleaned (keeping \(store.pruneKeepPerMount) per folder).",
                    zh: "有 \(preview.candidateConvIds.count) 个空闲会话可清理（每个目录保留 \(store.pruneKeepPerMount) 个）。"
                )
            )
            .font(.system(size: 12))
            .foregroundStyle(ConsolePalette.textPrimary)
            Spacer()
            ConsoleActionButton(L("Clean Now", zh: "立即清理"), style: .secondary, compact: true, disabled: store.isPruning) {
                store.applyPrune(convIds: nil)
            }
            Button {
                store.prunePreview = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ConsolePalette.subsurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(ConsolePalette.hairline, lineWidth: 0.5)
                )
        )
    }

    private func slotRow(_ slot: SlotRecord) -> some View {
        let folderName = ConsolePathFormatter.shortName(slot.mountDir)
        let folderTilde = ConsolePathFormatter.tilde(slot.mountDir)
        let sessionLabel = ConsoleDisplayFormatter.shortSessionLabel(slot.convId)
        let outcome = ConsoleDisplayFormatter.friendlyLastOutcome(slot.lastOutcome)
        let acctInfo = store.accountsList?.accounts.first(where: { $0.alias == slot.accountAlias })
        let subParts: [String] = {
            var parts = [folderName, slot.status.displayLabel]
            if !slot.accountAlias.isEmpty {
                parts.append(store.displayName(for: slot.accountAlias))
            }
            if let outcome, !outcome.isEmpty, outcome != slot.status.displayLabel {
                parts.append(outcome)
            }
            return parts
        }()

        return HStack(spacing: 12) {
            ConsoleSlotStatusIcon(status: slot.status, size: 14)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(sessionLabel)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .help(slot.convId)

                Text(subParts.joined(separator: " · "))
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
                    .help(folderTilde)
            }

            Spacer(minLength: 12)

            if let acctInfo {
                ConsoleAccountMonogram(
                    label: store.displayName(for: acctInfo.alias),
                    status: "ready",
                    size: 18,
                    avatarPath: acctInfo.avatarPath,
                    colorSeed: acctInfo.alias
                )
            }

            ConsoleQuotaBar(value: slot.turns, limit: 12)
                .help(L("\(slot.turns) / 12 context turns used", zh: "已使用 \(slot.turns) / 12 轮上下文"))

            Text(ConsoleDurationFormatter.elapsed(from: slot.lastUsedAt, to: nil))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ConsolePalette.textMuted)
                .monospacedDigit()
                .frame(width: 56, alignment: .trailing)

            ConsoleToolbarIconButton(
                systemName: "trash",
                help: slot.status == .busy
                    ? L("Cannot delete while running", zh: "运行中无法删除")
                    : L("Delete Session", zh: "清理此会话"),
                tint: ConsolePalette.textMuted,
                disabled: slot.status == .busy
            ) {
                store.pendingDeleteSlot = slot
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
