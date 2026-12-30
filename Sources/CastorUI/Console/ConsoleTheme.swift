import AppKit
import CastorProtocol
import SwiftUI

internal enum ConsoleMotion {
    /// Magpie NAV_SPRING (~300ms critically-damped glide for active selection pill)
    static let navGlide = Animation.spring(response: 0.30, dampingFraction: 0.84)
    /// Magpie UNROLL (340ms smooth sub-tree / accordion disclosure)
    static let unroll = Animation.spring(response: 0.34, dampingFraction: 0.86)
    /// Magpie NAV_EASE open (300ms height unroll & staggered sub-item reveal)
    static let navSubOpen = Animation.timingCurve(0.32, 0.72, 0.0, 1.0, duration: 0.30)
    /// Magpie NAV_EASE close (240ms height rollup)
    static let navSubClose = Animation.timingCurve(0.32, 0.72, 0.0, 1.0, duration: 0.24)
    /// Disclosure chevron rotation (0° <-> -90°)
    static let chevronTurn = Animation.easeOut(duration: 0.20)
    /// Smooth sidebar collapse/expand
    static let sidebar = Animation.spring(response: 0.32, dampingFraction: 0.88)
    /// Page & breadcrumb settle
    static let page = Animation.easeOut(duration: 0.20)
    /// Segmented thumb glide
    static let segment = Animation.spring(response: 0.26, dampingFraction: 0.84)
    /// Hover illumination
    static let hover = Animation.easeOut(duration: 0.14)
    /// Tactile button press
    static let press = Animation.spring(response: 0.18, dampingFraction: 0.78)
    /// Theme / appearance crossfade
    static let theme = Animation.easeInOut(duration: 0.24)
    /// Command palette / toast spring
    static let overlay = Animation.spring(response: 0.26, dampingFraction: 0.86)
    /// Magpie nm-spin60 one-tooth gear turn
    static let gearSpin = Animation.easeInOut(duration: 0.30)
}

internal enum ConsolePalette {
    private static func dynamicColor(
        light: @escaping @Sendable () -> CastorColorSpec,
        dark: @escaping @Sendable () -> CastorColorSpec
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return (isDark ? dark() : light()).nsColor
        })
    }

    private static func dynamic(
        light: (CGFloat, CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
    }

    // Crisp Native 3-Tier Luminance Ladder driven by active CastorTheme preset
    static var chassisBackground: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightChassis },
            dark: { CastorTheme.activePalette.darkChassis }
        )
    }
    static var toolbarBackground: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightToolbar },
            dark: { CastorTheme.activePalette.darkToolbar }
        )
    }
    static var floatingCanvas: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightDetailCanvas },
            dark: { CastorTheme.activePalette.darkDetailCanvas }
        )
    }
    static var subsurface: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightSubsurface },
            dark: { CastorTheme.activePalette.darkSubsurface }
        )
    }
    static var elevatedSurface: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightElevated },
            dark: { CastorTheme.activePalette.darkElevated }
        )
    }
    static let canvasBorder = dynamic(
        light: (0.000, 0.000, 0.000, 0.070),
        dark: (1.000, 1.000, 1.000, 0.075)
    )
    static let canvasTopRim = dynamic(
        light: (1.000, 1.000, 1.000, 0.900),
        dark: (1.000, 1.000, 1.000, 0.060)
    )
    static var ctaBackground: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightCtaBackground },
            dark: { CastorTheme.activePalette.darkCtaBackground }
        )
    }
    static var ctaForeground: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightCtaForeground },
            dark: { CastorTheme.activePalette.darkCtaForeground }
        )
    }
    static var focusAccent: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightAccent },
            dark: { CastorTheme.activePalette.darkAccent }
        )
    }

    // Surfaces (3-tier luminance roles: Sidebar < Task Rail < Detail Canvas)
    static var windowBackground: Color { chassisBackground }
    static var sidebarFallback: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightSidebarFallback },
            dark: { CastorTheme.activePalette.darkSidebarFallback }
        )
    }
    static var sidebarTintOverlay: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightSidebarTint },
            dark: { CastorTheme.activePalette.darkSidebarTint }
        )
    }
    static var listCanvas: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightListCanvas },
            dark: { CastorTheme.activePalette.darkListCanvas }
        )
    }
    static var detailCanvas: Color { floatingCanvas }
    static var groupedSurface: Color { elevatedSurface }
    static var groupedSurfaceElevated: Color {
        dynamicColor(
            light: { CastorTheme.activePalette.lightGroupedElevated },
            dark: { CastorTheme.activePalette.darkGroupedElevated }
        )
    }
    static let hudFallback = dynamic(
        light: (0.976, 0.976, 0.984, 0.98),
        dark: (0.110, 0.110, 0.125, 0.96)
    )
    static let controlFill = dynamic(
        light: (0.000, 0.000, 0.000, 0.045),
        dark: (1.000, 1.000, 1.000, 0.075)
    )
    static var inputFill: Color { floatingCanvas }
    static var codeBlockBg: Color { subsurface }

    // States & Separators
    static let rowHover = dynamic(
        light: (0.000, 0.000, 0.000, 0.038),
        dark: (1.000, 1.000, 1.000, 0.048)
    )
    static let rowSelected = dynamic(
        light: (0.000, 0.000, 0.000, 0.065),
        dark: (1.000, 1.000, 1.000, 0.090)
    )
    static let sidebarSelected = dynamic(
        light: (0.000, 0.000, 0.000, 0.075),
        dark: (1.000, 1.000, 1.000, 0.110)
    )
    static let hairline = canvasBorder
    static let controlBorder = dynamic(
        light: (0.000, 0.000, 0.000, 0.090),
        dark: (1.000, 1.000, 1.000, 0.105)
    )
    static let segmentedTrack = dynamic(
        light: (0.000, 0.000, 0.000, 0.055),
        dark: (1.000, 1.000, 1.000, 0.075)
    )
    static let segmentedThumb = dynamic(
        light: (1.000, 1.000, 1.000, 1.0),
        dark: (0.200, 0.200, 0.220, 1.0)
    )

    // Semantic Accents
    static var accent: Color { focusAccent }
    static let success = Color(nsColor: .systemGreen)
    static let confirmFill = dynamic(
        light: (0.141, 0.541, 0.239, 1.0), // #248A3D accessible Apple system green
        dark: (0.145, 0.565, 0.275, 1.0)
    )
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)

    // Typography
    static let textPrimary = Color(nsColor: .labelColor)
    static let textSecondary = Color(nsColor: .secondaryLabelColor)
    static let textMuted = Color(nsColor: .tertiaryLabelColor)
}

internal struct NativeVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let state: NSVisualEffectView.State

    init(
        material: NSVisualEffectView.Material,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .followsWindowActiveState
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

internal struct ConsoleSidebarBackdrop: View {
    let isSnapshot: Bool

    var body: some View {
        if isSnapshot {
            ConsolePalette.sidebarFallback
        } else {
            ZStack {
                NativeVisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                ConsolePalette.sidebarTintOverlay
            }
        }
    }
}

internal struct ConsolePopoverBackdrop: View {
    let isSnapshot: Bool

    var body: some View {
        if isSnapshot {
            ConsolePalette.elevatedSurface
        } else {
            NativeVisualEffectView(material: .popover, blendingMode: .withinWindow)
        }
    }
}

internal struct ConsoleHairline: View {
    let vertical: Bool

    init(vertical: Bool = false) {
        self.vertical = vertical
    }

    var body: some View {
        Rectangle()
            .fill(ConsolePalette.hairline)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
    }
}

internal struct ConsoleGroupedCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let cornerRadius: CGFloat
    private let content: Content

    init(cornerRadius: CGFloat = 11, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(ConsolePalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(ConsolePalette.canvasBorder, lineWidth: 0.5)
                    )
                    .shadow(
                        color: colorScheme == .light ? Color.black.opacity(0.035) : .clear,
                        radius: 2,
                        y: 1
                    )
            )
    }
}

/// Elevated floating sheet canvas sitting inside the Titanium workspace chassis.
internal struct ConsoleFloatingCanvas<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let cornerRadius: CGFloat
    private let content: Content

    init(cornerRadius: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(ConsolePalette.floatingCanvas)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [ConsolePalette.canvasTopRim, ConsolePalette.canvasBorder],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.055),
                        radius: colorScheme == .dark ? 12 : 8,
                        y: colorScheme == .dark ? 4 : 2
                    )
            )
    }
}

@MainActor
internal enum ConsoleAvatarCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 32
        return c
    }()

    static func image(for path: String?) -> NSImage? {
        guard let raw = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: raw)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(raw)|\(Int64(mtime))" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let loaded = NSImage(contentsOfFile: raw) else {
            return nil
        }
        cache.setObject(loaded, forKey: key)
        return loaded
    }
}

/// Crisp circular avatar or deterministic tinted monogram badge for a Gemini account.
internal struct ConsoleAccountMonogram: View {
    let label: String
    let status: String
    let size: CGFloat
    let avatarPath: String?
    let colorSeed: String?

    init(
        label: String,
        status: String = "ready",
        size: CGFloat = 20,
        avatarPath: String? = nil,
        colorSeed: String? = nil
    ) {
        self.label = label
        self.status = status
        self.size = size
        self.avatarPath = avatarPath
        self.colorSeed = colorSeed
    }

    private var initialText: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ch = trimmed.first else { return "G" }
        return String(ch).uppercased()
    }

    private var dotColor: Color {
        switch status.lowercased() {
        case "active": return ConsolePalette.success
        case "busy": return ConsolePalette.focusAccent
        case "cooldown": return ConsolePalette.warning
        default: return ConsolePalette.textMuted
        }
    }

    private var deterministicTint: Color {
        let seed = (colorSeed?.isEmpty == false ? colorSeed! : label).lowercased()
        var hash: UInt64 = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        let palette: [Color] = [
            Color(nsColor: .systemBlue),
            Color(nsColor: .systemTeal),
            Color(nsColor: .systemIndigo),
            Color(nsColor: .systemOrange),
            Color(nsColor: .systemPink),
            Color(nsColor: .systemGreen),
        ]
        return palette[Int(hash % UInt64(palette.count))]
    }

    var body: some View {
        let avatarImage = ConsoleAvatarCache.image(for: avatarPath)

        ZStack(alignment: .bottomTrailing) {
            if let avatarImage {
                Image(nsImage: avatarImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.6)
                    )
            } else {
                Circle()
                    .fill(deterministicTint.opacity(0.16))
                    .overlay(
                        Circle()
                            .strokeBorder(deterministicTint.opacity(0.32), lineWidth: 0.6)
                    )
                    .overlay(
                        Text(initialText)
                            .font(.system(size: max(9, size * 0.46), weight: .semibold, design: .rounded))
                            .foregroundStyle(deterministicTint)
                    )
                    .frame(width: size, height: size)
            }

            if status == "active" || status == "cooldown" || status == "busy" {
                Circle()
                    .fill(dotColor)
                    .frame(width: max(6.5, size * 0.30), height: max(6.5, size * 0.30))
                    .overlay(Circle().strokeBorder(ConsolePalette.floatingCanvas, lineWidth: 1.2))
                    .offset(x: 1.5, y: 1.5)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Compact pill progress meter for session turns / capacity.
internal struct ConsoleQuotaBar: View {
    let value: Int
    let limit: Int
    let warningThreshold: Double

    init(value: Int, limit: Int = 12, warningThreshold: Double = 0.75) {
        self.value = max(0, value)
        self.limit = max(1, limit)
        self.warningThreshold = warningThreshold
    }

    private var fraction: Double {
        min(1.0, Double(value) / Double(limit))
    }

    private var fillColor: Color {
        if fraction >= 0.95 { return ConsolePalette.danger }
        if fraction >= warningThreshold { return ConsolePalette.warning }
        return ConsolePalette.textSecondary
    }

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ConsolePalette.controlFill)
                    Capsule()
                        .fill(fillColor)
                        .frame(width: max(value > 0 ? 4 : 0, geo.size.width * fraction))
                }
            }
            .frame(width: 44, height: 4.5)

            Text("\(value)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(ConsolePalette.textSecondary)
                .monospacedDigit()
        }
    }
}

/// Monospace keyboard shortcut cap (`⌘K`, `⌘N`, `Esc`).
internal struct ConsoleKbdCap: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(ConsolePalette.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(ConsolePalette.subsurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.5)
                    )
            )
    }
}

internal struct ConsoleSectionHeader: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

internal enum ConsolePathFormatter {
    static func tilde(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    static func shortName(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "-" }
        if trimmed == "/" { return "/" }
        return URL(fileURLWithPath: trimmed).lastPathComponent
    }
}

internal enum ConsoleDurationFormatter {
    static func format(seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if CastorLocalization.language == .zhHans {
            if total < 60 { return "\(total)秒" }
            let mins = total / 60
            let secs = total % 60
            if mins < 60 {
                return secs > 0 ? "\(mins)分\(secs)秒" : "\(mins)分钟"
            }
            let hrs = mins / 60
            let remMins = mins % 60
            return remMins > 0 ? "\(hrs)小时\(remMins)分" : "\(hrs)小时"
        }
        if total < 60 { return "\(total)s" }
        let mins = total / 60
        let secs = total % 60
        if mins < 60 {
            return secs > 0 ? "\(mins)m \(secs)s" : "\(mins)m"
        }
        let hrs = mins / 60
        let remMins = mins % 60
        return remMins > 0 ? "\(hrs)h \(remMins)m" : "\(hrs)h"
    }

    static func elapsed(from start: Date, to end: Date?) -> String {
        format(seconds: (end ?? Date()).timeIntervalSince(start))
    }

    static func shortTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    static func remaining(until future: Date) -> String {
        let sec = future.timeIntervalSinceNow
        if sec <= 0 { return L("expired", zh: "已过期") }
        let dur = format(seconds: sec)
        return L("\(dur) left", zh: "剩余 \(dur)")
    }
}

internal extension TaskPhase {
    var displayLabel: String {
        switch self {
        case .queued: return L("Queued", zh: "排队中")
        case .leasing: return L("Preparing", zh: "准备中")
        case .dispatching: return L("Starting", zh: "启动中")
        case .running: return L("Running", zh: "执行中")
        case .needsAttention: return L("Needs Attention", zh: "待确认")
        case .verifying: return L("Finishing", zh: "收尾中")
        case .done: return L("Done", zh: "已完成")
        case .partial: return L("Partial", zh: "部分完成")
        case .blocked: return L("Blocked", zh: "已阻塞")
        case .failed: return L("Failed", zh: "失败")
        case .cancelled: return L("Cancelled", zh: "已取消")
        case .timeout: return L("Timed Out", zh: "已超时")
        case .lost: return L("Disconnected", zh: "已断开")
        }
    }

    var badgeColor: Color {
        switch self {
        case .queued, .leasing, .dispatching, .running, .verifying:
            return ConsolePalette.accent
        case .needsAttention, .partial, .blocked:
            return ConsolePalette.warning
        case .done:
            return ConsolePalette.success
        case .failed, .timeout, .lost:
            return ConsolePalette.danger
        case .cancelled:
            return ConsolePalette.textSecondary
        }
    }

    var isIssue: Bool {
        switch self {
        case .needsAttention, .partial, .blocked, .failed, .timeout, .lost, .cancelled:
            return true
        case .queued, .leasing, .dispatching, .running, .verifying, .done:
            return false
        }
    }

    var iconName: String {
        switch self {
        case .queued, .leasing: return "clock"
        case .dispatching, .running, .verifying: return "bolt.fill"
        case .needsAttention, .blocked: return "exclamationmark.triangle.fill"
        case .done: return "checkmark.circle.fill"
        case .partial: return "circle.lefthalf.filled"
        case .failed, .timeout, .lost: return "xmark.octagon.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }
}

internal extension SlotStatus {
    var displayLabel: String {
        switch self {
        case .idle: return L("Ready", zh: "就绪")
        case .busy: return L("Running", zh: "执行中")
        case .needsAttention: return L("Needs Attention", zh: "待确认")
        case .mountMismatch: return L("Folder Changed", zh: "目录已变更")
        case .retired: return L("Archived", zh: "已归档")
        }
    }

    var tintColor: Color {
        switch self {
        case .idle: return ConsolePalette.success
        case .busy: return ConsolePalette.accent
        case .needsAttention, .mountMismatch: return ConsolePalette.warning
        case .retired: return ConsolePalette.textMuted
        }
    }
}

internal struct ConsolePhaseBadge: View {
    let phase: TaskPhase

    var body: some View {
        let tint = phase.badgeColor
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(phase.displayLabel)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(tint.opacity(0.11)))
    }
}

internal struct ConsoleTaskStatusIcon: View {
    let phase: TaskPhase
    let size: CGFloat

    init(phase: TaskPhase, size: CGFloat = 13) {
        self.phase = phase
        self.size = size
    }

    private var symbolName: String {
        switch phase {
        case .queued, .leasing, .dispatching:
            return "circle.dotted"
        case .running:
            return "arrow.trianglehead.2.clockwise"
        case .needsAttention, .partial, .blocked:
            return "exclamationmark.circle.fill"
        case .verifying:
            return "clock.badge.checkmark"
        case .done:
            return "checkmark.circle.fill"
        case .failed, .timeout, .lost:
            return "xmark.circle.fill"
        case .cancelled:
            return "minus.circle"
        }
    }

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(phase.badgeColor)
    }
}

internal struct ConsoleSlotStatusIcon: View {
    let status: SlotStatus
    let size: CGFloat

    init(status: SlotStatus, size: CGFloat = 13) {
        self.status = status
        self.size = size
    }

    private var symbolName: String {
        switch status {
        case .idle:
            return "checkmark.circle.fill"
        case .busy:
            return "arrow.trianglehead.2.clockwise"
        case .needsAttention, .mountMismatch:
            return "exclamationmark.triangle.fill"
        case .retired:
            return "archivebox"
        }
    }

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(status.tintColor)
    }
}

internal struct ConsoleToolbarIconButton: View {
    let systemName: String
    let helpText: String
    let tint: Color
    let disabled: Bool
    let action: () -> Void

    init(
        systemName: String,
        help: String,
        tint: Color = ConsolePalette.textSecondary,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.helpText = help
        self.tint = tint
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(ConsolePressButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1.0)
        .help(helpText)
    }
}

internal struct ConsoleFlatMenuChip: View {
    let icon: String?
    let label: String
    let accentDot: Color?
    let hasChevron: Bool

    init(
        icon: String? = nil,
        label: String,
        accentDot: Color? = nil,
        hasChevron: Bool = true
    ) {
        self.icon = icon
        self.label = label
        self.accentDot = accentDot
        self.hasChevron = hasChevron
    }

    var body: some View {
        HStack(spacing: 5) {
            if let accentDot {
                Circle()
                    .fill(accentDot)
                    .frame(width: 6, height: 6)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ConsolePalette.textSecondary)
            }
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ConsolePalette.textPrimary)
                .lineLimit(1)
            if hasChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textMuted)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ConsolePalette.subsurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.5)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

internal enum ConsoleButtonStyleKind {
    case primary
    case secondary
    case confirm
    case danger
}

internal struct ConsolePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(ConsoleMotion.press, value: configuration.isPressed)
    }
}

internal struct ConsoleSidebarRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .animation(ConsoleMotion.hover, value: configuration.isPressed)
    }
}

internal struct ConsoleActionButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let icon: String?
    let style: ConsoleButtonStyleKind
    let compact: Bool
    let disabled: Bool
    let action: () -> Void

    init(
        _ title: String,
        icon: String? = nil,
        style: ConsoleButtonStyleKind,
        compact: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.style = style
        self.compact = compact
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
        let radius: CGFloat = compact ? 6 : 7
        Button(action: action) {
            HStack(spacing: compact ? 4.5 : 5.5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, compact ? 9 : 13)
            .padding(.vertical, compact ? 4.5 : 6.5)
            .background(
                backgroundFill(radius: radius)
                    .shadow(
                        color: (style == .secondary && colorScheme == .light) ? Color.black.opacity(0.05) : .clear,
                        radius: 1,
                        y: 0.5
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.5)
            )
            .foregroundStyle(foregroundColor)
            .opacity(disabled ? 0.45 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .buttonStyle(ConsolePressButtonStyle())
        .disabled(disabled)
    }

    @ViewBuilder
    private func backgroundFill(radius: CGFloat) -> some View {
        switch style {
        case .primary:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(ConsolePalette.ctaBackground)
        case .secondary:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : ConsolePalette.elevatedSurface)
        case .confirm:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(ConsolePalette.confirmFill)
        case .danger:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(ConsolePalette.danger.opacity(colorScheme == .dark ? 0.14 : 0.08))
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary: return ConsolePalette.controlBorder
        case .secondary: return ConsolePalette.controlBorder
        case .confirm: return Color.white.opacity(0.14)
        case .danger: return ConsolePalette.danger.opacity(0.26)
        }
    }

    private var foregroundColor: Color {
        switch style {
        case .primary: return ConsolePalette.ctaForeground
        case .confirm: return .white
        case .secondary: return ConsolePalette.textPrimary
        case .danger: return ConsolePalette.danger
        }
    }
}

internal enum ConsoleDisplayFormatter {
    struct FriendlyTimelineEvent {
        let ts: Date
        let badge: String
        let tint: Color
        let message: String
        let isInternal: Bool
    }

    static func shortSessionLabel(_ convId: String) -> String {
        var working = convId.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasPrefix("sidebar.conversation.") {
            working = String(working.dropFirst("sidebar.conversation.".count))
        }
        if working.hasPrefix("c_") {
            working = String(working.dropFirst(2))
        }
        guard !working.isEmpty else { return L("Chat", zh: "会话") }
        let short = working.count <= 6 ? working : String(working.suffix(6))
        return L("Chat #\(short)", zh: "会话 #\(short)")
    }

    static func cleanModelName(_ raw: String?) -> String? {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let suffixes = [
            "，选择模型", ", 选择模型", "选择模型",
            "，Select model", ", Select model", "Select model",
            "，Choose model", ", Choose model", "Choose model",
        ]
        for suffix in suffixes {
            if let range = trimmed.range(of: suffix, options: [.caseInsensitive]) {
                trimmed = String(trimmed[..<range.lowerBound])
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ,，\t\n"))
                break
            }
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    static func shortTaskLabel(_ taskId: String) -> String {
        let tokens = taskId.split(whereSeparator: { $0 == "-" || $0 == "_" }).filter { !$0.isEmpty }
        let candidate = tokens.last.map(String.init) ?? taskId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return L("Task", zh: "任务") }
        let short = candidate.count <= 6 ? candidate : String(candidate.prefix(6))
        return "#\(short)"
    }

    static func cleanTitle(_ raw: String) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let firstNonEmpty = lines.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? raw
        let cleaned = stripMarkdownLine(firstNonEmpty)
        return cleaned.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    }

    static func cleanPreview(summary: String?, briefText: String, titleText: String) -> String {
        if let rawSummary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSummary.isEmpty {
            return stripProtocolTokens(rawSummary)
        }
        let lines = briefText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let cleanedTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        var bodyParts: [String] = []
        var skippedLeadingTitle = false
        for line in lines {
            let candidate = stripMarkdownLine(line)
            if candidate.isEmpty { continue }
            if !skippedLeadingTitle && candidate == cleanedTitle {
                skippedLeadingTitle = true
                continue
            }
            skippedLeadingTitle = true
            bodyParts.append(candidate)
            if bodyParts.count >= 3 { break }
        }
        return bodyParts.joined(separator: " ")
    }

    private static func stripProtocolTokens(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "CTP/1 ", with: "")
            .replacingOccurrences(of: "CDP/1 ", with: "")
            .replacingOccurrences(of: "CTP/1", with: "")
            .replacingOccurrences(of: "CDP/1", with: "")
        while s.contains("  ") {
            s = s.replacingOccurrences(of: "  ", with: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripMarkdownLine(_ rawLine: String) -> String {
        var s = stripProtocolTokens(rawLine)
        while s.hasPrefix("#") || s.hasPrefix(">") {
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        for prefix in ["- ", "* ", "+ ", "• "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        // Strip ordered list marker like "1. " or "2) "
        if let dotRange = s.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
            s.removeSubrange(dotRange)
        }
        // Replace Markdown links [label](url) -> label
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)]+)\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        while s.contains("  ") {
            s = s.replacingOccurrences(of: "  ", with: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanMarkdownResult(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var cleaned: [String] = []
        var inCodeFence = false
        var fenceToken = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCodeFence {
                if trimmed.hasPrefix(fenceToken) {
                    inCodeFence = false
                    fenceToken = ""
                }
                cleaned.append(line)
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence = true
                fenceToken = trimmed.hasPrefix("```") ? "```" : "~~~"
                cleaned.append(line)
                continue
            }

            if trimmed.hasPrefix("CTP/1 ") {
                continue
            }

            if trimmed.hasPrefix("#") {
                var hashes = 0
                for ch in trimmed {
                    if ch == "#" { hashes += 1 } else { break }
                }
                if (1...6).contains(hashes), hashes < trimmed.count {
                    let idx = trimmed.index(trimmed.startIndex, offsetBy: hashes)
                    if trimmed[idx] == " " || trimmed[idx] == "\t" {
                        let prefix = String(trimmed[..<idx])
                        var headingText = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)
                        if headingText.hasPrefix("CTP/1 ") {
                            headingText = String(headingText.dropFirst("CTP/1 ".count)).trimmingCharacters(in: .whitespaces)
                        } else if headingText.hasPrefix("CDP/1 ") {
                            headingText = String(headingText.dropFirst("CDP/1 ".count)).trimmingCharacters(in: .whitespaces)
                        }
                        if let regex = try? NSRegularExpression(
                            pattern: #"[（(]\s*(?:tsk_[A-Za-z0-9_-]+|\d{8}-\d{6}-[A-Za-z0-9]+)\s*[）)]\s*$"#
                        ) {
                            let range = NSRange(headingText.startIndex..<headingText.endIndex, in: headingText)
                            headingText = regex.stringByReplacingMatches(in: headingText, options: [], range: range, withTemplate: "")
                                .trimmingCharacters(in: .whitespaces)
                        }
                        cleaned.append("\(prefix) \(headingText)")
                        continue
                    }
                }
            }

            cleaned.append(line)
        }

        while let first = cleaned.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            cleaned.removeFirst()
        }
        let joined = cleaned.joined(separator: "\n")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? raw : joined
    }

    static func friendlyErrorTitle(_ code: CastorErrorCode) -> String {
        switch code {
        case .tccDenied:
            return L("Accessibility Permission Needed", zh: "需要授予辅助功能权限")
        case .screenLocked:
            return L("Mac Screen Is Locked", zh: "Mac 屏幕已锁定")
        case .displayAsleep:
            return L("Display Is Asleep", zh: "显示器已休眠")
        case .geminiNotInstalled:
            return L("Gemini App Not Installed", zh: "未安装 Gemini.app")
        case .geminiNotRunning:
            return L("Gemini App Not Running", zh: "Gemini.app 未运行")
        case .windowUnavailable:
            return L("Gemini Window Unavailable", zh: "Gemini 窗口不可用")
        case .unmountedDir:
            return L("Folder Not Connected", zh: "文件夹未授权关联")
        case .poolExhausted:
            return L("All Gemini Sessions Busy", zh: "所有 Gemini 会话正忙")
        case .maybeSent:
            return L("Delivery Could Not Be Confirmed", zh: "无法确认指令是否送达")
        case .convUnhealthy:
            return L("Confirmation or Reset Needed", zh: "需要确认或重置会话")
        case .convLost:
            return L("Gemini Session Unavailable", zh: "Gemini 会话不可用")
        case .modelUnavailable:
            return L("Selected Model Unavailable", zh: "所选模型不可用")
        case .invalidArgs:
            return L("Invalid Task Settings", zh: "任务参数无效")
        case .notFound:
            return L("Task Not Found", zh: "未找到对应任务")
        case .timeout:
            return L("Task Timed Out", zh: "任务执行超时")
        case .cancelled:
            return L("Task Cancelled", zh: "任务已取消")
        case .daemonUnavailable:
            return L("Background Service Unavailable", zh: "后台服务不可用")
        case .internalError:
            return L("Unable to Complete Task", zh: "任务未能完成")
        }
    }

    static func friendlyLastOutcome(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        switch trimmed.lowercased() {
        case "done", "ok":
            return L("Completed", zh: "已完成")
        case "active", "running":
            return L("Running", zh: "运行中")
        case "tool_confirm":
            return L("Waiting for approval", zh: "等待操作确认")
        case "failed":
            return L("Failed", zh: "失败")
        case "timeout":
            return L("Timed out", zh: "已超时")
        case "cancelled":
            return L("Cancelled", zh: "已取消")
        case "blocked":
            return L("Blocked", zh: "已阻塞")
        case "partial":
            return L("Partial", zh: "部分完成")
        default:
            return trimmed.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func friendlyEvent(_ event: TaskEventRecord) -> FriendlyTimelineEvent {
        let type = event.eventType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawMessage = event.message.trimmingCharacters(in: .whitespacesAndNewlines)

        func sanitize(_ text: String) -> String {
            var s = text.replacingOccurrences(of: "CTP/1 ", with: "")
                .replacingOccurrences(of: "CDP/1 ", with: "")
                .replacingOccurrences(of: "CTP/1", with: "")
                .replacingOccurrences(of: "CDP/1", with: "")
                .replacingOccurrences(of: "sidebar.conversation.", with: "")
            while s.contains("  ") {
                s = s.replacingOccurrences(of: "  ", with: " ")
            }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        switch type {
        case "phase.queued", "queued":
            let lower = rawMessage.lowercased()
            let msg = (rawMessage.isEmpty || lower.contains("cli") || lower.contains("mcp") || lower.contains("task queued"))
                ? L("Task queued", zh: "任务已加入队列")
                : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Queued", zh: "已入队"), tint: ConsolePalette.accent, message: msg, isInternal: false)

        case "phase.leasing", "leasing":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Preparing", zh: "准备中"), tint: ConsolePalette.accent, message: L("Preparing Gemini session", zh: "正在准备 Gemini 会话"), isInternal: false)

        case "phase.dispatching", "dispatching":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Starting", zh: "启动中"), tint: ConsolePalette.accent, message: L("Sending instructions to Gemini", zh: "正在向 Gemini 发送任务说明"), isInternal: false)

        case "phase.running", "running":
            let lower = rawMessage.lowercased()
            if lower.contains("done.json") || lower.contains("nudge") {
                return FriendlyTimelineEvent(ts: event.ts, badge: L("Syncing", zh: "同步中"), tint: ConsolePalette.textMuted, message: L("Waiting for final response", zh: "正在等待最终结果"), isInternal: true)
            }
            if lower.contains("dispatched to conversation") || rawMessage.contains("CTP/1") || rawMessage.contains("GeminiAXDriver") {
                return FriendlyTimelineEvent(ts: event.ts, badge: L("Running", zh: "执行中"), tint: ConsolePalette.accent, message: L("Running in Gemini", zh: "正在 Gemini 后台执行"), isInternal: false)
            }
            if lower.contains("attention resolved") {
                return FriendlyTimelineEvent(ts: event.ts, badge: L("Resumed", zh: "已恢复"), tint: ConsolePalette.success, message: L("Resumed after confirmation", zh: "确认完成后已恢复执行"), isInternal: false)
            }
            let cleaned = sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Running", zh: "执行中"), tint: ConsolePalette.accent, message: cleaned.isEmpty ? L("Running in Gemini", zh: "正在 Gemini 后台执行") : cleaned, isInternal: false)

        case "phase.verifying", "verifying":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Finishing", zh: "收尾中"), tint: ConsolePalette.accent, message: L("Collecting final response", zh: "正在整理并校验输出"), isInternal: false)

        case "task.nudge", "ctp.receipt_rejected", "ctp.heartbeat":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Sync", zh: "同步"), tint: ConsolePalette.textMuted, message: L("Checking task completion status", zh: "正在检查任务完成状态"), isInternal: true)

        case "task.steer":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Guidance", zh: "纠偏"), tint: ConsolePalette.warning, message: sanitize(rawMessage), isInternal: false)

        case "task.steer_warning":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Notice", zh: "提示"), tint: ConsolePalette.warning, message: L("Guidance saved; Gemini will pick it up shortly.", zh: "纠偏内容已记录，Gemini 稍后将自动读取。"), isInternal: true)

        case "attention.handled":
            let msg = sanitize(rawMessage)
                .replacingOccurrences(of: "Auto-allowed tool:", with: L("Approved tool:", zh: "已自动放行工具："))
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Approved", zh: "已确认"), tint: ConsolePalette.success, message: msg.isEmpty ? L("Confirmation handled", zh: "已处理确认请求") : msg, isInternal: false)

        case "confirmation.requested":
            let title = event.payload?["pending_confirmation"]?["title"]?.stringValue
            let msg = title.map { L("Waiting for confirmation: \($0)", zh: "等待确认：\($0)") }
                ?? sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Confirm", zh: "待确认"), tint: ConsolePalette.warning, message: msg, isInternal: false)

        case "confirmation.auto_allowed":
            let title = event.payload?["title"]?.stringValue
            let msg = title.map { L("Trusted folder rule auto-allowed: \($0)", zh: "已按信任目录规则自动放行：\($0)") }
                ?? sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Auto-Allow", zh: "自动放行"), tint: ConsolePalette.success, message: msg, isInternal: false)

        case "confirmation.answered":
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Answered", zh: "已响应"), tint: ConsolePalette.success, message: msg.isEmpty ? L("Submitted confirmation choice", zh: "已提交确认操作") : msg, isInternal: false)

        case "confirmation.stale":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Notice", zh: "提示"), tint: ConsolePalette.textMuted, message: L("Confirmation prompt updated; re-checking", zh: "确认弹窗已更新，正在重新检查"), isInternal: true)

        case "phase.needs_attention", "needs_attention":
            let msg = rawMessage.isEmpty ? L("Waiting for confirmation in Gemini", zh: "正在等待 Gemini 界面中的操作确认") : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Action Needed", zh: "待确认"), tint: ConsolePalette.warning, message: msg, isInternal: false)

        case "phase.done", "done":
            let lower = rawMessage.lowercased()
            let msg = (lower.contains("receipt validated") || lower == "task completed" || lower.isEmpty)
                ? L("Task completed", zh: "任务已完成")
                : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Completed", zh: "已完成"), tint: ConsolePalette.success, message: msg, isInternal: false)

        case "phase.failed", "failed":
            let invalidMarker = "became idle with invalid done.json after nudge:"
            let msg: String
            if rawMessage.contains("became idle without done.json or result.md after nudge") {
                msg = L(
                    "Gemini finished without writing task output files. Open the chat in Gemini or run again.",
                    zh: "Gemini 已结束运行，但未生成任务结果文件。可打开 Gemini 会话查看回复，或点击「重新运行」。"
                )
            } else if let range = rawMessage.range(of: invalidMarker) {
                let detail = String(rawMessage[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                msg = L(
                    "Gemini wrote an invalid completion receipt (\(detail.isEmpty ? "malformed JSON" : detail))",
                    zh: "Gemini 写入的完成回执格式无效（\(detail.isEmpty ? "JSON 格式错误" : detail)）"
                )
            } else {
                msg = sanitize(rawMessage.isEmpty ? L("Task failed", zh: "任务执行失败") : rawMessage)
            }
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Failed", zh: "失败"), tint: ConsolePalette.danger, message: msg, isInternal: false)

        case "phase.timeout", "timeout":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Timed Out", zh: "已超时"), tint: ConsolePalette.danger, message: sanitize(rawMessage.isEmpty ? L("Task reached its time limit", zh: "任务达到超时时间限制") : rawMessage), isInternal: false)

        case "phase.cancelled", "cancelled":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Cancelled", zh: "已取消"), tint: ConsolePalette.textSecondary, message: sanitize(rawMessage.isEmpty ? L("Task was cancelled", zh: "任务已取消") : rawMessage), isInternal: false)

        case "phase.blocked", "blocked":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Blocked", zh: "已阻塞"), tint: ConsolePalette.warning, message: sanitize(rawMessage.isEmpty ? L("Task needs input to continue", zh: "任务需要补充信息后继续") : rawMessage), isInternal: false)

        case "phase.partial", "partial":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Partial", zh: "部分完成"), tint: ConsolePalette.warning, message: sanitize(rawMessage.isEmpty ? L("Completed with partial results", zh: "任务部分完成") : rawMessage), isInternal: false)

        case "phase.lost", "lost":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Disconnected", zh: "已断开"), tint: ConsolePalette.danger, message: sanitize(rawMessage.isEmpty ? L("Connection to Gemini session was lost", zh: "与 Gemini 会话的连接已断开") : rawMessage), isInternal: false)

        case "ctp.progress":
            let pctSuffix = event.payload?["pct"]?.intValue.map { " (\($0)%)" } ?? ""
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(
                ts: event.ts,
                badge: L("Progress", zh: "进度") + pctSuffix,
                tint: ConsolePalette.accent,
                message: msg.isEmpty ? L("Working on task", zh: "正在推进任务") : msg,
                isInternal: false
            )

        case "ctp.milestone":
            let pctSuffix = event.payload?["pct"]?.intValue.map { " (\($0)%)" } ?? ""
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(
                ts: event.ts,
                badge: L("Milestone", zh: "里程碑") + pctSuffix,
                tint: ConsolePalette.success,
                message: msg.isEmpty ? L("Reached milestone", zh: "已完成阶段里程碑") : msg,
                isInternal: false
            )

        case "ctp.blocked":
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(
                ts: event.ts,
                badge: L("Action Needed", zh: "待确认"),
                tint: ConsolePalette.warning,
                message: msg.isEmpty ? L("Waiting for input or confirmation", zh: "等待补充信息或确认") : msg,
                isInternal: false
            )

        default:
            var badge = type
            for prefix in ["phase.", "ctp.", "task."] {
                if badge.hasPrefix(prefix) {
                    badge = String(badge.dropFirst(prefix.count))
                    break
                }
            }
            badge = badge.replacingOccurrences(of: "_", with: " ").capitalized
            if badge.isEmpty { badge = L("Update", zh: "更新") }
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: badge, tint: ConsolePalette.accent, message: msg.isEmpty ? badge : msg, isInternal: false)
        }
    }
}
