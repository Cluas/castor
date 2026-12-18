import CastorMCP
import SwiftUI

public struct IntegrationsView: View {
    @ObservedObject public var store: ConsoleStore
    @ObservedObject public var onboarding: OnboardingViewModel

    public init(store: ConsoleStore, onboarding: OnboardingViewModel) {
        self.store = store
        self.onboarding = onboarding
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                runtimeAndPermissionsSection
                connectedFoldersSection
                hostAgentsSection
                quickstartStrip
            }
            .padding(24)
        }
    }

    private var headerRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Integrations & System Health")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Text("Manage the single-TCC LaunchAgent, CLI symlink, authorized Gemini folders, and Host Agent MCP bridges.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }

            Spacer()

            ConsoleActionButton("Refresh", icon: "arrow.clockwise", style: .glass, compact: true) {
                if !store.isSnapshot {
                    Task { @MainActor in
                        await store.refreshAll(quiet: false)
                    }
                }
            }
        }
    }

    private var runtimeAndPermissionsSection: some View {
        HStack(alignment: .top, spacing: 12) {
            // Daemon Control Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(ConsolePalette.cyanGlow)
                    Text("LaunchAgent Daemon")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Spacer()
                    Text(store.daemonConnected ? "PID \(String(store.daemonHealth?.pid ?? 0))" : "Offline")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(store.daemonConnected ? ConsolePalette.emerald : ConsolePalette.amber)
                }

                Text(store.daemonConnected
                     ? "dev.castor.daemon listening on 0600 Unix socket · Uptime \(ConsoleDurationFormatter.format(seconds: store.daemonHealth?.uptimeSec ?? 0))"
                     : "Start dev.castor.daemon so CLI, MCP, and Console share one background AX executor.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    ConsoleActionButton(
                        store.isManagingDaemon ? "Working..." : (store.daemonConnected ? "Restart Daemon" : "Start Daemon"),
                        icon: "arrow.triangle.2.circlepath",
                        style: store.daemonConnected ? .glass : .primary,
                        compact: true,
                        disabled: store.isManagingDaemon
                    ) {
                        store.startOrRestartDaemon()
                    }

                    if store.daemonConnected {
                        ConsoleActionButton("Uninstall", style: .danger, compact: true, disabled: store.isManagingDaemon) {
                            store.uninstallDaemon()
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                    Text("Accessibility Permission")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Spacer()
                    Text(tccOk ? "Granted" : "Pending")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(tccOk ? ConsolePalette.emerald : ConsolePalette.amber)
                }

                Text(tccOk
                     ? "Castor.app holds Accessibility trust. Host terminals & MCP clients stay unprivileged."
                     : "Drag Castor.app into System Settings → Privacy & Security → Accessibility.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    ConsoleActionButton("Drag Guide", icon: "macwindow", style: tccOk ? .glass : .primary, compact: true) {
                        store.onOpenOnboardingRequested?()
                    }

                    ConsoleActionButton("Open Settings", icon: "gearshape", style: .glass, compact: true) {
                        onboarding.openAccessibilitySettings()
                    }

                    if !tccOk {
                        ConsoleActionButton(onboarding.isResettingTCC ? "Resetting..." : "Reset TCC", style: .glass, compact: true, disabled: onboarding.isResettingTCC) {
                            onboarding.resetStaleTCCEntry()
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )
        }
    }

    private var connectedFoldersSection: some View {
        let folders = store.availableConnectedFolders
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Gemini.app Authorized Roots (\(store.profileDisplayName))", systemImage: "folder.badge.gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                ConsoleActionButton("Open Gemini.app", icon: "sparkles", style: .glass, compact: true) {
                    onboarding.openGeminiApp()
                }
            }

            if folders.isEmpty {
                Text("No connected folders found. Open Gemini.app → Settings → Tasks → Connected Folders to authorize code roots.")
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
                            Spacer()
                            Text("Mounted")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ConsolePalette.emerald)
                        }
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

    private var hostAgentsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("CLI & Host Agent Bridges (3-Era MCP + castor-host Skill)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                Spacer()
                Text("\(onboarding.selectedAgents.count) of 4 selected")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.85))
            }

            HStack(spacing: 10) {
                togglePill(title: "Install LaunchAgent at Login", subtitle: "dev.castor.daemon", isOn: $onboarding.installLaunchAgent)
                togglePill(title: "Link CLI Binary", subtitle: "~/.local/bin/castor", isOn: $onboarding.installCliSymlink)
            }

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
                    Text("Updates MCP entries cleanly without duplicating configs.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ConsolePalette.textMuted)
                }

                Spacer()

                ConsoleActionButton(
                    onboarding.isInstalling ? "Applying..." : "Apply Integrations",
                    icon: "bolt.fill",
                    style: .primary,
                    disabled: onboarding.isInstalling
                ) {
                    onboarding.installAndActivate()
                }
            }
        }
    }

    private func togglePill(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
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
                            Text("Detected")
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
        let cmd = "castor doctor && castor run --dir ~/code/x --ephemeral --brief \"Summarize README.md\""
        return HStack(spacing: 8) {
            Text("$")
                .foregroundStyle(ConsolePalette.cyanGlow)
            Text(cmd)
                .foregroundStyle(ConsolePalette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            ConsoleActionButton(
                store.copiedTextFeedback == "quickstart" ? "Copied" : "Copy",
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
