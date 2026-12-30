import AppKit
import CastorProtocol
import SwiftUI

internal struct MenuBarPopoverView: View {
    @ObservedObject var store: ConsoleStore
    @Namespace private var popSegNamespace
    let onOpenMainWindow: () -> Void
    let onOpenTask: (String) -> Void
    let onNewTask: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    init(
        store: ConsoleStore,
        onOpenMainWindow: @escaping () -> Void = {},
        onOpenTask: @escaping (String) -> Void = { _ in },
        onNewTask: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onQuit: @escaping () -> Void = {}
    ) {
        self.store = store
        self.onOpenMainWindow = onOpenMainWindow
        self.onOpenTask = onOpenTask
        self.onNewTask = onNewTask
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
    }

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        let accounts = store.accountsList?.accounts ?? []
        let activeAlias = store.activeAccountAlias
        let previewTasks = Array(store.tasks.prefix(3))

        VStack(alignment: .leading, spacing: 11) {
            // Header (Magpie menu bar card style)
            HStack(spacing: 8) {
                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))

                Text("Castor")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)

                Circle()
                    .fill(store.daemonConnected ? ConsolePalette.success : ConsolePalette.warning)
                    .frame(width: 6, height: 6)

                Spacer()

                ConsoleToolbarIconButton(
                    systemName: "arrow.clockwise",
                    help: L("Refresh", zh: "刷新状态")
                ) {
                    Task { await store.refreshAll(quiet: false) }
                }
                ConsoleToolbarIconButton(
                    systemName: "macwindow",
                    help: L("Open Castor Window", zh: "打开主窗口")
                ) {
                    onOpenMainWindow()
                }
                ConsoleToolbarIconButton(
                    systemName: "gearshape",
                    help: L("Settings (⌘,)", zh: "设置 (⌘,)")
                ) {
                    onOpenSettings()
                }
            }

            // Accounts Card
            VStack(alignment: .leading, spacing: 0) {
                if accounts.isEmpty {
                    HStack {
                        Text(L("No Gemini accounts synced", zh: "暂未同步到 Gemini 账号"))
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textSecondary)
                        Spacer()
                        Button(L("Sync", zh: "同步")) {
                            Task { await store.refreshAccounts(syncLabels: true) }
                        }
                        .controlSize(.small)
                    }
                    .padding(11)
                } else {
                    ForEach(Array(accounts.enumerated()), id: \.element.alias) { idx, acct in
                        let isActive = acct.isActive || acct.alias == activeAlias
                        let name = store.displayName(for: acct.alias)
                        Button {
                            if !isActive {
                                store.requestAccountSwitch(targetAlias: acct.alias)
                            }
                        } label: {
                            HStack(spacing: 9) {
                                ConsoleAccountMonogram(
                                    label: name,
                                    status: isActive ? "active" : acct.status,
                                    size: 23,
                                    avatarPath: acct.avatarPath,
                                    colorSeed: acct.alias
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(ConsolePalette.textPrimary)
                                        .lineLimit(1)
                                    Text(
                                        acct.authorizedFolders.isEmpty
                                            ? acct.alias
                                            : L("\(acct.authorizedFolders.count) folders", zh: "\(acct.authorizedFolders.count) 个目录")
                                    )
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(ConsolePalette.textMuted)
                                    .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if isActive {
                                    Text(L("Active", zh: "当前"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(ConsolePalette.success)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(ConsolePalette.success.opacity(0.14)))
                                } else {
                                    Text(L("Switch", zh: "切换"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(ConsolePalette.textSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(ConsolePalette.subsurface)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                        .strokeBorder(ConsolePalette.hairline, lineWidth: 0.5)
                                                )
                                        )
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ConsolePressButtonStyle())

                        if idx + 1 < accounts.count {
                            ConsoleHairline().padding(.leading, 42)
                        }
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ConsolePalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                    )
            )

            // Active / Recent Tasks Card
            VStack(alignment: .leading, spacing: 0) {
                if previewTasks.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "tray")
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textMuted)
                        Text(L("No active background tasks", zh: "暂无运行中的后台任务"))
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textSecondary)
                        Spacer()
                    }
                    .padding(11)
                } else {
                    ForEach(Array(previewTasks.enumerated()), id: \.element.taskId) { idx, task in
                        let rawTitle = (task.convTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                            ? task.convTitle!
                            : task.briefText
                        Button {
                            onOpenTask(task.taskId)
                        } label: {
                            HStack(spacing: 8) {
                                ConsoleTaskStatusIcon(phase: task.phase, size: 12)
                                Text(ConsoleDisplayFormatter.cleanTitle(rawTitle))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(ConsolePalette.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(ConsoleDurationFormatter.elapsed(from: task.createdAt, to: task.finishedAt))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(ConsolePalette.textMuted)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(ConsolePressButtonStyle())

                        if idx + 1 < previewTasks.count {
                            ConsoleHairline().padding(.leading, 30)
                        }
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ConsolePalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                    )
            )

            // Quick Theme Strip (Magpie PROFILES row style)
            HStack(spacing: 8) {
                Text(L("THEME", zh: "主题"))
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(ConsolePalette.textMuted)

                HStack(spacing: 5) {
                    ForEach(AppThemePreset.allCases, id: \.self) { preset in
                        let selected = store.themePreset == preset
                        Button {
                            store.setThemePreset(preset)
                        } label: {
                            Circle()
                                .fill(preset.swatchAccent)
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? ConsolePalette.textPrimary : ConsolePalette.hairline, lineWidth: selected ? 1.8 : 0.6)
                                )
                                .scaleEffect(selected ? 1.15 : 1.0)
                                .animation(ConsoleMotion.segment, value: selected)
                        }
                        .buttonStyle(.plain)
                        .help(preset.title)
                    }
                }

                Spacer()

                HStack(spacing: 2) {
                    ForEach(AppAppearancePreference.allCases, id: \.self) { ap in
                        let active = store.appearancePreference == ap
                        Button {
                            store.setAppearancePreference(ap)
                        } label: {
                            Text(ap == .system ? L("Auto", zh: "自动") : ap.title)
                                .font(.system(size: 10, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background {
                                    if active {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(ConsolePalette.rowSelected)
                                            .matchedGeometryEffect(id: "popAppearanceThumb", in: popSegNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConsolePalette.subsurface)
                )
                .animation(ConsoleMotion.segment, value: store.appearancePreference)
            }

            ConsoleHairline()

            // Footer
            HStack {
                ConsoleActionButton(L("New Task", zh: "新建任务"), icon: "plus", style: .primary, compact: true) {
                    onNewTask()
                }

                Spacer()

                Button(L("Open Castor", zh: "打开窗口")) {
                    onOpenMainWindow()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ConsolePalette.textSecondary)

                Button(L("Quit", zh: "退出")) {
                    onQuit()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(ConsolePalette.textMuted)
                .padding(.leading, 8)
            }
        }
        .padding(14)
        .frame(width: 344)
        .background(ConsolePalette.listCanvas)
    }
}
