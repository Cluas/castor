import AppKit
import CastorProtocol
import SwiftUI

public struct ConsoleMainView: View {
    @ObservedObject public var store: ConsoleStore
    @ObservedObject private var updater: CastorUpdater

    public init(store: ConsoleStore) {
        self.store = store
        self.updater = store.updater
    }

    public var body: some View {
        let _ = store.appLanguage
        ZStack {
            obsidianCanvas

            HStack(spacing: 0) {
                sidebar
                    .frame(width: 214)

                Rectangle()
                    .fill(ConsolePalette.subtleDivider)
                    .frame(width: 1)

                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if store.showNewTaskSheet {
                NewTaskSheetView(store: store, draft: store.newTaskDraft)
                    .transition(.opacity)
                    .zIndex(20)
            }

            if let toast = store.toastMessage {
                VStack {
                    HStack {
                        Spacer()
                        toastBanner(message: toast, isError: store.toastIsError)
                    }
                    .padding(.top, 14)
                    .padding(.trailing, 18)
                    Spacer()
                }
                .zIndex(30)
                .allowsHitTesting(false)
            }
        }
        .frame(minWidth: 920, minHeight: 580)
        .frame(
            idealWidth: 1060,
            idealHeight: 680
        )
        .preferredColorScheme(.dark)
    }

    // MARK: - Ambient Canvas

    private var obsidianCanvas: some View {
        ZStack {
            LinearGradient(
                colors: [ConsolePalette.canvasTop, ConsolePalette.canvasMid, ConsolePalette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [ConsolePalette.cyanGlow.opacity(0.10), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 520
            )

            RadialGradient(
                colors: [ConsolePalette.indigoGlow.opacity(0.12), .clear],
                center: .bottomTrailing,
                startRadius: 30,
                endRadius: 540
            )
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Safe clearance below macOS window traffic lights
            Spacer().frame(height: 28)

            // Brand header
            HStack(spacing: 8) {
                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text("CASTOR")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L(
                        "v\(CastorVersion.appVersion) Console",
                        zh: "v\(CastorVersion.appVersion) 控制台"
                    ))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.82))
                }

                Spacer()

                Button {
                    store.onHideToMenuBarRequested?()
                } label: {
                    Image(systemName: "menubar.arrow.up.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .buttonStyle(.plain)
                .help(L("Hide to Menu Bar (⌘M)", zh: "收起至状态栏 (⌘M)"))
            }
            .padding(.horizontal, 14)

            // Primary Dispatch CTA
            Button {
                store.openNewTaskComposer()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text(L("New Task", zh: "新建任务"))
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text("⌘N")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.16)))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [ConsolePalette.sapphire, ConsolePalette.indigoGlow],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .buttonStyle(ConsolePressButtonStyle())
            .padding(.horizontal, 12)

            if updater.shouldShowSidebarPill {
                sidebarUpdatePill
                    .padding(.horizontal, 12)
            }

            // Navigation items
            VStack(spacing: 4) {
                sidebarNavItem(.tasks, badge: store.activeTaskCount > 0 ? "\(store.activeTaskCount)" : nil, badgeTint: ConsolePalette.cyanGlow)
                sidebarNavItem(.pool, badge: store.poolStatus.map { "\($0.slots.count)" }, badgeTint: Color.white.opacity(0.65))
                sidebarNavItem(.integrations, badge: store.effectiveTCCTrusted ? nil : "!", badgeTint: ConsolePalette.amber)
            }
            .padding(.horizontal, 10)

            Spacer()

            // Compact System Health footer card
            VStack(alignment: .leading, spacing: 8) {
                sidebarStatusRow(
                    title: L("Service", zh: "后台服务"),
                    value: store.daemonConnected ? L("Running", zh: "运行中") : L("Stopped", zh: "已停止"),
                    ok: store.daemonConnected
                )
                sidebarStatusRow(
                    title: L("Accessibility", zh: "辅助功能"),
                    value: store.effectiveTCCTrusted ? L("Granted", zh: "已授权") : L("Required", zh: "待授权"),
                    ok: store.effectiveTCCTrusted
                )
                sidebarStatusRow(
                    title: "Gemini",
                    value: (store.daemonHealth?.geminiRunning ?? store.onboardingViewModel.geminiRunning)
                        ? L("Running", zh: "运行中")
                        : ((store.daemonHealth?.geminiInstalled ?? store.onboardingViewModel.geminiInstalled) ? L("Ready", zh: "就绪") : L("Not Found", zh: "未安装")),
                    ok: store.daemonHealth?.geminiInstalled ?? store.onboardingViewModel.geminiInstalled
                )

                if !store.daemonConnected {
                    ConsoleActionButton(
                        store.isManagingDaemon ? L("Starting...", zh: "启动中...") : L("Start Service", zh: "启动服务"),
                        icon: "bolt.fill",
                        style: .primary,
                        compact: true,
                        disabled: store.isManagingDaemon
                    ) {
                        store.startOrRestartDaemon()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                } else if !store.effectiveTCCTrusted {
                    ConsoleActionButton(
                        L("Grant Accessibility", zh: "授予辅助功能权限"),
                        icon: "lock.open.fill",
                        style: .glass,
                        compact: true
                    ) {
                        store.onOpenOnboardingRequested?()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .background(ConsolePalette.sidebarFill)
    }

    private func sidebarNavItem(_ tab: ConsoleStore.ConsoleTab, badge: String?, badgeTint: Color) -> some View {
        let selected = store.selectedTab == tab
        let hovered = store.hoveredTab == tab
        return Button {
            store.selectTab(tab)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? ConsolePalette.cyanGlow : ConsolePalette.textSecondary)
                    .frame(width: 18)

                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)

                Spacer()

                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeTint.opacity(0.16)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? ConsolePalette.surfaceSelected : (hovered ? Color.white.opacity(0.055) : Color.white.opacity(0.001)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.cyanGlow.opacity(0.28) : Color.white.opacity(0.001), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .buttonStyle(.plain)
        .onHover { isHovered in
            store.hoveredTab = isHovered ? tab : (store.hoveredTab == tab ? nil : store.hoveredTab)
        }
    }

    private func sidebarStatusRow(title: String, value: String, ok: Bool) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(ok ? ConsolePalette.emerald : ConsolePalette.amber)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: (ok ? ConsolePalette.emerald : ConsolePalette.amber).opacity(0.55), radius: 3)

            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(ConsolePalette.textMuted)

            Spacer()

            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(ok ? ConsolePalette.textPrimary : ConsolePalette.amber)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var sidebarUpdatePill: some View {
        switch updater.state {
        case .available(let rel):
            HStack(spacing: 6) {
                Button {
                    store.selectTab(.integrations)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L("Update v\(rel.version)", zh: "新版本 v\(rel.version)"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(ConsolePalette.cyanGlow)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    updater.dismissBanner(for: rel.version)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ConsolePalette.cyanGlow.opacity(0.11))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cyanGlow.opacity(0.32), lineWidth: 0.75))
            )

        case .downloading(let rel, let progress, _):
            Button {
                store.selectTab(.integrations)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L("Updating v\(rel.version)…", zh: "正在更新 v\(rel.version)…"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 10, design: .monospaced))
                    }
                    .foregroundStyle(ConsolePalette.cyanGlow)
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(ConsolePalette.cyanGlow)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(ConsolePalette.cyanGlow.opacity(0.10))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cyanGlow.opacity(0.28), lineWidth: 0.75))
                )
            }
            .buttonStyle(.plain)

        case .readyToRestart(let rel):
            Button {
                updater.restartIntoUpdatedApp()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L("Restart for v\(rel.version)", zh: "重启生效 v\(rel.version)"))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                }
                .foregroundStyle(ConsolePalette.emerald)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(ConsolePalette.emerald.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.emerald.opacity(0.38), lineWidth: 0.75))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

        default:
            EmptyView()
        }
    }

    // MARK: - Main Tab Host

    @ViewBuilder
    private var mainContent: some View {
        switch store.selectedTab {
        case .tasks:
            TasksWorkbenchView(store: store)
        case .pool:
            SlotPoolView(store: store)
        case .integrations:
            IntegrationsView(store: store, onboarding: store.onboardingViewModel)
        }
    }

    private func toastBanner(message: String, isError: Bool) -> some View {
        let tint = isError ? ConsolePalette.coral : ConsolePalette.emerald
        return HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(2)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.055, green: 0.075, blue: 0.145).opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.45), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}
