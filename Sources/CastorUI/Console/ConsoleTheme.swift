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
    static let textSecondary = Color.white.opacity(0.74)
    static let textMuted = Color.white.opacity(0.58)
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
        case .idle: return L("Ready", zh: "就绪")
        case .busy: return L("Running", zh: "执行中")
        case .needsAttention: return L("Needs Attention", zh: "待确认")
        case .mountMismatch: return L("Folder Changed", zh: "目录已变更")
        case .retired: return L("Archived", zh: "已归档")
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
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Queued", zh: "已入队"), tint: ConsolePalette.cyanGlow, message: msg, isInternal: false)

        case "phase.leasing", "leasing":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Preparing", zh: "准备中"), tint: ConsolePalette.cyanGlow, message: L("Preparing Gemini session", zh: "正在准备 Gemini 会话"), isInternal: false)

        case "phase.dispatching", "dispatching":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Starting", zh: "启动中"), tint: ConsolePalette.cyanGlow, message: L("Sending instructions to Gemini", zh: "正在向 Gemini 发送任务说明"), isInternal: false)

        case "phase.running", "running":
            let lower = rawMessage.lowercased()
            if lower.contains("done.json") || lower.contains("nudge") {
                return FriendlyTimelineEvent(ts: event.ts, badge: L("Syncing", zh: "同步中"), tint: ConsolePalette.textMuted, message: L("Waiting for final response", zh: "正在等待最终结果"), isInternal: true)
            }
            if lower.contains("dispatched to conversation") || rawMessage.contains("CTP/1") || rawMessage.contains("GeminiAXDriver") {
                return FriendlyTimelineEvent(ts: event.ts, badge: L("Running", zh: "执行中"), tint: ConsolePalette.cyanGlow, message: L("Running in Gemini", zh: "正在 Gemini 后台执行"), isInternal: false)
            }
            if lower.contains("attention resolved") {
                return FriendlyTimelineEvent(ts: event.ts, badge: L("Resumed", zh: "已恢复"), tint: ConsolePalette.emerald, message: L("Resumed after confirmation", zh: "确认完成后已恢复执行"), isInternal: false)
            }
            let cleaned = sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Running", zh: "执行中"), tint: ConsolePalette.cyanGlow, message: cleaned.isEmpty ? L("Running in Gemini", zh: "正在 Gemini 后台执行") : cleaned, isInternal: false)

        case "phase.verifying", "verifying":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Finishing", zh: "收尾中"), tint: ConsolePalette.cyanGlow, message: L("Collecting final response", zh: "正在整理并校验输出"), isInternal: false)

        case "task.nudge", "ctp.receipt_rejected", "ctp.heartbeat":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Sync", zh: "同步"), tint: ConsolePalette.textMuted, message: L("Checking task completion status", zh: "正在检查任务完成状态"), isInternal: true)

        case "task.steer":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Guidance", zh: "纠偏"), tint: ConsolePalette.amber, message: sanitize(rawMessage), isInternal: false)

        case "task.steer_warning":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Notice", zh: "提示"), tint: ConsolePalette.amber, message: L("Guidance saved; Gemini will pick it up shortly.", zh: "纠偏内容已记录，Gemini 稍后将自动读取。"), isInternal: true)

        case "attention.handled":
            let msg = sanitize(rawMessage)
                .replacingOccurrences(of: "Auto-allowed tool:", with: L("Approved tool:", zh: "已自动放行工具："))
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Approved", zh: "已确认"), tint: ConsolePalette.emerald, message: msg.isEmpty ? L("Confirmation handled", zh: "已处理确认请求") : msg, isInternal: false)

        case "phase.needs_attention", "needs_attention":
            let msg = rawMessage.isEmpty ? L("Waiting for confirmation in Gemini", zh: "正在等待 Gemini 界面中的操作确认") : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Action Needed", zh: "待确认"), tint: ConsolePalette.amber, message: msg, isInternal: false)

        case "phase.done", "done":
            let lower = rawMessage.lowercased()
            let msg = (lower.contains("receipt validated") || lower == "task completed" || lower.isEmpty)
                ? L("Task completed", zh: "任务已完成")
                : sanitize(rawMessage)
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Completed", zh: "已完成"), tint: ConsolePalette.emerald, message: msg, isInternal: false)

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
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Failed", zh: "失败"), tint: ConsolePalette.coral, message: msg, isInternal: false)

        case "phase.timeout", "timeout":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Timed Out", zh: "已超时"), tint: ConsolePalette.coral, message: sanitize(rawMessage.isEmpty ? L("Task reached its time limit", zh: "任务达到超时时间限制") : rawMessage), isInternal: false)

        case "phase.cancelled", "cancelled":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Cancelled", zh: "已取消"), tint: ConsolePalette.textSecondary, message: sanitize(rawMessage.isEmpty ? L("Task was cancelled", zh: "任务已取消") : rawMessage), isInternal: false)

        case "phase.blocked", "blocked":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Blocked", zh: "已阻塞"), tint: ConsolePalette.amber, message: sanitize(rawMessage.isEmpty ? L("Task needs input to continue", zh: "任务需要补充信息后继续") : rawMessage), isInternal: false)

        case "phase.partial", "partial":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Partial", zh: "部分完成"), tint: ConsolePalette.amber, message: sanitize(rawMessage.isEmpty ? L("Completed with partial results", zh: "任务部分完成") : rawMessage), isInternal: false)

        case "phase.lost", "lost":
            return FriendlyTimelineEvent(ts: event.ts, badge: L("Disconnected", zh: "已断开"), tint: ConsolePalette.coral, message: sanitize(rawMessage.isEmpty ? L("Connection to Gemini session was lost", zh: "与 Gemini 会话的连接已断开") : rawMessage), isInternal: false)

        case "ctp.progress":
            let pctSuffix = event.payload?["pct"]?.intValue.map { " (\($0)%)" } ?? ""
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(
                ts: event.ts,
                badge: L("Progress", zh: "进度") + pctSuffix,
                tint: ConsolePalette.cyanGlow,
                message: msg.isEmpty ? L("Working on task", zh: "正在推进任务") : msg,
                isInternal: false
            )

        case "ctp.milestone":
            let pctSuffix = event.payload?["pct"]?.intValue.map { " (\($0)%)" } ?? ""
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(
                ts: event.ts,
                badge: L("Milestone", zh: "里程碑") + pctSuffix,
                tint: ConsolePalette.emerald,
                message: msg.isEmpty ? L("Reached milestone", zh: "已完成阶段里程碑") : msg,
                isInternal: false
            )

        case "ctp.blocked":
            let msg = sanitize(rawMessage)
            return FriendlyTimelineEvent(
                ts: event.ts,
                badge: L("Action Needed", zh: "待确认"),
                tint: ConsolePalette.amber,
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
            return FriendlyTimelineEvent(ts: event.ts, badge: badge, tint: ConsolePalette.cyanGlow, message: msg.isEmpty ? badge : msg, isInternal: false)
        }
    }
}
