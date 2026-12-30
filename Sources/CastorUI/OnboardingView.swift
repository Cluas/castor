import AppKit
import CastorAX
import CastorMCP
import SwiftUI

public struct OnboardingView: View {
    @ObservedObject public var viewModel: OnboardingViewModel
    @Environment(\.colorScheme) private var colorScheme

    public init(viewModel: OnboardingViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let _ = viewModel.appLanguage
        let _ = viewModel.themeRevision
        VStack(spacing: 0) {
            titlebarStepper
            ConsoleHairline()

            Group {
                if viewModel.currentStep == 0 {
                    accessibilityStep
                } else {
                    installStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ConsolePalette.detailCanvas)

            ConsoleHairline()
            footerBar
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(width: 740, height: 540)
        .background(ConsolePalette.detailCanvas)
    }

    // MARK: - Titlebar Stepper

    private var titlebarStepper: some View {
        HStack(spacing: 12) {
            Spacer().frame(width: 76)

            Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            Text("Castor")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)

            Spacer()

            HStack(spacing: 6) {
                stepPill(index: 0, number: "1", title: L("Permissions", zh: "系统授权"))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textMuted)
                stepPill(index: 1, number: "2", title: L("Setup", zh: "配置服务"))
            }

            Spacer()

            languageSwitcherPill
        }
        .padding(.trailing, 16)
        .frame(height: 44)
        .background(ConsolePalette.toolbarBackground)
    }

    private func stepPill(index: Int, number: String, title: String) -> some View {
        let isActive = viewModel.currentStep == index
        let isCompleted = index == 0 && ((!viewModel.isSnapshot && viewModel.tccTrusted) || (viewModel.isSnapshot && viewModel.currentStep == 1))
        let isLocked = index == 1 && !(!viewModel.isSnapshot && viewModel.tccTrusted) && !(viewModel.isSnapshot && viewModel.currentStep == 1)

        return Button {
            if !isLocked {
                viewModel.goToStep(index)
            }
        } label: {
            HStack(spacing: 5.5) {
                ZStack {
                    Circle()
                        .fill(isCompleted ? ConsolePalette.success : (isActive ? ConsolePalette.ctaBackground : ConsolePalette.controlFill))
                        .frame(width: 17, height: 17)
                    if isCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text(number)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isActive ? ConsolePalette.ctaForeground : ConsolePalette.textSecondary)
                    }
                }

                Text(title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isLocked ? ConsolePalette.textMuted : ConsolePalette.textPrimary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(isActive ? ConsolePalette.elevatedSurface : Color.clear)
                    .overlay(Capsule().strokeBorder(isActive ? ConsolePalette.controlBorder : Color.clear, lineWidth: 0.5))
            )
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
    }

    private var languageSwitcherPill: some View {
        HStack(spacing: 2) {
            langBtn(.system, label: L("Auto", zh: "自动"))
            langBtn(.en, label: "EN")
            langBtn(.zhHans, label: "中文")
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ConsolePalette.segmentedTrack)
        )
    }

    private func langBtn(_ pref: AppLanguagePreference, label: String) -> some View {
        let active = viewModel.languagePreference == pref
        return Button {
            viewModel.setLanguagePreference(pref)
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(active ? ConsolePalette.segmentedThumb : Color.clear))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 1: Adaptive macOS 27+ Accessibility Ceremony

    private var accessibilityStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tierHeadline)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)

                    Text(tierSubtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(ConsolePalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                permissionStatusChip
            }

            permissionCeremonyDiagram

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tierFootNoteTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(tierFootNoteBody)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }

                Spacer()

                Button {
                    viewModel.resetStaleTCCEntry()
                } label: {
                    Text(viewModel.isResettingTCC ? L("Resetting…", zh: "正在重置…") : L("Repair Stale Entry", zh: "修复无效授权"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isResettingTCC)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.hairline, lineWidth: 0.5))
            )

            if let tccMsg = viewModel.tccResetMessage {
                Text(tccMsg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(viewModel.tccResetFailed ? ConsolePalette.danger : ConsolePalette.textSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(32)
    }

    private var permissionStatusChip: some View {
        let granted = !viewModel.isSnapshot && viewModel.tccTrusted
        return HStack(spacing: 6) {
            Circle()
                .fill(granted ? ConsolePalette.success : ConsolePalette.warning)
                .frame(width: 6.5, height: 6.5)
            Text(granted ? L("Granted", zh: "已授权") : L("Waiting", zh: "等待授权"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(granted ? ConsolePalette.success : ConsolePalette.warning)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(
            Capsule()
                .fill((granted ? ConsolePalette.success : ConsolePalette.warning).opacity(0.12))
                .overlay(Capsule().strokeBorder((granted ? ConsolePalette.success : ConsolePalette.warning).opacity(0.24), lineWidth: 0.5))
        )
    }

    @ViewBuilder
    private var permissionCeremonyDiagram: some View {
        let settingsIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/System Settings.app")
        let castorIcon = CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL)
        let geminiIcon = appIconIfInstalled(
            "/Applications/Gemini.app",
            fallbackSystemSymbol: "sparkles"
        )

        switch viewModel.permissionTier {
        case .macOS27_3Plus:
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    appDiagramTile(
                        nsImage: settingsIcon,
                        title: L("System Settings", zh: "系统设置"),
                        detail: L("Privacy → Accessibility", zh: "隐私与安全性 → 辅助功能"),
                        badge: nil,
                        highlighted: false
                    )
                    diagramArrow
                    appDiagramTile(
                        nsImage: castorIcon,
                        title: "Castor",
                        detail: L("Scoped Request", zh: "按应用请求授权"),
                        badge: L("On", zh: "开启"),
                        highlighted: false
                    )
                    diagramArrow
                    appDiagramTile(
                        nsImage: geminiIcon,
                        title: "Gemini.app",
                        detail: L("Allow Access Only", zh: "仅勾选 Gemini.app"),
                        badge: L("Target", zh: "仅此应用"),
                        highlighted: true
                    )
                }

                ConsoleHairline()

                HStack(spacing: 16) {
                    Label(L("Zero full-desktop capture", zh: "无需授予全桌面读写权限"), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(ConsolePalette.success)
                    Label(L("No Finder drag-and-drop needed", zh: "无需手动拖拽图标"), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(ConsolePalette.success)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.hairline, lineWidth: 0.5))
            )

        case .macOS27_0To27_2:
            HStack(spacing: 10) {
                appDiagramTile(
                    nsImage: settingsIcon,
                    title: L("System Settings", zh: "系统设置"),
                    detail: L("Device Control & Data", zh: "设备控制与数据访问"),
                    badge: nil,
                    highlighted: false
                )
                diagramArrow
                appDiagramTile(
                    nsImage: castorIcon,
                    title: "Castor",
                    detail: L("Toggle On in List", zh: "在列表中打开开关"),
                    badge: L("Enable", zh: "开启"),
                    highlighted: true
                )
                diagramArrow
                appDiagramTile(
                    nsImage: geminiIcon,
                    title: "Gemini.app",
                    detail: L("Background Control", zh: "后台协同运行"),
                    badge: nil,
                    highlighted: false
                )
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.hairline, lineWidth: 0.5))
            )

        case .legacyMacOS26OrEarlier:
            HStack(spacing: 14) {
                Image(nsImage: castorIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Allow Castor in Accessibility", zh: "在辅助功能列表中启用 Castor"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(L(
                        "Click below to open System Settings. Enable the switch next to Castor (or drag Castor from Finder into the list).",
                        zh: "点击下方按钮打开系统设置，勾选 Castor 开关；若列表中尚未出现，可将左上悬浮卡片拖入列表。"
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textSecondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ConsolePalette.hairline, lineWidth: 0.5))
            )
        }
    }

    private func appIconIfInstalled(_ path: String, fallbackSystemSymbol: String) -> NSImage {
        if FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return NSImage(systemSymbolName: fallbackSystemSymbol, accessibilityDescription: nil)
            ?? NSWorkspace.shared.icon(forFile: "/System/Applications/Utilities/Terminal.app")
    }

    private func appDiagramTile(
        nsImage: NSImage,
        title: String,
        detail: String,
        badge: String?,
        highlighted: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(highlighted ? ConsolePalette.accent : ConsolePalette.success)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill((highlighted ? ConsolePalette.accent : ConsolePalette.success).opacity(0.12))
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ConsolePalette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(highlighted ? ConsolePalette.focusAccent.opacity(0.42) : ConsolePalette.controlBorder, lineWidth: highlighted ? 1.0 : 0.5)
                )
        )
    }

    private var diagramArrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ConsolePalette.textMuted)
    }

    private var tierHeadline: String {
        switch viewModel.permissionTier {
        case .macOS27_3Plus:
            return L("Grant Scoped Access to Gemini.app", zh: "仅向 Gemini.app 授予受控访问权限")
        case .macOS27_0To27_2:
            return L("Enable Castor in Device Control", zh: "在系统设置中开启 Castor 控制权限")
        case .legacyMacOS26OrEarlier:
            return L("Allow Castor in Accessibility", zh: "为 Castor 开启辅助功能权限")
        }
    }

    private var tierSubtitle: String {
        switch viewModel.permissionTier {
        case .macOS27_3Plus:
            return L(
                "macOS 27.3+ lets you scope Accessibility strictly to Gemini.app — no global desktop access required.",
                zh: "macOS 27.3+ 支持按应用隔离授权。只需勾选 Gemini.app，Castor 即可在后台稳定调度并读取进度。"
            )
        case .macOS27_0To27_2:
            return L(
                "Castor uses macOS Accessibility to dispatch prompts to Gemini without stealing desktop focus.",
                zh: "Castor 通过系统原生辅助功能接口向 Gemini 发送指令，无需全盘屏幕录制或接管你的键鼠。"
            )
        case .legacyMacOS26OrEarlier:
            return L(
                "Enable Castor in Privacy & Security → Accessibility so background tasks run smoothly.",
                zh: "请在「隐私与安全性 → 辅助功能」中允许 Castor，以便后台自动排队执行任务。"
            )
        }
    }

    private var tierFootNoteTitle: String {
        switch viewModel.permissionTier {
        case .macOS27_3Plus:
            return L("Instant native prompt + Settings check", zh: "系统弹窗一键请求，状态实时检测")
        case .macOS27_0To27_2, .legacyMacOS26OrEarlier:
            return L("Updates automatically once enabled", zh: "授权开启后将自动检测并放行")
        }
    }

    private var tierFootNoteBody: String {
        switch viewModel.permissionTier {
        case .macOS27_3Plus:
            return L("Click Request Access below and pick Gemini.app in the native macOS picker.", zh: "点击下方按钮呼出系统授权窗口，选择仅允许访问 Gemini.app 即可。")
        case .macOS27_0To27_2, .legacyMacOS26OrEarlier:
            return L("Castor detects authorization automatically and advances as soon as you approve.", zh: "系统状态每 0.7 秒静默刷新，授权完成后可立即进入下一步。")
        }
    }

    // MARK: - Step 2: Install & Integrations

    private var installStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Background Service & Integrations", zh: "启动后台服务并连接客户端"))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text(L(
                    "Choose whether Castor runs silently at login and link your preferred AI editors.",
                    zh: "一键注册后台守护服务与命令行工具，并按需接入本地 AI 编辑器。"
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(ConsolePalette.textSecondary)
            }

            VStack(spacing: 0) {
                Toggle(isOn: $viewModel.installLaunchAgent) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Run Background Service at Login", zh: "登录时自动启动后台服务"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(L("Keeps Gemini slot pool warm and handles notifications", zh: "维护会话池并在任务确认/完成时即时通知"))
                            .font(.system(size: 11))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                }
                .toggleStyle(.switch)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                ConsoleHairline().padding(.leading, 14)

                Toggle(isOn: $viewModel.installCliSymlink) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Install `castor` Command-Line Tool", zh: "安装 `castor` 命令行工具"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text("~/.local/bin/castor")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textSecondary)
                    }
                }
                .toggleStyle(.switch)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.hairline, lineWidth: 0.5))
            )

            VStack(alignment: .leading, spacing: 8) {
                Text(L("AI Editors (Optional)", zh: "AI 编辑器集成（可选）"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    setupAgentTile(.antigravity, title: "Antigravity CLI")
                    setupAgentTile(.claude, title: "Claude Code")
                    setupAgentTile(.codex, title: "Codex CLI")
                    setupAgentTile(.cursor, title: "Cursor")
                }
            }

            if let err = viewModel.installErrorMessage {
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.danger)
            } else if let msg = viewModel.installStatusMessage {
                Text(msg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(viewModel.installDone ? ConsolePalette.success : ConsolePalette.focusAccent)
            }

            Spacer(minLength: 0)
        }
        .padding(32)
    }

    private func setupAgentTile(_ target: AgentTarget, title: String) -> some View {
        let selected = viewModel.selectedAgents.contains(target)
        let detected = viewModel.detectedAgents.contains(target)
        return Button {
            viewModel.toggleAgent(target)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? ConsolePalette.focusAccent : ConsolePalette.textMuted)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                if detected {
                    Text(L("Detected", zh: "已安装"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ConsolePalette.success)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.focusAccent.opacity(0.45) : ConsolePalette.controlBorder, lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Flush Native Window Bottom Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            if viewModel.currentStep == 0 {
                ConsoleActionButton(L("Reveal Castor.app", zh: "在 Finder 中显示"), style: .secondary) {
                    viewModel.revealAppInFinder()
                }

                Spacer()

                if viewModel.tccTrusted && !viewModel.isSnapshot {
                    ConsoleActionButton(L("Continue", zh: "继续下一步"), icon: "arrow.right", style: .primary) {
                        viewModel.continueFromAccessibility()
                    }
                } else {
                    ConsoleActionButton(
                        viewModel.permissionTier == .macOS27_3Plus
                            ? L("Request Access & Open Settings", zh: "请求授权并打开设置")
                            : L("Open Accessibility Settings", zh: "打开辅助功能设置"),
                        icon: "lock.open",
                        style: .primary
                    ) {
                        viewModel.openAccessibilitySettings()
                    }
                }
            } else {
                ConsoleActionButton(L("Back", zh: "上一步"), style: .secondary) {
                    viewModel.goToStep(0)
                }

                Spacer()

                if viewModel.installDone {
                    ConsoleActionButton(L("Open Castor Console", zh: "进入 Castor 控制台"), icon: "arrow.right", style: .primary) {
                        viewModel.onOnboardingCompleted?()
                    }
                } else {
                    ConsoleActionButton(
                        viewModel.isInstalling ? L("Installing…", zh: "正在安装…") : L("Install & Start Service", zh: "安装并启动后台服务"),
                        icon: "checkmark.circle",
                        style: .primary,
                        disabled: viewModel.isInstalling
                    ) {
                        viewModel.installAndActivate()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(ConsolePalette.toolbarBackground)
    }
}
