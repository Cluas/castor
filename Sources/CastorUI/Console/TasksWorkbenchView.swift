import AppKit
import CastorProtocol
import SwiftUI

internal struct TasksWorkbenchView: View {
    @ObservedObject var store: ConsoleStore
    @ObservedObject var draft: NewTaskDraft
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var inlinePromptFocused: Bool
    @Namespace private var railNamespace

    init(store: ConsoleStore) {
        self.store = store
        self.draft = store.newTaskDraft
    }

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        HStack(spacing: 0) {
            leftThreadRail
                .frame(width: 248)

            ConsoleHairline(vertical: true)

            rightDetailOrComposer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(ConsolePalette.detailCanvas)
    }

    // MARK: - T3 Left Project-Grouped Thread Rail (268pt)

    private struct ProjectThreadGroup {
        let projectDir: String
        let projectName: String
        let tasks: [TaskRecord]
    }

    private func groupedTasks(_ list: [TaskRecord]) -> [ProjectThreadGroup] {
        var order: [String] = []
        var buckets: [String: [TaskRecord]] = [:]
        for task in list {
            let key = task.projectDir.isEmpty ? task.mountDir : task.projectDir
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = [task]
            } else {
                buckets[key]?.append(task)
            }
        }
        return order.map { key in
            ProjectThreadGroup(
                projectDir: key,
                projectName: ConsolePathFormatter.shortName(key),
                tasks: buckets[key] ?? []
            )
        }
    }

    private var leftThreadRail: some View {
        let filtered = store.filteredTasks
        let groups = groupedTasks(filtered)
        let hasMultiAccounts = (store.accountsList?.accounts.count ?? 0) > 1
        let hasAnyTasks = !store.tasks.isEmpty

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConsolePalette.textMuted)

                    TextField(L("Search threads…", zh: "搜索线程…"), text: $store.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))

                    if !store.searchQuery.isEmpty {
                        Button {
                            store.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(ConsolePalette.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 27)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(ConsolePalette.subsurface.opacity(0.8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(ConsolePalette.hairline, lineWidth: 0.5)
                        )
                )

                Menu {
                    ForEach(ConsoleStore.TaskFilter.allCases, id: \.self) { filter in
                        Button {
                            store.taskFilter = filter
                        } label: {
                            if store.taskFilter == filter {
                                Label(filter.label, systemImage: "checkmark")
                            } else {
                                Text(filter.label)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(store.taskFilter == .all ? ConsolePalette.textSecondary : ConsolePalette.accent)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L("Filter threads", zh: "筛选任务状态"))

                ConsoleToolbarIconButton(
                    systemName: "square.and.pencil",
                    help: L("New Task (⌘N)", zh: "新建任务 (⌘N)"),
                    tint: ConsolePalette.textPrimary
                ) {
                    store.openNewTaskComposer()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)

            ConsoleHairline()

            if !hasAnyTasks && store.searchQuery.isEmpty {
                connectedWorkspacesList
            } else if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(L("No matching threads", zh: "没有符合条件的线程"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    if store.taskFilter != .all || !store.searchQuery.isEmpty {
                        ConsoleActionButton(L("Show All", zh: "显示全部"), style: .secondary, compact: true) {
                            store.taskFilter = .all
                            store.searchQuery = ""
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(groups, id: \.projectDir) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    projectBadge(group.projectName)
                                    Text(group.projectName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(ConsolePalette.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(group.tasks.count)")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(ConsolePalette.textMuted)
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 8)
                                .padding(.bottom, 2)

                                ForEach(group.tasks, id: \.taskId) { task in
                                    threadRow(task)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
            }

            if hasAnyTasks || hasMultiAccounts {
                ConsoleHairline()
                HStack(spacing: 6) {
                    Text(
                        hasAnyTasks
                            ? L("\(filtered.count) threads", zh: "\(filtered.count) 条线程")
                            : L("Ready to dispatch", zh: "就绪")
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textMuted)

                    Spacer()

                    if hasMultiAccounts {
                        Button {
                            store.showAllAccountsTasks.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: store.showAllAccountsTasks ? "person.2" : "person")
                                    .font(.system(size: 10.5))
                                Text(store.showAllAccountsTasks ? L("All Accounts", zh: "全部账号") : L("Active Only", zh: "仅当前账号"))
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(store.showAllAccountsTasks ? ConsolePalette.accent : ConsolePalette.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
            }
        }
        .background(ConsolePalette.listCanvas)
    }

    private var connectedWorkspacesList: some View {
        let folders = store.availableConnectedFolders
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("WORKSPACES", zh: "已连接工作区"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textMuted)
                    .tracking(0.5)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)

                if folders.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Connect a project folder or choose one directly when composing.", zh: "可先连接 Gemini 工作目录，或在右侧直接选择项目目录发起任务。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(ConsolePalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ConsoleActionButton(L("Choose Folder…", zh: "选择目录…"), icon: "folder.badge.plus", style: .secondary, compact: true) {
                            store.openNewTaskComposer()
                            store.chooseDirectoryWithPanel()
                        }
                    }
                    .padding(10)
                } else {
                    ForEach(folders, id: \.self) { folder in
                        let name = ConsolePathFormatter.shortName(folder)
                        let selected = draft.dir == folder
                        Button {
                            draft.dir = folder
                            store.openNewTaskComposer()
                        } label: {
                            HStack(spacing: 8) {
                                projectBadge(name)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(name)
                                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(ConsolePalette.textPrimary)
                                        .lineLimit(1)
                                    Text(ConsolePathFormatter.tilde(folder))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(ConsolePalette.textMuted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(ConsolePalette.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? ConsolePalette.rowSelected : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(ConsolePressButtonStyle())
                    }
                }
            }
            .padding(8)
        }
    }

    private func projectBadge(_ name: String) -> some View {
        let letters = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2)).uppercased()
        var hash: UInt64 = 5381
        for byte in name.lowercased().utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        let tints: [Color] = [
            Color(nsColor: .systemBlue),
            Color(nsColor: .systemTeal),
            Color(nsColor: .systemIndigo),
            Color(nsColor: .systemOrange),
            Color(nsColor: .systemPurple),
            Color(nsColor: .systemGreen),
        ]
        let tint = tints[Int(hash % UInt64(tints.count))]

        return RoundedRectangle(cornerRadius: 4.5, style: .continuous)
            .fill(tint.opacity(0.18))
            .overlay(
                Text(letters.isEmpty ? "PJ" : letters)
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            )
            .frame(width: 17, height: 17)
    }

    private func threadRow(_ task: TaskRecord) -> some View {
        let isSelected = !store.isComposingNewTask && store.selectedTaskId == task.taskId
        let isHovered = store.hoveredTaskId == task.taskId
        let rawTitle = (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? task.convTitle!
            : task.briefText
        let title = ConsoleDisplayFormatter.cleanTitle(rawTitle)
        let modelLabel = ConsoleDisplayFormatter.cleanModelName(task.model)
        let elapsed = ConsoleDurationFormatter.elapsed(from: task.createdAt, to: task.finishedAt)
        let preview = ConsoleDisplayFormatter.cleanPreview(summary: task.summary, briefText: task.briefText, titleText: title)
        let subtitle: String = {
            if !preview.isEmpty { return preview }
            if let modelLabel { return modelLabel }
            return task.phase.displayLabel
        }()

        return Button {
            store.selectTask(task.taskId)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                ConsoleTaskStatusIcon(phase: task.phase, size: 12)
                    .padding(.top, 2.5)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(alignment: .center, spacing: 5) {
                        Text(title)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(ConsolePalette.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if task.phase == .needsAttention {
                            Text(L("Approval", zh: "待确认"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(ConsolePalette.warning)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(ConsolePalette.warning.opacity(0.16)))
                        } else {
                            Text(elapsed)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textMuted)
                                .monospacedDigit()
                        }
                    }

                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? ConsolePalette.textSecondary : ConsolePalette.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.rowSelected)
                        .matchedGeometryEffect(id: "selectedTaskPill", in: railNamespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.rowHover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(ConsolePressButtonStyle())
        .onHover { hovering in
            withAnimation(ConsoleMotion.hover) {
                store.hoveredTaskId = hovering ? task.taskId : (store.hoveredTaskId == task.taskId ? nil : store.hoveredTaskId)
            }
        }
        .animation(ConsoleMotion.navGlide, value: store.selectedTaskId)
    }

    // MARK: - Right Main Canvas

    @ViewBuilder
    private var rightDetailOrComposer: some View {
        ZStack {
            if store.isComposingNewTask || store.selectedTaskRecord == nil {
                inlineStudioComposer
                    .id("composer")
                    .transition(.opacity.combined(with: .offset(y: 6)))
            } else if let task = store.selectedTaskRecord {
                threadConversationCanvas(task)
                    .id("thread_\(task.taskId)")
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .animation(ConsoleMotion.page, value: store.selectedTaskId)
        .animation(ConsoleMotion.page, value: store.isComposingNewTask)
    }

    // MARK: - Branch A: Inline Studio Composer (Zero Modal Popup)

    private var inlineStudioComposer: some View {
        let canSubmit = !draft.dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.isSubmitting

        return VStack(spacing: 0) {
            // Subtle aligned top breadcrumb so bar lines up seamlessly with 44pt thread rail
            HStack {
                Text(L("New Thread", zh: "新任务"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                if !store.tasks.isEmpty, let first = store.tasks.first {
                    Button(L("Back to Latest Thread", zh: "返回最近任务")) {
                        store.selectTask(first.taskId)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                }
            }
            .padding(.horizontal, 28)
            .frame(height: 44)

            ConsoleHairline()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    Spacer(minLength: 26)

                    // Studio Hero Lockup
                    VStack(spacing: 10) {
                        Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        Text(L("What should Gemini work on?", zh: "想让 Gemini 处理什么任务？"))
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textPrimary)

                        HStack(spacing: 6) {
                            ConsoleAccountMonogram(
                                label: store.profileDisplayName,
                                status: "active",
                                size: 17,
                                avatarPath: store.activeAccountInfo?.avatarPath,
                                colorSeed: store.activeAccountAlias
                            )
                            Text(store.profileDisplayName)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(ConsolePalette.textSecondary)
                            if !store.availableConnectedFolders.isEmpty {
                                Text("·")
                                    .foregroundStyle(ConsolePalette.textMuted)
                                Text(L("\(store.availableConnectedFolders.count) connected folders", zh: "\(store.availableConnectedFolders.count) 个已授权目录"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(ConsolePalette.textMuted)
                            }
                        }
                    }

                    // Unified Obsidian / Paper T3 Composer Card
                    VStack(alignment: .leading, spacing: 0) {
                        TextField(
                            "",
                            text: $draft.convTitle,
                            prompt: Text(L("Optional thread title…", zh: "可选：简短任务标题…"))
                        )
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.top, 13)
                        .padding(.bottom, 8)

                        ConsoleHairline()
                            .padding(.horizontal, 16)

                        ZStack(alignment: .topLeading) {
                            if draft.briefText.isEmpty {
                                Text(L("Describe what Gemini should inspect, edit, or verify in the background…", zh: "描述你想让 Gemini 在后台排查、修改或验证的工作…"))
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(ConsolePalette.textMuted)
                                    .padding(.horizontal, 18)
                                    .padding(.top, 12)
                                    .allowsHitTesting(false)
                            }

                            TextEditor(text: $draft.briefText)
                                .font(.system(size: 13.5))
                                .foregroundStyle(ConsolePalette.textPrimary)
                                .scrollContentBackground(.hidden)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .focused($inlinePromptFocused)
                                .frame(minHeight: 118, maxHeight: 200)
                        }

                        if let err = draft.submitError, !err.isEmpty {
                            Text(err)
                                .font(.system(size: 11.5))
                                .foregroundStyle(ConsolePalette.danger)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                        } else if let mount = draft.mountResolution, mount.folderMode == "unconnected", !draft.dir.isEmpty {
                            HStack(spacing: 5) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 11))
                                Text(L("Folder not connected in Gemini yet — Gemini will ask once to approve.", zh: "该目录尚未连接至 Gemini，运行时将请求一次授权确认。"))
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(ConsolePalette.warning)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                        }

                        ConsoleHairline()

                        HStack(spacing: 7) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    folderChip
                                    accountChip
                                    modelChip
                                    timeoutChip
                                    autoCleanChip
                                }
                            }

                            Button {
                                store.submitNewTask()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(canSubmit ? ConsolePalette.ctaBackground : ConsolePalette.controlFill)
                                        .frame(width: 28, height: 28)
                                    Image(systemName: draft.isSubmitting ? "hourglass" : "arrow.up")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(canSubmit ? ConsolePalette.ctaForeground : ConsolePalette.textMuted)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSubmit)
                            .keyboardShortcut(.return, modifiers: .command)
                            .help(L("Start Task (⌘↩)", zh: "启动任务 (⌘↩)"))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                    .frame(maxWidth: 640)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(ConsolePalette.elevatedSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                            )
                            .shadow(
                                color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.06),
                                radius: 14,
                                y: 5
                            )
                    )

                    // Starter Prompt Pills
                    HStack(spacing: 8) {
                        starterPill(
                            L("Audit startup hotspots", zh: "排查冷启动与性能瓶颈"),
                            prompt: L("Profile cold startup and identify the top performance hotspots with actionable fixes.", zh: "排查项目启动与运行时性能瓶颈，给出具体可落地的优化方案。")
                        )
                        starterPill(
                            L("Review uncommitted git diff", zh: "审查未提交的 Git 改动"),
                            prompt: L("Review the current uncommitted git diff for bugs, edge cases, and missing tests.", zh: "审查当前未提交的 Git 变更，重点检查边界条件、潜在 Bug 与测试缺口。")
                        )
                        starterPill(
                            L("Add missing unit tests", zh: "补充关键模块单元测试"),
                            prompt: L("Inspect untested edge cases in the core module and add focused unit tests.", zh: "排查核心模块未覆盖的异常分支，并补充结构清晰的单元测试。")
                        )
                    }
                    .frame(maxWidth: 640)

                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            ConsoleKbdCap("⌘↩")
                            Text(L("Dispatch", zh: "立即派发"))
                        }
                        HStack(spacing: 4) {
                            ConsoleKbdCap("⌘K")
                            Text(L("Quick Jump", zh: "快速跳转"))
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textMuted)

                    Spacer(minLength: 30)
                }
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            if draft.dir.isEmpty, let first = store.availableConnectedFolders.first {
                draft.dir = first
                store.resolveDraftMount()
            }
        }
    }

    private func starterPill(_ label: String, prompt: String) -> some View {
        Button {
            draft.briefText = prompt
            inlinePromptFocused = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10))
                    .foregroundStyle(ConsolePalette.accent)
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(ConsolePalette.subsurface.opacity(0.75))
                    .overlay(Capsule().strokeBorder(ConsolePalette.hairline, lineWidth: 0.5))
            )
        }
        .buttonStyle(ConsolePressButtonStyle())
    }

    // MARK: - Composer Chips

    private var folderChip: some View {
        let folders = store.availableConnectedFolders
        let folderLabel = draft.dir.isEmpty
            ? L("Select folder", zh: "选择目录")
            : ConsolePathFormatter.shortName(draft.dir)

        return Menu {
            if !folders.isEmpty {
                Section(L("Connected Folders", zh: "已连接目录")) {
                    ForEach(folders, id: \.self) { folder in
                        Button {
                            draft.dir = folder
                            store.resolveDraftMount()
                        } label: {
                            if draft.dir == folder {
                                Label(ConsolePathFormatter.tilde(folder), systemImage: "checkmark")
                            } else {
                                Text(ConsolePathFormatter.tilde(folder))
                            }
                        }
                    }
                }
                Divider()
            }
            Button(L("Choose Folder…", zh: "浏览目录…")) {
                store.chooseDirectoryWithPanel()
            }
        } label: {
            ConsoleFlatMenuChip(icon: "folder", label: folderLabel)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(draft.dir.isEmpty ? L("Workspace Folder", zh: "工作目录") : ConsolePathFormatter.tilde(draft.dir))
    }

    private var accountChip: some View {
        let accounts = store.accountsList?.accounts ?? []
        let matched = store.matchedAccountRoute(for: draft.dir)
        let label: String = {
            if draft.account == "auto" {
                if let matched {
                    return L("Auto → \(store.displayName(for: matched.accountAlias))", zh: "自动 → \(store.displayName(for: matched.accountAlias))")
                }
                return L("Auto", zh: "自动账号")
            }
            return store.displayName(for: draft.account)
        }()

        return Menu {
            Button {
                draft.account = "auto"
            } label: {
                let text = matched.map {
                    L("Auto (Route: \(store.displayName(for: $0.accountAlias)))", zh: "自动（路由：\(store.displayName(for: $0.accountAlias))）")
                } ?? L("Auto (Route / Active)", zh: "自动（路由/当前）")
                if draft.account == "auto" {
                    Label(text, systemImage: "checkmark")
                } else {
                    Text(text)
                }
            }
            if !accounts.isEmpty {
                Divider()
                ForEach(accounts, id: \.alias) { acct in
                    Button {
                        draft.account = acct.alias
                    } label: {
                        let name = store.displayName(for: acct.alias)
                        if draft.account == acct.alias {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(name)
                        }
                    }
                }
            }
        } label: {
            ConsoleFlatMenuChip(icon: "person", label: label)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var modelChip: some View {
        let currentClean = ConsoleDisplayFormatter.cleanModelName(store.currentGeminiModel)
        let selectedClean = ConsoleDisplayFormatter.cleanModelName(draft.model)
        let label = selectedClean ?? (currentClean.map { L("Default (\($0))", zh: "默认 (\($0))") } ?? L("Model", zh: "模型"))

        return Menu {
            Button {
                draft.model = ""
            } label: {
                if draft.model.isEmpty {
                    Label(L("Use Gemini Default", zh: "使用 Gemini 默认模型"), systemImage: "checkmark")
                } else {
                    Text(L("Use Gemini Default", zh: "使用 Gemini 默认模型"))
                }
            }
            Divider()
            ForEach(store.availableModels, id: \.self) { m in
                let display = ConsoleDisplayFormatter.cleanModelName(m) ?? m
                Button {
                    draft.model = m
                } label: {
                    if draft.model == m {
                        Label(display, systemImage: "checkmark")
                    } else {
                        Text(display)
                    }
                }
            }
            Divider()
            Button(L("Refresh Models", zh: "刷新模型列表")) {
                store.refreshAvailableModels(forceRefresh: true)
            }
        } label: {
            ConsoleFlatMenuChip(icon: "cpu", label: label)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var timeoutChip: some View {
        Menu {
            ForEach([5, 15, 30, 60, 120], id: \.self) { mins in
                Button {
                    draft.timeoutMinutes = mins
                } label: {
                    let title = "\(mins) \(L("min", zh: "分钟"))"
                    if draft.timeoutMinutes == mins {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(title)
                    }
                }
            }
        } label: {
            ConsoleFlatMenuChip(icon: "clock", label: "\(draft.timeoutMinutes)m")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var autoCleanChip: some View {
        Button {
            draft.ephemeral.toggle()
        } label: {
            ConsoleFlatMenuChip(
                icon: nil,
                label: L("Auto-clean", zh: "自动清理"),
                accentDot: draft.ephemeral ? ConsolePalette.accent : ConsolePalette.textMuted,
                hasChevron: false
            )
        }
        .buttonStyle(ConsolePressButtonStyle())
    }

    // MARK: - Branch B: T3 Conversation Stream

    private func threadConversationCanvas(_ task: TaskRecord) -> some View {
        let detail = (store.selectedTaskDetail?.task.taskId == task.taskId) ? store.selectedTaskDetail : nil
        let rawResult = detail?.resultText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = ConsolePathFormatter.shortName(task.projectDir)
        let rawTitle = (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? task.convTitle!
            : task.briefText
        let title = ConsoleDisplayFormatter.cleanTitle(rawTitle)

        return VStack(alignment: .leading, spacing: 0) {
            // T3 Breadcrumb Header (44pt)
            HStack(spacing: 8) {
                projectBadge(folderName)
                Text(folderName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
                Text("/")
                    .foregroundStyle(ConsolePalette.textMuted)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 10)

                if let rawResult, !rawResult.isEmpty {
                    Button {
                        store.showRawOutput.toggle()
                    } label: {
                        Text(L("Raw", zh: "原文"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(store.showRawOutput ? ConsolePalette.textPrimary : ConsolePalette.textMuted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(store.showRawOutput ? ConsolePalette.rowSelected : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }

                if !task.phase.isTerminal {
                    ConsoleToolbarIconButton(
                        systemName: "stop.circle",
                        help: L("Cancel Task", zh: "取消任务"),
                        tint: ConsolePalette.danger
                    ) {
                        store.cancelSelectedTask()
                    }
                }

                if let rawResult, !rawResult.isEmpty {
                    let copied = store.copiedTextFeedback == "result_\(task.taskId)"
                    ConsoleToolbarIconButton(
                        systemName: copied ? "checkmark" : "doc.on.doc",
                        help: L("Copy Output", zh: "复制结果"),
                        tint: copied ? ConsolePalette.success : ConsolePalette.textSecondary
                    ) {
                        store.copyText(rawResult, label: "result_\(task.taskId)")
                    }
                }

                if task.phase.isTerminal {
                    ConsoleToolbarIconButton(
                        systemName: "arrow.clockwise",
                        help: L("Run Again", zh: "重新运行")
                    ) {
                        store.prefillRunAgain(from: task)
                    }
                }

                ConsoleToolbarIconButton(
                    systemName: "folder",
                    help: L("Reveal Workspace in Finder", zh: "在访达中打开目录")
                ) {
                    store.revealPath(task.projectDir)
                }
            }
            .padding(.horizontal, 28)
            .frame(height: 44)

            ConsoleHairline()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    userPromptBubble(task)

                    activityAccordion(task: task, events: detail?.events ?? [])

                    if let pending = detail?.pendingConfirmation {
                        approvalCard(pending: pending)
                    }

                    outputStreamSection(task: task, detail: detail, rawResult: rawResult)
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if task.phase.isTerminal || task.convId != nil {
                ConsoleHairline()
                followUpDock(task: task)
            }
        }
    }

    private func userPromptBubble(_ task: TaskRecord) -> some View {
        let brief = task.briefText.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelLabel = ConsoleDisplayFormatter.cleanModelName(task.model)
        let hasMultiAccounts = (store.accountsList?.accounts.count ?? 0) > 1

        return VStack(alignment: .leading, spacing: 8) {
            Text(brief)
                .font(.system(size: 13.5))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(store.isBriefExpanded ? nil : 4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                ConsoleTaskStatusIcon(phase: task.phase, size: 11)
                Text(task.phase.displayLabel)
                    .fontWeight(.medium)
                    .foregroundStyle(task.phase.badgeColor)
                if hasMultiAccounts, !task.accountAlias.isEmpty {
                    Text("·").foregroundStyle(ConsolePalette.textMuted)
                    Text(store.displayName(for: task.accountAlias))
                }
                if let modelLabel {
                    Text("·").foregroundStyle(ConsolePalette.textMuted)
                    Text(modelLabel)
                }
                Text("·").foregroundStyle(ConsolePalette.textMuted)
                Text(ConsoleDurationFormatter.shortTime(task.createdAt))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()

                if brief.count > 160 || brief.contains("\n") {
                    Spacer()
                    Button(store.isBriefExpanded ? L("Collapse", zh: "收起") : L("Expand", zh: "展开")) {
                        store.isBriefExpanded.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ConsolePalette.accent)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(ConsolePalette.textMuted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.6)
                )
        )
    }

    private func activityAccordion(task: TaskRecord, events: [TaskEventRecord]) -> some View {
        let elapsed = ConsoleDurationFormatter.elapsed(from: task.createdAt, to: task.finishedAt)
        let mapped = events.map { ConsoleDisplayFormatter.friendlyEvent($0) }
        let visible = mapped.filter { store.showTechnicalTimeline || !$0.isInternal }
        let count = max(visible.count, events.count)

        let summaryText: String = {
            if !task.phase.isTerminal {
                return count > 0
                    ? L("Working for \(elapsed) · \(count) steps", zh: "正在执行 \(elapsed) · \(count) 步")
                    : L("Working for \(elapsed)…", zh: "正在执行 \(elapsed)…")
            }
            return count > 0
                ? L("Worked for \(elapsed) · \(count) steps", zh: "用时 \(elapsed) · 共 \(count) 步")
                : L("Worked for \(elapsed)", zh: "用时 \(elapsed)")
        }()

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(ConsoleMotion.unroll) {
                    store.showActivityDrawer.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    if !task.phase.isTerminal {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(summaryText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .rotationEffect(.degrees(store.showActivityDrawer ? 90 : 0))
                        .animation(ConsoleMotion.unroll, value: store.showActivityDrawer)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if store.showActivityDrawer {
                VStack(alignment: .leading, spacing: 0) {
                    if visible.isEmpty {
                        Text(L("No activity events recorded yet.", zh: "暂无活动日志。"))
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textMuted)
                            .padding(12)
                    } else {
                        ForEach(Array(visible.enumerated()), id: \.offset) { idx, item in
                            HStack(alignment: .top, spacing: 10) {
                                Text(ConsoleDurationFormatter.shortTime(item.ts))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(ConsolePalette.textMuted)
                                    .monospacedDigit()
                                    .frame(width: 56, alignment: .leading)

                                Circle()
                                    .fill(item.tint)
                                    .frame(width: 5.5, height: 5.5)
                                    .padding(.top, 5)

                                Text(item.badge)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(item.tint)

                                Text(item.message)
                                    .font(.system(size: 12))
                                    .foregroundStyle(ConsolePalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)

                            if idx + 1 < visible.count {
                                ConsoleHairline()
                            }
                        }
                    }

                    if mapped.contains(where: \.isInternal) {
                        ConsoleHairline()
                        Button(
                            store.showTechnicalTimeline
                                ? L("Hide internal sync steps", zh: "隐藏内部同步步骤")
                                : L("Show internal sync steps", zh: "显示内部同步步骤")
                        ) {
                            store.showTechnicalTimeline.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(ConsolePalette.subsurface.opacity(0.65))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(ConsolePalette.hairline, lineWidth: 0.5)
                        )
                )
                .transition(
                    .opacity
                        .combined(with: .move(edge: .top))
                        .combined(with: .scale(scale: 0.98, anchor: .top))
                )
            }
        }
        .clipped()
        .animation(ConsoleMotion.unroll, value: store.showActivityDrawer)
    }

    private func approvalCard(pending: PendingConfirmation) -> some View {
        let extraButtons = pending.buttons.filter { btn in
            let low = btn.lowercased()
            let isRedundantCancel = pending.options.contains("deny") && (low == "cancel" || low == "取消")
            return !isRedundantCancel
                && !low.contains("allow") && !low.contains("always") && !low.contains("deny")
                && !low.contains("允许") && !low.contains("始终") && !low.contains("拒绝")
        }
        let pathEntries = pending.paths
            .sorted(by: { $0.key < $1.key })
            .map { key, value in
                value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? key
                    : ConsolePathFormatter.tilde(value)
            }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.warning)
                Text(L("APPROVAL NEEDED", zh: "需要操作确认"))
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(ConsolePalette.warning)
            }

            Text(pending.title.isEmpty ? L("Confirmation Required", zh: "需要确认操作") : pending.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)

            if !pending.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(pending.body)
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if !pathEntries.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(pathEntries, id: \.self) { entry in
                        Text(entry)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textPrimary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConsolePalette.subsurface)
                )
            }

            HStack(spacing: 8) {
                if pending.options.contains("allow") {
                    ConsoleActionButton(
                        L("Allow Once", zh: "本次允许"),
                        icon: "checkmark",
                        style: .confirm,
                        compact: true,
                        disabled: store.isRespondingConfirmation
                    ) {
                        store.respondToSelectedConfirmation(choice: "allow")
                    }
                }

                if pending.options.contains("always") {
                    ConsoleActionButton(
                        L("Always Allow", zh: "始终允许"),
                        icon: "checkmark.shield",
                        style: .secondary,
                        compact: true,
                        disabled: store.isRespondingConfirmation
                    ) {
                        store.respondToSelectedConfirmation(choice: "always")
                    }
                }

                ForEach(extraButtons, id: \.self) { label in
                    ConsoleActionButton(
                        label,
                        style: .secondary,
                        compact: true,
                        disabled: store.isRespondingConfirmation
                    ) {
                        store.respondToSelectedConfirmation(choice: label)
                    }
                }

                if pending.options.contains("deny") {
                    Button {
                        store.respondToSelectedConfirmation(choice: "deny")
                    } label: {
                        Text(L("Deny", zh: "拒绝"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(ConsolePalette.danger)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isRespondingConfirmation)
                }

                if store.isRespondingConfirmation {
                    ProgressView().controlSize(.small)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.warning.opacity(colorScheme == .dark ? 0.08 : 0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.warning.opacity(0.32), lineWidth: 0.75)
                )
        )
    }

    @ViewBuilder
    private func outputStreamSection(task: TaskRecord, detail: TaskDetailResult?, rawResult: String?) -> some View {
        if let rawResult, !rawResult.isEmpty {
            let cleaned = ConsoleDisplayFormatter.cleanMarkdownResult(rawResult)
            if store.showRawOutput {
                Text(rawResult)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ConsolePalette.codeBlockBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(ConsolePalette.hairline, lineWidth: 0.5)
                            )
                    )
            } else {
                ConsoleMarkdownView(
                    markdown: cleaned.isEmpty ? rawResult : cleaned,
                    copiedCodeKey: store.copiedTextFeedback,
                    onCopyCode: { code, key in
                        store.copyText(code, label: key)
                    }
                )
            }
        } else if let err = task.error {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(ConsolePalette.danger)
                    Text(ConsoleDisplayFormatter.friendlyErrorTitle(err.code))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                }
                Text(err.message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ConsolePalette.danger.opacity(colorScheme == .dark ? 0.09 : 0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(ConsolePalette.danger.opacity(0.28), lineWidth: 0.75)
                    )
            )
        } else if detail?.pendingConfirmation != nil {
            EmptyView()
        } else if let summary = task.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            ConsoleMarkdownView(markdown: summary)
        } else {
            Text(
                task.phase.isTerminal
                    ? L("No output recorded for this task.", zh: "该任务未记录输出内容。")
                    : L("Streaming progress from Gemini in the background…", zh: "正在后台同步 Gemini 任务输出…")
            )
            .font(.system(size: 12.5))
            .foregroundStyle(ConsolePalette.textMuted)
            .padding(.top, 4)
        }
    }

    private func followUpDock(task: TaskRecord) -> some View {
        let placeholder = task.phase.isTerminal
            ? L("Ask follow-up in this thread…", zh: "在当前线程继续追问…")
            : L("Send mid-run guidance…", zh: "发送运行中补充说明…")
        let canSend = !store.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.isSendingComposer

        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                TextField(placeholder, text: $store.composerText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...4)
                    .onSubmit {
                        if canSend {
                            store.sendComposerAction()
                        }
                    }

                Button {
                    store.sendComposerAction()
                } label: {
                    ZStack {
                        Circle()
                            .fill(canSend ? ConsolePalette.ctaBackground : ConsolePalette.controlFill)
                            .frame(width: 26, height: 26)
                        Image(systemName: store.isSendingComposer ? "hourglass" : "arrow.up")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(canSend ? ConsolePalette.ctaForeground : ConsolePalette.textMuted)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help(L("Send (↩)", zh: "发送 (↩)"))
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(ConsolePalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                    )
            )
            .frame(maxWidth: 740, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ConsolePalette.detailCanvas)
    }
}
