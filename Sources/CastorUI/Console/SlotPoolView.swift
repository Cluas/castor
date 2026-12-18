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
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Gemini Sessions")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text("Manage reusable background chats, prepare sessions in advance, and clear unused history.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }

            Spacer()

            ConsoleActionButton("Refresh", icon: "arrow.clockwise", style: .glass, compact: true) {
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
                title: "Active Account",
                value: store.profileDisplayName,
                icon: "person.crop.circle.fill",
                tint: ConsolePalette.indigoGlow
            )
            poolStatCard(
                title: "Sessions",
                value: "\(slots.count) Total",
                icon: "square.stack.3d.up.fill",
                tint: ConsolePalette.cyanGlow
            )
            poolStatCard(
                title: "Status",
                value: "\(idleCount) Ready · \(busyCount) Working",
                icon: "bolt.circle.fill",
                tint: ConsolePalette.emerald
            )
            poolStatCard(
                title: "Attention",
                value: attentionCount == 0 ? "All Clear" : "\(attentionCount) Flagged",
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
        HStack(spacing: 12) {
            // Prepare Slot Card
            HStack(spacing: 8) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.cyanGlow)

                Text("Prepare:")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)

                Menu {
                    if store.availableConnectedFolders.isEmpty {
                        Button("No connected folders") {}
                    } else {
                        ForEach(store.availableConnectedFolders, id: \.self) { folder in
                            Button(ConsolePathFormatter.tilde(folder)) {
                                store.prepareDir = folder
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(store.prepareDir.isEmpty ? "Choose Folder" : ConsolePathFormatter.tilde(store.prepareDir))
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                    }
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.black.opacity(0.32))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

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
                    store.isPreparingSlot ? "Creating..." : "Create",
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

            // Clean Up Card
            HStack(spacing: 8) {
                Text("Keep per folder:")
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
                    store.isPruning ? "Checking..." : "Clean Up",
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

            Spacer()
        }
    }

    private func prunePreviewBanner(_ preview: PoolPruneResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(ConsolePalette.amber)

            Text("\(preview.candidateConvIds.count) idle session(s) exceed your limit of \(store.pruneKeepPerMount) per folder.")
                .font(.system(size: 12))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(2)

            Spacer()

            ConsoleActionButton("Dismiss", style: .glass, compact: true) {
                store.prunePreview = nil
            }

            ConsoleActionButton(
                store.isPruning ? "Deleting..." : "Delete Unused",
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
            Text("No active Gemini sessions")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)
            Text("Sessions are created automatically when you run a task, or you can prepare one above.")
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
                Text("\(slots.count) session\(slots.count == 1 ? "" : "s")")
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

                    Text(slot.status.displayLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint.opacity(0.14)))

                    if let outcome = ConsoleDisplayFormatter.friendlyLastOutcome(slot.lastOutcome) {
                        Text(outcome)
                            .font(.system(size: 10.5))
                            .foregroundStyle(ConsolePalette.textMuted)
                    }
                }

                HStack(spacing: 12) {
                    Text("\(slot.turns) / 15 turns")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textSecondary)

                    if let reservedUntil = slot.reservedUntil {
                        Text("Kept for \(ConsoleDurationFormatter.remaining(until: reservedUntil))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textMuted)
                    }

                    Text("Last used \(ConsoleDurationFormatter.shortTime(slot.lastUsedAt))")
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
                        Text("View Task")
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
                ConsoleActionButton("Delete", icon: "trash", style: .danger, compact: true, disabled: store.isPruning) {
                    store.applyPrune(convIds: [slot.convId])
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
