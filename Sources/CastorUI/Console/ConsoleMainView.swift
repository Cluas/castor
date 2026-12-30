import AppKit
import CastorProtocol
import SwiftUI

internal struct ConsoleMainView: View {
    @ObservedObject var store: ConsoleStore
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var navNamespace

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        ZStack {
            HStack(spacing: 0) {
                if !store.sidebarCollapsed {
                    magpieLeftSidebar
                        .frame(width: 212)
                        .clipped()
                        .transition(.move(edge: .leading).combined(with: .opacity))

                    ConsoleHairline(vertical: true)
                }

                VStack(spacing: 0) {
                    topUtilityStrip
                        .frame(height: 48)

                    ConsoleHairline()

                    mainContentPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(ConsoleMotion.sidebar, value: store.sidebarCollapsed)
            .ignoresSafeArea(.container, edges: .top)
            .background(ConsolePalette.detailCanvas)

            if store.showCommandPalette {
                Color.black.opacity(colorScheme == .dark ? 0.42 : 0.16)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(ConsoleMotion.overlay) {
                            store.showCommandPalette = false
                            store.commandPaletteQuery = ""
                        }
                    }
                    .transition(.opacity)
                    .zIndex(20)
                CommandPaletteOverlay(store: store)
                    .transition(
                        .opacity
                            .combined(with: .scale(scale: 0.96, anchor: .top))
                            .combined(with: .offset(y: -8))
                    )
                    .zIndex(21)
            }

            if let toast = store.toastMessage {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 7) {
                            Circle()
                                .fill(store.toastIsError ? ConsolePalette.danger : ConsolePalette.success)
                                .frame(width: 6, height: 6)
                            Text(toast)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(ConsolePalette.textPrimary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(ConsolePalette.elevatedSurface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.5)
                                )
                                .shadow(
                                    color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.09),
                                    radius: 8,
                                    y: 3
                                )
                        )
                        .padding(16)
                    }
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(30)
            }
        }
        .animation(ConsoleMotion.overlay, value: store.toastMessage != nil)
        .frame(minWidth: 940, minHeight: 600)
    }

    // MARK: - Magpie Left Navigation Sidebar (212pt, Collapsible)

    private var magpieLeftSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ConsoleToolbarIconButton(
                    systemName: "sidebar.left",
                    help: L("Toggle Sidebar (⌘\\)", zh: "收起侧边栏 (⌘\\)")
                ) {
                    store.toggleSidebar()
                }

                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))

                Text("Castor")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.leading, 74)
            .padding(.trailing, 10)
            .frame(height: 48)

            ConsoleHairline()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    sidebarSection(
                        eyebrow: L("WORKSPACE", zh: "工作区"),
                        tabs: [.tasks, .pool]
                    )
                    sidebarSection(
                        eyebrow: L("ROUTING & AGENTS", zh: "调度与集成"),
                        tabs: [.routing, .integrations]
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            Spacer(minLength: 0)

            ConsoleHairline()

            let subCount = ConsoleStore.PrefsTab.allCases.count
            let subExpandedHeight = CGFloat(subCount) * 26 + CGFloat(max(0, subCount - 1)) * 2 + 6

            VStack(alignment: .leading, spacing: 0) {
                settingsSubTree
                    .frame(height: store.settingsExpanded ? subExpandedHeight : 0, alignment: .bottom)
                    .clipped()
                    .opacity(store.settingsExpanded ? 1 : 0)
                    .allowsHitTesting(store.settingsExpanded)
                    .animation(
                        store.isSnapshot ? nil : (store.settingsExpanded ? ConsoleMotion.navSubOpen : ConsoleMotion.navSubClose),
                        value: store.settingsExpanded
                    )

                settingsFootButton

                footerStatusLine
                    .padding(.top, 5)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(ConsolePalette.listCanvas)
    }

    private func sidebarSection(eyebrow: String, tabs: [ConsoleStore.ConsoleTab]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(eyebrow)
                .font(.system(size: 10.5, weight: .medium))
                .tracking(0.5)
                .foregroundStyle(ConsolePalette.textMuted)
                .padding(.horizontal, 8)
                .padding(.bottom, 3)

            ForEach(tabs, id: \.self) { tab in
                sidebarNavRow(tab)
            }
        }
    }

    private func sidebarNavRow(_ tab: ConsoleStore.ConsoleTab) -> some View {
        let selected = store.selectedTab == tab
        let hovered = store.hoveredTab == tab
        let badgeCount: Int = {
            switch tab {
            case .tasks: return store.attentionTaskCount
            case .pool: return store.poolStatus?.slots.count ?? 0
            case .routing:
                let c = store.accountsList?.accounts.count ?? 0
                return c > 1 ? c : 0
            default: return 0
            }
        }()

        return Button {
            store.selectTab(tab)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .frame(width: 16)
                    .symbolEffect(.bounce.up.byLayer, value: hovered)

                Text(tab.toolbarLabel)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(tab == .tasks ? ConsolePalette.warning : ConsolePalette.textMuted)
                        .monospacedDigit()
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(tab == .tasks ? ConsolePalette.warning.opacity(0.16) : ConsolePalette.subsurface)
                        )
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.sidebarSelected)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "sidebarTopPill", in: navNamespace)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.rowHover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(ConsoleSidebarRowButtonStyle())
        .onHover { isOver in
            withAnimation(ConsoleMotion.hover) {
                store.hoveredTab = isOver ? tab : (store.hoveredTab == tab ? nil : store.hoveredTab)
            }
        }
    }

    private var settingsSubTree: some View {
        let tabs = ConsoleStore.PrefsTab.allCases
        let count = tabs.count
        return HStack(alignment: .top, spacing: 8) {
            Rectangle()
                .fill(ConsolePalette.hairline)
                .frame(width: 1)
                .padding(.vertical, 3)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(tabs.enumerated()), id: \.element) { idx, prefTab in
                    let reverseIdx = max(0, count - 1 - idx)
                    settingsSubRow(prefTab)
                        .opacity(store.settingsExpanded ? 1 : 0)
                        .offset(y: store.settingsExpanded ? 0 : 6)
                        .animation(
                            store.isSnapshot
                                ? nil
                                : (store.settingsExpanded
                                    ? ConsoleMotion.navSubOpen.delay(0.025 + Double(reverseIdx) * 0.022)
                                    : ConsoleMotion.navSubClose),
                            value: store.settingsExpanded
                        )
                }
            }
        }
        .padding(.leading, 16)
        .padding(.bottom, 6)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func settingsSubRow(_ tab: ConsoleStore.PrefsTab) -> some View {
        let selected = store.selectedPrefsTab == tab
        let hovered = store.hoveredPrefsTab == tab
        let lanRunning = store.lanStatus?.running ?? false

        return Button {
            store.selectPrefsTab(tab)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textMuted)
                    .frame(width: 14)
                    .symbolEffect(.bounce.up.byLayer, value: hovered)

                Text(tab.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if tab == .permissions && !store.effectiveTCCTrusted {
                    Circle()
                        .fill(ConsolePalette.warning)
                        .frame(width: 5.5, height: 5.5)
                } else if tab == .lan && lanRunning {
                    Circle()
                        .fill(ConsolePalette.success)
                        .frame(width: 5.5, height: 5.5)
                } else if tab == .updates && store.updater.shouldShowSidebarPill {
                    Circle()
                        .fill(ConsolePalette.accent)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background {
                if selected && store.settingsExpanded {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConsolePalette.sidebarSelected)
                        .matchedGeometryEffect(id: "settingsSubPill", in: navNamespace)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ConsolePalette.rowHover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(ConsoleSidebarRowButtonStyle())
        .onHover { isOver in
            withAnimation(ConsoleMotion.hover) {
                store.hoveredPrefsTab = isOver ? tab : (store.hoveredPrefsTab == tab ? nil : store.hoveredPrefsTab)
            }
        }
    }

    private var settingsFootButton: some View {
        let selected = store.selectedTab == .settings
        let hovered = store.hoveredTab == .settings
        return Button {
            store.toggleOrOpenSettings()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .frame(width: 16)
                    .rotationEffect(.degrees(Double(store.settingsGearSpinCount) * 60))
                    .animation(store.isSnapshot ? nil : ConsoleMotion.gearSpin, value: store.settingsGearSpinCount)

                Text(L("Settings", zh: "设置"))
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !store.settingsExpanded && store.updater.shouldShowSidebarPill {
                    Circle()
                        .fill(ConsolePalette.accent)
                        .frame(width: 6, height: 6)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected || hovered ? ConsolePalette.textSecondary : ConsolePalette.textMuted)
                    .rotationEffect(.degrees(store.settingsExpanded ? -90 : 0))
                    .animation(store.isSnapshot ? nil : ConsoleMotion.chevronTurn, value: store.settingsExpanded)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.sidebarSelected)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "sidebarTopPill", in: navNamespace)
                } else if hovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.rowHover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(ConsoleSidebarRowButtonStyle())
        .help(store.settingsExpanded ? L("Collapse Settings menu", zh: "收起设置子菜单") : L("Open & expand Settings", zh: "展开设置子菜单"))
        .onHover { isOver in
            withAnimation(ConsoleMotion.hover) {
                store.hoveredTab = isOver ? .settings : (store.hoveredTab == .settings ? nil : store.hoveredTab)
                if isOver {
                    store.settingsGearSpinCount &+= 1
                }
            }
        }
    }

    private var footerStatusLine: some View {
        HStack(spacing: 6) {
            if !store.effectiveTCCTrusted {
                Button {
                    store.onOpenOnboardingRequested?()
                } label: {
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(ConsolePalette.warning)
                            .frame(width: 6, height: 6)
                        Text(L("Grant Access", zh: "待授予权限"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(ConsolePalette.warning)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Circle()
                    .fill(store.daemonConnected ? ConsolePalette.success : ConsolePalette.danger)
                    .frame(width: 6, height: 6)
                Text(store.daemonConnected ? L("Daemon Online", zh: "服务在线") : L("Daemon Offline", zh: "服务未运行"))
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text("v\(store.updater.currentVersion)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(ConsolePalette.textMuted)
        }
        .padding(.horizontal, 8)
        .padding(.top, 5)
        .padding(.bottom, 2)
    }

    // MARK: - Top Utility Strip

    private var topUtilityStrip: some View {
        HStack(spacing: 12) {
            if store.sidebarCollapsed {
                HStack(spacing: 8) {
                    ConsoleToolbarIconButton(
                        systemName: "sidebar.left",
                        help: L("Show Sidebar (⌘\\)", zh: "展开侧边栏 (⌘\\)")
                    ) {
                        store.toggleSidebar()
                    }

                    Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                }
                .padding(.leading, 76)
            }

            headerBreadcrumb
                .padding(.leading, store.sidebarCollapsed ? 0 : 18)

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                if let pending = store.daemonHealth?.pendingAccountSwitch {
                    Button {
                        store.cancelPendingAccountSwitch()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(ConsolePalette.warning)
                                .frame(width: 5.5, height: 5.5)
                            Text("→ \(store.displayName(for: pending.targetAlias))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(ConsolePalette.warning)
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(ConsolePalette.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 25)
                        .background(
                            Capsule()
                                .fill(ConsolePalette.warning.opacity(0.12))
                        )
                    }
                    .buttonStyle(.plain)
                    .help(L("Cancel pending account switch", zh: "取消待定账号切换"))
                }

                accountSwitcherPill

                ConsoleToolbarIconButton(
                    systemName: "magnifyingglass",
                    help: L("Quick Jump (⌘K)", zh: "快速跳转 (⌘K)")
                ) {
                    withAnimation(ConsoleMotion.overlay) {
                        store.commandPaletteQuery = ""
                        store.showCommandPalette = true
                    }
                }

                ConsoleToolbarIconButton(
                    systemName: colorScheme == .dark ? "sun.max" : "moon",
                    help: colorScheme == .dark
                        ? L("Switch to Light Appearance", zh: "切换为浅色外观")
                        : L("Switch to Dark Appearance", zh: "切换为深色外观")
                ) {
                    store.toggleLightDarkAppearance()
                }
            }
            .padding(.trailing, 14)
        }
        .background(ConsolePalette.toolbarBackground)
    }

    @ViewBuilder
    private var headerBreadcrumb: some View {
        Group {
            if store.selectedTab == .settings {
                HStack(spacing: 6) {
                    Text(L("Settings", zh: "设置"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    Text("/")
                        .font(.system(size: 12))
                        .foregroundStyle(ConsolePalette.textMuted)
                    Text(store.selectedPrefsTab.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                }
            } else {
                Text(store.selectedTab.toolbarLabel)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
            }
        }
        .id("\(store.selectedTab.rawValue)-\(store.selectedPrefsTab.rawValue)")
        .transition(.opacity.combined(with: .offset(y: 3)))
        .animation(ConsoleMotion.page, value: store.selectedTab)
        .animation(ConsoleMotion.page, value: store.selectedPrefsTab)
    }

    private var accountSwitcherPill: some View {
        let activeInfo = store.activeAccountInfo
        let statusKey: String = {
            if store.isSwitchingAccount { return "busy" }
            if store.daemonHealth?.pendingAccountSwitch != nil { return "cooldown" }
            return "active"
        }()

        return Button {
            store.showAccountPopover.toggle()
            if store.showAccountPopover {
                Task { await store.refreshAccounts(syncLabels: false) }
            }
        } label: {
            HStack(spacing: 6) {
                ConsoleAccountMonogram(
                    label: store.profileDisplayName,
                    status: statusKey,
                    size: 19,
                    avatarPath: activeInfo?.avatarPath,
                    colorSeed: store.activeAccountAlias
                )
                Text(store.profileDisplayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: 148, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textMuted)
            }
            .padding(.horizontal, 8)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(store.showAccountPopover ? ConsolePalette.rowSelected : ConsolePalette.subsurface.opacity(0.75))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(ConsolePalette.hairline, lineWidth: 0.5)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(ConsolePressButtonStyle())
        .popover(isPresented: $store.showAccountPopover, arrowEdge: .bottom) {
            AccountSwitcherPopover(store: store)
        }
    }

    // MARK: - Main Workspace Content

    private var mainContentPane: some View {
        ZStack {
            Group {
                switch store.selectedTab {
                case .tasks:
                    TasksWorkbenchView(store: store)
                case .routing:
                    RoutingTopologyView(store: store)
                case .pool:
                    SlotPoolView(store: store)
                case .integrations:
                    MagpieAgentsView(store: store)
                case .settings:
                    IntegrationsView(store: store, isStandaloneWindow: false, showEmbeddedSidebar: false)
                }
            }
            .id(store.selectedTab)
            .transition(.opacity.combined(with: .offset(y: 6)))
        }
        .animation(ConsoleMotion.page, value: store.selectedTab)
    }
}

// MARK: - Native Account Switcher Popover (Anchors Downward from Top Bar)

internal struct AccountSwitcherPopover: View {
    @ObservedObject var store: ConsoleStore

    var body: some View {
        let _ = store.themeRevision
        let accounts = store.accountsList?.accounts ?? []
        let activeAlias = store.activeAccountAlias

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("GEMINI ACCOUNTS", zh: "GEMINI 账号"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textMuted)
                    .tracking(0.5)
                Spacer()
                Button {
                    Task { await store.refreshAccounts(syncLabels: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                .buttonStyle(.plain)
                .help(L("Sync account names & avatars from Gemini", zh: "从 Gemini 同步账号名与头像"))
            }
            .padding(.horizontal, 4)

            if accounts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("No Gemini accounts detected yet", zh: "暂未检测到 Gemini 账号"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L("Open Routing to configure account switching.", zh: "打开「账号路由」配置多账号切换。"))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(accounts, id: \.alias) { acct in
                        let isActive = acct.isActive || acct.alias == activeAlias
                        let name = store.displayName(for: acct.alias)
                        let secondary: String = {
                            if let email = acct.email?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !email.isEmpty,
                               email != name
                            {
                                return email
                            }
                            if acct.authorizedFolders.isEmpty {
                                return acct.alias
                            }
                            return L("\(acct.authorizedFolders.count) folders", zh: "\(acct.authorizedFolders.count) 个目录")
                        }()

                        Button {
                            if isActive {
                                store.showAccountPopover = false
                            } else {
                                store.requestAccountSwitch(targetAlias: acct.alias)
                            }
                        } label: {
                            HStack(spacing: 9) {
                                ConsoleAccountMonogram(
                                    label: name,
                                    status: isActive ? "active" : (acct.activeTaskCount > 0 ? "busy" : "ready"),
                                    size: 24,
                                    avatarPath: acct.avatarPath,
                                    colorSeed: acct.alias
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(ConsolePalette.textPrimary)
                                        .lineLimit(1)
                                    Text(secondary)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(ConsolePalette.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(ConsolePalette.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isActive ? ConsolePalette.rowSelected : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(ConsolePressButtonStyle())
                    }
                }
            }

            if let pendingAlias = store.pendingSwitchPromptAlias {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        L(
                            "Tasks are running on \(store.profileDisplayName). Switch cleanly without interrupting them?",
                            zh: "\(store.profileDisplayName) 上有运行中任务。是否在完成后切换？"
                        )
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        ConsoleActionButton(L("After Tasks Finish", zh: "任务完成后切换"), style: .secondary, compact: true) {
                            store.requestAccountSwitch(targetAlias: pendingAlias, waitForIdle: true)
                        }
                        ConsoleActionButton(L("Cancel", zh: "取消"), style: .secondary, compact: true) {
                            store.pendingSwitchPromptAlias = nil
                        }
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(ConsolePalette.warning.opacity(0.10))
                )
            }

            if accounts.count > 1 {
                ConsoleHairline()
                Toggle(isOn: $store.showAllAccountsTasks) {
                    Text(L("Show tasks from all accounts", zh: "显示全部账号的任务"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                .toggleStyle(.checkbox)
                .padding(.horizontal, 4)
            }

            ConsoleHairline()

            Button {
                store.showAccountPopover = false
                store.selectTab(.routing)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11.5))
                    Text(L("Manage Routing Topology…", zh: "管理账号与目录路由…"))
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(ConsolePalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(ConsolePressButtonStyle())
        }
        .padding(10)
        .frame(width: 276)
        .background(ConsolePopoverBackdrop(isSnapshot: store.isSnapshot))
    }
}

// MARK: - Command Palette Overlay (⌘K)

internal struct CommandPaletteOverlay: View {
    @ObservedObject var store: ConsoleStore
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var queryFocused: Bool

    var body: some View {
        let _ = store.themeRevision
        let q = store.commandPaletteQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchingTasks = store.tasks.filter { task in
            guard !q.isEmpty else { return true }
            let hay = "\(task.convTitle ?? "") \(task.briefText) \(task.projectDir) \(task.taskId)".lowercased()
            return hay.contains(q)
        }.prefix(6)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textMuted)
                TextField(
                    L("Jump to thread, route, theme, or settings…", zh: "跳转到任务、路由、主题或设置…"),
                    text: $store.commandPaletteQuery
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($queryFocused)
                ConsoleKbdCap("Esc")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            ConsoleHairline()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    commandRow(title: L("New Task…", zh: "新建任务…"), icon: "square.and.pencil", shortcut: "⌘N") {
                        closePalette()
                        store.openNewTaskComposer()
                    }
                    commandRow(title: L("Sessions Pool", zh: "打开会话池"), icon: "square.stack.3d.up", shortcut: "⌘2") {
                        closePalette()
                        store.selectTab(.pool)
                    }
                    commandRow(title: L("Account Routing Topology", zh: "打开多账号路由视图"), icon: "arrow.triangle.branch", shortcut: "⌘3") {
                        closePalette()
                        store.selectTab(.routing)
                    }
                    commandRow(title: L("AI Editors & CLI", zh: "AI 客户端集成"), icon: "terminal", shortcut: "⌘4") {
                        closePalette()
                        store.selectTab(.integrations)
                    }
                    commandRow(
                        title: colorScheme == .dark ? L("Switch to Light Mode", zh: "切换为浅色模式") : L("Switch to Dark Mode", zh: "切换为深色模式"),
                        icon: colorScheme == .dark ? "sun.max" : "moon",
                        shortcut: nil
                    ) {
                        closePalette()
                        store.toggleLightDarkAppearance()
                    }
                    commandRow(title: L("Settings…", zh: "打开设置…"), icon: "gearshape", shortcut: "⌘,") {
                        closePalette()
                        store.openSettings(.general)
                    }

                    if !matchingTasks.isEmpty {
                        Text(L("THREADS", zh: "任务线程"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textMuted)
                            .padding(.horizontal, 10)
                            .padding(.top, 8)
                            .padding(.bottom, 2)

                        ForEach(Array(matchingTasks), id: \.taskId) { task in
                            let title = task.convTitle?.isEmpty == false ? task.convTitle! : task.briefText
                            Button {
                                closePalette()
                                store.jumpToTask(task.taskId)
                            } label: {
                                HStack(spacing: 8) {
                                    ConsoleTaskStatusIcon(phase: task.phase, size: 12)
                                    Text(ConsoleDisplayFormatter.cleanTitle(title))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(ConsolePalette.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(ConsolePathFormatter.shortName(task.projectDir))
                                        .font(.system(size: 11))
                                        .foregroundStyle(ConsolePalette.textMuted)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(ConsolePressButtonStyle())
                        }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 310)
        }
        .frame(width: 480)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.50 : 0.16),
                    radius: 22,
                    y: 8
                )
        )
        .onAppear {
            queryFocused = true
        }
        .onExitCommand {
            closePalette()
        }
    }

    private func closePalette() {
        withAnimation(ConsoleMotion.overlay) {
            store.showCommandPalette = false
            store.commandPaletteQuery = ""
        }
    }

    private func commandRow(
        title: String,
        icon: String,
        shortcut: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                if let shortcut {
                    ConsoleKbdCap(shortcut)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(ConsolePressButtonStyle())
    }
}
