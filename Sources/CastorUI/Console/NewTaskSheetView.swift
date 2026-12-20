import AppKit
import CastorProtocol
import SwiftUI

public struct NewTaskSheetView: View {
    @ObservedObject public var store: ConsoleStore
    @ObservedObject public var draft: NewTaskDraft

    public init(store: ConsoleStore, draft: NewTaskDraft) {
        self.store = store
        self.draft = draft
    }

    public var body: some View {
        let _ = store.appLanguage
        ZStack {
            Color.black.opacity(0.56)
                .ignoresSafeArea()
                .onTapGesture {
                    if !draft.isSubmitting {
                        store.showNewTaskSheet = false
                    }
                }

            VStack(alignment: .leading, spacing: 15) {
                headerRow
                directorySection
                briefSection
                optionsRow

                if let err = draft.submitError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(err)
                            .lineLimit(3)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.coral)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(ConsolePalette.coral.opacity(0.14))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.coral.opacity(0.38), lineWidth: 1))
                    )
                }

                footerRow
            }
            .padding(22)
            .frame(width: 576)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.055, green: 0.075, blue: 0.160),
                                Color(red: 0.039, green: 0.052, blue: 0.118),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.58), radius: 30, y: 12)
        }
        .onAppear {
            Self.focusBriefTextEditor()
        }
        .onExitCommand {
            if !draft.isSubmitting {
                store.showNewTaskSheet = false
            }
        }
    }

    private var headerRow: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "bolt.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                Text(L("New Task", zh: "新建任务"))
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(ConsolePalette.textPrimary)
            }

            Spacer()

            Button {
                if !draft.isSubmitting {
                    store.showNewTaskSheet = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .contentShape(Circle())
            }
            .contentShape(Circle())
            .buttonStyle(.plain)
        }
    }

    private var directorySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("Project Folder", zh: "项目文件夹"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer()
                mountStatusBadge
            }

            HStack(spacing: 8) {
                TextField(L("/Users/you/code/project", zh: "~/code/my-project"), text: $draft.dir)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.black.opacity(0.35))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                    )
                    .onChange(of: draft.dir) { _, _ in
                        store.resolveDraftMount()
                    }

                ConsoleActionButton(L("Browse…", zh: "浏览…"), icon: "folder", style: .glass, compact: true) {
                    store.chooseDirectoryWithPanel()
                }
            }

            if !store.availableConnectedFolders.isEmpty {
                let canonicalDraft = draft.dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? ""
                    : CastorPaths.canonicalPath(draft.dir)
                let resolvedMount = draft.mountResolution?.mountDir.map(CastorPaths.canonicalPath)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.availableConnectedFolders, id: \.self) { folder in
                            let canonicalFolder = CastorPaths.canonicalPath(folder)
                            let selected = (!canonicalDraft.isEmpty && canonicalDraft == canonicalFolder) ||
                                (resolvedMount != nil && resolvedMount == canonicalFolder)
                            Button {
                                draft.dir = folder
                                store.resolveDraftMount()
                            } label: {
                                Text(ConsolePathFormatter.tilde(folder))
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(selected ? ConsolePalette.cyanGlow : ConsolePalette.textSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(selected ? ConsolePalette.cyanGlow.opacity(0.14) : Color.white.opacity(0.05))
                                            .overlay(
                                                Capsule().strokeBorder(selected ? ConsolePalette.cyanGlow.opacity(0.45) : Color.white.opacity(0.10), lineWidth: 0.75)
                                            )
                                    )
                                    .contentShape(Capsule())
                            }
                            .contentShape(Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mountStatusBadge: some View {
        if draft.isResolvingMount {
            Text(L("Checking access…", zh: "正在检查目录权限…"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(ConsolePalette.textMuted)
        } else if let res = draft.mountResolution {
            if res.folderMode == "unconnected" {
                HStack(spacing: 6) {
                    Text(L("Not connected in Gemini", zh: "尚未在 Gemini 中授权"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.amber)
                    Button(L("Open Gemini", zh: "打开 Gemini")) {
                        store.onboardingViewModel.openGeminiApp()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                }
            } else {
                let mountLabel = res.mountDir.map(ConsolePathFormatter.tilde) ?? res.folderMode
                Text(L("Connected · \(mountLabel)", zh: "已授权 · \(mountLabel)"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.emerald)
            }
        }
    }

    private var briefSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("Instructions", zh: "任务说明"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer()
                Text(L("Runs in the background with Gemini", zh: "将在 Gemini 后台静默执行"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(ConsolePalette.textMuted)
            }

            ZStack(alignment: .topLeading) {
                if draft.briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(L(
                        "Describe what Gemini should research, edit, or verify in the selected workspace...",
                        zh: "描述你希望 Gemini 在所选项目目录中调研、编写或验证的内容…"
                    ))
                        .font(.system(size: 12.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $draft.briefText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 6)
            }
            .frame(height: 120)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )
        }
    }

    private var optionsRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField(L("Optional task title", zh: "可选任务标题"), text: $draft.convTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(0.30))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
                    )

                modelPickerMenu
            }

            HStack(spacing: 12) {
                Button {
                    draft.ephemeral.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: draft.ephemeral ? "checkmark.square.fill" : "square")
                            .font(.system(size: 14))
                            .foregroundStyle(draft.ephemeral ? ConsolePalette.cyanGlow : ConsolePalette.textMuted)
                        Text(L("Auto-delete Gemini chat when done", zh: "任务完成后自动删除 Gemini 会话"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .contentShape(Rectangle())
                .buttonStyle(.plain)

                Spacer()

                HStack(spacing: 4) {
                    let timeoutChoices = Array(Set([5, 15, 30, max(1, draft.timeoutMinutes)])).sorted()
                    Text(L("Timeout:", zh: "超时："))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textMuted)
                    ForEach(timeoutChoices, id: \.self) { mins in
                        let active = draft.timeoutMinutes == mins
                        Button {
                            draft.timeoutMinutes = mins
                        } label: {
                            Text(L("\(mins)m", zh: "\(mins)分"))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(active ? ConsolePalette.cyanGlow : ConsolePalette.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(active ? ConsolePalette.cyanGlow.opacity(0.16) : Color.white.opacity(0.06))
                                )
                                .contentShape(Capsule())
                        }
                        .contentShape(Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var footerRow: some View {
        let isUnconnected = draft.mountResolution?.folderMode == "unconnected"
        let canSubmit = !draft.dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !draft.briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !draft.isSubmitting &&
            !isUnconnected

        return HStack {
            Text(
                isUnconnected
                    ? L("Connect this folder in Gemini Settings → Tasks → Connected Folders first.", zh: "请先在「Gemini 设置 → Tasks → Connected Folders」中授权该目录。")
                    : L("Synced automatically with your CLI and AI editors · ⌘↩ to run", zh: "任务状态与终端及编辑器同步 · ⌘↩ 立即运行")
            )
                .font(.system(size: 11))
                .foregroundStyle(isUnconnected ? ConsolePalette.amber : ConsolePalette.textMuted)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer()

            ConsoleActionButton(L("Cancel", zh: "取消"), style: .glass, disabled: draft.isSubmitting) {
                store.showNewTaskSheet = false
            }

            ConsoleActionButton(
                draft.isSubmitting ? L("Starting...", zh: "启动中...") : L("Run Task", zh: "开始执行"),
                icon: draft.isSubmitting ? "clock.arrow.circlepath" : "paperplane.fill",
                style: .primary,
                disabled: !canSubmit
            ) {
                store.submitNewTask()
            }
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var modelOptionsForMenu: [String] {
        var options = store.availableModels.isEmpty ? ConsoleStore.fallbackModelOptions : store.availableModels
        let selected = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !selected.isEmpty, !options.contains(where: { $0.caseInsensitiveCompare(selected) == .orderedSame }) {
            options.insert(selected, at: 0)
        }
        return options
    }

    private var modelPickerLabelText: String {
        let selected = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !selected.isEmpty {
            return selected
        }
        if let cur = store.currentGeminiModel, !cur.isEmpty {
            return L("Default (\(cur))", zh: "默认 (\(cur))")
        }
        return L("Default model", zh: "默认模型")
    }

    private var modelPickerMenu: some View {
        let selected = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultTitle = store.currentGeminiModel.map { L("Default (\($0))", zh: "默认 (\($0))") } ?? L("Default (Auto)", zh: "默认（自动）")

        return HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected.isEmpty ? ConsolePalette.textMuted : ConsolePalette.cyanGlow)

            Text(modelPickerLabelText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected.isEmpty ? ConsolePalette.textSecondary : ConsolePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if store.isLoadingModels {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 196, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.30))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            selected.isEmpty ? ConsolePalette.cardBorder : ConsolePalette.cyanGlow.opacity(0.42),
                            lineWidth: 1
                        )
                )
        )
        .overlay {
            Menu {
                Button {
                    draft.model = ""
                } label: {
                    if selected.isEmpty {
                        Label(defaultTitle, systemImage: "checkmark")
                    } else {
                        Text(defaultTitle)
                    }
                }

                Divider()

                ForEach(modelOptionsForMenu, id: \.self) { model in
                    let isSelected = !selected.isEmpty && selected.caseInsensitiveCompare(model) == .orderedSame
                    let isCurrent = store.currentGeminiModel?.caseInsensitiveCompare(model) == .orderedSame
                    let title = isCurrent ? L("\(model) · Current", zh: "\(model) · 当前") : model
                    Button {
                        draft.model = model
                    } label: {
                        if isSelected {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }

                Divider()

                Button {
                    store.refreshAvailableModels(forceRefresh: true)
                } label: {
                    Label(L("Refresh Models", zh: "刷新模型列表"), systemImage: "arrow.clockwise")
                }
            } label: {
                Color.clear
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityLabel(modelPickerLabelText)
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help(L("Choose which Gemini model runs this task", zh: "选择执行此任务的 Gemini 模型档位"))
    }

    private static func focusBriefTextEditor() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
                  let root = window.contentView else {
                return
            }
            if let textView = findLastEditableTextView(in: root) {
                window.makeFirstResponder(textView)
            }
        }
    }

    private static func findLastEditableTextView(in view: NSView) -> NSTextView? {
        var found: NSTextView?
        if let tv = view as? NSTextView, tv.isEditable {
            found = tv
        }
        for subview in view.subviews {
            if let match = findLastEditableTextView(in: subview) {
                found = match
            }
        }
        return found
    }
}
