import SwiftUI

public struct NewTaskSheetView: View {
    @ObservedObject public var store: ConsoleStore
    @ObservedObject public var draft: NewTaskDraft

    public init(store: ConsoleStore, draft: NewTaskDraft) {
        self.store = store
        self.draft = draft
    }

    public var body: some View {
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
    }

    private var headerRow: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "bolt.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                Text("New Task")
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
                Text("Project Folder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer()
                mountStatusBadge
            }

            HStack(spacing: 8) {
                TextField("/Users/you/code/project", text: $draft.dir)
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

                ConsoleActionButton("Browse…", icon: "folder", style: .glass, compact: true) {
                    store.chooseDirectoryWithPanel()
                }
            }

            if !store.availableConnectedFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.availableConnectedFolders, id: \.self) { folder in
                            let selected = draft.dir == folder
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
            Text("Checking access…")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(ConsolePalette.textMuted)
        } else if let res = draft.mountResolution {
            if res.folderMode == "unconnected" {
                HStack(spacing: 6) {
                    Text("Not connected in Gemini")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.amber)
                    Button("Open Gemini") {
                        store.onboardingViewModel.openGeminiApp()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                }
            } else {
                let mountLabel = res.mountDir.map(ConsolePathFormatter.tilde) ?? res.folderMode
                Text("Connected · \(mountLabel)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.emerald)
            }
        }
    }

    private var briefSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Instructions")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer()
                Text("Runs in the background with Gemini")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ConsolePalette.textMuted)
            }

            ZStack(alignment: .topLeading) {
                if draft.briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Describe what Gemini should research, edit, or verify in the selected workspace...")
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
                TextField("Optional task title", text: $draft.convTitle)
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
                        Text("Auto-delete Gemini chat when done")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .contentShape(Rectangle())
                .buttonStyle(.plain)

                Spacer()

                HStack(spacing: 4) {
                    Text("Timeout:")
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textMuted)
                    ForEach([5, 15, 30], id: \.self) { mins in
                        let active = draft.timeoutMinutes == mins
                        Button {
                            draft.timeoutMinutes = mins
                        } label: {
                            Text("\(mins)m")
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
        HStack {
            Text("Synced automatically with your CLI and AI editors.")
                .font(.system(size: 11))
                .foregroundStyle(ConsolePalette.textMuted)

            Spacer()

            ConsoleActionButton("Cancel", style: .glass, disabled: draft.isSubmitting) {
                store.showNewTaskSheet = false
            }

            let canSubmit = !draft.dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !draft.briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !draft.isSubmitting

            ConsoleActionButton(
                draft.isSubmitting ? "Starting..." : "Run Task",
                icon: draft.isSubmitting ? "clock.arrow.circlepath" : "paperplane.fill",
                style: .primary,
                disabled: !canSubmit
            ) {
                store.submitNewTask()
            }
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
            return "Default (\(cur))"
        }
        return "Default model"
    }

    private var modelPickerMenu: some View {
        let selected = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultTitle = store.currentGeminiModel.map { "Default (\($0))" } ?? "Default (Auto)"

        return Menu {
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
                let title = isCurrent ? "\(model) · Current" : model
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
                Label("Refresh Models", systemImage: "arrow.clockwise")
            }
        } label: {
            HStack(spacing: 6) {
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: 196)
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
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help("Choose which Gemini model runs this task")
    }
}
