import AppKit
import CastorAX
import CastorMCP
import CastorProtocol
import SwiftUI

internal struct IntegrationsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: ConsoleStore
    @ObservedObject var onboarding: OnboardingViewModel
    @ObservedObject var updater: CastorUpdater
    let isStandaloneWindow: Bool
    let showEmbeddedSidebar: Bool

    init(store: ConsoleStore, isStandaloneWindow: Bool = false, showEmbeddedSidebar: Bool? = nil) {
        self.store = store
        self.onboarding = store.onboardingViewModel
        self.updater = store.updater
        self.isStandaloneWindow = isStandaloneWindow
        self.showEmbeddedSidebar = showEmbeddedSidebar ?? isStandaloneWindow
    }

    private var daemonRunning: Bool { store.daemonConnected }
    private var tccTrusted: Bool { store.effectiveTCCTrusted }
    private var geminiInstalled: Bool { store.daemonHealth?.geminiInstalled ?? onboarding.geminiInstalled }
    private var geminiRunning: Bool { store.daemonHealth?.geminiRunning ?? onboarding.geminiRunning }
    private var lanEnabled: Bool { store.lanStatus?.config.enabled ?? false }
    private var lanRunning: Bool { store.lanStatus?.running ?? false }
    private var lanEndpoint: String { store.lanEndpointURL }

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        HStack(spacing: 0) {
            if showEmbeddedSidebar {
                prefsSidebar
                    .frame(width: 216)

                ConsoleHairline(vertical: true)
            }

            VStack(spacing: 0) {
                if showEmbeddedSidebar {
                    detailHeader
                    ConsoleHairline()
                }

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 20) {
                        if !showEmbeddedSidebar {
                            embeddedHeader
                        }

                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 20) {
                                switch store.selectedPrefsTab {
                                case .general:
                                    generalPane
                                case .permissions:
                                    permissionsTrustPane
                                case .lan:
                                    lanSharingPane
                                case .updates:
                                    updatesPane
                                }
                            }
                            .id(store.selectedPrefsTab)
                            .transition(.opacity.combined(with: .offset(y: 5)))
                        }
                        .animation(ConsoleMotion.page, value: store.selectedPrefsTab)
                    }
                    .frame(maxWidth: 740, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ConsolePalette.floatingCanvas)
        }
        .ignoresSafeArea(.container, edges: isStandaloneWindow ? .top : [])
        .alert(
            L("Uninstall Background Service?", zh: "确认卸载后台守护服务？"),
            isPresented: $store.showUninstallConfirmation
        ) {
            Button(L("Cancel", zh: "取消"), role: .cancel) {}
            Button(L("Uninstall", zh: "卸载"), role: .destructive) {
                store.uninstallDaemon()
            }
        } message: {
            Text(
                L(
                    "Removes the Castor login item so it no longer runs automatically in the background. You can reinstall it anytime.",
                    zh: "将移除 Castor 的开机启动配置，不再自动在后台运行。之后可随时重新启用。"
                )
            )
        }
    }

    // MARK: - Studio Navigation Rail

    private var prefsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isStandaloneWindow {
                Spacer().frame(height: 44)
            } else {
                Spacer().frame(height: 16)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    sidebarGroup(
                        eyebrow: L("PREFERENCES", zh: "偏好设置"),
                        tabs: [.general, .permissions]
                    )
                    sidebarGroup(
                        eyebrow: L("SHARING & SYSTEM", zh: "共享与系统"),
                        tabs: [.lan, .updates]
                    )
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }

            Spacer(minLength: 0)

            ConsoleHairline()
            HStack(spacing: 8) {
                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: onboarding.appBundleURL))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                Text("Castor v\(updater.currentVersion)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer(minLength: 4)
                Circle()
                    .fill(daemonRunning ? ConsolePalette.success : ConsolePalette.danger)
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .background(
            ConsolePalette.listCanvas
                .ignoresSafeArea(.container, edges: isStandaloneWindow ? .top : [])
        )
    }

    private func sidebarGroup(eyebrow: String, tabs: [ConsoleStore.PrefsTab]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(eyebrow)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(ConsolePalette.textMuted)
                .padding(.horizontal, 10)
                .padding(.bottom, 3)

            ForEach(tabs, id: \.self) { tab in
                sidebarRow(tab)
            }
        }
    }

    private func sidebarRow(_ tab: ConsoleStore.PrefsTab) -> some View {
        let selected = store.selectedPrefsTab == tab
        return Button {
            store.selectedPrefsTab = tab
        } label: {
            HStack(spacing: 8.5) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selected ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .frame(width: 16)

                Text(tab.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if tab == .permissions && !tccTrusted {
                    Circle()
                        .fill(ConsolePalette.warning)
                        .frame(width: 6, height: 6)
                } else if tab == .lan, lanRunning {
                    Circle()
                        .fill(ConsolePalette.success)
                        .frame(width: 6, height: 6)
                } else if tab == .updates, updater.shouldShowSidebarPill {
                    Circle()
                        .fill(ConsolePalette.accent)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? ConsolePalette.sidebarSelected : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.canvasBorder : Color.clear, lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(ConsolePressButtonStyle())
    }

    // MARK: - Editorial Header (Embedded Mode)

    private var embeddedHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.selectedPrefsTab.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text(store.selectedPrefsTab.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }

            Spacer(minLength: 12)

            if store.selectedPrefsTab != .updates {
                headerTrailingAction
            }
        }
        .padding(.bottom, 4)
    }

    // MARK: - Sticky Detail Header (Standalone Mode)

    private var detailHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.selectedPrefsTab.title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text(store.selectedPrefsTab.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            headerTrailingAction
        }
        .padding(.horizontal, 26)
        .frame(height: 60)
        .background(ConsolePalette.floatingCanvas)
    }

    @ViewBuilder
    private var headerTrailingAction: some View {
        switch store.selectedPrefsTab {
        case .general:
            statusPill(
                label: daemonRunning ? L("Daemon Online", zh: "服务运行中") : L("Stopped", zh: "已停止"),
                tint: daemonRunning ? ConsolePalette.success : ConsolePalette.danger
            )
        case .permissions:
            ConsoleActionButton(
                L("Add Folder…", zh: "添加目录…"),
                icon: "folder.badge.plus",
                style: .secondary,
                compact: true,
                disabled: store.isUpdatingApprovals
            ) {
                store.chooseAndAddFolderApproval()
            }
        case .lan:
            HStack(spacing: 8) {
                if lanRunning, !lanEndpoint.isEmpty {
                    ConsoleActionButton(
                        store.copiedTextFeedback == "lan_endpoint" ? L("Copied", zh: "已复制") : L("Copy URL", zh: "复制地址"),
                        icon: "doc.on.doc",
                        style: .secondary,
                        compact: true
                    ) {
                        store.copyText(lanEndpoint, label: "lan_endpoint")
                    }
                }
                statusPill(
                    label: lanRunning ? L("Listening", zh: "监听中") : (lanEnabled ? L("Starting", zh: "启动中") : L("Stopped", zh: "未开启")),
                    tint: lanRunning ? ConsolePalette.success : (lanEnabled ? ConsolePalette.warning : ConsolePalette.textMuted)
                )
            }
        case .updates:
            updatePrimaryButton
        }
    }

    private func statusPill(label: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6.5, height: 6.5)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ConsolePalette.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(ConsolePalette.subsurface)
                .overlay(Capsule().strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1))
        )
    }

    // MARK: - 1. General & Access

    @ViewBuilder
    private var generalPane: some View {
        SettingsSectionCard(eyebrow: L("APPEARANCE & THEME", zh: "外观与主题")) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Appearance", zh: "外观模式"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Switch between Light, Dark, or follow macOS", zh: "切换浅色、深色或跟随系统外观"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                SettingsSegmentedControl(
                    options: AppAppearancePreference.allCases,
                    selection: Binding(
                        get: { store.appearancePreference },
                        set: { store.setAppearancePreference($0) }
                    ),
                    label: { $0.title },
                    icon: { ap in
                        switch ap {
                        case .system: return "circle.lefthalf.filled"
                        case .light: return "sun.max"
                        case .dark: return "moon"
                        }
                    }
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            ConsoleHairline()

            VStack(alignment: .leading, spacing: 10) {
                Text(L("Theme Palette", zh: "主题配色"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)

                HStack(spacing: 10) {
                    ForEach(AppThemePreset.allCases, id: \.self) { preset in
                        themePreviewCard(preset)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            ConsoleHairline()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Display Language", zh: "界面语言"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Applies immediately to windows and menu bar", zh: "立即生效于主窗口与状态栏菜单"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                SettingsSegmentedControl(
                    options: [AppLanguagePreference.system, .en, .zhHans],
                    selection: Binding(
                        get: { store.languagePreference },
                        set: { store.setLanguagePreference($0) }
                    ),
                    label: { pref in
                        switch pref {
                        case .system: return L("System", zh: "跟随系统")
                        case .en: return "English"
                        case .zhHans: return "简体中文"
                        }
                    },
                    icon: { _ in nil }
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }

        SettingsSectionCard(eyebrow: L("BACKGROUND SERVICE", zh: "后台与启动")) {
            HStack(spacing: 12) {
                SettingsIconBadge(
                    systemName: daemonRunning ? "bolt.fill" : "bolt.slash.fill",
                    tint: daemonRunning ? ConsolePalette.success : ConsolePalette.danger
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(daemonRunning ? L("Castor daemon is running", zh: "Castor 后台服务正在运行") : L("Castor daemon is stopped", zh: "Castor 后台服务未运行"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    if let health = store.daemonHealth, daemonRunning {
                        Text(
                            L(
                                "PID \(health.pid) · Uptime \(ConsoleDurationFormatter.format(seconds: health.uptimeSec))",
                                zh: "PID \(health.pid) · 已运行 \(ConsoleDurationFormatter.format(seconds: health.uptimeSec))"
                            )
                        )
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    } else {
                        Text(L("Local Unix socket & FSEvents supervisor", zh: "负责本地后台调度、队列与文件事件监听"))
                            .font(.system(size: 11))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                }
                Spacer(minLength: 12)
                ConsoleActionButton(
                    daemonRunning ? L("Restart", zh: "重启") : L("Start", zh: "启动"),
                    style: .secondary,
                    compact: true,
                    disabled: store.isManagingDaemon
                ) {
                    store.startOrRestartDaemon()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            ConsoleHairline()

            HStack(spacing: 12) {
                SettingsIconBadge(systemName: "power", tint: ConsolePalette.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Login Item", zh: "登录启动项"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Runs background daemon automatically at macOS login", zh: "随 macOS 登录自动启动后台守护进程"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                ConsoleActionButton(
                    L("Uninstall…", zh: "卸载…"),
                    style: .danger,
                    compact: true,
                    disabled: store.isManagingDaemon
                ) {
                    store.showUninstallConfirmation = true
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
    }

    // MARK: - 2. Permissions & Security

    @ViewBuilder
    private var permissionsTrustPane: some View {
        let connected = store.availableConnectedFolders
        let approvals = store.folderApprovals

        SettingsSectionCard(eyebrow: L("SYSTEM ACCESS & GEMINI", zh: "系统权限与 Gemini")) {
            HStack(spacing: 12) {
                SettingsIconBadge(
                    systemName: tccTrusted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill",
                    tint: tccTrusted ? ConsolePalette.success : ConsolePalette.warning
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(tccTrusted ? L("Accessibility Permission Granted", zh: "已授予辅助功能权限") : L("Accessibility Permission Required", zh: "需要授予辅助功能权限"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Allows Castor to automate Gemini desktop tasks cleanly.", zh: "允许 Castor 在后台调度并读取 Gemini 桌面端任务。"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    if !tccTrusted {
                        ConsoleActionButton(
                            onboarding.isResettingTCC ? L("Repairing…", zh: "修复中…") : L("Repair TCC", zh: "重置授权"),
                            style: .secondary,
                            compact: true,
                            disabled: onboarding.isResettingTCC
                        ) {
                            onboarding.resetStaleTCCEntry()
                        }
                    }
                    ConsoleActionButton(L("Setup Wizard…", zh: "权限向导…"), style: .secondary, compact: true) {
                        store.onOpenOnboardingRequested?()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            ConsoleHairline()

            HStack(spacing: 12) {
                SettingsIconBadge(
                    systemName: geminiInstalled ? "sparkles" : "exclamationmark.circle",
                    tint: geminiRunning ? ConsolePalette.accent : ConsolePalette.textSecondary
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        !geminiInstalled
                            ? L("Gemini App Not Found", zh: "未检测到 Gemini 应用")
                            : (geminiRunning ? L("Gemini Desktop Running", zh: "Gemini 桌面端运行中") : L("Gemini Desktop Installed (Idle)", zh: "Gemini 桌面端已安装（未运行）"))
                    )
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    Text(
                        (store.daemonHealth?.tccTrusted == true && geminiRunning)
                            ? L("Ready for background dispatch", zh: "可随时接收后台任务派发")
                            : L("Launches automatically when tasks are queued", zh: "派发后台任务时将自动唤醒")
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                ConsoleActionButton(L("Open Gemini", zh: "打开 Gemini"), style: .secondary, compact: true, disabled: !geminiInstalled) {
                    onboarding.openGeminiApp()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }

        SettingsSectionCard(
            eyebrow: L("CONNECTED WORKSPACES", zh: "已连接工作目录"),
            trailingText: connected.isEmpty ? nil : "\(connected.count)"
        ) {
            if connected.isEmpty {
                HStack(spacing: 10) {
                    SettingsIconBadge(systemName: "folder.badge.questionmark", tint: ConsolePalette.textSecondary)
                    Text(L("No connected workspace folders detected in Gemini yet.", zh: "尚未从 Gemini 检测到已连接的工作目录。"))
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            } else {
                ForEach(Array(connected.enumerated()), id: \.element) { idx, folder in
                    if idx > 0 {
                        ConsoleHairline().padding(.leading, 56)
                    }
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemName: "folder.fill", tint: ConsolePalette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ConsolePathFormatter.shortName(folder))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ConsolePalette.textPrimary)
                            Text(ConsolePathFormatter.tilde(folder))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 10)
                        Button {
                            store.revealPath(folder)
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 13))
                                .foregroundStyle(ConsolePalette.textSecondary)
                                .frame(width: 28, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(ConsolePalette.subsurface)
                                )
                        }
                        .buttonStyle(ConsolePressButtonStyle())
                        .help(L("Reveal in Finder", zh: "在访达中打开"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        }

        SettingsSectionCard(
            eyebrow: L("AUTO-ALLOW RULES", zh: "自动放行目录规则"),
            trailingText: approvals.isEmpty ? nil : "\(approvals.count)"
        ) {
            if approvals.isEmpty {
                HStack(spacing: 10) {
                    SettingsIconBadge(systemName: "checkmark.shield", tint: ConsolePalette.textSecondary)
                    Text(L("No auto-approval rules yet. When Gemini asks to trust a folder, choose \"Always Allow\" or click Add Folder above.", zh: "暂无自动放行目录规则。可在确认卡片点「始终允许」，或点击右上角「添加目录…」。"))
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            } else {
                ForEach(Array(approvals.enumerated()), id: \.element.path) { idx, rule in
                    if idx > 0 {
                        ConsoleHairline().padding(.leading, 56)
                    }
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemName: "checkmark.shield.fill", tint: ConsolePalette.success)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ConsolePathFormatter.shortName(rule.path))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ConsolePalette.textPrimary)
                            Text(ConsolePathFormatter.tilde(rule.path))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 10)
                        ConsoleActionButton(
                            L("Revoke", zh: "移除"),
                            style: .danger,
                            compact: true,
                            disabled: store.isUpdatingApprovals
                        ) {
                            store.revokeFolderApproval(path: rule.path)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    // MARK: - 4. LAN Sharing

    @ViewBuilder
    private var lanSharingPane: some View {
        let bindMode = store.lanStatus?.config.bindMode ?? .allInterfaces
        let rawToken = store.lanStatus?.config.token ?? ""
        let maskedToken = rawToken.isEmpty ? "—" : String(repeating: "•", count: min(24, max(8, rawToken.count)))
        let allowed = store.lanStatus?.config.allowedFolders ?? []
        let defaultDir = store.lanStatus?.config.defaultWorkspaceDir.map(LANConfigStore.normalizeFolderRoot)
        let snippet = store.lanClientSnippet(format: store.lanSnippetFormat)

        SettingsSectionCard(eyebrow: L("LAN MCP GATEWAY", zh: "局域网 MCP 网关")) {
            HStack(spacing: 12) {
                SettingsIconBadge(
                    systemName: lanRunning ? "network" : "network.slash",
                    tint: lanRunning ? ConsolePalette.success : ConsolePalette.textSecondary
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Enable LAN Sharing", zh: "开启局域网共享"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(
                        lanRunning
                            ? L("Listening on \(lanEndpoint)", zh: "正在监听 \(lanEndpoint)")
                            : L("Expose Streamable HTTP MCP endpoint over LAN", zh: "向同一局域网设备开放 Streamable HTTP MCP 服务")
                    )
                    .font(.system(size: 11, design: lanRunning ? .monospaced : .default))
                    .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { lanEnabled },
                        set: { store.setLANEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(store.isUpdatingLAN)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if let err = store.lanStatus?.lastError, !err.isEmpty, lanEnabled {
                ConsoleHairline()
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.danger)
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.danger)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(ConsolePalette.danger.opacity(0.08))
            }

            ConsoleHairline()

            HStack(spacing: 12) {
                Text(L("Bind Scope", zh: "监听范围"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer(minLength: 12)
                SettingsSegmentedControl(
                    options: [LANBindMode.allInterfaces, .loopbackOnly],
                    selection: Binding(
                        get: { bindMode },
                        set: { store.setLANBindMode($0) }
                    ),
                    label: { mode in
                        switch mode {
                        case .allInterfaces: return L("LAN (0.0.0.0)", zh: "全部网卡 (0.0.0.0)")
                        case .loopbackOnly: return L("Localhost (127.0.0.1)", zh: "仅本机 (127.0.0.1)")
                        }
                    },
                    icon: { _ in nil }
                )
                .disabled(store.isUpdatingLAN)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            ConsoleHairline()

            HStack(spacing: 10) {
                Text(L("Port", zh: "监听端口"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer(minLength: 12)
                TextField("17890", text: $store.lanPortDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .frame(width: 86)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(ConsolePalette.inputFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(ConsolePalette.controlBorder, lineWidth: 1)
                            )
                    )

                ConsoleActionButton(L("Apply", zh: "应用"), style: .secondary, compact: true, disabled: store.isUpdatingLAN) {
                    store.applyLANPort()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }

        SettingsSectionCard(eyebrow: L("ACCESS TOKEN", zh: "访问令牌")) {
            HStack(spacing: 8) {
                Text(store.lanShowToken ? rawToken : maskedToken)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(ConsolePalette.codeBlockBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                            )
                    )

                ConsoleActionButton(store.lanShowToken ? L("Hide", zh: "隐藏") : L("Show", zh: "显示"), style: .secondary, compact: true) {
                    store.lanShowToken.toggle()
                }
                ConsoleActionButton(
                    store.copiedTextFeedback == "lan_token" ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"),
                    style: .secondary,
                    compact: true,
                    disabled: rawToken.isEmpty
                ) {
                    store.copyText(rawToken, label: "lan_token")
                }
                ConsoleActionButton(L("Rotate", zh: "轮换"), style: .secondary, compact: true, disabled: store.isUpdatingLAN) {
                    store.rotateLANToken()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }

        SettingsSectionCard(eyebrow: L("SHARED WORKSPACES", zh: "共享工作目录")) {
            if store.availableConnectedFolders.isEmpty {
                Text(L("Connect workspace folders in Gemini first.", zh: "请先在 Gemini 中连接本地工作目录。"))
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            } else {
                ForEach(Array(store.availableConnectedFolders.enumerated()), id: \.element) { idx, folder in
                    if idx > 0 {
                        ConsoleHairline().padding(.leading, 56)
                    }
                    let normalized = LANConfigStore.normalizeFolderRoot(folder)
                    let isAllowed = allowed.contains(normalized)
                    let isDefault = defaultDir == normalized
                    HStack(spacing: 12) {
                        SettingsIconBadge(
                            systemName: "folder.fill",
                            tint: isAllowed ? ConsolePalette.accent : ConsolePalette.textSecondary
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ConsolePathFormatter.shortName(folder))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ConsolePalette.textPrimary)
                            Text(ConsolePathFormatter.tilde(folder))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if isAllowed {
                            if isDefault {
                                Text(L("Default", zh: "默认"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(ConsolePalette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(ConsolePalette.accent.opacity(0.14)))
                            } else {
                                ConsoleActionButton(L("Set Default", zh: "设为默认"), style: .secondary, compact: true, disabled: store.isUpdatingLAN) {
                                    store.setLANDefaultWorkspace(folder)
                                }
                            }
                        }
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { isAllowed },
                                set: { _ in store.toggleLANAllowedFolder(folder) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(store.isUpdatingLAN)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        }

        SettingsSectionCard(eyebrow: L("CLIENT CONFIG", zh: "客户端连接配置")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SettingsSegmentedControl(
                        options: ConsoleStore.LANSnippetFormat.allCases,
                        selection: $store.lanSnippetFormat,
                        label: { $0.label },
                        icon: { _ in nil }
                    )
                    Spacer()
                    ConsoleActionButton(
                        store.copiedTextFeedback == "lan_snippet" ? L("Copied", zh: "已复制") : L("Copy Config", zh: "复制配置"),
                        icon: "doc.on.doc",
                        style: .secondary,
                        compact: true
                    ) {
                        store.copyText(snippet, label: "lan_snippet")
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(store.lanSnippetFormat.label.uppercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .tracking(0.7)
                            .foregroundStyle(ConsolePalette.textMuted)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)

                    ConsoleHairline()

                    Text(snippet)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(ConsolePalette.codeBlockBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                        )
                )
            }
            .padding(16)
        }
    }

    // MARK: - 4. About & Updates

    @ViewBuilder
    private var updatesPane: some View {
        SettingsSectionCard(eyebrow: L("VERSION & UPDATES", zh: "版本与更新")) {
            HStack(spacing: 14) {
                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: onboarding.appBundleURL))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Castor v\(updater.currentVersion)")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(updateStatusLine)
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                updatePrimaryButton
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            if case .downloading(_, let progress, _) = updater.state {
                ConsoleHairline()
                ProgressView(value: progress)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }

            ConsoleHairline()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Automatically check for updates", zh: "自动检查更新"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Checks GitHub Releases periodically in the background", zh: "后台定时检测 GitHub Releases 新版本"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { updater.autoCheckEnabled },
                        set: { updater.setAutoCheckEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }

        if let release = currentReleaseInfo {
            SettingsSectionCard(eyebrow: L("RELEASE NOTES (v\(release.version))", zh: "更新说明 (v\(release.version))")) {
                Group {
                    if !release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ConsoleMarkdownView(markdown: release.notes, compact: true)
                    } else {
                        Text(L("Maintenance & stability improvements.", zh: "包含功能优化与稳定性改进。"))
                            .font(.system(size: 12))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                }
                .padding(16)
            }
        }

        SettingsSectionCard(eyebrow: L("CHANNELS", zh: "下载与升级方式")) {
            HStack(spacing: 12) {
                SettingsIconBadge(systemName: "shippingbox.fill", tint: ConsolePalette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("GitHub Releases", zh: "GitHub 发布页"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Download signed DMG bundles and release changelogs", zh: "获取官方签名安装包与历史更新日志"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                Spacer(minLength: 12)
                ConsoleActionButton(L("Open in Browser", zh: "打开网页"), icon: "arrow.up.right", style: .secondary, compact: true) {
                    updater.openReleasePage(currentReleaseInfo?.htmlURL)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            ConsoleHairline()

            HStack(spacing: 10) {
                Text("brew upgrade --cask cluas/tap/castor")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(ConsolePalette.codeBlockBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                            )
                    )

                ConsoleActionButton(
                    store.copiedTextFeedback == "brew_upgrade" ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"),
                    icon: "doc.on.doc",
                    style: .secondary,
                    compact: true
                ) {
                    let cmd = updater.copyBrewUpgradeCommand()
                    store.copyText(cmd, label: "brew_upgrade")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var currentReleaseInfo: UpdateReleaseInfo? {
        switch updater.state {
        case .available(let rel), .downloading(let rel, _, _), .readyToRestart(let rel):
            return rel
        default:
            return nil
        }
    }

    private var updateStatusLine: String {
        switch updater.state {
        case .idle:
            return L("Ready to check GitHub Releases for updates.", zh: "可随时检查 GitHub Releases 最新版本。")
        case .checking:
            return L("Checking GitHub Releases…", zh: "正在检查更新…")
        case .upToDate(let checkedAt):
            return L("Up to date · checked \(ConsoleDurationFormatter.shortTime(checkedAt))", zh: "已是最新版本 · \(ConsoleDurationFormatter.shortTime(checkedAt)) 已检查")
        case .available(let rel):
            return L("Castor v\(rel.version) is available", zh: "发现新版本 Castor v\(rel.version)")
        case .downloading(_, let progress, let stage):
            return "\(stage.localizedLabel) (\(Int(progress * 100))%)"
        case .readyToRestart(let rel):
            return L("Castor v\(rel.version) installed — restart to switch", zh: "v\(rel.version) 已安装就绪，重启即可生效")
        case .error(let msg, _):
            return msg
        }
    }

    // MARK: - Mini Theme Window Preview Card

    private func themePreviewCard(_ preset: AppThemePreset) -> some View {
        let selected = store.themePreset == preset
        let hovered = store.hoveredThemePreset == preset
        let isDark = colorScheme == .dark
        let p = preset.palette
        let railColor = isDark ? p.darkListCanvas.color : p.lightListCanvas.color
        let canvasColor = isDark ? p.darkDetailCanvas.color : p.lightDetailCanvas.color
        let cardColor = isDark ? p.darkElevated.color : p.lightElevated.color
        let accentColor = isDark ? p.darkAccent.color : p.lightAccent.color
        let textBarColor = (isDark ? Color.white : Color.black).opacity(isDark ? 0.28 : 0.22)

        return Button {
            store.setThemePreset(preset)
        } label: {
            VStack(spacing: 7) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(accentColor.opacity(0.85))
                            .frame(width: 14, height: 3.5)
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(textBarColor)
                            .frame(width: 18, height: 3)
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(textBarColor.opacity(0.6))
                            .frame(width: 12, height: 3)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 7)
                    .padding(.horizontal, 5)
                    .frame(maxHeight: .infinity)
                    .frame(width: 30, alignment: .leading)
                    .background(railColor)

                    Rectangle()
                        .fill((isDark ? Color.white : Color.black).opacity(0.08))
                        .frame(width: 0.75)

                    ZStack(alignment: .topLeading) {
                        canvasColor
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(accentColor)
                                    .frame(width: 5, height: 5)
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(textBarColor)
                                    .frame(width: 24, height: 3.5)
                            }
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(cardColor)
                                .frame(height: 18)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .strokeBorder((isDark ? Color.white : Color.black).opacity(0.08), lineWidth: 0.5)
                                )
                        }
                        .padding(6)
                    }
                }
                .frame(height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(selected ? ConsolePalette.accent : ConsolePalette.controlBorder, lineWidth: selected ? 1.75 : 0.75)
                )

                HStack(spacing: 3) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(ConsolePalette.accent)
                            .transition(.scale.combined(with: .opacity))
                    }
                    Text(preset.title)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                        .lineLimit(1)
                }
                .animation(ConsoleMotion.segment, value: selected)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? ConsolePalette.rowSelected : (hovered ? ConsolePalette.subsurface.opacity(0.85) : ConsolePalette.subsurface.opacity(0.5)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.accent.opacity(0.65) : (hovered ? ConsolePalette.controlBorder : ConsolePalette.hairline), lineWidth: 1)
                    )
            )
            .scaleEffect(hovered && !selected ? 1.025 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(ConsolePressButtonStyle())
        .onHover { isOver in
            withAnimation(ConsoleMotion.hover) {
                store.hoveredThemePreset = isOver ? preset : (store.hoveredThemePreset == preset ? nil : store.hoveredThemePreset)
            }
        }
    }

    @ViewBuilder
    private var updatePrimaryButton: some View {
        switch updater.state {
        case .checking:
            ProgressView().controlSize(.small)
        case .available(let rel):
            if updater.installability.canInstallInPlace, rel.dmgURL != nil {
                ConsoleActionButton(L("Download & Install", zh: "下载并安装"), style: .primary, compact: true) {
                    updater.downloadAndInstallUpdate()
                }
            } else {
                ConsoleActionButton(L("View Release", zh: "查看发布页"), style: .secondary, compact: true) {
                    updater.openReleasePage(rel.htmlURL)
                }
            }
        case .downloading:
            EmptyView()
        case .readyToRestart:
            ConsoleActionButton(L("Restart Castor", zh: "重启应用以完成更新"), style: .confirm, compact: true) {
                updater.restartIntoUpdatedApp()
            }
        default:
            ConsoleActionButton(L("Check for Updates", zh: "检查更新"), style: .secondary, compact: true) {
                updater.checkForUpdates(manual: true)
            }
        }
    }
}

// MARK: - Studio Primitives for Settings

private struct SettingsSectionCard<Content: View>: View {
    let eyebrow: String
    let trailingText: String?
    let content: Content

    init(
        eyebrow: String,
        trailingText: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.eyebrow = eyebrow
        self.trailingText = trailingText
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(eyebrow)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(ConsolePalette.textMuted)
                Spacer()
                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                }
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct SettingsIconBadge: View {
    let systemName: String
    let tint: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.13))
            )
    }
}

private struct SettingsSegmentedControl<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    let icon: (Option) -> String?
    @Namespace private var segNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = (option == selection)
                Button {
                    withAnimation(ConsoleMotion.segment) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 4.5) {
                        if let iconName = icon(option) {
                            Image(systemName: iconName)
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        Text(label(option))
                            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(selected ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(ConsolePalette.elevatedSurface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                                )
                                .matchedGeometryEffect(id: "segThumb", in: segNamespace)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(ConsolePressButtonStyle())
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ConsolePalette.segmentedTrack)
        )
        .animation(ConsoleMotion.segment, value: selection)
    }
}

// MARK: - Magpie-Inspired Agents & Integrations Tab

internal struct MagpieAgentsView: View {
    @ObservedObject var store: ConsoleStore
    @ObservedObject var onboarding: OnboardingViewModel

    init(store: ConsoleStore) {
        self.store = store
        self.onboarding = store.onboardingViewModel
    }

    private var lanEnabled: Bool { store.lanStatus?.config.enabled ?? false }
    private var lanRunning: Bool { store.lanStatus?.running ?? false }
    private var lanEndpoint: String { store.lanEndpointURL }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBar
                editorsCard
                lanAndWorkspaceCard
                cliQuickstartCard
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(ConsolePalette.floatingCanvas)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("AGENTS & INTEGRATIONS", zh: "AGENTS 与本地集成"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(ConsolePalette.textMuted)
                Text(L("Connect local coding agents, CLI shortcuts, and LAN MCP access", zh: "配置本地 AI 编程客户端、命令行工具与局域网 MCP 网关"))
                    .font(.system(size: 13))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }

            Spacer(minLength: 12)

            Text(L("\(onboarding.selectedAgents.count) of 4 selected", zh: "已选 \(onboarding.selectedAgents.count) / 4 项"))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(ConsolePalette.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(ConsolePalette.subsurface)
                        .overlay(Capsule().strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1))
                )

            Button {
                store.openSettings(.general)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                    Text(L("Settings…", zh: "完整设置…"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(ConsolePalette.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.elevatedSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                        )
                )
            }
            .buttonStyle(ConsolePressButtonStyle())
        }
    }

    private var editorsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(L("AI EDITORS & CLI", zh: "AI 编辑器与命令行"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(ConsolePalette.textMuted)
                Spacer()
                if let err = onboarding.installErrorMessage {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.danger)
                        .lineLimit(1)
                } else if let msg = onboarding.installStatusMessage {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(onboarding.installDone ? ConsolePalette.success : ConsolePalette.accent)
                        .lineLimit(1)
                }
                ConsoleActionButton(
                    onboarding.isInstalling ? L("Applying…", zh: "应用中…") : L("Apply Integrations", zh: "应用集成配置"),
                    style: .primary,
                    compact: true,
                    disabled: onboarding.isInstalling
                ) {
                    onboarding.installAndActivate()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().overlay(ConsolePalette.hairline)

            agentRow(.antigravity, title: "Antigravity CLI", configPath: "~/.gemini/config/mcp_config.json")
            Divider().overlay(ConsolePalette.hairline).padding(.leading, 16)
            agentRow(.claude, title: "Claude Code", configPath: "~/.claude.json")
            Divider().overlay(ConsolePalette.hairline).padding(.leading, 16)
            agentRow(.codex, title: "Codex CLI", configPath: "~/.codex/config.toml")
            Divider().overlay(ConsolePalette.hairline).padding(.leading, 16)
            agentRow(.cursor, title: "Cursor", configPath: "~/.cursor/mcp.json")

            Divider().overlay(ConsolePalette.hairline)

            HStack(spacing: 20) {
                Toggle(isOn: $onboarding.installLaunchAgent) {
                    Text(L("Start daemon at login", zh: "登录时自动启动后台服务"))
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textPrimary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)

                Toggle(isOn: $onboarding.installCliSymlink) {
                    Text(L("Install ~/.local/bin/castor", zh: "安装终端命令 (~/.local/bin/castor)"))
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textPrimary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                )
        )
    }

    private func agentRow(_ agent: AgentTarget, title: String, configPath: String) -> some View {
        let checked = onboarding.selectedAgents.contains(agent)
        let detected = onboarding.detectedAgents.contains(agent)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    if detected {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(ConsolePalette.success)
                                .frame(width: 5, height: 5)
                            Text(L("Detected", zh: "已检测到"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(ConsolePalette.success)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ConsolePalette.success.opacity(0.12)))
                    }
                }
                Text(configPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }
            Spacer(minLength: 12)
            Toggle(
                "",
                isOn: Binding(
                    get: { checked },
                    set: { _ in onboarding.toggleAgent(agent) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var lanAndWorkspaceCard: some View {
        let allowedCount = store.lanStatus?.config.allowedFolders.count ?? 0
        let connectedCount = store.availableConnectedFolders.count

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Circle()
                    .fill(lanRunning ? ConsolePalette.success : (lanEnabled ? ConsolePalette.warning : ConsolePalette.textMuted))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("LAN MCP Gateway", zh: "局域网 MCP 网关"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(
                        lanRunning
                            ? L("Listening on \(lanEndpoint) · \(allowedCount)/\(connectedCount) shared workspaces", zh: "监听中 \(lanEndpoint) · 已共享 \(allowedCount)/\(connectedCount) 个工作区")
                            : L("Expose Castor MCP tools over your local network · \(connectedCount) connected workspaces", zh: "向同一局域网设备开放 Castor MCP 工具 · 已连接 \(connectedCount) 个工作区")
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                }

                Spacer(minLength: 12)

                if !lanEndpoint.isEmpty && lanRunning {
                    Button(store.copiedTextFeedback == "lan_endpoint" ? L("Copied", zh: "已复制") : L("Copy URL", zh: "复制地址")) {
                        store.copyText(lanEndpoint, label: "lan_endpoint")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(L("Configure…", zh: "高级配置…")) {
                    store.openSettings(.lan)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Toggle(
                    "",
                    isOn: Binding(
                        get: { lanEnabled },
                        set: { store.setLANEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(store.isUpdatingLAN)
            }
            .padding(16)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                )
        )
    }

    private var cliQuickstartCard: some View {
        let exampleDir = store.availableConnectedFolders.first.map(ConsolePathFormatter.tilde) ?? "~/code/my-app"
        let cmd = "castor run --dir \(exampleDir) \"Inspect the repository\""

        return HStack(spacing: 12) {
            Text(L("CLI", zh: "命令行"))
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(ConsolePalette.textMuted)
                .frame(width: 44, alignment: .leading)

            Text(cmd)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(ConsolePalette.textPrimary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 12)

            Button(store.copiedTextFeedback == "quickstart" ? L("Copied", zh: "已复制") : L("Copy", zh: "复制")) {
                store.copyText(cmd, label: "quickstart")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                )
        )
    }
}
