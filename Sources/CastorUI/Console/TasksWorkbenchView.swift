import CastorProtocol
import SwiftUI

public struct TasksWorkbenchView: View {
    @ObservedObject public var store: ConsoleStore

    public init(store: ConsoleStore) {
        self.store = store
    }

    public var body: some View {
        HStack(spacing: 0) {
            taskListPane
                .frame(width: 312)

            Rectangle()
                .fill(ConsolePalette.subtleDivider)
                .frame(width: 1)

            taskDetailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Left Task List Pane

    private var taskListPane: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Tasks")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(ConsolePalette.textPrimary)

                    Spacer()

                    Button {
                        if !store.isSnapshot {
                            Task { @MainActor in
                                await store.refreshAll(quiet: false)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textSecondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.white.opacity(0.07)))
                            .contentShape(Circle())
                    }
                    .contentShape(Circle())
                    .buttonStyle(.plain)
                    .help("Refresh task list")
                }

                // Filter segmented strip
                HStack(spacing: 4) {
                    ForEach(ConsoleStore.TaskFilter.allCases, id: \.self) { filter in
                        let selected = store.taskFilter == filter
                        Button {
                            store.taskFilter = filter
                        } label: {
                            Text(filter.label)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : ConsolePalette.textSecondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? ConsolePalette.cyanGlow.opacity(0.20) : Color.white.opacity(0.001))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(selected ? ConsolePalette.cyanGlow.opacity(0.45) : Color.white.opacity(0.001), lineWidth: 0.75)
                                        )
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.black.opacity(0.25))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )

                // Search bar
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textMuted)
                    TextField("Search brief, task id, or folder", text: $store.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    if !store.searchQuery.isEmpty {
                        Button {
                            store.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(ConsolePalette.textMuted)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.25))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Rectangle()
                .fill(ConsolePalette.subtleDivider)
                .frame(height: 1)

            if store.filteredTasks.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "tray")
                        .font(.system(size: 26))
                        .foregroundStyle(ConsolePalette.textMuted)
                    Text(store.tasks.isEmpty ? "No tasks dispatched yet" : "No matching tasks")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    Text("Click + New Task to run a Gemini worker in any connected workspace.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    ConsoleActionButton("Dispatch First Task", icon: "plus", style: .primary, compact: true) {
                        store.openNewTaskComposer()
                    }
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(store.filteredTasks, id: \.taskId) { task in
                            taskRow(task)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func taskRow(_ task: TaskRecord) -> some View {
        let selected = store.selectedTaskId == task.taskId
        let tint = task.phase.badgeColor
        let titleText = (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? task.convTitle!
            : task.briefText

        return Button {
            store.selectTask(task.taskId)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(tint)
                        .frame(width: 7, height: 7)
                        .shadow(color: tint.opacity(0.6), radius: 3)

                    Text(titleText)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(ConsoleDurationFormatter.elapsed(from: task.createdAt, to: task.finishedAt))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textMuted)
                }

                Text(task.briefText)
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Text(ConsolePathFormatter.shortName(task.projectDir))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.85))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ConsolePalette.cyanGlow.opacity(0.10)))

                    if task.ephemeral {
                        Text("ephemeral")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.06)))
                    }

                    Spacer()

                    Text(task.phase.displayLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? ConsolePalette.surfaceSelected : ConsolePalette.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.cyanGlow.opacity(0.55) : ConsolePalette.cardBorder, lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .buttonStyle(.plain)
    }

    // MARK: - Right Task Detail Pane

    @ViewBuilder
    private var taskDetailPane: some View {
        if let task = store.selectedTaskRecord {
            VStack(spacing: 0) {
                detailHeader(task)

                Rectangle()
                    .fill(ConsolePalette.subtleDivider)
                    .frame(height: 1)

                detailBody(task)

                Rectangle()
                    .fill(ConsolePalette.subtleDivider)
                    .frame(height: 1)

                detailComposerBar(task)
            }
        } else {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 34))
                    .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.75))
                Text("Select a task to inspect output & events")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text("Or launch a new task directly from Castor Console.")
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textMuted)
                ConsoleActionButton("New Task", icon: "plus", style: .primary) {
                    store.openNewTaskComposer()
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailHeader(_ task: TaskRecord) -> some View {
        let headline = (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? task.convTitle!
            : task.briefText
        let eventsCount = store.selectedTaskDetail?.events.count ?? 0

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        ConsolePhaseBadge(phase: task.phase)

                        Button {
                            store.copyText(task.taskId, label: "taskId")
                        } label: {
                            HStack(spacing: 4) {
                                Text(task.taskId)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: store.copiedTextFeedback == "taskId" ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 9))
                            }
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.06)))
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help("Copy task ID")

                        if task.ephemeral {
                            Text("ephemeral")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.9))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ConsolePalette.cyanGlow.opacity(0.11)))
                        }
                    }

                    Text(headline)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                        .lineLimit(2)
                }

                Spacer()

                HStack(spacing: 8) {
                    if !task.phase.isTerminal {
                        ConsoleActionButton("Cancel", icon: "stop.fill", style: .danger, compact: true) {
                            store.cancelSelectedTask()
                        }
                    } else {
                        ConsoleActionButton("Run Again", icon: "arrow.clockwise", style: .glass, compact: true) {
                            store.prefillRunAgain(from: task)
                        }
                    }

                    if let text = store.selectedTaskDetail?.resultText, !text.isEmpty {
                        ConsoleActionButton(
                            store.copiedTextFeedback == "output" ? "Copied" : "Copy",
                            icon: store.copiedTextFeedback == "output" ? "checkmark" : "doc.on.doc",
                            style: .glass,
                            compact: true
                        ) {
                            store.copyText(text, label: "output")
                        }
                    }

                    ConsoleActionButton("Result File", icon: "folder", style: .glass, compact: true) {
                        store.revealPath(task.resultPath)
                    }
                }
            }

            // Metadata + Detail Tab Switcher
            HStack(spacing: 12) {
                Label(ConsolePathFormatter.tilde(task.projectDir), systemImage: "folder.fill")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let convId = task.convId {
                    Label(convId, systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Label(ConsoleDurationFormatter.elapsed(from: task.createdAt, to: task.finishedAt), systemImage: "clock")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    detailTabButton(.output, title: "Output")
                    detailTabButton(.timeline, title: "Timeline (\(eventsCount))")
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.26))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private func detailTabButton(_ tab: ConsoleStore.DetailTab, title: String) -> some View {
        let active = store.selectedDetailTab == tab
        return Button {
            store.selectedDetailTab = tab
        } label: {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .white : ConsolePalette.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? ConsolePalette.cyanGlow.opacity(0.20) : Color.white.opacity(0.001))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func detailBody(_ task: TaskRecord) -> some View {
        if store.selectedDetailTab == .timeline {
            timelineBody
        } else {
            outputBody(task)
        }
    }

    private func outputBody(_ task: TaskRecord) -> some View {
        let isLongBrief = task.briefText.count > 180 || task.briefText.contains("\n")
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let err = task.error {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("Error [\(err.code.rawValue)]")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundStyle(ConsolePalette.coral)

                        Text(err.message)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.90))
                            .textSelection(.enabled)

                        if let rem = err.remediation, !rem.isEmpty {
                            Text("Remediation: \(rem)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(ConsolePalette.amber)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(ConsolePalette.coral.opacity(0.12))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.coral.opacity(0.35), lineWidth: 1))
                    )
                }

                if let summary = task.summary, !summary.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.cyanGlow)
                            .padding(.top, 2)
                        Text(summary)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(ConsolePalette.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ConsolePalette.cyanGlow.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.cyanGlow.opacity(0.24), lineWidth: 1))
                    )
                }

                if let resultText = store.selectedTaskDetail?.resultText,
                   !resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("WORKER OUTPUT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(ConsolePalette.textMuted)
                        Text(resultText)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.90))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.black.opacity(0.30))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                    )
                } else if !task.phase.isTerminal {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Worker is executing in Gemini.app (\(task.phase.displayLabel))… Live updates stream automatically.")
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(ConsolePalette.cardFill)
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                    )
                } else {
                    Text("No markdown result file recorded for this task.")
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .padding(14)
                }

                // Dispatched brief callout (collapsible when long so output stays front-and-center)
                VStack(alignment: .leading, spacing: 6) {
                    if isLongBrief {
                        Button {
                            store.isBriefExpanded.toggle()
                        } label: {
                            HStack {
                                Text("DISPATCHED BRIEF")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(ConsolePalette.textMuted)
                                Spacer()
                                HStack(spacing: 4) {
                                    Text(store.isBriefExpanded ? "Collapse" : "Expand")
                                    Image(systemName: store.isBriefExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9))
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(ConsolePalette.cyanGlow)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("DISPATCHED BRIEF")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(ConsolePalette.textMuted)
                    }

                    Text(task.briefText)
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textSecondary)
                        .lineLimit((isLongBrief && !store.isBriefExpanded) ? 3 : nil)
                        .textSelection(.enabled)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(ConsolePalette.cardFill)
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                )
            }
            .padding(20)
        }
    }

    private var timelineBody: some View {
        let events = store.selectedTaskDetail?.events ?? []
        return ScrollView {
            if events.isEmpty {
                VStack(spacing: 8) {
                    Text("No timeline events recorded yet")
                        .font(.system(size: 12.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(30)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                        HStack(alignment: .top, spacing: 12) {
                            Text(ConsoleDurationFormatter.shortTime(event.ts))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textMuted)
                                .frame(width: 62, alignment: .leading)

                            Text(event.eventType)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ConsolePalette.cyanGlow)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ConsolePalette.cyanGlow.opacity(0.12)))

                            Text(event.message)
                                .font(.system(size: 12))
                                .foregroundStyle(ConsolePalette.textPrimary)
                                .textSelection(.enabled)

                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(ConsolePalette.cardFill)
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                        )
                    }
                }
                .padding(20)
            }
        }
    }

    // MARK: - Adaptive Steer / Follow-up Composer Bar

    @ViewBuilder
    private func detailComposerBar(_ task: TaskRecord) -> some View {
        let isRunning = !task.phase.isTerminal
        let canFollowup = task.phase.isTerminal && task.convId != nil && !task.ephemeral

        if isRunning || canFollowup {
            HStack(spacing: 10) {
                Text(isRunning ? "STEER" : "FOLLOW-UP")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(isRunning ? ConsolePalette.amber : ConsolePalette.cyanGlow)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill((isRunning ? ConsolePalette.amber : ConsolePalette.cyanGlow).opacity(0.14))
                    )

                TextField(
                    isRunning
                        ? "Send mid-run steering guidance to the active worker..."
                        : "Send a follow-up prompt in conversation \(task.convId ?? "")...",
                    text: $store.composerText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(ConsolePalette.textPrimary)
                .onSubmit {
                    store.sendComposerAction()
                }

                let canSend = !store.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.isSendingComposer
                ConsoleActionButton(
                    store.isSendingComposer ? "Sending..." : (isRunning ? "Steer" : "Follow-up"),
                    icon: "paperplane.fill",
                    style: .primary,
                    compact: true,
                    disabled: !canSend
                ) {
                    store.sendComposerAction()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.black.opacity(0.22))
        } else {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textMuted)
                Text(task.ephemeral
                     ? "Conversation was auto-cleaned on finish (--ephemeral)."
                     : "Task has finished without an active reusable conversation slot.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textMuted)
                Spacer()
                ConsoleActionButton("Run Again", icon: "arrow.clockwise", style: .glass, compact: true) {
                    store.prefillRunAgain(from: task)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.black.opacity(0.18))
        }
    }
}
