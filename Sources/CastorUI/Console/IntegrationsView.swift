import CastorMCP
import CastorProtocol
import SwiftUI

public struct IntegrationsView: View {
    @ObservedObject public var store: ConsoleStore
    @ObservedObject public var onboarding: OnboardingViewModel
    @ObservedObject public var updater: CastorUpdater

    public init(store: ConsoleStore, onboarding: OnboardingViewModel) {
        self.store = store
        self.onboarding = onboarding
        self.updater = store.updater
    }

    public var body: some View {
        let _ = store.appLanguage
        let _ = updater.state
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                runtimeAndPermissionsSection
                appVersionAndUpdatesCard
                connectedFoldersSection
                lanAccessCard
                hostAgentsSection
                quickstartStrip
            }
            .padding(24)
        }
        .confirmationDialog(
            L("Stop & remove background service?", zh: "确认停止并移除后台服务？"),
            isPresented: $store.showUninstallConfirmation
        ) {
            Button(L("Stop & Remove", zh: "停止并移除"), role: .destructive) {
                store.uninstallDaemon()
            }
            Button(L("Cancel", zh: "取消"), role: .cancel) {}
        } message: {
            Text(L(
                "This unloads the LaunchAgent and disconnects CLI/AI editor tasks until restarted.",
                zh: "这将卸载后台 LaunchAgent 服务，终端 CLI 与 AI 编辑器将暂无法派发任务，可随时点击「启动服务」恢复。"
            ))
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Integrations & System", zh: "系统集成与环境"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text(L(
                    "Manage the background service, macOS permissions, connected Gemini folders, and AI editor integrations.",
                    zh: "集中管理后台服务、macOS 辅助功能权限、Gemini 授权目录及各 AI 编辑器接入。"
                ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }

            Spacer()

            languageSwitcherPill

            ConsoleActionButton(L("Refresh", zh: "刷新"), icon: "arrow.clockwise", style: .glass, compact: true) {
                if !store.isSnapshot {
                    Task { @MainActor in
                        await store.refreshAll(quiet: false)
                    }
                }
            }
        }
    }

    private var languageSwitcherPill: some View {
        HStack(spacing: 3) {
            Image(systemName: "globe")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.85))
                .padding(.leading, 6)
                .padding(.trailing, 2)

            ForEach(AppLanguagePreference.allCases, id: \.self) { pref in
                let active = store.languagePreference == pref
                let label: String = {
                    switch pref {
                    case .system: return L("Auto", zh: "自动")
                    case .en: return "EN"
                    case .zhHans: return "中文"
                    }
                }()
                Button {
                    store.setLanguagePreference(pref)
                } label: {
                    Text(label)
                        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? .white : ConsolePalette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(active ? ConsolePalette.cyanGlow.opacity(0.22) : Color.white.opacity(0.001))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(active ? ConsolePalette.cyanGlow.opacity(0.45) : Color.white.opacity(0.001), lineWidth: 0.75)
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.28))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
        )
        .help(L("Switch interface language", zh: "切换界面显示语言"))
    }

    private var runtimeAndPermissionsSection: some View {
        HStack(alignment: .top, spacing: 12) {
            // Background Service Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(ConsolePalette.cyanGlow)
                    Text(L("Background Service", zh: "后台守护服务"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Spacer()
                    Text(store.daemonConnected ? L("Running", zh: "运行中") : L("Stopped", zh: "已停止"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(store.daemonConnected ? ConsolePalette.emerald : ConsolePalette.amber)
                }

                let uptimeText = ConsoleDurationFormatter.format(seconds: store.daemonHealth?.uptimeSec ?? 0)
                Text(store.daemonConnected
                     ? L(
                         "Running quietly in the background · Uptime \(uptimeText)",
                         zh: "正在后台静默运行 · 已连续运行 \(uptimeText)"
                       )
                     : L(
                         "Start the background service so Console, CLI, and AI editors work seamlessly.",
                         zh: "启动后台服务，使控制台、命令行工具与各 AI 编辑器顺畅协同工作。"
                       ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if store.daemonConnected,
                   let daemonVer = store.daemonHealth?.daemonVersion,
                   daemonVer != CastorVersion.appVersion {
                    Text(L(
                        "Service is running v\(daemonVer) (app is v\(CastorVersion.appVersion)) — click Restart to sync.",
                        zh: "后台服务当前为 v\(daemonVer)（应用为 v\(CastorVersion.appVersion)），点击「重启服务」即可同步。"
                    ))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConsolePalette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    ConsoleActionButton(
                        store.isManagingDaemon ? L("Working...", zh: "处理中...") : (store.daemonConnected ? L("Restart", zh: "重启服务") : L("Start Service", zh: "启动服务")),
                        icon: "arrow.triangle.2.circlepath",
                        style: store.daemonConnected ? .glass : .primary,
                        compact: true,
                        disabled: store.isManagingDaemon
                    ) {
                        store.startOrRestartDaemon()
                    }

                    if store.daemonConnected {
                        ConsoleActionButton(L("Stop & Remove", zh: "停止并移除"), style: .danger, compact: true, disabled: store.isManagingDaemon) {
                            store.showUninstallConfirmation = true
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )

            // Accessibility TCC Card
            let tccOk = store.effectiveTCCTrusted
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: tccOk ? "checkmark.seal.fill" : "hand.raised.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(tccOk ? ConsolePalette.emerald : ConsolePalette.amber)
                    Text(L("Accessibility Permission", zh: "辅助功能权限"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Spacer()
                    Text(tccOk ? L("Granted", zh: "已授权") : L("Required", zh: "待授权"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tccOk ? ConsolePalette.emerald : ConsolePalette.amber)
                }

                Text(tccOk
                     ? L(
                         "Castor is authorized to drive Gemini in the background — your terminals and editors need no extra permissions.",
                         zh: "Castor 已获得后台驱动 Gemini 的权限，你的终端与 AI 编辑器无需任何额外授权。"
                       )
                     : L(
                         "Drag Castor.app into System Settings → Privacy & Security → Accessibility.",
                         zh: "请将 Castor.app 拖入「系统设置 → 隐私与安全性 → 辅助功能」列表并开启开关。"
                       ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    ConsoleActionButton(L("Setup Guide", zh: "授权引导"), icon: "macwindow", style: tccOk ? .glass : .primary, compact: true) {
                        store.onOpenOnboardingRequested?()
                    }

                    ConsoleActionButton(L("Open Settings", zh: "打开系统设置"), icon: "gearshape", style: .glass, compact: true) {
                        onboarding.openAccessibilitySettings()
                    }

                    if !tccOk {
                        ConsoleActionButton(onboarding.isResettingTCC ? L("Resetting...", zh: "重置中...") : L("Reset Permission", zh: "重置旧权限"), style: .glass, compact: true, disabled: onboarding.isResettingTCC) {
                            onboarding.resetStaleTCCEntry()
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var appVersionAndUpdatesCard: some View {
        let statusInfo: (text: String, tint: Color) = {
            switch updater.state {
            case .idle:
                return (L("Ready to check", zh: "点击右侧检查更新"), ConsolePalette.textSecondary)
            case .checking:
                return (L("Checking…", zh: "正在检查更新…"), ConsolePalette.cyanGlow)
            case .upToDate:
                return (L("Up to date", zh: "已是最新版本"), ConsolePalette.emerald)
            case .available(let rel):
                return (L("v\(rel.version) available", zh: "发现新版本 v\(rel.version)"), ConsolePalette.cyanGlow)
            case .downloading(let rel, _, let stage):
                return (L("v\(rel.version) · \(stage.localizedLabel)", zh: "v\(rel.version) · \(stage.localizedLabel)"), ConsolePalette.cyanGlow)
            case .readyToRestart(let rel):
                return (L("v\(rel.version) ready — restart to apply", zh: "v\(rel.version) 已就绪，重启即可生效"), ConsolePalette.emerald)
            case .error(let msg, _):
                return (msg, ConsolePalette.coral)
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(ConsolePalette.cyanGlow)
                    Text(L("Version & Updates", zh: "版本与自动更新"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text("v\(CastorVersion.appVersion)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ConsolePalette.cyanGlow.opacity(0.12)))
                }

                Text(statusInfo.text)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(statusInfo.tint)
                    .lineLimit(updater.state == .idle || updater.state == .checking ? 1 : 2)
                    .truncationMode(.tail)

                Spacer()

                HStack(spacing: 7) {
                    Text(L("Auto-check", zh: "自动检测"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { updater.autoCheckEnabled },
                            set: { updater.setAutoCheckEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(ConsolePalette.emerald)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.04))
                        .overlay(Capsule().strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )
                .help(L("Automatically check GitHub Releases on launch and every 6 hours", zh: "启动时及每 6 小时自动检测 GitHub Releases 新版本"))

                updateActionButtons
            }

            if case .downloading(_, let progress, _) = updater.state {
                HStack(spacing: 10) {
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(ConsolePalette.cyanGlow)
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow)
                }
            }

            if case .available(let rel) = updater.state {
                HStack(spacing: 10) {
                    let noteLine = rel.notes
                        .components(separatedBy: .newlines)
                        .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                        ?? L("New GitHub release v\(rel.version) is ready to install.", zh: "GitHub 新版本 v\(rel.version) 已发布，可一键下载并安全替换。")
                    Text(noteLine)
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer()

                    Button {
                        let cmd = updater.copyBrewUpgradeCommand()
                        store.showToast(L("Copied: \(cmd)", zh: "已复制：\(cmd)"))
                    } label: {
                        Text(L("Copy brew upgrade", zh: "复制 brew 升级命令"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    @ViewBuilder
    private var updateActionButtons: some View {
        switch updater.state {
        case .checking:
            ConsoleActionButton(L("Checking...", zh: "检查中..."), icon: "clock.arrow.circlepath", style: .glass, compact: true, disabled: true) {}

        case .available(let rel):
            if updater.installability.canInstallInPlace, rel.dmgURL != nil {
                ConsoleActionButton(L("Update Now", zh: "立即更新"), icon: "arrow.down.circle.fill", style: .primary, compact: true) {
                    updater.downloadAndInstallUpdate()
                }
            } else {
                ConsoleActionButton(L("Open Release", zh: "前往下载"), icon: "arrow.up.right.square", style: .primary, compact: true) {
                    updater.openReleasePage(rel.htmlURL)
                }
            }

        case .downloading:
            ConsoleActionButton(L("Updating...", zh: "更新中..."), icon: "arrow.down.circle", style: .glass, compact: true, disabled: true) {}

        case .readyToRestart:
            ConsoleActionButton(L("Restart Now", zh: "立即重启"), icon: "arrow.clockwise.circle.fill", style: .emerald, compact: true) {
                updater.restartIntoUpdatedApp()
            }

        case .idle, .upToDate, .error:
            ConsoleActionButton(L("Check for Updates", zh: "检查更新"), icon: "arrow.clockwise", style: .glass, compact: true) {
                updater.checkForUpdates(manual: true)
            }
        }
    }

    private var connectedFoldersSection: some View {
        let folders = store.availableConnectedFolders
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L("Connected Gemini Folders (\(store.profileDisplayName))", zh: "已授权的 Gemini 文件夹（\(store.profileDisplayName)）"), systemImage: "folder.badge.gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                ConsoleActionButton(L("Open Gemini", zh: "打开 Gemini"), icon: "sparkles", style: .glass, compact: true) {
                    onboarding.openGeminiApp()
                }
            }

            if folders.isEmpty {
                Text(L(
                    "No connected folders found. Open Gemini → Settings → Tasks → Connected Folders to allow access to your projects.",
                    zh: "未检测到已授权目录。请前往「Gemini → 设置 → Tasks → Connected Folders」中添加允许访问的项目目录。"
                ))
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.amber)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ConsolePalette.amber.opacity(0.10))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.amber.opacity(0.32), lineWidth: 1))
                    )
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(folders, id: \.self) { folder in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(ConsolePalette.cyanGlow)
                            Text(ConsolePathFormatter.tilde(folder))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(ConsolePalette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(L("Connected", zh: "已关联"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ConsolePalette.emerald)
                        }
                        .help(folder)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(ConsolePalette.cardFill)
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                        )
                    }
                }
            }
        }
    }

    // MARK: - LAN Access Card

    private var lanEnabled: Bool {
        store.lanStatus?.config.enabled ?? false
    }

    private var lanAccessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            lanHeaderRow

            if let err = store.lanStatus?.lastError, !err.isEmpty, lanEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.coral)
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.coral)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(ConsolePalette.coral.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.coral.opacity(0.32), lineWidth: 0.75))
                )
            }

            if lanEnabled {
                Rectangle()
                    .fill(ConsolePalette.subtleDivider)
                    .frame(height: 1)

                lanEndpointSection
                lanTokenSection
                lanFoldersSection
                lanSnippetSection
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }

    private var lanHeaderRow: some View {
        let running = store.lanStatus?.running ?? false
        let port = store.lanEffectivePort
        let badgeTitle: String = {
            if !lanEnabled { return L("Off", zh: "未开启") }
            if running { return L("Listening :\(port)", zh: "监听中 :\(port)") }
            return L("Unavailable", zh: "未就绪")
        }()
        let badgeTint: Color = {
            if !lanEnabled { return ConsolePalette.textMuted }
            return running ? ConsolePalette.emerald : ConsolePalette.amber
        }()

        return HStack(spacing: 10) {
            Image(systemName: "bonjour")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(lanEnabled && running ? ConsolePalette.emerald : ConsolePalette.cyanGlow)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(L("LAN Access (Remote MCP)", zh: "局域网共享（Remote MCP）"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)

                    Text(badgeTitle)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeTint.opacity(0.14)))
                }

                Text(L(
                    "Allow other computers on your local network to dispatch tasks over Streamable HTTP.",
                    zh: "允许同一局域网下的其他电脑（Linux / Windows / Mac）通过带令牌的 HTTP MCP 共享本机 Gemini 能力。"
                ))
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            Toggle(
                "",
                isOn: Binding(
                    get: { store.lanStatus?.config.enabled ?? false },
                    set: { store.setLANEnabled($0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(ConsolePalette.emerald)
            .disabled(!store.daemonConnected || store.isUpdatingLAN)
        }
    }

    private var lanEndpointSection: some View {
        let bindMode = store.lanStatus?.config.bindMode ?? .allInterfaces
        let endpoint = store.lanEndpointURL

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L("Endpoint", zh: "接入地址"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .frame(width: 68, alignment: .leading)

                Text(endpoint)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.cyanGlow)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                ConsoleActionButton(
                    store.copiedTextFeedback == "lan_url" ? L("Copied", zh: "已复制") : L("Copy URL", zh: "复制地址"),
                    icon: store.copiedTextFeedback == "lan_url" ? "checkmark" : "doc.on.doc",
                    style: .glass,
                    compact: true
                ) {
                    store.copyText(endpoint, label: "lan_url")
                }
            }

            HStack(spacing: 10) {
                Text(L("Port", zh: "端口"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .frame(width: 68, alignment: .leading)

                TextField("17890", text: $store.lanPortDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .frame(width: 68)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.black.opacity(0.30))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                    )
                    .onSubmit {
                        store.applyLANPort()
                    }

                ConsoleActionButton(L("Apply", zh: "应用"), style: .glass, compact: true, disabled: store.isUpdatingLAN) {
                    store.applyLANPort()
                }

                Spacer()

                HStack(spacing: 4) {
                    lanBindButton(mode: .allInterfaces, label: L("LAN (0.0.0.0)", zh: "局域网 (0.0.0.0)"), active: bindMode == .allInterfaces)
                    lanBindButton(mode: .loopbackOnly, label: L("Local (127.0.0.1)", zh: "仅本机 (127.0.0.1)"), active: bindMode == .loopbackOnly)
                }
                .padding(2.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.25))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )
            }
        }
    }

    private func lanBindButton(mode: LANBindMode, label: String, active: Bool) -> some View {
        Button {
            if !store.isUpdatingLAN && store.lanStatus?.config.bindMode != mode {
                store.setLANBindMode(mode)
            }
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: active ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(active ? .white : ConsolePalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? ConsolePalette.cyanGlow.opacity(0.20) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var lanTokenSection: some View {
        let rawToken = store.lanStatus?.config.token ?? ""
        let maskedToken: String = {
            if rawToken.isEmpty { return L("Generating...", zh: "生成中...") }
            if store.lanShowToken { return rawToken }
            if rawToken.count > 12 {
                return "\(rawToken.prefix(8))••••••••••••••••\(rawToken.suffix(4))"
            }
            return "••••••••••••••••"
        }()

        return HStack(spacing: 8) {
            Text(L("Token", zh: "访问令牌"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textSecondary)
                .frame(width: 68, alignment: .leading)

            Text(maskedToken)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.black.opacity(0.30))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )

            ConsoleActionButton(
                store.lanShowToken ? L("Hide", zh: "隐藏") : L("Show", zh: "显示"),
                icon: store.lanShowToken ? "eye.slash" : "eye",
                style: .glass,
                compact: true,
                disabled: rawToken.isEmpty
            ) {
                store.lanShowToken.toggle()
            }

            ConsoleActionButton(
                store.copiedTextFeedback == "lan_token" ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"),
                icon: store.copiedTextFeedback == "lan_token" ? "checkmark" : "doc.on.doc",
                style: .glass,
                compact: true,
                disabled: rawToken.isEmpty
            ) {
                store.copyText(rawToken, label: "lan_token")
            }

            ConsoleActionButton(
                L("Rotate", zh: "重置"),
                icon: "arrow.triangle.2.circlepath",
                style: .glass,
                compact: true,
                disabled: store.isUpdatingLAN
            ) {
                store.rotateLANToken()
            }
        }
    }

    private var lanFoldersSection: some View {
        let folders = store.availableConnectedFolders
        let allowed = store.lanStatus?.config.allowedFolders ?? []
        let defaultDir = store.lanStatus?.config.defaultWorkspaceDir.map(LANConfigStore.normalizeFolderRoot)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("Allowed LAN Folders", zh: "允许局域网访问的目录"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)
                Spacer()
                Text(L("Click a folder to allow; star sets default when client omits dir", zh: "点击勾选目录；星标设为客户端省略 dir 时的默认目录"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(ConsolePalette.textMuted)
            }

            if folders.isEmpty {
                Text(L(
                    "Connect at least one folder in Gemini Settings first.",
                    zh: "请先在 Gemini 设置中关联至少一个项目目录。"
                ))
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.amber)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 7) {
                    ForEach(folders, id: \.self) { folder in
                        let canon = LANConfigStore.normalizeFolderRoot(folder)
                        let isAllowed = allowed.contains { LANConfigStore.normalizeFolderRoot($0) == canon }
                        let isDefault = (defaultDir == canon)
                        lanFolderTile(folder: folder, isAllowed: isAllowed, isDefault: isDefault)
                    }
                }

                if allowed.isEmpty {
                    Text(L(
                        "No folder is currently selected — remote dispatch requests will be denied until at least one folder is allowed.",
                        zh: "当前未勾选任何目录——出于安全限制，所有来自局域网的任务派发都将被拒绝，直到至少勾选一个目录。"
                    ))
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.amber)
                        .padding(.top, 2)
                }
            }
        }
    }

    private func lanFolderTile(folder: String, isAllowed: Bool, isDefault: Bool) -> some View {
        HStack(spacing: 7) {
            Button {
                store.toggleLANAllowedFolder(folder)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: isAllowed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(isAllowed ? ConsolePalette.emerald : ConsolePalette.textMuted)

                    Text(ConsolePathFormatter.tilde(folder))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(isAllowed ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isUpdatingLAN)

            Button {
                store.setLANDefaultWorkspace(isDefault ? nil : folder)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: isDefault ? "star.fill" : "star")
                        .font(.system(size: 10))
                    if isDefault {
                        Text(L("Default", zh: "默认"))
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                }
                .foregroundStyle(isDefault ? ConsolePalette.amber : ConsolePalette.textMuted)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(isDefault ? ConsolePalette.amber.opacity(0.14) : Color.white.opacity(0.05)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(store.isUpdatingLAN)
            .help(L("Use as default workspace when client omits dir", zh: "当客户端未指定 dir 时默认使用此目录"))
        }
        .help(folder)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isAllowed ? Color.white.opacity(0.055) : Color.black.opacity(0.22))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isAllowed ? ConsolePalette.emerald.opacity(0.35) : ConsolePalette.cardBorder, lineWidth: 0.75)
                )
        )
    }

    private var lanSnippetSection: some View {
        let snippet = store.lanClientSnippet(format: store.lanSnippetFormat)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(L("Client Config", zh: "客户端配置"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textSecondary)

                HStack(spacing: 4) {
                    ForEach(ConsoleStore.LANSnippetFormat.allCases, id: \.self) { fmt in
                        let active = store.lanSnippetFormat == fmt
                        Button {
                            store.lanSnippetFormat = fmt
                        } label: {
                            Text(fmt.label)
                                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .white : ConsolePalette.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? ConsolePalette.cyanGlow.opacity(0.20) : Color.clear)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.25))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )

                Spacer()

                ConsoleActionButton(
                    store.copiedTextFeedback == "lan_snippet" ? L("Copied", zh: "已复制") : L("Copy Config", zh: "复制配置"),
                    icon: store.copiedTextFeedback == "lan_snippet" ? "checkmark" : "doc.on.doc",
                    style: .glass,
                    compact: true
                ) {
                    store.copyText(snippet, label: "lan_snippet")
                }
            }

            Text(snippet)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(ConsolePalette.textPrimary)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.36))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 0.75))
                )

            Text(L(
                "Note: LAN traffic uses plain HTTP — enable only on trusted home/office networks or Tailscale/WireGuard.",
                zh: "提示：局域网通信采用明文 HTTP，请仅在可信家庭/办公内网或 Tailscale / WireGuard 专网中开启。"
            ))
                .font(.system(size: 10.5))
                .foregroundStyle(ConsolePalette.textMuted)
        }
    }

    private var hostAgentsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(L("System & CLI", zh: "系统与命令行"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)

            HStack(spacing: 10) {
                togglePill(title: L("Start at Login", zh: "登录时自动启动"), subtitle: L("Background service", zh: "后台守护服务"), monospacedSubtitle: false, isOn: $onboarding.installLaunchAgent)
                togglePill(title: L("Command-Line Tool", zh: "命令行工具"), subtitle: "~/.local/bin/castor", monospacedSubtitle: true, isOn: $onboarding.installCliSymlink)
            }

            HStack {
                Text(L("AI Editors", zh: "AI 编辑器"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                Text(L("\(onboarding.selectedAgents.count) of 4 selected", zh: "已选 \(onboarding.selectedAgents.count) / 4 项"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.85))
            }
            .padding(.top, 2)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                agentCard(.antigravity, title: "Antigravity CLI", configPath: "~/.gemini/config/mcp_config.json", icon: "sparkles", tint: ConsolePalette.cyanGlow)
                agentCard(.claude, title: "Claude Code", configPath: "~/.claude.json", icon: "command", tint: Color(red: 0.96, green: 0.62, blue: 0.36))
                agentCard(.codex, title: "Codex CLI", configPath: "~/.codex/config.toml", icon: "chevron.left.forwardslash.chevron.right", tint: ConsolePalette.emerald)
                agentCard(.cursor, title: "Cursor", configPath: "~/.cursor/mcp.json", icon: "cursorarrow.rays", tint: ConsolePalette.indigoGlow)
            }

            HStack(spacing: 12) {
                if let err = onboarding.installErrorMessage {
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.coral)
                        .lineLimit(2)
                } else if let msg = onboarding.installStatusMessage {
                    Text(msg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(onboarding.installDone ? ConsolePalette.emerald : ConsolePalette.cyanGlow)
                        .lineLimit(2)
                } else {
                    Text(L("Connects Castor cleanly without overwriting your existing editor configs.", zh: "仅补充 Castor MCP 配置，绝不覆盖你原有的编辑器设置。"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                }

                Spacer()

                ConsoleActionButton(
                    onboarding.isInstalling ? L("Applying...", zh: "应用中...") : L("Apply Integrations", zh: "应用集成配置"),
                    icon: "bolt.fill",
                    style: .primary,
                    disabled: onboarding.isInstalling
                ) {
                    onboarding.installAndActivate()
                }
            }
        }
    }

    private func togglePill(title: String, subtitle: String, monospacedSubtitle: Bool, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(subtitle)
                        .font(monospacedSubtitle ? .system(size: 10.5, design: .monospaced) : .system(size: 10.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                }
                Spacer()
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isOn.wrappedValue ? ConsolePalette.emerald : ConsolePalette.textMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .buttonStyle(.plain)
    }

    private func agentCard(_ agent: AgentTarget, title: String, configPath: String, icon: String, tint: Color) -> some View {
        let checked = onboarding.selectedAgents.contains(agent)
        let detected = onboarding.detectedAgents.contains(agent)
        return Button {
            onboarding.toggleAgent(agent)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(checked ? tint : ConsolePalette.textMuted)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(checked ? tint.opacity(0.16) : Color.white.opacity(0.06)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textPrimary)
                        if detected {
                            Text(L("Detected", zh: "已检测到"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(ConsolePalette.emerald)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(ConsolePalette.emerald.opacity(0.12)))
                        }
                    }
                    Text(configPath)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ConsolePalette.textMuted)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(checked ? ConsolePalette.cyanGlow : ConsolePalette.textMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(checked ? Color.white.opacity(0.065) : ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(checked ? ConsolePalette.cyanGlow.opacity(0.42) : ConsolePalette.cardBorder, lineWidth: 1))
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .buttonStyle(.plain)
    }

    private var quickstartStrip: some View {
        let exampleDir = store.availableConnectedFolders.first.map(ConsolePathFormatter.tilde) ?? "~/code/my-app"
        let cmd = "castor run --dir \(exampleDir) --brief \"Summarize README.md\""
        return HStack(spacing: 8) {
            Text("$")
                .foregroundStyle(ConsolePalette.cyanGlow)
            Text(cmd)
                .foregroundStyle(ConsolePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            ConsoleActionButton(
                store.copiedTextFeedback == "quickstart" ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"),
                icon: store.copiedTextFeedback == "quickstart" ? "checkmark" : "doc.on.doc",
                style: .glass,
                compact: true
            ) {
                store.copyText(cmd, label: "quickstart")
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.35))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
        )
    }
}
