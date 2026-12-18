import AppKit
import CastorProtocol
import SwiftUI

internal enum ConsolePalette {
    static let canvasTop = Color(red: 0.031, green: 0.043, blue: 0.102)
    static let canvasMid = Color(red: 0.047, green: 0.067, blue: 0.149)
    static let canvasBottom = Color(red: 0.035, green: 0.047, blue: 0.114)
    static let sidebarFill = Color(red: 0.025, green: 0.035, blue: 0.084).opacity(0.92)
    static let surfaceFill = Color.white.opacity(0.045)
    static let surfaceSelected = Color.white.opacity(0.085)
    static let cardFill = Color.white.opacity(0.045)
    static let cardBorder = Color.white.opacity(0.11)
    static let subtleDivider = Color.white.opacity(0.08)

    static let cyanGlow = Color(red: 0.34, green: 0.86, blue: 1.00)
    static let indigoGlow = Color(red: 0.42, green: 0.45, blue: 0.98)
    static let sapphire = Color(red: 0.16, green: 0.52, blue: 1.00)
    static let emerald = Color(red: 0.22, green: 0.85, blue: 0.58)
    static let amber = Color(red: 1.00, green: 0.72, blue: 0.24)
    static let coral = Color(red: 1.00, green: 0.43, blue: 0.45)

    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.68)
    static let textMuted = Color.white.opacity(0.45)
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
        if sec <= 0 { return "expired" }
        return format(seconds: sec) + " left"
    }
}

internal extension TaskPhase {
    var displayLabel: String {
        switch self {
        case .queued: return "Queued"
        case .leasing: return "Leasing"
        case .dispatching: return "Dispatching"
        case .running: return "Running"
        case .needsAttention: return "Needs Attention"
        case .verifying: return "Verifying"
        case .done: return "Done"
        case .partial: return "Partial"
        case .blocked: return "Blocked"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .timeout: return "Timed Out"
        case .lost: return "Lost"
        }
    }

    var badgeColor: Color {
        switch self {
        case .queued, .leasing, .dispatching, .running, .verifying:
            return ConsolePalette.cyanGlow
        case .needsAttention, .partial, .blocked:
            return ConsolePalette.amber
        case .done:
            return ConsolePalette.emerald
        case .failed, .timeout, .lost:
            return ConsolePalette.coral
        case .cancelled:
            return Color.white.opacity(0.55)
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
        case .idle: return "Idle"
        case .busy: return "Busy"
        case .needsAttention: return "Needs Attention"
        case .mountMismatch: return "Mount Mismatch"
        case .retired: return "Retired"
        }
    }

    var tintColor: Color {
        switch self {
        case .idle: return ConsolePalette.emerald
        case .busy: return ConsolePalette.cyanGlow
        case .needsAttention, .mountMismatch: return ConsolePalette.amber
        case .retired: return Color.white.opacity(0.45)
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
                .frame(width: 6.5, height: 6.5)
                .shadow(color: tint.opacity(0.60), radius: 3)
            Text(phase.displayLabel)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(tint.opacity(0.14))
                .overlay(Capsule().strokeBorder(tint.opacity(0.38), lineWidth: 0.75))
        )
    }
}

internal enum ConsoleButtonStyleKind {
    case primary
    case glass
    case emerald
    case danger
}

internal struct ConsolePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .brightness(configuration.isPressed ? 0.06 : 0.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

internal struct ConsoleActionButton: View {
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
        Button(action: action) {
            HStack(spacing: compact ? 5 : 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(backgroundFill)
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .foregroundStyle(foregroundColor)
            .opacity(disabled ? 0.45 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous))
        .buttonStyle(ConsolePressButtonStyle())
        .disabled(disabled)
    }

    @ViewBuilder
    private var backgroundFill: some View {
        let radius: CGFloat = compact ? 8 : 9
        switch style {
        case .primary:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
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
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.085))
        case .emerald:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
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
        case .danger:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(ConsolePalette.coral.opacity(0.16))
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary: return Color.white.opacity(0.22)
        case .glass: return Color.white.opacity(0.14)
        case .emerald: return Color.white.opacity(0.24)
        case .danger: return ConsolePalette.coral.opacity(0.42)
        }
    }

    private var foregroundColor: Color {
        switch style {
        case .primary, .emerald: return .white
        case .glass: return .white.opacity(0.92)
        case .danger: return ConsolePalette.coral
        }
    }
}
