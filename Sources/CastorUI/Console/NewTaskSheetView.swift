import CastorProtocol
import SwiftUI

internal struct NewTaskSheetView: View {
    @ObservedObject var store: ConsoleStore
    @ObservedObject var draft: NewTaskDraft
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var promptFocused: Bool

    init(store: ConsoleStore) {
        self.store = store
        self.draft = store.newTaskDraft
    }

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        let canSubmit = !draft.dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.isSubmitting

        VStack(alignment: .leading, spacing: 0) {
            // Optional concise title line (Linear-style)
            TextField(
                L("Task title (optional)", zh: "任务标题（可选）"),
                text: $draft.convTitle
            )
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ConsolePalette.textPrimary)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 6)

            // Main borderless prompt canvas
            ZStack(alignment: .topLeading) {
                if draft.briefText.isEmpty {
                    Text(L("Describe what Gemini should inspect, edit, or verify…", zh: "描述你想让 Gemini 排查、修改或验证的内容…"))
                        .font(.system(size: 13.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .padding(.horizontal, 22)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $draft.briefText)
                    .font(.system(size: 13.5))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .focused($promptFocused)
                    .frame(minHeight: 156, maxHeight: 240)
            }

            if let error = draft.submitError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.danger)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
            } else if let mount = draft.mountResolution, mount.folderMode == "unconnected", !draft.dir.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                    Text(
                        L(
                            "Folder not yet connected in Gemini — Gemini will prompt once to authorize it.",
                            zh: "该目录尚未连接至 Gemini，运行时会弹出一次目录授权确认。"
                        )
                    )
                    .font(.system(size: 11))
                }
                .foregroundStyle(ConsolePalette.warning)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
            }

            // Single horizontal token bar (Folder / Account / Model / Timeout / Auto-clean)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    folderChip
                    accountChip
                    modelChip
                    timeoutChip
                    autoCleanChip
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }

            ConsoleHairline()

            // Clean window footer
            HStack(spacing: 10) {
                ConsoleKbdCap("Esc")
                Text(L("to dismiss", zh: "关闭"))
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textMuted)

                Spacer()

                ConsoleActionButton(L("Cancel", zh: "取消"), style: .secondary, compact: true) {
                    store.showNewTaskSheet = false
                }

                ConsoleActionButton(
                    draft.isSubmitting ? L("Starting…", zh: "启动中…") : L("Start Task", zh: "启动任务"),
                    icon: "paperplane.fill",
                    style: .primary,
                    compact: true,
                    disabled: !canSubmit
                ) {
                    store.submitNewTask()
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .frame(width: 580)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.16),
                    radius: 22,
                    y: 10
                )
        )
        .onAppear {
            promptFocused = true
        }
        .onExitCommand {
            store.showNewTaskSheet = false
        }
    }

    // MARK: - Token Chips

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
            ConsoleFlatMenuChip(
                icon: "folder",
                label: folderLabel
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(draft.dir.isEmpty ? L("Workspace Folder", zh: "选择工作目录") : ConsolePathFormatter.tilde(draft.dir))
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
                    L("Auto (Route: \(store.displayName(for: $0.accountAlias)))", zh: "自动（匹配路由：\(store.displayName(for: $0.accountAlias))）")
                } ?? L("Auto (Route / Active)", zh: "自动（路由或当前账号）")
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
        let label = selectedClean ?? (currentClean.map { L("Default (\($0))", zh: "默认 (\($0))") } ?? L("Model: Default", zh: "模型：默认"))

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
            ConsoleFlatMenuChip(
                icon: "clock",
                label: "\(draft.timeoutMinutes)m"
            )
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
        .help(
            draft.ephemeral
                ? L("Temporary chat deleted automatically after completion", zh: "任务完成后自动销毁临时会话")
                : L("Keep session in pool after completion", zh: "任务完成后保留会话以便复用")
        )
    }
}
