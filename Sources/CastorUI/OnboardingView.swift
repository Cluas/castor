import AppKit
import CastorMCP
import SwiftUI

private enum CastorPalette {
    static let canvasTop = Color(red: 0.031, green: 0.043, blue: 0.102)
    static let canvasMid = Color(red: 0.047, green: 0.067, blue: 0.149)
    static let canvasBottom = Color(red: 0.035, green: 0.047, blue: 0.114)
    static let cyanGlow = Color(red: 0.34, green: 0.86, blue: 1.00)
    static let indigoGlow = Color(red: 0.42, green: 0.45, blue: 0.98)
    static let sapphire = Color(red: 0.16, green: 0.52, blue: 1.00)
    static let emerald = Color(red: 0.22, green: 0.85, blue: 0.58)
    static let amber = Color(red: 1.00, green: 0.72, blue: 0.24)
    static let cardFill = Color.white.opacity(0.045)
    static let cardBorder = Color.white.opacity(0.11)
}

public struct OnboardingView: View {
    @ObservedObject public var viewModel: OnboardingViewModel

    public init(viewModel: OnboardingViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack {
            obsidianCanvas

            VStack(spacing: 0) {
                titlebarStepper
                    .frame(height: 52)
                    .padding(.horizontal, 22)

                Rectangle()
                    .fill(Color.white.opacity(0.07))
                    .frame(height: 1)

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
                .padding(.horizontal, 30)
                .padding(.vertical, 22)

                Rectangle()
                    .fill(Color.white.opacity(0.07))
                    .frame(height: 1)

                footerBar
                    .padding(.horizontal, 28)
                    .padding(.vertical, 15)
            }
        }
        .frame(width: 760, height: 560)
        .preferredColorScheme(.dark)
    }

    // MARK: - Ambient Cosmic Background

    private var obsidianCanvas: some View {
        ZStack {
            LinearGradient(
                colors: [CastorPalette.canvasTop, CastorPalette.canvasMid, CastorPalette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [CastorPalette.cyanGlow.opacity(0.12), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 420
            )

            RadialGradient(
                colors: [CastorPalette.indigoGlow.opacity(0.14), .clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 460
            )
        }
    }

    // MARK: - Titlebar-Aligned Stepper Header

    private var titlebarStepper: some View {
        ZStack {
            // Left traffic-light safe zone + right brand badge
            HStack {
                Spacer().frame(width: 74)
                Spacer()

                HStack(spacing: 7) {
                    Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    Text("CASTOR")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(.white.opacity(0.86))
                    Text("v0.1.0")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(CastorPalette.cyanGlow.opacity(0.85))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.05))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                )
            }

            // Centered connected 3-step stepper
            HStack(spacing: 6) {
                stepperNode(index: 0, label: "Accessibility")
                stepperConnector(active: viewModel.currentStep >= 1)
                stepperNode(index: 1, label: "Workspace")
                stepperConnector(active: viewModel.currentStep >= 2)
                stepperNode(index: 2, label: "Agents")
            }
        }
    }

    private func stepperNode(index: Int, label: String) -> some View {
        let isCurrent = viewModel.currentStep == index
        let isCompleted = index < viewModel.currentStep || (index == 0 && !viewModel.isSnapshot && viewModel.tccTrusted)
        return Button {
            viewModel.currentStep = index
            if index == 1 { viewModel.refreshSystemState() }
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(
                            isCurrent
                                ? CastorPalette.cyanGlow.opacity(0.22)
                                : (isCompleted ? CastorPalette.emerald.opacity(0.20) : Color.white.opacity(0.07))
                        )
                        .frame(width: 19, height: 19)
                        .overlay(
                            Circle().strokeBorder(
                                isCurrent
                                    ? CastorPalette.cyanGlow.opacity(0.85)
                                    : (isCompleted ? CastorPalette.emerald.opacity(0.75) : Color.white.opacity(0.16)),
                                lineWidth: 1
                            )
                        )

                    if isCompleted && !isCurrent {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(CastorPalette.emerald)
                    } else {
                        Text("\(index + 1)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(isCurrent ? CastorPalette.cyanGlow : .white.opacity(0.65))
                    }
                }

                Text(label)
                    .font(.system(size: 11.5, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? .white : .white.opacity(0.62))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isCurrent ? Color.white.opacity(0.07) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private func stepperConnector(active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(active ? CastorPalette.cyanGlow.opacity(0.55) : Color.white.opacity(0.14))
            .frame(width: 22, height: 1.5)
    }

    // MARK: - Step 1: Accessibility Drag-to-Settings Hero

    private var accessibilityStep: some View {
        let isGrantedPreview = !viewModel.isSnapshot && viewModel.tccTrusted
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Grant Accessibility Permission")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)

                Text("Drag the Castor icon onto System Settings → Privacy & Security → Accessibility so only Castor drives Gemini.app UI.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            dragGuideStage
                .frame(maxWidth: .infinity)
                .frame(height: 222)

            HStack(spacing: 10) {
                if isGrantedPreview {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 13))
                        Text("Accessibility Granted")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(CastorPalette.emerald)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(CastorPalette.emerald.opacity(0.14))
                            .overlay(Capsule().strokeBorder(CastorPalette.emerald.opacity(0.45), lineWidth: 1))
                    )
                } else {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(CastorPalette.amber)
                            .frame(width: 7, height: 7)
                        Text("Waiting for Accessibility permission...")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(CastorPalette.amber)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(CastorPalette.amber.opacity(0.12))
                            .overlay(Capsule().strokeBorder(CastorPalette.amber.opacity(0.35), lineWidth: 1))
                    )
                }

                Spacer()

                CastorActionButton("Reveal in Finder", icon: "folder", style: .glass) {
                    viewModel.revealAppInFinder()
                }

                CastorActionButton("Open System Settings", icon: "gearshape.fill", style: .primary) {
                    viewModel.openAccessibilitySettings()
                }
            }

            if !isGrantedPreview {
                stalePermissionRecoveryBar
            }
        }
    }

    private var stalePermissionRecoveryBar: some View {
        let iconName: String
        let iconColor: Color
        let messageText: String
        let textColor: Color
        let fillColor: Color
        let borderColor: Color

        if let msg = viewModel.tccResetMessage {
            iconName = viewModel.tccResetFailed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
            iconColor = viewModel.tccResetFailed ? CastorPalette.amber : CastorPalette.emerald
            messageText = msg
            textColor = .white.opacity(0.88)
            fillColor = iconColor.opacity(0.10)
            borderColor = iconColor.opacity(0.32)
        } else {
            iconName = "arrow.counterclockwise.circle"
            iconColor = CastorPalette.cyanGlow.opacity(0.85)
            messageText = viewModel.isAdHocSigned
                ? "Already toggled ON after a rebuild? Reset the stale macOS entry first."
                : "Already toggled ON in Settings? Reset the cached macOS entry and re-add."
            textColor = .white.opacity(0.68)
            fillColor = CastorPalette.cardFill
            borderColor = CastorPalette.cardBorder
        }

        return HStack(spacing: 9) {
            Image(systemName: iconName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(iconColor)

            Text(messageText)
                .font(.system(size: 11.5))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Button {
                viewModel.resetStaleTCCEntry()
            } label: {
                Text(viewModel.isResettingTCC ? "Resetting..." : "Reset Entry")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.09))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                    )
            }
            .buttonStyle(CastorPressButtonStyle())
            .disabled(viewModel.isResettingTCC)
            .opacity(viewModel.isResettingTCC ? 0.55 : 1.0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fillColor)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(borderColor, lineWidth: 1))
        )
    }

    private var dragGuideStage: some View {
        let previewTrusted = !viewModel.isSnapshot && viewModel.tccTrusted
        return TimelineView(.animation(
            minimumInterval: 1.0 / 60.0,
            paused: viewModel.isSnapshot || viewModel.isDraggingApp || previewTrusted
        )) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let progress: Double = {
                if previewTrusted { return 1.0 }
                if viewModel.isSnapshot { return 0.56 }
                let cycle = time.truncatingRemainder(dividingBy: 2.7) / 2.7
                let move = min(1.0, cycle / 0.72)
                return move * move * (3.0 - 2.0 * move)
            }()
            let breath = (viewModel.isSnapshot || previewTrusted) ? 0.55 : (0.35 + 0.30 * (0.5 + 0.5 * sin(time * 2.2)))

            ZStack {
                // Cosmic obsidian glass surface with top specular rim
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.055, green: 0.082, blue: 0.188).opacity(0.95),
                                Color(red: 0.090, green: 0.118, blue: 0.255).opacity(0.92),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RadialGradient(
                            colors: [CastorPalette.cyanGlow.opacity(0.16), .clear],
                            center: UnitPoint(x: 0.18, y: 0.45),
                            startRadius: 8,
                            endRadius: 210
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)

                HStack(spacing: 14) {
                    // Left: Breathing luminous Castor.app drag source
                    VStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .fill(CastorPalette.cyanGlow.opacity(viewModel.isDraggingApp ? 0.34 : breath * 0.34))
                                .frame(width: 112, height: 112)
                                .blur(radius: 18)

                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(
                                    CastorPalette.cyanGlow.opacity(viewModel.isDraggingApp ? 0.65 : 0.26),
                                    lineWidth: 1
                                )
                                .frame(width: 96, height: 96)

                            if viewModel.isSnapshot {
                                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 86, height: 86)
                            } else {
                                DraggableAppIconView(
                                    appURL: viewModel.appBundleURL,
                                    size: 86,
                                    isDragging: $viewModel.isDraggingApp
                                )
                                .frame(width: 86, height: 86)
                            }
                        }

                        Text(viewModel.appBundleURL.lastPathComponent)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)

                        HStack(spacing: 5) {
                            Image(systemName: viewModel.isDraggingApp ? "arrow.up.right" : "hand.draw.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(viewModel.isDraggingApp ? "Drop in Settings" : "Drag onto Settings")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(CastorPalette.cyanGlow)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(CastorPalette.cyanGlow.opacity(0.14))
                                .overlay(Capsule().strokeBorder(CastorPalette.cyanGlow.opacity(0.35), lineWidth: 0.75))
                        )
                    }
                    .frame(width: 162)

                    // Center: Curved gradient trajectory + gliding ghost icon
                    GeometryReader { geo in
                        let startX: CGFloat = 6
                        let endX = max(startX + 50, geo.size.width - 8)
                        let midY = geo.size.height * 0.48
                        let ghostX = startX + (endX - startX) * progress
                        let arcLift = sin(progress * .pi) * 22.0

                        ZStack {
                            Path { path in
                                path.move(to: CGPoint(x: startX, y: midY))
                                path.addQuadCurve(
                                    to: CGPoint(x: endX, y: midY),
                                    control: CGPoint(x: (startX + endX) / 2, y: midY - 36)
                                )
                            }
                            .stroke(
                                LinearGradient(
                                    colors: [CastorPalette.cyanGlow.opacity(0.42), CastorPalette.indigoGlow.opacity(0.70)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [5, 5])
                            )

                            Image(systemName: "arrowtriangle.right.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(CastorPalette.cyanGlow.opacity(0.85))
                                .position(x: endX - 1, y: midY - 1)

                            if !previewTrusted && !viewModel.isDraggingApp {
                                ZStack(alignment: .bottomTrailing) {
                                    Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 36, height: 36)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .shadow(color: CastorPalette.cyanGlow.opacity(0.50), radius: 8)

                                    Image(systemName: "hand.point.up.left.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.85), radius: 2.5, y: 1)
                                        .offset(x: 6, y: 6)
                                }
                                .position(x: ghostX, y: midY - arcLift)
                            }
                        }
                    }
                    .frame(height: 120)

                    // Right: Miniature macOS System Settings -> Accessibility window card
                    let dropActive = previewTrusted || progress > 0.78
                    VStack(alignment: .leading, spacing: 9) {
                        // Window chrome bar
                        HStack(spacing: 5) {
                            Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 7, height: 7)
                            Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 7, height: 7)
                            Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 7, height: 7)
                            Spacer()
                            Text("System Settings")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.48))
                            Spacer()
                        }

                        HStack(spacing: 7) {
                            Image(systemName: "accessibility")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 21, height: 21)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(CastorPalette.sapphire)
                                )
                            Text("Privacy → Accessibility")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                            Spacer()
                        }

                        // Muted reference row for realism
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.14))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Image(systemName: "terminal.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.white.opacity(0.55))
                                )
                            Text("Terminal")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.48))
                            Spacer()
                            miniToggle(on: true, dimmed: true)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.white.opacity(0.03))
                        )

                        // Highlighted Castor drop target row
                        HStack(spacing: 8) {
                            Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: viewModel.appBundleURL))
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 22, height: 22)
                                .opacity(dropActive ? 1.0 : 0.45)

                            VStack(alignment: .leading, spacing: 1) {
                                Text("Castor")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(dropActive ? 0.98 : 0.72))
                                Text(dropActive ? "Enabled" : "Drop Castor.app here")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(dropActive ? CastorPalette.emerald : CastorPalette.cyanGlow.opacity(0.75))
                            }

                            Spacer()

                            miniToggle(on: dropActive, dimmed: false)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(dropActive ? CastorPalette.emerald.opacity(0.12) : CastorPalette.cyanGlow.opacity(0.07))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(
                                            dropActive ? CastorPalette.emerald.opacity(0.78) : CastorPalette.cyanGlow.opacity(0.45),
                                            style: dropActive
                                                ? StrokeStyle(lineWidth: 1.5)
                                                : StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                                        )
                                )
                        )
                    }
                    .padding(13)
                    .frame(width: 256)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.black.opacity(0.36))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                            )
                    )
                }
                .padding(.horizontal, 22)
            }
        }
    }

    private func miniToggle(on: Bool, dimmed: Bool) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(on ? (dimmed ? CastorPalette.emerald.opacity(0.45) : CastorPalette.emerald) : Color.white.opacity(0.18))
            .frame(width: 28, height: 16)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle()
                    .fill(.white.opacity(dimmed ? 0.72 : 1.0))
                    .frame(width: 12, height: 12)
                    .padding(2)
            }
    }

    // MARK: - Step 2: Gemini.app Workspace (Glass Bento Grid)

    private var workspaceStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Gemini.app Workspace Access")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                Text("Castor reuses folders already authorized under Gemini.app → Settings → Tasks → Connected Folders.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.68))
            }

            HStack(spacing: 12) {
                bentoStatusCard(
                    title: "Gemini.app",
                    value: viewModel.geminiInstalled ? (viewModel.geminiRunning ? "Running" : "Installed") : "Not Found",
                    icon: "sparkles",
                    tint: CastorPalette.cyanGlow,
                    ok: viewModel.geminiInstalled
                )
                bentoStatusCard(
                    title: "Gemini Profile",
                    value: viewModel.profileDisplayName,
                    icon: "person.crop.circle.fill",
                    tint: CastorPalette.indigoGlow,
                    ok: viewModel.activeUserAlias != nil
                )
                bentoStatusCard(
                    title: "Authorized Roots",
                    value: "\(viewModel.connectedFolders.count) Mounted",
                    icon: "folder.badge.gearshape",
                    tint: CastorPalette.emerald,
                    ok: !viewModel.connectedFolders.isEmpty
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Connected Folder Scope")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Text("Subdirectories inherit parent mounts automatically")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }

                if viewModel.connectedFolders.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.questionmark")
                            .font(.system(size: 15))
                            .foregroundStyle(CastorPalette.amber)
                        Text("No connected folders detected yet. Open Gemini.app Settings → Tasks and connect your code root (e.g. ~/code).")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(CastorPalette.amber.opacity(0.10))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(CastorPalette.amber.opacity(0.32), lineWidth: 1))
                    )
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(viewModel.connectedFolders.prefix(4)), id: \.self) { folder in
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CastorPalette.cyanGlow)
                                    .frame(width: 26, height: 26)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(CastorPalette.cyanGlow.opacity(0.13)))

                                Text(tildePath(folder))
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)

                                Spacer()

                                Text("Mounted")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(CastorPalette.emerald)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(CastorPalette.emerald.opacity(0.14)))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(CastorPalette.cardFill)
                                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(CastorPalette.cardBorder, lineWidth: 1))
                            )
                        }
                        if viewModel.connectedFolders.count > 4 {
                            Text("+\(viewModel.connectedFolders.count - 4) more folder(s)")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                                .padding(.leading, 4)
                        }
                    }
                }
            }

            Spacer()

            HStack(spacing: 10) {
                CastorActionButton("Refresh", icon: "arrow.clockwise", style: .glass) {
                    viewModel.refreshSystemState()
                }

                CastorActionButton("Open Gemini.app", icon: "sparkles", style: .primary) {
                    viewModel.openGeminiApp()
                }

                Spacer()
            }
        }
    }

    private func bentoStatusCard(title: String, value: String, icon: String, tint: Color, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.16)))

                Spacer()

                Circle()
                    .fill(ok ? CastorPalette.emerald : CastorPalette.amber)
                    .frame(width: 8, height: 8)
                    .shadow(color: (ok ? CastorPalette.emerald : CastorPalette.amber).opacity(0.65), radius: 4)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.56))
                Text(value)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(CastorPalette.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.18), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
        )
    }

    // MARK: - Step 3: LaunchAgent, CLI & Host Agents

    private var installStep: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Daemon & Host Agent Integrations")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                Text("Install the background LaunchAgent, CLI symlink, and 3-era MCP + Skill bridges.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.68))
            }

            // Runtime services toggles
            HStack(spacing: 12) {
                serviceSwitchCard(
                    title: "LaunchAgent at Login",
                    subtitle: "dev.castor.daemon • 0600 socket",
                    icon: "bolt.shield.fill",
                    isOn: $viewModel.installLaunchAgent
                )
                serviceSwitchCard(
                    title: "CLI Symlink",
                    subtitle: "~/.local/bin/castor",
                    icon: "terminal.fill",
                    isOn: $viewModel.installCliSymlink
                )
            }

            // Host agents 2x2 Bento grid
            VStack(alignment: .leading, spacing: 8) {
                Text("Configure Host Agents (MCP + castor-host Skill)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    agentCard(.antigravity, title: "Antigravity CLI", configPath: "~/.gemini/config/mcp_config.json", icon: "sparkles", tint: CastorPalette.cyanGlow)
                    agentCard(.claude, title: "Claude Code", configPath: "~/.claude.json", icon: "command", tint: Color(red: 0.96, green: 0.62, blue: 0.36))
                    agentCard(.codex, title: "Codex CLI", configPath: "~/.codex/config.toml", icon: "chevron.left.forwardslash.chevron.right", tint: CastorPalette.emerald)
                    agentCard(.cursor, title: "Cursor", configPath: "~/.cursor/mcp.json", icon: "cursorarrow.rays", tint: CastorPalette.indigoGlow)
                }
            }

            // Status / error banner
            if let err = viewModel.installErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(err)
                        .lineLimit(2)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.red.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.35), lineWidth: 1))
                )
            } else if let msg = viewModel.installStatusMessage {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.installDone ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                    Text(msg)
                        .lineLimit(2)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(viewModel.installDone ? CastorPalette.emerald : CastorPalette.cyanGlow)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((viewModel.installDone ? CastorPalette.emerald : CastorPalette.cyanGlow).opacity(0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder((viewModel.installDone ? CastorPalette.emerald : CastorPalette.cyanGlow).opacity(0.32), lineWidth: 1)
                        )
                )
            }

            Spacer()

            // Quickstart command strip + Install CTA
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text("$")
                        .foregroundStyle(CastorPalette.cyanGlow)
                    Text("castor doctor && castor run --dir ~/code/x --ephemeral \"...\"")
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        viewModel.copyQuickstartCommand()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: viewModel.copiedQuickstart ? "checkmark" : "doc.on.doc")
                            Text(viewModel.copiedQuickstart ? "Copied" : "Copy")
                        }
                        .font(.system(size: 10.5, weight: .semibold, design: .default))
                        .foregroundStyle(viewModel.copiedQuickstart ? CastorPalette.emerald : .white.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 11, design: .monospaced))
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.black.opacity(0.35))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
                )

                CastorActionButton(
                    viewModel.isInstalling ? "Installing..." : (viewModel.installDone ? "Re-run Setup" : "Install & Activate"),
                    icon: viewModel.installDone ? "checkmark.circle.fill" : "bolt.fill",
                    style: .primary,
                    disabled: viewModel.isInstalling
                ) {
                    viewModel.installAndActivate()
                }
            }
        }
    }

    private func serviceSwitchCard(title: String, subtitle: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? CastorPalette.cyanGlow : .white.opacity(0.45))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isOn.wrappedValue ? CastorPalette.cyanGlow.opacity(0.14) : Color.white.opacity(0.06))
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.50))
                        .lineLimit(1)
                }

                Spacer()

                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isOn.wrappedValue ? CastorPalette.emerald : Color.white.opacity(0.16))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: isOn.wrappedValue ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .frame(width: 16, height: 16)
                            .padding(2)
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(CastorPalette.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isOn.wrappedValue ? CastorPalette.cyanGlow.opacity(0.28) : CastorPalette.cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func agentCard(_ agent: AgentTarget, title: String, configPath: String, icon: String, tint: Color) -> some View {
        let checked = viewModel.selectedAgents.contains(agent)
        let detected = viewModel.detectedAgents.contains(agent)
        return Button {
            viewModel.toggleAgent(agent)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(checked ? tint : .white.opacity(0.45))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(checked ? tint.opacity(0.16) : Color.white.opacity(0.06))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                        if detected {
                            HStack(spacing: 4) {
                                Circle().fill(CastorPalette.emerald).frame(width: 5, height: 5)
                                Text("Detected")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .foregroundStyle(CastorPalette.emerald)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(CastorPalette.emerald.opacity(0.12)))
                        }
                    }
                    Text(configPath)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(checked ? CastorPalette.cyanGlow : .white.opacity(0.26))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(checked ? Color.white.opacity(0.065) : Color.white.opacity(0.03))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(checked ? CastorPalette.cyanGlow.opacity(0.42) : CastorPalette.cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if viewModel.currentStep > 0 {
                CastorActionButton("Back", icon: "chevron.left", style: .glass) {
                    viewModel.currentStep -= 1
                }
            } else {
                Text("Only the single LaunchAgent holds Accessibility permission — your terminals stay untouched.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.50))
            }

            Spacer()

            if viewModel.currentStep < 2 {
                CastorActionButton("Next", icon: "chevron.right", style: .primary) {
                    viewModel.currentStep += 1
                    if viewModel.currentStep == 1 {
                        viewModel.refreshSystemState()
                    }
                }
            } else if viewModel.installDone {
                CastorActionButton("Done", icon: "checkmark", style: .emerald) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    // MARK: - Helpers

    private func tildePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}

private enum CastorButtonStyleKind {
    case primary
    case glass
    case emerald
}

private struct CastorPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .brightness(configuration.isPressed ? 0.06 : 0.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct CastorActionButton: View {
    let title: String
    let icon: String?
    let style: CastorButtonStyleKind
    let disabled: Bool
    let action: () -> Void

    init(
        _ title: String,
        icon: String? = nil,
        style: CastorButtonStyleKind,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.style = style
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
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
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(backgroundFill)
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .foregroundStyle(foregroundColor)
            .opacity(disabled ? 0.50 : 1.0)
        }
        .buttonStyle(CastorPressButtonStyle())
        .disabled(disabled)
    }

    @ViewBuilder
    private var backgroundFill: some View {
        switch style {
        case .primary:
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.16, green: 0.52, blue: 1.00),
                            Color(red: 0.25, green: 0.36, blue: 0.96),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        case .glass:
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.09))
        case .emerald:
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.16, green: 0.78, blue: 0.52),
                            Color(red: 0.10, green: 0.64, blue: 0.44),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary: return Color.white.opacity(0.22)
        case .glass: return Color.white.opacity(0.14)
        case .emerald: return Color.white.opacity(0.24)
        }
    }

    private var foregroundColor: Color {
        switch style {
        case .primary, .emerald: return .white
        case .glass: return .white.opacity(0.92)
        }
    }
}
