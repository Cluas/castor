import CastorProtocol
import SwiftUI

public struct TasksWorkbenchView: View {
    @ObservedObject public var store: ConsoleStore

    public init(store: ConsoleStore) {
        self.store = store
    }

    public var body: some View {
        let _ = store.appLanguage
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
            taskListHeader

            Rectangle()
                .fill(ConsolePalette.subtleDivider)
                .frame(height: 1)

            if store.filteredTasks.isEmpty {
                taskListEmptyState
            } else {
                taskListScrollView
            }
        }
    }

    private var taskListHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            taskListTitleBar
            taskFilterBar
            taskSearchBar
        }
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var taskListTitleBar: some View {
        HStack {
            Text(L("Tasks", zh: "任务"))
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
            .help(L("Refresh task list", zh: "刷新任务列表"))
        }
    }

    private var taskFilterBar: some View {
        let activeCount = store.tasks.filter { !$0.phase.isTerminal }.count
        let issuesCount = store.tasks.filter { $0.phase.isIssue }.count
        return HStack(spacing: 4) {
            ForEach(ConsoleStore.TaskFilter.allCases, id: \.self) { filter in
                let badgeCount: Int = {
                    switch filter {
                    case .active: return activeCount
                    case .issues: return issuesCount
                    case .all, .done: return 0
                    }
                }()
                taskFilterButton(filter, badgeCount: badgeCount)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.25))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
        )
    }

    private func taskFilterButton(_ filter: ConsoleStore.TaskFilter, badgeCount: Int) -> some View {
        let selected = store.taskFilter == filter
        let badgeColor: Color = filter == .issues ? ConsolePalette.coral : ConsolePalette.cyanGlow
        let labelColor: Color = selected ? .white : ConsolePalette.textSecondary
        let fillColor: Color = selected ? ConsolePalette.cyanGlow.opacity(0.20) : Color.white.opacity(0.001)
        let borderColor: Color = selected ? ConsolePalette.cyanGlow.opacity(0.45) : Color.white.opacity(0.001)

        return Button {
            store.taskFilter = filter
        } label: {
            HStack(spacing: 4) {
                Text(filter.label)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(badgeColor.opacity(0.16)))
                }
            }
            .font(.system(size: 11, weight: selected ? .semibold : .medium))
            .foregroundStyle(labelColor)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(fillColor)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: 0.75)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .buttonStyle(.plain)
    }

    private var taskSearchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(ConsolePalette.textMuted)
            TextField(L("Search tasks or folders", zh: "搜索任务或项目目录"), text: $store.searchQuery)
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

    private var taskListEmptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: 26))
                .foregroundStyle(ConsolePalette.textMuted)
            Text(store.tasks.isEmpty ? L("No tasks yet", zh: "暂无任务") : L("No matching tasks", zh: "无匹配任务"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ConsolePalette.textSecondary)
            Text(L(
                "Click + New Task to run Gemini in the background for any connected folder.",
                zh: "点击「新建任务」，即可在任意已授权目录中让 Gemini 后台执行。"
            ))
                .font(.system(size: 11.5))
                .foregroundStyle(ConsolePalette.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            ConsoleActionButton(L("New Task", zh: "新建任务"), icon: "plus", style: .primary, compact: true) {
                store.openNewTaskComposer()
            }
            Spacer()
        }
    }

    private var taskListScrollView: some View {
        ScrollView {
            LazyVStack(spacing: 7) {
                ForEach(store.filteredTasks, id: \.taskId) { task in
                    taskRow(task)
                }
            }
            .padding(10)
        }
    }

    private func taskRow(_ task: TaskRecord) -> some View {
        let selected = store.selectedTaskId == task.taskId
        let hovered = store.hoveredTaskId == task.taskId
        let tint = task.phase.badgeColor
        let titleText = ConsoleDisplayFormatter.cleanTitle(
            (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? task.convTitle!
                : task.briefText
        )
        let previewText = ConsoleDisplayFormatter.cleanPreview(
            summary: task.summary,
            briefText: task.briefText,
            titleText: titleText
        )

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

                if !previewText.isEmpty {
                    ConsoleInlineMarkdown.text(previewText, baseSize: 11, baseColor: ConsolePalette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                HStack(spacing: 6) {
                    Text(ConsolePathFormatter.shortName(task.projectDir))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.85))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ConsolePalette.cyanGlow.opacity(0.10)))

                    if task.ephemeral {
                        Text(L("Auto-clean", zh: "用完删除"))
                            .font(.system(size: 9.5, weight: .medium))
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
                    .fill(selected ? ConsolePalette.surfaceSelected : (hovered ? Color.white.opacity(0.065) : ConsolePalette.cardFill))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.cyanGlow.opacity(0.55) : (hovered ? Color.white.opacity(0.18) : ConsolePalette.cardBorder), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .buttonStyle(.plain)
        .onHover { isHovered in
            if isHovered {
                store.hoveredTaskId = task.taskId
            } else if store.hoveredTaskId == task.taskId {
                store.hoveredTaskId = nil
            }
        }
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
                Text(L("Select a task to view results", zh: "选择一个任务以查看执行结果"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text(L("Or start a new task directly from Castor.", zh: "或直接从 Castor 发起一个新的后台任务。"))
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textMuted)
                ConsoleActionButton(L("New Task", zh: "新建任务"), icon: "plus", style: .primary) {
                    store.openNewTaskComposer()
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailHeader(_ task: TaskRecord) -> some View {
        let headline = ConsoleDisplayFormatter.cleanTitle(
            (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? task.convTitle!
                : task.briefText
        )
        let mappedEvents = (store.selectedTaskDetail?.events ?? []).map(ConsoleDisplayFormatter.friendlyEvent)
        let visibleEventsCount = store.showTechnicalTimeline
            ? mappedEvents.count
            : mappedEvents.filter { !$0.isInternal }.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 8) {
                    ConsolePhaseBadge(phase: task.phase)

                    if task.ephemeral {
                        Text(L("Auto-clean", zh: "用完删除"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ConsolePalette.cyanGlow.opacity(0.11)))
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    if task.phase == .needsAttention {
                        ConsoleActionButton(L("Open Gemini", zh: "前往 Gemini 确认"), icon: "sparkles", style: .primary, compact: true) {
                            store.onboardingViewModel.openGeminiApp()
                        }
                    }

                    if !task.phase.isTerminal {
                        ConsoleActionButton(L("Cancel", zh: "取消"), icon: "stop.fill", style: .danger, compact: true) {
                            store.cancelSelectedTask()
                        }
                    } else {
                        ConsoleActionButton(L("Run Again", zh: "重新运行"), icon: "arrow.clockwise", style: .glass, compact: true) {
                            store.prefillRunAgain(from: task)
                        }
                    }

                    if let text = store.selectedTaskDetail?.resultText, !text.isEmpty {
                        ConsoleActionButton(
                            store.copiedTextFeedback == "output" ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"),
                            icon: store.copiedTextFeedback == "output" ? "checkmark" : "doc.on.doc",
                            style: .glass,
                            compact: true
                        ) {
                            store.copyText(ConsoleDisplayFormatter.cleanMarkdownResult(text), label: "output")
                        }
                    }

                    ConsoleActionButton(L("Open File", zh: "打开文件"), icon: "folder", style: .glass, compact: true) {
                        store.revealPath(task.resultPath)
                    }
                }
            }

            Text(headline)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Metadata + Detail Tab Switcher
            HStack(spacing: 10) {
                Label(ConsolePathFormatter.tilde(task.projectDir), systemImage: "folder.fill")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                    .help(task.projectDir)

                if let modelName = ConsoleDisplayFormatter.cleanModelName(task.model) {
                    Label(modelName, systemImage: "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Label(ConsoleDurationFormatter.elapsed(from: task.createdAt, to: task.finishedAt), systemImage: "clock")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textMuted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Button {
                    store.copyText(task.taskId, label: "taskId")
                } label: {
                    HStack(spacing: 4) {
                        Text(ConsoleDisplayFormatter.shortTaskLabel(task.taskId))
                            .lineLimit(1)
                        Image(systemName: store.copiedTextFeedback == "taskId" ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9))
                    }
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.05)))
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .buttonStyle(.plain)
                .help(L("Copy task ID (\(task.taskId))", zh: "复制任务 ID (\(task.taskId))"))

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    detailTabButton(.output, title: L("Result", zh: "结果"))
                    detailTabButton(.timeline, title: L("Activity (\(visibleEventsCount))", zh: "动态 (\(visibleEventsCount))"))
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
                if task.phase == .needsAttention {
                    HStack(spacing: 10) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(ConsolePalette.amber)

                        Text(L(
                            "Gemini is waiting for your confirmation in its window before continuing.",
                            zh: "Gemini 正在等待你在其窗口中确认操作后才能继续执行。"
                        ))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ConsolePalette.textPrimary)
                            .lineLimit(2)

                        Spacer()

                        ConsoleActionButton(L("Open Gemini", zh: "前往 Gemini 确认"), icon: "sparkles", style: .primary, compact: true) {
                            store.onboardingViewModel.openGeminiApp()
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ConsolePalette.amber.opacity(0.11))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.amber.opacity(0.35), lineWidth: 1))
                    )
                }

                if let err = task.error {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text(ConsoleDisplayFormatter.friendlyErrorTitle(err.code))
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundStyle(ConsolePalette.coral)

                        Text(err.message)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.90))
                            .textSelection(.enabled)

                        if let rem = err.remediation, !rem.isEmpty {
                            Text(L("Tip: \(rem)", zh: "建议：\(rem)"))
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
                        ConsoleInlineMarkdown.text(summary, baseSize: 12.5, baseWeight: .medium, baseColor: ConsolePalette.textPrimary)
                            .lineSpacing(3)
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
                    let cleanMarkdown = ConsoleDisplayFormatter.cleanMarkdownResult(resultText)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(L("Response", zh: "执行结果"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(ConsolePalette.textSecondary)

                            Spacer()

                            HStack(spacing: 3) {
                                Button {
                                    store.showRawOutput = false
                                } label: {
                                    Text(L("Formatted", zh: "排版"))
                                        .font(.system(size: 10, weight: !store.showRawOutput ? .semibold : .medium))
                                        .foregroundStyle(!store.showRawOutput ? .white : ConsolePalette.textSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(!store.showRawOutput ? ConsolePalette.cyanGlow.opacity(0.22) : Color.white.opacity(0.001))
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .buttonStyle(.plain)

                                Button {
                                    store.showRawOutput = true
                                } label: {
                                    Text(L("Raw", zh: "原文"))
                                        .font(.system(size: 10, weight: store.showRawOutput ? .semibold : .medium))
                                        .foregroundStyle(store.showRawOutput ? .white : ConsolePalette.textSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(store.showRawOutput ? ConsolePalette.cyanGlow.opacity(0.22) : Color.white.opacity(0.001))
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .buttonStyle(.plain)
                            }
                            .padding(2)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.black.opacity(0.30))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                            )
                        }

                        if store.showRawOutput {
                            Text(resultText)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.90))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ConsoleMarkdownView(
                                markdown: cleanMarkdown,
                                copiedCodeKey: store.copiedTextFeedback,
                                onCopyCode: { code, key in
                                    store.copyText(code, label: key)
                                    store.showToast(L("Code snippet copied", zh: "代码片段已复制"))
                                }
                            )
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.black.opacity(0.30))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                    )
                } else if !task.phase.isTerminal {
                    runningProgressCard(task)
                } else {
                    Text(L("No detailed response was saved for this task.", zh: "该任务未保存详细输出正文。"))
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .padding(14)
                }

                // Task prompt callout (collapsible when long so result stays front-and-center)
                VStack(alignment: .leading, spacing: 6) {
                    if isLongBrief {
                        Button {
                            store.isBriefExpanded.toggle()
                        } label: {
                            HStack {
                                Text(L("Prompt", zh: "任务说明"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(ConsolePalette.textSecondary)
                                Spacer()
                                HStack(spacing: 4) {
                                    Text(store.isBriefExpanded ? L("Collapse", zh: "收起") : L("Show full prompt", zh: "展开完整说明"))
                                    Image(systemName: store.isBriefExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9))
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(ConsolePalette.cyanGlow)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                    } else {
                        Text(L("Prompt", zh: "任务说明"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }

                    if isLongBrief && !store.isBriefExpanded {
                        ConsoleInlineMarkdown.text(task.briefText, baseSize: 12, baseColor: ConsolePalette.textSecondary)
                            .lineLimit(3)
                            .textSelection(.enabled)
                    } else {
                        ConsoleMarkdownView(
                            markdown: task.briefText,
                            compact: true,
                            copiedCodeKey: store.copiedTextFeedback,
                            onCopyCode: { code, key in
                                store.copyText(code, label: key)
                                store.showToast(L("Code snippet copied", zh: "代码片段已复制"))
                            }
                        )
                    }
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

    private func runningProgressCard(_ task: TaskRecord) -> some View {
        let rawEvents = store.selectedTaskDetail?.events ?? []
        let progressEvents = rawEvents.filter { ev in
            let t = ev.eventType.lowercased()
            return t == "ctp.progress" || t == "ctp.milestone" || t == "ctp.blocked"
        }
        let latestPct: Int? = progressEvents
            .compactMap { $0.payload?["pct"]?.intValue.map(Int.init) }
            .last
        let headline: String = {
            if let summary = task.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                return ConsoleDisplayFormatter.cleanTitle(summary)
            }
            return L(
                "Gemini is working (\(task.phase.displayLabel.lowercased()))… Results appear here automatically.",
                zh: "Gemini 正在后台处理（\(task.phase.displayLabel)）…完成后结果将自动显示在此处。"
            )
        }()
        let recentVisible = rawEvents
            .map(ConsoleDisplayFormatter.friendlyEvent)
            .filter { !$0.isInternal }
            .suffix(3)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)

                Text(headline)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(2)

                Spacer(minLength: 8)

                if let latestPct {
                    Text("\(latestPct)%")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow)
                }
            }

            if let latestPct {
                ProgressView(value: Double(max(0, min(100, latestPct))), total: 100.0)
                    .progressViewStyle(.linear)
                    .tint(ConsolePalette.cyanGlow)
            }

            if !recentVisible.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(recentVisible.enumerated()), id: \.offset) { _, ev in
                        HStack(spacing: 8) {
                            Text(ConsoleDurationFormatter.shortTime(ev.ts))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textMuted)
                                .frame(width: 56, alignment: .leading)

                            Text(ev.badge)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ev.tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ev.tint.opacity(0.12)))

                            Text(ev.message)
                                .font(.system(size: 11.5))
                                .foregroundStyle(ConsolePalette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    private var timelineBody: some View {
        let allMapped = (store.selectedTaskDetail?.events ?? []).map(ConsoleDisplayFormatter.friendlyEvent)
        let hiddenCount = allMapped.filter { $0.isInternal }.count
        let visibleEvents = store.showTechnicalTimeline ? allMapped : allMapped.filter { !$0.isInternal }

        return ScrollView {
            if visibleEvents.isEmpty && hiddenCount == 0 {
                VStack(spacing: 8) {
                    Text(L("No activity recorded yet", zh: "暂无活动记录"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(30)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(visibleEvents.enumerated()), id: \.offset) { _, event in
                        HStack(alignment: .top, spacing: 12) {
                            Text(ConsoleDurationFormatter.shortTime(event.ts))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textMuted)
                                .frame(width: 62, alignment: .leading)

                            Text(event.badge)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(event.tint)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(event.tint.opacity(0.12)))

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

                    if hiddenCount > 0 {
                        Button {
                            store.showTechnicalTimeline.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: store.showTechnicalTimeline ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5))
                                Text(store.showTechnicalTimeline
                                     ? L("Hide internal steps", zh: "隐藏内部同步步骤")
                                     : L("Show \(hiddenCount) internal step\(hiddenCount == 1 ? "" : "s")", zh: "展开 \(hiddenCount) 条内部同步步骤"))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ConsolePalette.textMuted)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.001)))
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
        }
    }

    // MARK: - Adaptive Guide / Follow-up Composer Bar

    @ViewBuilder
    private func detailComposerBar(_ task: TaskRecord) -> some View {
        let isRunning = !task.phase.isTerminal
        let canFollowup = task.phase.isTerminal && task.convId != nil && !task.ephemeral

        if isRunning || canFollowup {
            HStack(spacing: 10) {
                Text(isRunning ? L("Guide", zh: "实时纠偏") : L("Follow-up", zh: "继续追问"))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isRunning ? ConsolePalette.amber : ConsolePalette.cyanGlow)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill((isRunning ? ConsolePalette.amber : ConsolePalette.cyanGlow).opacity(0.14))
                    )

                TextField(
                    isRunning
                        ? L("Send guidance while Gemini is working…", zh: "在 Gemini 执行期间发送纠偏或补充指令…")
                        : L("Ask a follow-up question in this chat…", zh: "在当前会话中继续追问…"),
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
                    store.isSendingComposer ? L("Sending...", zh: "发送中...") : L("Send", zh: "发送"),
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
                     ? L("Gemini chat was automatically cleaned up after finishing.", zh: "任务完成后已自动删除对应的 Gemini 临时会话。")
                     : L("This task has finished. Run it again to start a fresh chat.", zh: "该任务已结束，点击「重新运行」可发起新会话。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textMuted)
                Spacer()
                ConsoleActionButton(L("Run Again", zh: "重新运行"), icon: "arrow.clockwise", style: .glass, compact: true) {
                    store.prefillRunAgain(from: task)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.black.opacity(0.18))
        }
    }
}
