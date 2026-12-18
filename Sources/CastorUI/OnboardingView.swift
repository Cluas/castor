import CastorMCP
import SwiftUI

public struct OnboardingView: View {
    @ObservedObject public var viewModel: OnboardingViewModel

    public init(viewModel: OnboardingViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 26)
                .padding(.top, 20)
                .padding(.bottom, 14)

            Divider()
                .opacity(0.35)

            Group {
                switch viewModel.currentStep {
                case 0:
                    accessibilityStep
                case 1:
                    workspaceStep
                default:
                    installStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)

            Divider()
                .opacity(0.35)

            footerBar
                .padding(.horizontal, 26)
                .padding(.vertical, 14)
        }
        .frame(width: 720, height: 540)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 14) {
            Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 42, height: 42)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Castor Setup")
                        .font(.system(size: 18, weight: .semibold))
                    Text("v0.1.0")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
                Text("Single-TCC Daemon & MCP Bridge for Gemini.app")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            stepPills
        }
    }

    private var stepPills: some View {
        let titles = ["1. Accessibility", "2. Workspace", "3. Agents"]
        return HStack(spacing: 6) {
            ForEach(0..<titles.count, id: \.self) { idx in
                Button {
                    viewModel.currentStep = idx
                    if idx == 1 { viewModel.refreshSystemState() }
                } label: {
                    Text(titles[idx])
                        .font(.system(size: 11, weight: idx == viewModel.currentStep ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(
                                idx == viewModel.currentStep
                                    ? Color.accentColor.opacity(0.16)
                                    : Color.secondary.opacity(0.08)
                            )
                        )
                        .foregroundStyle(idx == viewModel.currentStep ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Step 1: Drag to Accessibility

    private var accessibilityStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Grant Accessibility Permission")
                    .font(.system(size: 17, weight: .semibold))
                Text("Drag the Castor icon below directly onto System Settings → Privacy & Security → Accessibility so only Castor touches Gemini.app UI.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            dragGuideStage
                .frame(maxWidth: .infinity)
                .frame(height: 226)

            HStack(spacing: 10) {
                let isGrantedPreview = !viewModel.isSnapshot && viewModel.tccTrusted
                if isGrantedPreview {
                    Label("Accessibility Granted", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.green.opacity(0.14)))
                } else {
                    Label("Waiting for Accessibility permission...", systemImage: "lock.shield")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                }

                Spacer()

                actionButton("Reveal App", icon: "folder", prominent: false) {
                    viewModel.revealAppInFinder()
                }

                actionButton("Open Accessibility Settings", icon: "gearshape", prominent: true) {
                    viewModel.openAccessibilitySettings()
                }
            }
        }
    }

    private var dragGuideStage: some View {
        let previewTrusted = !viewModel.isSnapshot && viewModel.tccTrusted
        return TimelineView(.animation(
            minimumInterval: 1.0 / 60.0,
            paused: viewModel.isSnapshot || viewModel.isDraggingApp || previewTrusted
        )) { context in
            let progress: Double = {
                if previewTrusted { return 1.0 }
                if viewModel.isSnapshot { return 0.56 }
                let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
                let move = min(1.0, cycle / 0.72)
                return move * move * (3.0 - 2.0 * move)
            }()

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.05, green: 0.08, blue: 0.18).opacity(0.96),
                                Color(red: 0.10, green: 0.13, blue: 0.27).opacity(0.96),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )

                HStack(spacing: 18) {
                    // Left: Real Draggable App Icon
                    VStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color.cyan.opacity(viewModel.isDraggingApp ? 0.28 : 0.14))
                                .frame(width: 98, height: 98)
                                .blur(radius: 10)

                            if viewModel.isSnapshot {
                                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 84, height: 84)
                            } else {
                                DraggableAppIconView(
                                    appURL: viewModel.appBundleURL,
                                    size: 84,
                                    isDragging: $viewModel.isDraggingApp
                                )
                                .frame(width: 84, height: 84)
                            }
                        }

                        Text(viewModel.appBundleURL.lastPathComponent)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)

                        Text(viewModel.isDraggingApp ? "Drop into Accessibility list" : "Drag me")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.cyan.opacity(0.95))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.cyan.opacity(0.18)))
                    }
                    .frame(width: 150)

                    // Center: Animated dashed track & gliding ghost icon
                    GeometryReader { geo in
                        let startX: CGFloat = 10
                        let endX = max(startX + 40, geo.size.width - 10)
                        let midY = geo.size.height * 0.46
                        let ghostX = startX + (endX - startX) * progress
                        let arcLift = sin(progress * .pi) * 20.0

                        ZStack {
                            Path { path in
                                path.move(to: CGPoint(x: startX, y: midY))
                                path.addQuadCurve(
                                    to: CGPoint(x: endX, y: midY),
                                    control: CGPoint(x: (startX + endX) / 2, y: midY - 32)
                                )
                            }
                            .stroke(
                                Color.cyan.opacity(0.45),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 5])
                            )

                            Image(systemName: "arrowtriangle.right.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.cyan.opacity(0.75))
                                .position(x: endX - 2, y: midY - 2)

                            if !previewTrusted && !viewModel.isDraggingApp {
                                ZStack(alignment: .bottomTrailing) {
                                    Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 34, height: 34)
                                        .opacity(0.90)
                                        .shadow(color: .cyan.opacity(0.45), radius: 6)

                                    Image(systemName: "hand.point.up.left.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                                        .offset(x: 6, y: 6)
                                }
                                .position(x: ghostX, y: midY - arcLift)
                            }
                        }
                    }
                    .frame(height: 110)

                    // Right: Stylized System Settings Accessibility card
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "accessibility")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.blue))
                            Text("Accessibility")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                            Spacer()
                        }

                        let dropActive = previewTrusted || progress > 0.78
                        HStack(spacing: 8) {
                            Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 24, height: 24)
                                .opacity(dropActive ? 1.0 : 0.40)

                            VStack(alignment: .leading, spacing: 1) {
                                Text("Castor")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(dropActive ? 0.96 : 0.65))
                                Text(dropActive ? "Enabled" : "Drop here")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(dropActive ? Color.green : .white.opacity(0.50))
                            }

                            Spacer()

                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(dropActive ? Color.green : Color.white.opacity(0.18))
                                .frame(width: 30, height: 17)
                                .overlay(alignment: dropActive ? .trailing : .leading) {
                                    Circle()
                                        .fill(.white)
                                        .frame(width: 13, height: 13)
                                        .padding(2)
                                }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white.opacity(dropActive ? 0.14 : 0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(
                                            dropActive ? Color.cyan.opacity(0.85) : Color.white.opacity(0.18),
                                            style: dropActive
                                                ? StrokeStyle(lineWidth: 1.5)
                                                : StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                                        )
                                )
                        )

                        Text("System Settings → Privacy & Security")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(14)
                    .frame(width: 236)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.black.opacity(0.28))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                            )
                    )
                }
                .padding(.horizontal, 22)
            }
        }
    }

    // MARK: - Step 2: Gemini.app Workspace

    private var workspaceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Gemini.app Workspace Access")
                    .font(.system(size: 17, weight: .semibold))
                Text("Castor reuses folders already authorized in Gemini.app → Settings → Tasks → Connected Folders (for example, ~/code).")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                statusCard(
                    title: "Gemini.app",
                    value: viewModel.geminiInstalled ? (viewModel.geminiRunning ? "Running" : "Installed") : "Not Found",
                    ok: viewModel.geminiInstalled
                )
                statusCard(
                    title: "Active Account",
                    value: viewModel.activeUserAlias ?? "default",
                    ok: viewModel.activeUserAlias != nil
                )
                statusCard(
                    title: "Connected Folders",
                    value: "\(viewModel.connectedFolders.count)",
                    ok: !viewModel.connectedFolders.isEmpty
                )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Authorized Root Folders")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                if viewModel.connectedFolders.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.badge.questionmark")
                            .foregroundStyle(.orange)
                        Text("No connected folders found yet. Open Gemini.app Settings → Tasks and connect your code root (e.g. ~/code).")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.08)))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(viewModel.connectedFolders.prefix(4)), id: \.self) { folder in
                            HStack(spacing: 8) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(Color.accentColor)
                                Text(folder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
                        }
                        if viewModel.connectedFolders.count > 4 {
                            Text("+\(viewModel.connectedFolders.count - 4) more folder(s)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)
                        }
                    }
                }
            }

            Spacer()

            HStack(spacing: 10) {
                actionButton("Refresh", icon: "arrow.clockwise", prominent: false) {
                    viewModel.refreshSystemState()
                }

                actionButton("Open Gemini.app", icon: "sparkles", prominent: true) {
                    viewModel.openGeminiApp()
                }

                Spacer()
            }
        }
    }

    private func statusCard(title: String, value: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Circle()
                    .fill(ok ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(value)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    // MARK: - Step 3: LaunchAgent, CLI & Host Agents

    private var installStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Daemon & Host Agent Integrations")
                    .font(.system(size: 17, weight: .semibold))
                Text("Install the background LaunchAgent, CLI symlink, and MCP + Skill integrations.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                checkboxRow(
                    title: "Start Castor Daemon at login (LaunchAgent dev.castor.daemon)",
                    checked: viewModel.installLaunchAgent
                ) {
                    viewModel.installLaunchAgent.toggle()
                }

                checkboxRow(
                    title: "Install CLI command to ~/.local/bin/castor",
                    checked: viewModel.installCliSymlink
                ) {
                    viewModel.installCliSymlink.toggle()
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Configure Host Agents (MCP + castor-host Skill)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    agentToggleRow(.antigravity, title: "Antigravity CLI")
                    agentToggleRow(.claude, title: "Claude Code")
                    agentToggleRow(.codex, title: "Codex CLI")
                    agentToggleRow(.cursor, title: "Cursor")
                }
            }

            if let msg = viewModel.installStatusMessage {
                Label(msg, systemImage: viewModel.installDone ? "checkmark.circle.fill" : "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(viewModel.installDone ? .green : .secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(viewModel.installDone ? 0.10 : 0.04)))
            }

            if let err = viewModel.installErrorMessage {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.10)))
            }

            Spacer()

            HStack(spacing: 12) {
                Text("castor doctor  •  castor run --dir ~/code/x --ephemeral --brief \"...\"")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                actionButton(
                    viewModel.isInstalling ? "Installing..." : (viewModel.installDone ? "Re-run Setup" : "Install & Activate"),
                    icon: viewModel.installDone ? "checkmark.circle" : "bolt.fill",
                    prominent: true,
                    disabled: viewModel.isInstalling
                ) {
                    viewModel.installAndActivate()
                }
            }
        }
    }

    private func checkboxRow(title: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(checked ? Color.accentColor : .secondary)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func agentToggleRow(_ agent: AgentTarget, title: String) -> some View {
        let checked = viewModel.selectedAgents.contains(agent)
        let detected = viewModel.detectedAgents.contains(agent)
        return Button {
            viewModel.toggleAgent(agent)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .foregroundStyle(checked ? Color.accentColor : .secondary)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                if detected {
                    Text("Detected")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer & Custom Buttons

    private var footerBar: some View {
        HStack {
            if viewModel.currentStep > 0 {
                actionButton("Back", icon: "chevron.left", prominent: false) {
                    viewModel.currentStep -= 1
                }
            } else {
                Text("Tip: Terminal CLI runs work without dragging inside an already-trusted terminal.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if viewModel.currentStep < 2 {
                actionButton("Next", icon: "chevron.right", prominent: true) {
                    viewModel.currentStep += 1
                    if viewModel.currentStep == 1 {
                        viewModel.refreshSystemState()
                    }
                }
            } else if viewModel.installDone {
                actionButton("Done", icon: "checkmark", prominent: true) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func actionButton(
        _ title: String,
        icon: String? = nil,
        prominent: Bool,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(prominent ? Color.accentColor : Color.secondary.opacity(0.12))
            )
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .opacity(disabled ? 0.55 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
