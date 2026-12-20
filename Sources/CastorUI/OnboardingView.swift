import AppKit
import CastorMCP
import CastorProtocol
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
        let _ = viewModel.appLanguage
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
                    default:
                        installStep
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 30)
                .padding(.vertical, 18)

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
        // Left traffic-light safe zone + stepper + right language toggle & brand badge
        HStack(spacing: 8) {
            Spacer().frame(width: 72)

            HStack(spacing: 6) {
                stepperNode(index: 0, label: L("Accessibility", zh: "辅助功能授权"))
                stepperConnector(active: viewModel.currentStep >= 1 || (!viewModel.isSnapshot && viewModel.tccTrusted))
                stepperNode(index: 1, label: L("Finish Setup", zh: "完成配置"))
            }

            Spacer(minLength: 8)

            Button {
                let next: AppLanguagePreference = viewModel.appLanguage == .zhHans ? .en : .zhHans
                viewModel.setLanguagePreference(next)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CastorPalette.cyanGlow.opacity(0.85))
                    Text(viewModel.appLanguage == .zhHans ? "中文 / EN" : "EN / 中文")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.05))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                )
                .contentShape(Capsule())
            }
            .contentShape(Capsule())
            .buttonStyle(.plain)
            .help(L("Switch interface language", zh: "切换中英文界面"))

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
                Text("v\(CastorVersion.appVersion)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(CastorPalette.cyanGlow.opacity(0.85))
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.05))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
            )
        }
    }

    private func stepperNode(index: Int, label: String) -> some View {
        let isCurrent = viewModel.currentStep == index
        let isLocked = index == 1 && !viewModel.tccTrusted && !(viewModel.isSnapshot && viewModel.currentStep == 1)
        let isCompleted = index == 0 && (viewModel.tccTrusted || (viewModel.isSnapshot && viewModel.currentStep == 1))
        return Button {
            viewModel.goToStep(index)
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(
                            isCurrent
                                ? CastorPalette.cyanGlow.opacity(0.22)
                                : (isCompleted ? CastorPalette.emerald.opacity(0.20) : Color.white.opacity(isLocked ? 0.04 : 0.07))
                        )
                        .frame(width: 19, height: 19)
                        .overlay(
                            Circle().strokeBorder(
                                isCurrent
                                    ? CastorPalette.cyanGlow.opacity(0.85)
                                    : (isCompleted ? CastorPalette.emerald.opacity(0.75) : Color.white.opacity(isLocked ? 0.11 : 0.16)),
                                lineWidth: 1
                            )
                        )

                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.40))
                    } else if isCompleted && !isCurrent {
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
                    .foregroundStyle(isCurrent ? .white : .white.opacity(isLocked ? 0.35 : 0.62))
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
        .disabled(isLocked)
    }

    private func stepperConnector(active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(active ? CastorPalette.cyanGlow.opacity(0.55) : Color.white.opacity(0.14))
            .frame(width: 36, height: 1.5)
    }

    // MARK: - Step 1: Accessibility Drag-to-Settings Hero

    private var accessibilityStep: some View {
        let isGrantedPreview = !viewModel.isSnapshot && viewModel.tccTrusted
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Grant Accessibility Permission", zh: "授予辅助功能权限"))
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)

                Text(L(
                    "Drag the Castor icon onto the real System Settings → Privacy & Security → Accessibility window (or use the floating helper bar at the bottom of Settings).",
                    zh: "将左侧 Castor 图标拖入真正的 macOS「系统设置 → 隐私与安全性 → 辅助功能」窗口（或使用系统设置底部的悬浮拖拽条）。"
                ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            dragGuideStage
                .frame(maxWidth: .infinity)
                .frame(height: 226)

            HStack(spacing: 10) {
                if isGrantedPreview {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 13))
                        Text(L("Accessibility Granted", zh: "已授予辅助功能权限"))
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
                        Text(L("Waiting for Accessibility permission...", zh: "正在等待授予辅助功能权限…"))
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

                CastorActionButton(L("Reveal in Finder", zh: "在访达中显示"), icon: "folder", style: .glass) {
                    viewModel.revealAppInFinder()
                }

                CastorActionButton(L("Open System Settings", zh: "打开系统设置"), icon: "gearshape.fill", style: isGrantedPreview ? .glass : .primary) {
                    viewModel.openAccessibilitySettings()
                }
            }

            if isGrantedPreview {
                permissionReadyStrip
            } else {
                stalePermissionRecoveryBar
            }
        }
    }

    private var permissionReadyStrip: some View {
        HStack(spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(CastorPalette.emerald)

            Text(L(
                "Permission verified — continue to finish setup and connect your AI editors.",
                zh: "权限校验通过，点击「继续」完成后台服务与 AI 编辑器接入。"
            ))
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.84))
                .lineLimit(1)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(CastorPalette.emerald.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(CastorPalette.emerald.opacity(0.32), lineWidth: 1))
        )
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
                ? L(
                    "Already toggled ON after an update? Reset the cached macOS permission first.",
                    zh: "更新后若列表中开关已打开但仍提示待授权？请先清除旧权限记录。"
                )
                : L(
                    "Already toggled ON in Settings? Reset the cached macOS permission and re-add.",
                    zh: "已在设置中打开但未生效？可先重置系统辅助功能缓存后重新拖入。"
                )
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
                .lineLimit(2)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Button {
                viewModel.resetStaleTCCEntry()
            } label: {
                Text(viewModel.isResettingTCC ? L("Resetting...", zh: "重置中...") : L("Reset Entry", zh: "清除旧记录"))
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
        let isAnimationPaused = viewModel.isSnapshot || viewModel.isDraggingApp || previewTrusted || !viewModel.isAppActive
        return TimelineView(.animation(
            minimumInterval: 1.0 / 30.0,
            paused: isAnimationPaused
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
                                    colors: previewTrusted
                                        ? [CastorPalette.emerald.opacity(0.45), Color.white.opacity(0.08)]
                                        : [Color.white.opacity(0.24), Color.white.opacity(0.06)],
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
                                .allowsHitTesting(false)

                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(
                                    CastorPalette.cyanGlow.opacity(viewModel.isDraggingApp ? 0.65 : 0.26),
                                    lineWidth: 1
                                )
                                .frame(width: 96, height: 96)
                                .allowsHitTesting(false)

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
                                .frame(width: 96, height: 96)
                            }
                        }

                        Text(viewModel.appBundleURL.lastPathComponent)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)

                        HStack(spacing: 5) {
                            Image(systemName: previewTrusted ? "checkmark.seal.fill" : (viewModel.isDraggingApp ? "arrow.up.right" : "hand.draw.fill"))
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(previewTrusted
                                 ? L("Verified", zh: "已通过验证")
                                 : (viewModel.isDraggingApp ? L("Drop in Settings", zh: "松手放入列表") : L("Drag to System Settings", zh: "拖到系统设置窗口")))
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(previewTrusted ? CastorPalette.emerald : CastorPalette.cyanGlow)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill((previewTrusted ? CastorPalette.emerald : CastorPalette.cyanGlow).opacity(0.14))
                                .overlay(Capsule().strokeBorder((previewTrusted ? CastorPalette.emerald : CastorPalette.cyanGlow).opacity(0.35), lineWidth: 0.75))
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
                                    colors: previewTrusted
                                        ? [CastorPalette.emerald.opacity(0.65), CastorPalette.emerald.opacity(0.85)]
                                        : [CastorPalette.cyanGlow.opacity(0.42), CastorPalette.indigoGlow.opacity(0.70)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                style: previewTrusted
                                    ? StrokeStyle(lineWidth: 2.2, lineCap: .round)
                                    : StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [5, 5])
                            )

                            Image(systemName: "arrowtriangle.right.fill")
                                .font(.system(size: 11))
                                .foregroundStyle((previewTrusted ? CastorPalette.emerald : CastorPalette.cyanGlow).opacity(0.85))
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

                    // Right: Miniature macOS System Settings -> Accessibility preview card
                    let dropActive = previewTrusted || progress > 0.78
                    VStack(alignment: .leading, spacing: 9) {
                        // Window chrome bar with centered title and Preview badge
                        ZStack {
                            HStack(spacing: 5) {
                                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 7, height: 7)
                                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 7, height: 7)
                                Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 7, height: 7)
                                Spacer()
                                Text(L("Preview", zh: "示意"))
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.white.opacity(0.08)))
                            }

                            Text(L("System Settings", zh: "系统设置"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.55))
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
                            Text(L("Privacy → Accessibility", zh: "隐私与安全性 → 辅助功能"))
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
                            Text(L("Terminal", zh: "终端"))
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
                                Text(dropActive ? L("Enabled", zh: "已启用") : L("Drop in macOS Settings", zh: "放入真正的系统设置列表"))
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
                                            dropActive ? CastorPalette.emerald.opacity(0.70) : Color.white.opacity(0.14),
                                            lineWidth: dropActive ? 1.4 : 0.9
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

    // MARK: - Step 2: Setup & Host Agents

    private var installStep: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("Finish Setup & Connect Editors", zh: "完成配置并接入编辑器"))
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                Text(L(
                    "Enable the background service, command-line tool, and integrations for your AI editors.",
                    zh: "启用开机后台服务、命令行工具，并一键为你的 AI 编辑器写入 MCP 配置。"
                ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.68))
            }

            environmentReadinessStrip

            // Runtime services toggles
            HStack(spacing: 12) {
                serviceSwitchCard(
                    title: L("Start at Login", zh: "登录时自动启动"),
                    subtitle: L("Runs quietly in the background", zh: "后台静默守护运行"),
                    monospacedSubtitle: false,
                    icon: "bolt.shield.fill",
                    isOn: $viewModel.installLaunchAgent
                )
                serviceSwitchCard(
                    title: L("Command-Line Tool", zh: "命令行工具"),
                    subtitle: "~/.local/bin/castor",
                    monospacedSubtitle: true,
                    icon: "terminal.fill",
                    isOn: $viewModel.installCliSymlink
                )
            }

            // Host agents 2x2 Bento grid
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("AI Editor Integrations", zh: "AI 编辑器集成"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.74))
                    Spacer()
                    Text(L("\(viewModel.selectedAgents.count) of 4 selected", zh: "已选 \(viewModel.selectedAgents.count) / 4 项"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(CastorPalette.cyanGlow.opacity(0.82))
                }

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
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(viewModel.installDone ? CastorPalette.emerald : CastorPalette.cyanGlow)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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

            Spacer(minLength: 0)

            // Full-width Quickstart command strip
            HStack(spacing: 8) {
                Text("$")
                    .foregroundStyle(CastorPalette.cyanGlow)
                Text("castor run --dir ~/code/my-app --brief \"Summarize README.md\"")
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Button {
                    viewModel.copyQuickstartCommand()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: viewModel.copiedQuickstart ? "checkmark" : "doc.on.doc")
                        Text(viewModel.copiedQuickstart ? L("Copied", zh: "已复制") : L("Copy", zh: "复制"))
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .default))
                    .foregroundStyle(viewModel.copiedQuickstart ? CastorPalette.emerald : .white.opacity(0.80))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.09)))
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
        }
    }

    private var environmentReadinessStrip: some View {
        let geminiState = viewModel.geminiInstalled
            ? (viewModel.geminiRunning ? L("Running", zh: "运行中") : L("Ready", zh: "就绪"))
            : L("Not Found", zh: "未安装")
        let foldersCount = viewModel.connectedFolders.count
        let foldersText = L(
            "\(foldersCount) Folder\(foldersCount == 1 ? "" : "s") Connected",
            zh: "已关联 \(foldersCount) 个目录"
        )
        let foldersTooltip = viewModel.connectedFolders.isEmpty
            ? L("Connect folders in Gemini → Settings → Tasks → Connected Folders", zh: "请在 Gemini → 设置 → Tasks → Connected Folders 中添加目录")
            : viewModel.connectedFolders.map(tildePath).joined(separator: "\n")

        return HStack(spacing: 10) {
            readinessPill(
                label: "Gemini",
                value: geminiState,
                ok: viewModel.geminiInstalled
            )

            readinessDivider

            readinessPill(
                label: nil,
                value: viewModel.profileDisplayName,
                ok: viewModel.activeUserAlias != nil
            )

            readinessDivider

            readinessPill(
                label: nil,
                value: foldersText,
                ok: foldersCount > 0
            )
            .help(foldersTooltip)

            Spacer(minLength: 6)

            if !viewModel.geminiInstalled || viewModel.connectedFolders.isEmpty {
                Button {
                    viewModel.openGeminiApp()
                } label: {
                    Text(L("Open Gemini", zh: "打开 Gemini"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CastorPalette.amber)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(CastorPalette.amber.opacity(0.12))
                                .overlay(Capsule().strokeBorder(CastorPalette.amber.opacity(0.35), lineWidth: 0.75))
                        )
                }
                .buttonStyle(CastorPressButtonStyle())
            }

            Button {
                viewModel.refreshSystemState()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.07))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                    )
            }
            .buttonStyle(CastorPressButtonStyle())
            .help(L("Refresh Gemini environment status", zh: "刷新 Gemini 环境状态"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(CastorPalette.cardFill)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(CastorPalette.cardBorder, lineWidth: 1))
        )
    }

    private var readinessDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.11))
            .frame(width: 1, height: 14)
    }

    private func readinessPill(label: String?, value: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ok ? CastorPalette.emerald : CastorPalette.amber)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: (ok ? CastorPalette.emerald : CastorPalette.amber).opacity(0.55), radius: 3)

            if let label {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)
        }
    }

    private func serviceSwitchCard(title: String, subtitle: String, monospacedSubtitle: Bool, icon: String, isOn: Binding<Bool>) -> some View {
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
                        .font(monospacedSubtitle ? .system(size: 10.5, design: .monospaced) : .system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.56))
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
            .padding(.vertical, 9)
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
                                Text(L("Detected", zh: "已检测到"))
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
            .padding(.vertical, 9)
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
        let canContinue = !viewModel.isSnapshot && viewModel.tccTrusted
        return HStack(spacing: 10) {
            if viewModel.currentStep == 0 {
                HStack(spacing: 6) {
                    if !canContinue {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Text(
                        canContinue
                            ? L("Only Castor needs Accessibility permission — your terminals and editors stay untouched.", zh: "全系统仅 Castor 需要此权限，你的终端与 AI 编辑器保持零授权。")
                            : L("Grant Accessibility permission above to continue.", zh: "请先完成上方辅助功能授权，再继续下一步。")
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(canContinue ? 0.54 : 0.52))
                }

                Spacer()

                if canContinue {
                    CastorActionButton(L("Continue", zh: "继续"), icon: "arrow.right", style: .primary) {
                        viewModel.continueFromAccessibility()
                    }
                } else {
                    CastorActionButton(L("Continue", zh: "继续"), icon: "lock.fill", style: .glass, disabled: true) {}
                }
            } else {
                CastorActionButton(L("Back", zh: "上一步"), icon: "chevron.left", style: .glass) {
                    viewModel.goToStep(0)
                }

                Spacer()

                if viewModel.installDone {
                    CastorActionButton(L("Re-run Setup", zh: "重新配置"), icon: "arrow.clockwise", style: .glass, disabled: viewModel.isInstalling) {
                        viewModel.installAndActivate()
                    }

                    CastorActionButton(L("Done", zh: "完成并打开控制台"), icon: "checkmark", style: .emerald) {
                        if let done = viewModel.onOnboardingCompleted {
                            done()
                        } else {
                            NSApp.terminate(nil)
                        }
                    }
                } else {
                    CastorActionButton(
                        viewModel.isInstalling ? L("Installing...", zh: "配置中...") : L("Install & Activate", zh: "安装并激活"),
                        icon: viewModel.isInstalling ? "clock.arrow.circlepath" : "bolt.fill",
                        style: .primary,
                        disabled: viewModel.isInstalling
                    ) {
                        viewModel.installAndActivate()
                    }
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
