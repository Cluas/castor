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
        case .leasing: return "Preparing"
        case .dispatching: return "Starting"
        case .running: return "Running"
        case .needsAttention: return "Needs Attention"
        case .verifying: return "Finishing"
        case .done: return "Done"
        case .partial: return "Partial"
        case .blocked: return "Blocked"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .timeout: return "Timed Out"
        case .lost: return "Disconnected"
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
        case .idle: return "Ready"
        case .busy: return "Active"
        case .needsAttention: return "Needs Attention"
        case .mountMismatch: return "Folder Changed"
        case .retired: return "Archived"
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
        guard !working.isEmpty else { return "Chat" }
        let short = working.count <= 6 ? working : String(working.suffix(6))
        return "Chat #\(short)"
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
        guard !candidate.isEmpty else { return "Task" }
        let short = candidate.count <= 6 ? candidate : String(candidate.prefix(6))
        return "#\(short)"
    }

    static func cleanTitle(_ raw: String) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let firstNonEmpty = lines.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? raw
        var working = firstNonEmpty.trimmingCharacters(in: .whitespacesAndNewlines)
        while working.hasPrefix("#") {
            working.removeFirst()
        }
        working = working.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("**") && working.hasSuffix("**") && working.count > 4 {
            working = String(working.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        if working.hasPrefix("CTP/1 ") {
            working = String(working.dropFirst("CTP/1 ".count)).trimmingCharacters(in: .whitespaces)
        }
        return working.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : working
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
            return "Accessibility Permission Needed"
        case .screenLocked:
            return "Mac Screen Is Locked"
        case .displayAsleep:
            return "Display Is Asleep"
        case .geminiNotInstalled:
            return "Gemini App Not Installed"
        case .geminiNotRunning:
            return "Gemini App Not Running"
        case .windowUnavailable:
            return "Gemini Window Unavailable"
        case .unmountedDir:
            return "Folder Not Connected"
        case .poolExhausted:
            return "All Gemini Sessions Busy"
        case .maybeSent:
            return "Delivery Could Not Be Confirmed"
        case .convUnhealthy:
            return "Confirmation or Reset Needed"
        case .convLost:
            return "Gemini Session Unavailable"
        case .modelUnavailable:
            return "Selected Model Unavailable"
        case .invalidArgs:
            return "Invalid Task Settings"
        case .notFound:
            return "Task Not Found"
        case .timeout:
            return "Task Timed Out"
        case .cancelled:
            return "Task Cancelled"
        case .daemonUnavailable:
            return "Background Service Unavailable"
        case .internalError:
            return "Unable to Complete Task"
        }
    }

    static func friendlyLastOutcome(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        switch trimmed.lowercased() {
        case "done", "ok":
            return "Completed"
        case "active", "running":
            return "Running"
        case "tool_confirm":
            return "Waiting for approval"
        case "failed":
            return "Failed"
        case "timeout":
            return "Timed out"
        case "cancelled":
            return "Cancelled"
        case "blocked":
            return "Blocked"
        case "partial":
            return "Partial"
        default:
            return trimmed.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func friendlyEvent(_ event: TaskEventRecord) -> FriendlyTimelineEvent {
        let type = event.eventType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawMessage = event.message.trimmingCharacters(in: .whitespacesAndNewlines)

        func sanitize(_ text: String) -> String {
            var s = text.replacingOccurrences(of: "CTP/1 ", with: "")
                .replacingOccurrences(of: "CTP/1", with: "")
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
                ? "Task queued"
                : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: "Queued", tint: ConsolePalette.cyanGlow, message: msg, isInternal: false)

        case "phase.leasing", "leasing":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Preparing", tint: ConsolePalette.cyanGlow, message: "Preparing Gemini session", isInternal: false)

        case "phase.dispatching", "dispatching":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Starting", tint: ConsolePalette.cyanGlow, message: "Sending instructions to Gemini", isInternal: false)

        case "phase.running", "running":
            let lower = rawMessage.lowercased()
            if lower.contains("done.json") || lower.contains("nudge") {
                return FriendlyTimelineEvent(ts: event.ts, badge: "Syncing", tint: ConsolePalette.textMuted, message: "Waiting for final response", isInternal: true)
            }
            if lower.contains("dispatched to conversation") || rawMessage.contains("CTP/1") || rawMessage.contains("GeminiAXDriver") {
                return FriendlyTimelineEvent(ts: event.ts, badge: "Running", tint: ConsolePalette.cyanGlow, message: "Running in Gemini", isInternal: false)
            }
            if lower.contains("attention resolved") {
                return FriendlyTimelineEvent(ts: event.ts, badge: "Resumed", tint: ConsolePalette.emerald, message: "Resumed after confirmation", isInternal: false)
            }
            let cleaned = sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: "Running", tint: ConsolePalette.cyanGlow, message: cleaned.isEmpty ? "Running in Gemini" : cleaned, isInternal: false)

        case "phase.verifying", "verifying":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Finishing", tint: ConsolePalette.cyanGlow, message: "Collecting final response", isInternal: false)

        case "task.nudge", "ctp.receipt_rejected", "ctp.heartbeat":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Sync", tint: ConsolePalette.textMuted, message: "Checking task completion status", isInternal: true)

        case "task.steer":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Guidance", tint: ConsolePalette.amber, message: sanitize(rawMessage), isInternal: false)

        case "task.steer_warning":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Notice", tint: ConsolePalette.amber, message: "Guidance saved; Gemini will pick it up shortly.", isInternal: true)

        case "attention.handled":
            let msg = sanitize(rawMessage).replacingOccurrences(of: "Auto-allowed tool:", with: "Approved tool:")
            return FriendlyTimelineEvent(ts: event.ts, badge: "Approved", tint: ConsolePalette.emerald, message: msg.isEmpty ? "Confirmation handled" : msg, isInternal: false)

        case "phase.needs_attention", "needs_attention":
            let msg = rawMessage.isEmpty ? "Waiting for confirmation in Gemini" : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: "Action Needed", tint: ConsolePalette.amber, message: msg, isInternal: false)

        case "phase.done", "done":
            let msg = rawMessage.lowercased().contains("receipt validated") ? "Task completed" : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: "Completed", tint: ConsolePalette.emerald, message: msg.isEmpty ? "Task completed" : msg, isInternal: false)

        case "phase.failed", "failed":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Failed", tint: ConsolePalette.coral, message: sanitize(rawMessage.isEmpty ? "Task failed" : rawMessage), isInternal: false)

        case "phase.timeout", "timeout":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Timed Out", tint: ConsolePalette.coral, message: sanitize(rawMessage.isEmpty ? "Task reached its time limit" : rawMessage), isInternal: false)

        case "phase.cancelled", "cancelled":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Cancelled", tint: ConsolePalette.textSecondary, message: sanitize(rawMessage.isEmpty ? "Task was cancelled" : rawMessage), isInternal: false)

        case "phase.blocked", "blocked":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Blocked", tint: ConsolePalette.amber, message: sanitize(rawMessage.isEmpty ? "Task needs input to continue" : rawMessage), isInternal: false)

        case "phase.partial", "partial":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Partial", tint: ConsolePalette.amber, message: sanitize(rawMessage.isEmpty ? "Completed with partial results" : rawMessage), isInternal: false)

        case "phase.lost", "lost":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Disconnected", tint: ConsolePalette.coral, message: sanitize(rawMessage.isEmpty ? "Connection to Gemini session was lost" : rawMessage), isInternal: false)

        case "ctp.progress":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Progress", tint: ConsolePalette.cyanGlow, message: sanitize(rawMessage), isInternal: false)

        case "ctp.milestone":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Milestone", tint: ConsolePalette.emerald, message: sanitize(rawMessage), isInternal: false)

        case "ctp.blocked":
            return FriendlyTimelineEvent(ts: event.ts, badge: "Blocked", tint: ConsolePalette.amber, message: sanitize(rawMessage), isInternal: false)

        default:
            var badge = type
            for prefix in ["phase.", "ctp.", "task."] {
                if badge.hasPrefix(prefix) {
                    badge = String(badge.dropFirst(prefix.count))
                    break
                }
            }
            badge = badge.replacingOccurrences(of: "_", with: " ").capitalized
            if badge.isEmpty { badge = "Update" }
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: badge, tint: ConsolePalette.cyanGlow, message: msg.isEmpty ? badge : msg, isInternal: false)
        }
    }
}
