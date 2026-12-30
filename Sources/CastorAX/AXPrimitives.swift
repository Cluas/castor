import AppKit
import ApplicationServices
import CastorProtocol
import Darwin
import Foundation

/// Sole isolated helper permitted to restore focus to a previously frontmost non-Gemini application.
public func restorePreviousNonGeminiApp(_ prevApp: NSRunningApplication, geminiPID: pid_t) -> Bool {
    guard prevApp.bundleIdentifier != GeminiConstants.bundleID && prevApp.processIdentifier != geminiPID,
          !prevApp.isTerminated else {
        return false
    }
    let prevAXApp = AXUIElementCreateApplication(prevApp.processIdentifier)
    if AXPrimitives.axBool(prevAXApp, kAXFrontmostAttribute) == true ||
       NSWorkspace.shared.frontmostApplication?.processIdentifier == prevApp.processIdentifier {
        return true
    }
    if AXUIElementSetAttributeValue(prevAXApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success {
        for _ in 0..<6 {
            if AXPrimitives.axBool(prevAXApp, kAXFrontmostAttribute) == true ||
               NSWorkspace.shared.frontmostApplication?.processIdentifier == prevApp.processIdentifier {
                return true
            }
            usleep(20_000)
        }
    }
    let ok = prevApp.activate()
    return ok ||
           AXPrimitives.axBool(prevAXApp, kAXFrontmostAttribute) == true ||
           NSWorkspace.shared.frontmostApplication?.processIdentifier == prevApp.processIdentifier
}

internal enum AXTuning {
    static let defaultMaxAXDepth = 25
    static let defaultPollIntervalMs: UInt32 = 80
    static let menuPollIntervalMs: UInt32 = 25
    static let folderMenuPressTimeoutSec: Float = 4.0
    static let folderMenuAppearTimeoutSec: Double = 2.5
    static let menuCloseWaitSec: Double = 3.0
    static let mainWindowMinHeight: CGFloat = 200
    static let appLaunchTimeoutSec: Double = 15.0
    static let windowAppearTimeoutSec: Double = 5.0
    static let modeSwitchTimeoutSec: Double = 4.0
    static let sendEnableTimeoutSec: Double = 3.0
    static let submitVerifyHalfTimeoutSec: Double = 2.5
    static let backupPromptPostDispatchWaitSec: Double = 1.5
    static let backupPromptDismissWaitSec: Double = 2.0
    static let maxReuseScanCandidates = 3
    static let maxStrictReuseScanCandidates = 8
    static let taskFolderChipSettleSec: Double = 0.6
    static let sidebarToggleTimeoutSec: Double = 1.5
    static let convSwitchTimeoutSec: Double = 1.5
    static let sidebarScrollStep: Double = 0.08
    static let sidebarMaxScrollSteps = 25
    static let sidebarScrollSettleUs: UInt32 = 150_000
    static let sidebarScrollRestoreUs: UInt32 = 100_000
    static let renameMenuAppearTimeoutSec: Double = 2.0
    static let renameFieldAppearTimeoutSec: Double = 4.5
    static let renameConfirmWaitSec: Double = 1.5
    static let renameMenuScanDepth = 16
    static let renameMenuItemDepth = 8
    static let renameParentMaxHops = 3
    static let deleteGoneWaitSec: Double = 8.0
    static let renamePollIntervalMs: UInt32 = 40
    static let maxOffscreenReuseScrollChecks = 3
}

internal struct SidebarConvItem {
    var id: String
    var desc: String
    var element: AXUIElement
}

internal struct SidebarScrollSearchResult {
    var item: SidebarConvItem?
    var scrolled: Bool
    var scrollBefore: Double?
}

internal struct DesktopSnapshot {
    var geminiPrevState: String // minimized | hidden | behind | front
    var prevNonGeminiApp: NSRunningApplication?
    var prevFocusedElement: AXUIElement?
    var prevAppName: String
}

/// Box used strictly when handing an AXUIElement across a synchronized worker-to-helper call.
internal struct UncheckedAXBox: @unchecked Sendable {
    let element: AXUIElement
}

public enum AXPrimitives {
    // MARK: - Safe CoreFoundation Type Conversions (CFGetTypeID checked, zero force casts)

    public static func asAXUIElement(_ obj: AnyObject?) -> AXUIElement? {
        guard let o = obj, CFGetTypeID(o) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(o, to: AXUIElement.self)
    }

    public static func asAXValue(_ obj: AnyObject?) -> AXValue? {
        guard let o = obj, CFGetTypeID(o) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(o, to: AXValue.self)
    }

    // MARK: - TCC Accessibility Trust & Permission Tiers

    public enum AccessibilityPermissionTier: String, Sendable, Equatable {
        case macOS27_3Plus
        case macOS27_0To27_2
        case legacyMacOS26OrEarlier
    }

    public static func currentPermissionTier(
        version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> AccessibilityPermissionTier {
        if version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3) {
            return .macOS27_3Plus
        }
        if version.majorVersion == 27 {
            return .macOS27_0To27_2
        }
        return .legacyMacOS26OrEarlier
    }

    public static func requestAccessibilityPermissionForGemini(prompt: Bool = true) -> Bool {
        var options: [String: Any] = [:]
        if prompt {
            options["AXTrustedCheckOptionPrompt"] = true
        }
        if #available(macOS 27.3, *) {
            // macOS 27.3+ supports per-target Accessibility authorization.
            // Dynamically resolve symbol via dlsym(RTLD_DEFAULT, ...) to stay compatible across SDKs.
            let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
            if let sym = dlsym(rtldDefault, "kAXTrustedCheckOptionTargetBundleIdentifier"),
               let keyRef = sym.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee {
                let key = keyRef.takeUnretainedValue() as String
                options[key] = GeminiConstants.bundleID
            }
        }
        if options.isEmpty {
            return AXIsProcessTrusted()
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    public static func checkAccessibilityTrustedForGemini() -> Bool {
        requestAccessibilityPermissionForGemini(prompt: false)
    }

    // MARK: - Attribute & Action Primitives

    public static func axAttr(_ el: AXUIElement, _ name: String) -> AnyObject? {
        var val: AnyObject?
        let err = AXUIElementCopyAttributeValue(el, name as CFString, &val)
        return err == .success ? val : nil
    }

    public static func axString(_ el: AXUIElement, _ name: String) -> String {
        axAttr(el, name) as? String ?? ""
    }

    public static func axBool(_ el: AXUIElement, _ name: String) -> Bool? {
        if let b = axAttr(el, name) as? Bool { return b }
        if let n = axAttr(el, name) as? NSNumber { return n.boolValue }
        return nil
    }

    public static func axDouble(_ el: AXUIElement, _ name: String) -> Double? {
        if let n = axAttr(el, name) as? NSNumber { return n.doubleValue }
        if let d = axAttr(el, name) as? Double { return d }
        if let s = axAttr(el, name) as? String, let d = Double(s) { return d }
        return nil
    }

    public static func axParent(_ el: AXUIElement) -> AXUIElement? {
        asAXUIElement(axAttr(el, kAXParentAttribute))
    }

    public static func axActions(_ el: AXUIElement) -> [String] {
        var names: CFArray?
        if AXUIElementCopyActionNames(el, &names) == .success, let arr = names as? [String] {
            return arr
        }
        return []
    }

    public static func axChildren(_ el: AXUIElement) -> [AXUIElement] {
        guard let raw = axAttr(el, kAXChildrenAttribute) as? [AnyObject] else { return [] }
        return raw.compactMap(asAXUIElement)
    }

    public static func axWindows(_ axApp: AXUIElement) -> [AXUIElement] {
        guard let raw = axAttr(axApp, kAXWindowsAttribute) as? [AnyObject] else { return [] }
        return raw.compactMap(asAXUIElement)
    }

    public static func axFrame(_ el: AXUIElement) -> CGRect? {
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard let pVal = asAXValue(axAttr(el, kAXPositionAttribute)),
              let sVal = asAXValue(axAttr(el, kAXSizeAttribute)) else { return nil }
        guard AXValueGetValue(pVal, .cgPoint, &pt),
              AXValueGetValue(sVal, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    @discardableResult
    public static func axPress(_ el: AXUIElement) -> AXError {
        AXUIElementPerformAction(el, kAXPressAction as CFString)
    }

    @discardableResult
    public static func axCancel(_ el: AXUIElement) -> AXError {
        AXUIElementPerformAction(el, kAXCancelAction as CFString)
    }

    public static let defaultMaxAXDepth = 25
    public static let defaultPollIntervalMs: UInt32 = 80

    public static func waitUntil(
        timeoutSec: Double,
        intervalMs: UInt32 = defaultPollIntervalMs,
        _ cond: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSec)
        while Date() < deadline {
            if cond() { return true }
            usleep(intervalMs * 1000)
        }
        return cond()
    }

    // MARK: - Tree Search & SplitGroup Pane Helpers

    public static func axFind(
        _ el: AXUIElement,
        maxDepth: Int = defaultMaxAXDepth,
        depth: Int = 0,
        skipRole: String? = nil,
        pred: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        if let sr = skipRole, axString(el, kAXRoleAttribute) == sr { return nil }
        if pred(el) { return el }
        if depth >= maxDepth { return nil }
        for c in axChildren(el) {
            if let f = axFind(c, maxDepth: maxDepth, depth: depth + 1, skipRole: skipRole, pred: pred) {
                return f
            }
        }
        return nil
    }

    public static func axFindAll(
        _ el: AXUIElement,
        maxDepth: Int = defaultMaxAXDepth,
        depth: Int = 0,
        skipRole: String? = nil,
        pred: (AXUIElement) -> Bool,
        out: inout [AXUIElement]
    ) {
        if let sr = skipRole, axString(el, kAXRoleAttribute) == sr { return }
        if pred(el) { out.append(el) }
        if depth >= maxDepth { return }
        for c in axChildren(el) {
            axFindAll(c, maxDepth: maxDepth, depth: depth + 1, skipRole: skipRole, pred: pred, out: &out)
        }
    }

    public static func findSplitGroupChildren(_ mw: AXUIElement) -> [AXUIElement] {
        guard let split = axFind(mw, maxDepth: 4, pred: { axString($0, kAXRoleAttribute) == "AXSplitGroup" }) else {
            return []
        }
        return axChildren(split)
    }

    /// Returns AXSplitGroup panes with `AXSplitter` dividers filtered out so content pane lookups remain accurate.
    public static func findSplitGroupPanes(_ mw: AXUIElement) -> [AXUIElement] {
        findSplitGroupChildren(mw).filter { axString($0, kAXRoleAttribute) != "AXSplitter" }
    }

    public static func findSidebarContainer(_ mw: AXUIElement) -> AXUIElement? {
        let panes = findSplitGroupPanes(mw)
        if panes.count >= 2 { return panes[0] }
        if let first = panes.first,
           axFind(first, maxDepth: 4, pred: {
               axString($0, kAXRoleAttribute) == "AXOutline" || axString($0, "AXIdentifier") == "sidebar_toggle"
           }) != nil {
            return first
        }
        return nil
    }

    public static func findContentContainer(_ mw: AXUIElement) -> AXUIElement? {
        let panes = findSplitGroupPanes(mw)
        if panes.count >= 2 { return panes.last }
        if let only = panes.first,
           axFind(only, maxDepth: 4, pred: { axString($0, kAXRoleAttribute) == "AXOutline" }) == nil {
            return only
        }
        return nil
    }

    /// Searches the content pane first, skipping `AXOutline` sidebar subtrees for performance.
    public static func axFindInContent(
        _ mw: AXUIElement,
        maxDepth: Int = defaultMaxAXDepth,
        pred: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        if let content = findContentContainer(mw) {
            if let hit = axFind(content, maxDepth: maxDepth, skipRole: "AXOutline", pred: pred) {
                return hit
            }
        }
        return axFind(mw, maxDepth: maxDepth, skipRole: "AXOutline", pred: pred)
    }

    /// Collects all matching elements in the content pane, skipping `AXOutline` sidebar subtrees.
    public static func axFindAllInContent(
        _ mw: AXUIElement,
        maxDepth: Int = defaultMaxAXDepth,
        pred: (AXUIElement) -> Bool,
        out: inout [AXUIElement]
    ) {
        if let content = findContentContainer(mw) {
            axFindAll(content, maxDepth: maxDepth, skipRole: "AXOutline", pred: pred, out: &out)
            if !out.isEmpty { return }
        }
        axFindAll(mw, maxDepth: maxDepth, skipRole: "AXOutline", pred: pred, out: &out)
    }

    // MARK: - Pure Testable Matchers

    public static func isRenameMenuItem(title: String, desc: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let d = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        let tl = t.lowercased()
        let dl = d.lowercased()
        return t == "重命名" || d == "重命名" || tl == "rename" || dl == "rename" ||
               t.contains("重命名") || d.contains("重命名") || tl.contains("rename") || dl.contains("rename")
    }

    public static func isDeleteMenuItem(title: String, desc: String) -> Bool {
        let vals = [title, desc].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return vals.contains {
            $0 == "删除" || $0 == "delete" || $0 == "删除对话" || $0 == "删除会话" ||
            $0 == "delete chat" || $0 == "delete conversation"
        }
    }

    public static func isDeleteConfirmButton(id: String, title: String, desc: String, enabled: Bool?) -> Bool {
        if enabled == false { return false }
        let vals = [id, title, desc].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return vals.contains {
            $0 == "删除" || $0 == "delete" || $0 == "确认删除" ||
            $0 == "delete chat" || $0 == "delete conversation"
        }
    }

    public static func isRenameConfirmButton(id: String, title: String, desc: String, enabled: Bool?) -> Bool {
        if enabled == false { return false }
        let idTrim = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if idTrim == "tab_stop_确认" || idTrim.lowercased() == "tab_stop_confirm" || idTrim.lowercased() == "tab_stop_save" {
            return true
        }
        let d = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let vals = Set([d, t, d.lowercased(), t.lowercased()])
        return !vals.isDisjoint(with: ["确认", "重命名", "确定", "保存", "完成", "confirm", "rename", "ok", "save", "done"])
    }

    public static func isMatchingConversationContextMenu(
        menuId: String,
        hasRenameItem: Bool,
        frameWidth: Double,
        targetConvId: String,
        inTargetCell: Bool
    ) -> Bool {
        if inTargetCell {
            if !menuId.isEmpty && menuId != targetConvId { return false }
            return menuId == targetConvId || hasRenameItem
        }
        if menuId == targetConvId && hasRenameItem { return true }
        return frameWidth > 0 && hasRenameItem
    }

    public static func toolConfirmationName(_ text: String) -> String? {
        let patterns = [
            #"^要运行\s*[“「『"]([^”」』"\r\n]+)[”」』"]\s*吗\s*[?？]$"#,
            #"^(?:Do you want to run|Run)\s+[“"]([^”"\r\n]+)[”"]\s*[?？]$"#,
        ]
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let range = Range(match.range(at: 1), in: title) else { continue }
            return String(title[range])
        }
        return nil
    }

    public static func isAllowConfirmationButtonLabel(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["允许", "Allow"] {
            if trimmed == prefix { return true }
            if trimmed.hasPrefix(prefix) {
                let rest = trimmed.dropFirst(prefix.count)
                if rest.hasPrefix("，") || rest.hasPrefix(",") {
                    return true
                }
            }
        }
        return false
    }

    public static func isAllowConfirmationButton(id: String, title: String, desc: String) -> Bool {
        if id == "tab_stop_允许" || id == "tab_stop_Allow" {
            return true
        }
        return isAllowConfirmationButtonLabel(title) || isAllowConfirmationButtonLabel(desc)
    }

    public static func textIndicatesBackupLimit(_ text: String) -> Bool {
        if text.isEmpty { return false }
        let lower = text.lowercased()
        if lower.contains("backup can’t be completed") ||
           lower.contains("backup can't be completed") ||
           lower.contains("backup limit") ||
           lower.contains("failed backups") ||
           lower.contains("continue without a backup") {
            return true
        }
        if text.contains("无法完成备份") ||
           text.contains("备份上限") ||
           text.contains("备份失败") ||
           text.contains("不备份继续") {
            return true
        }
        return false
    }

    public static func computeDesktopRestoreSteps(
        geminiPrevState: String,
        hasPrevNonGeminiApp: Bool,
        hasPrevFocus: Bool
    ) -> [String] {
        var steps: [String] = []
        if geminiPrevState == "minimized" {
            steps.append("minimize_gemini")
        } else if geminiPrevState == "hidden" {
            steps.append("hide_gemini")
        }
        if hasPrevNonGeminiApp {
            steps.append("reactivate_prev_app")
            if hasPrevFocus {
                steps.append("restore_prev_focus")
            }
        }
        return steps
    }

    public static func isSidebarItemNeedsAttention(_ desc: String) -> Bool {
        let lower = desc.lowercased()
        return desc.contains("需要注意") || lower.contains("needs attention")
    }

    public static func isSidebarItemBusy(_ desc: String) -> Bool {
        let lower = desc.lowercased()
        if desc.contains("进行中") || desc.contains("正在") {
            return true
        }
        if lower.contains("in progress") || lower.contains("running") {
            return true
        }
        return false
    }

    public static func isSidebarItemBusyOrNeedsAttention(_ desc: String) -> Bool {
        isSidebarItemBusy(desc) || isSidebarItemNeedsAttention(desc)
    }

    public static func shouldProceedAfterSidebarPressFailure(
        pressErrRaw: Int32,
        btnSelected: Bool,
        btnValueSelected: Bool,
        parentRowSelected: Bool,
        otherSidebarSelected: Bool,
        bodyMatchesMount: Bool
    ) -> Bool {
        if pressErrRaw == AXError.success.rawValue { return true }
        if btnSelected || btnValueSelected || parentRowSelected { return true }
        if !otherSidebarSelected && bodyMatchesMount { return true }
        return false
    }

    public static func parseModelName(candidates: [String]) -> String {
        let raw = candidates.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let suffixes = [
            "，选择模型", ", 选择模型", "选择模型",
            "，Select model", ", Select model", "Select model",
            "，Choose model", ", Choose model", "Choose model",
        ]
        for s in suffixes {
            if let r = trimmed.range(of: s, options: [.caseInsensitive]) {
                let head = String(trimmed[..<r.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: " ,，\t\n"))
                if !head.isEmpty { return head }
            }
        }
        return trimmed
    }

    public static func modelMatches(_ actual: String, target: String) -> Bool {
        let a = actual.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if a.isEmpty || t.isEmpty { return false }
        return a == t || a.contains(t)
    }

    public static func isAutomatedTaskConversationBody(_ joinedText: String) -> Bool {
        joinedText.contains(".castor/") ||
        joinedText.contains("CTP/1 ") ||
        joinedText.contains("[castor-pool]") ||
        joinedText.contains(".gemini-task/") ||
        joinedText.contains("项目工作目录是 ") ||
        joinedText.contains("[gapp-pool]") ||
        joinedText.contains("绝对路径 ")
    }

    public static func conversationBodyHasMountPath(_ joinedText: String, mountCanonical: String) -> Bool {
        let mountMarkers = [
            mountCanonical + "/",
            mountCanonical + "）",
            mountCanonical + ")",
            "mount=" + mountCanonical,
        ]
        return mountMarkers.contains { joinedText.contains($0) }
    }

    public static func conversationBodyMatchesMount(
        _ joinedText: String,
        mountCanonical: String,
        allConnected: [String]
    ) -> Bool {
        guard isAutomatedTaskConversationBody(joinedText) else { return false }
        let mountBase = URL(fileURLWithPath: mountCanonical).lastPathComponent
        let sameBaseOthers = allConnected.filter { other in
            other != mountCanonical && URL(fileURLWithPath: other).lastPathComponent == mountBase
        }
        let hasPositivePath = conversationBodyHasMountPath(joinedText, mountCanonical: mountCanonical)
        for other in sameBaseOthers {
            if conversationBodyHasMountPath(joinedText, mountCanonical: other) && !hasPositivePath {
                return false
            }
        }
        if !sameBaseOthers.isEmpty {
            return hasPositivePath
        }
        return true
    }

    // MARK: - Window, Composer & Sidebar AX Helpers

    internal static func getMainWindow(_ axApp: AXUIElement) -> AXUIElement? {
        let windows = axWindows(axApp)
        let candidates = windows.filter { w in
            let sub = axString(w, kAXSubroleAttribute)
            let id = axString(w, "AXIdentifier")
            if sub != "AXStandardWindow" || id == "open-panel" { return false }
            if let f = axFrame(w), f.height < AXTuning.mainWindowMinHeight { return false }
            return true
        }
        if let main = candidates.first(where: {
            let t = axString($0, kAXTitleAttribute)
            return t == "Gemini" || t.hasPrefix("Gemini -") || t.hasPrefix("Gemini –")
        }) {
            return main
        }
        return candidates.first
    }

    internal static func getOpenPanel(_ axApp: AXUIElement) -> AXUIElement? {
        axWindows(axApp).first { axString($0, "AXIdentifier") == "open-panel" }
    }

    internal static func dismissStaleDialogs(_ axApp: AXUIElement) {
        if let mw = getMainWindow(axApp),
           let menu = axFind(mw, maxDepth: 15, pred: { axString($0, kAXRoleAttribute) == "AXMenu" }) {
            axCancel(menu)
            _ = waitUntil(timeoutSec: 1.5, intervalMs: 50) {
                guard let w = getMainWindow(axApp) else { return true }
                return axFind(w, maxDepth: 15, pred: { axString($0, kAXRoleAttribute) == "AXMenu" }) == nil
            }
        }
        if let panel = getOpenPanel(axApp) {
            if let cancelBtn = axFind(panel, maxDepth: 6, pred: { axString($0, "AXIdentifier") == "CancelButton" }) {
                axPress(cancelBtn)
                _ = waitUntil(timeoutSec: 2.0) { getOpenPanel(axApp) == nil }
            }
        }
        if let mw = getMainWindow(axApp) {
            if let sheet = axFind(mw, maxDepth: 4, pred: { axString($0, kAXRoleAttribute) == "AXSheet" }) {
                if let cancelBtn = axFind(sheet, maxDepth: 6, pred: {
                    axString($0, "AXIdentifier") == "action-button-2" ||
                    axString($0, kAXDescriptionAttribute) == "取消" ||
                    axString($0, kAXDescriptionAttribute) == "Cancel"
                }) {
                    axPress(cancelBtn)
                    _ = waitUntil(timeoutSec: 2.0) {
                        axFind(mw, maxDepth: 4, pred: { axString($0, kAXRoleAttribute) == "AXSheet" }) == nil
                    }
                }
            }
        }
    }

    internal static func findComposerTextArea(_ mw: AXUIElement) -> AXUIElement? {
        axFindInContent(mw, maxDepth: 20, pred: { el in
            guard axString(el, kAXRoleAttribute) == "AXTextArea" else { return false }
            let desc = axString(el, kAXDescriptionAttribute)
            let help = axString(el, kAXHelpAttribute)
            return desc.contains("分配任务") || desc.contains("接下来做什么") || desc.contains("问问") ||
                   desc.contains("Assign") || desc.contains("Ask") || desc.lowercased().contains("what's next") ||
                   help.contains("Gemini") || !desc.isEmpty
        }) ?? axFindInContent(mw, maxDepth: 20, pred: { axString($0, kAXRoleAttribute) == "AXTextArea" })
    }

    internal static func findFolderButton(_ mw: AXUIElement) -> AXUIElement? {
        axFindInContent(mw, maxDepth: 15, pred: { el in
            guard axString(el, kAXRoleAttribute) == "AXButton" else { return false }
            let d = axString(el, kAXDescriptionAttribute)
            return d == "文件夹" || d == "Folders" || d == "Folder"
        })
    }

    internal static func hasRemoveFolderButton(_ mw: AXUIElement) -> Bool {
        axFindInContent(mw, maxDepth: 15, pred: { el in
            guard axString(el, kAXRoleAttribute) == "AXButton" else { return false }
            let h = axString(el, kAXHelpAttribute)
            let d = axString(el, kAXDescriptionAttribute)
            return h == "移除此选择" || h == "Remove this selection" || (d == "移除" && h.contains("选择"))
        }) != nil
    }

    internal static func hasExactFolderChip(_ mw: AXUIElement, expectedName: String) -> Bool {
        guard hasRemoveFolderButton(mw) else { return false }
        return axFindInContent(mw, maxDepth: 15, pred: { el in
            guard axString(el, kAXRoleAttribute) == "AXButton" else { return false }
            let d = axString(el, kAXDescriptionAttribute)
            let h = axString(el, kAXHelpAttribute)
            return d == expectedName && h == expectedName
        }) != nil
    }

    internal static func hasSelectedFolderChip(_ mw: AXUIElement, expectedName: String) -> Bool {
        axFindInContent(mw, maxDepth: 15, pred: { el in
            guard axString(el, kAXRoleAttribute) == "AXButton" else { return false }
            let d = axString(el, kAXDescriptionAttribute)
            let h = axString(el, kAXHelpAttribute)
            return (d == expectedName && h == expectedName) || h == "移除此选择" || h == "Remove this selection"
        }) != nil
    }

    internal static func isInTaskMode(_ mw: AXUIElement) -> Bool {
        if findFolderButton(mw) != nil { return true }
        if hasRemoveFolderButton(mw) { return true }
        if let ta = findComposerTextArea(mw) {
            let d = axString(ta, kAXDescriptionAttribute)
            if d.contains("分配任务") || d.lowercased().contains("assign") || d.lowercased().contains("task") {
                return true
            }
        }
        if let btn = axFindInContent(mw, maxDepth: 15, pred: { axString($0, "AXIdentifier") == "chat-input-mode-assign" }) {
            let h = axString(btn, kAXHelpAttribute)
            if h.contains("切换到对话") || h.lowercased().contains("switch to chat") {
                return true
            }
        }
        return false
    }

    internal static func listSidebarConversations(_ mw: AXUIElement) -> [SidebarConvItem] {
        let root = findSidebarContainer(mw) ?? mw
        let depthLimit = CFEqual(root, mw) ? 16 : 12
        var buttons: [AXUIElement] = []
        axFindAll(root, maxDepth: depthLimit, pred: { el in
            axString(el, kAXRoleAttribute) == "AXButton" &&
            axString(el, "AXIdentifier").hasPrefix("sidebar.conversation.")
        }, out: &buttons)
        return buttons.map { btn in
            SidebarConvItem(
                id: axString(btn, "AXIdentifier"),
                desc: axString(btn, kAXDescriptionAttribute),
                element: btn
            )
        }
    }

    internal static func findSidebarConversationById(_ mw: AXUIElement, convId: String) -> SidebarConvItem? {
        let root = findSidebarContainer(mw) ?? mw
        let depthLimit = CFEqual(root, mw) ? 16 : 12
        guard let btn = axFind(root, maxDepth: depthLimit, pred: { el in
            axString(el, kAXRoleAttribute) == "AXButton" &&
            axString(el, "AXIdentifier") == convId
        }) else {
            return nil
        }
        return SidebarConvItem(
            id: convId,
            desc: axString(btn, kAXDescriptionAttribute),
            element: btn
        )
    }

    internal static func hasAnySidebarConversation(_ mw: AXUIElement) -> Bool {
        let root = findSidebarContainer(mw) ?? mw
        let depthLimit = CFEqual(root, mw) ? 16 : 12
        return axFind(root, maxDepth: depthLimit, pred: { el in
            axString(el, kAXRoleAttribute) == "AXButton" &&
            axString(el, "AXIdentifier").hasPrefix("sidebar.conversation.")
        }) != nil
    }

    internal static func ensureSidebarVisible(_ axApp: AXUIElement) -> Bool {
        guard let mw = getMainWindow(axApp) else { return false }
        if hasAnySidebarConversation(mw) { return true }
        if let toggle = axFind(mw, maxDepth: 10, pred: { axString($0, "AXIdentifier") == "sidebar_toggle" }) {
            axPress(toggle)
            return waitUntil(timeoutSec: AXTuning.sidebarToggleTimeoutSec, intervalMs: 80) {
                guard let w = getMainWindow(axApp) else { return false }
                return hasAnySidebarConversation(w)
            }
        }
        return false
    }

    internal static func collectNonSidebarTexts(_ el: AXUIElement, maxDepth: Int = 20, depth: Int = 0, out: inout [String]) {
        if depth > maxDepth { return }
        let role = axString(el, kAXRoleAttribute)
        if role == "AXOutline" { return }
        if role == "AXHeading" || role == "AXStaticText" {
            let d = axString(el, kAXDescriptionAttribute)
            let v = axString(el, kAXValueAttribute)
            if !d.isEmpty { out.append(d) }
            if !v.isEmpty && v != d { out.append(v) }
        }
        for c in axChildren(el) {
            collectNonSidebarTexts(c, maxDepth: maxDepth, depth: depth + 1, out: &out)
        }
    }

    internal static func conversationMatchesMountDir(
        _ mw: AXUIElement,
        mountCanonical: String,
        allConnected: [String]
    ) -> Bool {
        let mountBase = URL(fileURLWithPath: mountCanonical).lastPathComponent
        guard hasExactFolderChip(mw, expectedName: mountBase) else { return false }
        var texts: [String] = []
        collectNonSidebarTexts(mw, maxDepth: 20, out: &texts)
        let joined = texts.joined(separator: "\n")
        return conversationBodyMatchesMount(joined, mountCanonical: mountCanonical, allConnected: allConnected)
    }

    internal static func conversationBodyHasMountPath(_ mw: AXUIElement, mountCanonical: String) -> Bool {
        var texts: [String] = []
        collectNonSidebarTexts(mw, maxDepth: 20, out: &texts)
        let joined = texts.joined(separator: "\n")
        return conversationBodyHasMountPath(joined, mountCanonical: mountCanonical)
    }

    internal static func isElementOrRowSelected(
        _ btn: AXUIElement
    ) -> (btnSelected: Bool, btnValueSelected: Bool, parentRowSelected: Bool) {
        let btnSel = (axBool(btn, kAXSelectedAttribute) == true)
        let valSel = (axBool(btn, kAXValueAttribute) == true) || (axString(btn, kAXValueAttribute) == "1")
        var rowSel = false
        var cur: AXUIElement? = btn
        for _ in 0..<3 {
            guard let parent = cur.flatMap({ axParent($0) }) else { break }
            let role = axString(parent, kAXRoleAttribute)
            if role == "AXRow" || role == "AXCell" || role == "AXGroup" {
                if axBool(parent, kAXSelectedAttribute) == true {
                    rowSel = true
                    break
                }
            }
            if role == "AXOutline" || role == "AXScrollArea" { break }
            cur = parent
        }
        return (btnSel, valSel, rowSel)
    }

    internal static func isSidebarConversationAlreadySelected(
        _ btn: AXUIElement,
        convId: String,
        window mw: AXUIElement,
        mountCanonical: String,
        allConnected: [String]
    ) -> Bool {
        let sel = isElementOrRowSelected(btn)
        if sel.btnSelected || sel.btnValueSelected || sel.parentRowSelected {
            return true
        }
        let otherSelected = listSidebarConversations(mw).contains { item in
            if item.id == convId { return false }
            let other = isElementOrRowSelected(item.element)
            return other.btnSelected || other.btnValueSelected || other.parentRowSelected
        }
        let bodyMatches = findComposerTextArea(mw) != nil &&
            conversationMatchesMountDir(mw, mountCanonical: mountCanonical, allConnected: allConnected)
        return shouldProceedAfterSidebarPressFailure(
            pressErrRaw: AXError.actionUnsupported.rawValue,
            btnSelected: sel.btnSelected,
            btnValueSelected: sel.btnValueSelected,
            parentRowSelected: sel.parentRowSelected,
            otherSidebarSelected: otherSelected,
            bodyMatchesMount: bodyMatches
        )
    }

    internal static func findSidebarScrollArea(_ mw: AXUIElement) -> AXUIElement? {
        if let sidebar = findSidebarContainer(mw) {
            if let area = axFind(sidebar, maxDepth: 6, pred: { axString($0, kAXRoleAttribute) == "AXScrollArea" }) {
                return area
            }
        }
        return axFind(mw, maxDepth: 14, pred: { el in
            guard axString(el, kAXRoleAttribute) == "AXScrollArea" else { return false }
            return axFind(el, maxDepth: 4, pred: { axString($0, kAXRoleAttribute) == "AXOutline" }) != nil
        })
    }

    internal static func findSidebarVerticalScrollBar(_ mw: AXUIElement) -> AXUIElement? {
        guard let area = findSidebarScrollArea(mw) else { return nil }
        if let sb = asAXUIElement(axAttr(area, kAXVerticalScrollBarAttribute)) {
            return sb
        }
        return axFind(area, maxDepth: 3, pred: { el in
            axString(el, kAXRoleAttribute) == "AXScrollBar" &&
            axString(el, kAXOrientationAttribute) == "AXVerticalOrientation"
        })
    }

    internal static func readSidebarScrollPos(_ mw: AXUIElement) -> Double? {
        guard let sb = findSidebarVerticalScrollBar(mw) else { return nil }
        return axDouble(sb, kAXValueAttribute)
    }

    @discardableResult
    internal static func setSidebarScrollPos(_ mw: AXUIElement, value: Double) -> Bool {
        guard let sb = findSidebarVerticalScrollBar(mw) else { return false }
        let clamped = min(1.0, max(0.0, value))
        return AXUIElementSetAttributeValue(sb, kAXValueAttribute as CFString, NSNumber(value: clamped) as CFTypeRef) == .success
    }

    public static func sidebarScrollTargets(from origPos: Double) -> [Double] {
        var targets: [Double] = []
        var pos = origPos + AXTuning.sidebarScrollStep
        while pos < 1.0 && targets.count < AXTuning.sidebarMaxScrollSteps {
            targets.append(pos)
            pos += AXTuning.sidebarScrollStep
        }
        if origPos < 1.0 && targets.count < AXTuning.sidebarMaxScrollSteps {
            targets.append(1.0)
        }
        if origPos > 0.0 && targets.count < AXTuning.sidebarMaxScrollSteps {
            var topPos = 0.0
            while topPos < origPos && targets.count < AXTuning.sidebarMaxScrollSteps {
                targets.append(topPos)
                topPos += AXTuning.sidebarScrollStep
            }
        }
        return targets
    }

    internal static func findSidebarConversationWithScroll(
        _ axApp: AXUIElement,
        convId: String
    ) -> SidebarScrollSearchResult {
        guard let mw = getMainWindow(axApp) else {
            return SidebarScrollSearchResult(item: nil, scrolled: false, scrollBefore: nil)
        }
        let scrollBefore = readSidebarScrollPos(mw)
        if let direct = findSidebarConversationById(mw, convId: convId) {
            return SidebarScrollSearchResult(item: direct, scrolled: false, scrollBefore: scrollBefore)
        }
        guard let origPos = scrollBefore else {
            return SidebarScrollSearchResult(item: nil, scrolled: false, scrollBefore: nil)
        }

        let targets = sidebarScrollTargets(from: origPos)

        var didScroll = false
        for target in targets {
            guard let wNow = getMainWindow(axApp) else { break }
            if !setSidebarScrollPos(wNow, value: target) { break }
            didScroll = true
            usleep(AXTuning.sidebarScrollSettleUs)
            guard let wAfter = getMainWindow(axApp) else { break }
            if let found = findSidebarConversationById(wAfter, convId: convId) {
                _ = AXUIElementPerformAction(found.element, "AXScrollToVisible" as CFString)
                return SidebarScrollSearchResult(item: found, scrolled: didScroll, scrollBefore: scrollBefore)
            }
        }
        return SidebarScrollSearchResult(item: nil, scrolled: didScroll, scrollBefore: scrollBefore)
    }

    @discardableResult
    internal static func restoreSidebarScrollPosition(
        _ axApp: AXUIElement,
        scrollBefore: Double?,
        didScroll: Bool
    ) -> Double? {
        guard let mw = getMainWindow(axApp) else { return nil }
        if didScroll, let orig = scrollBefore {
            _ = setSidebarScrollPos(mw, value: orig)
            usleep(AXTuning.sidebarScrollRestoreUs)
            if let wAfter = getMainWindow(axApp) {
                return readSidebarScrollPos(wAfter)
            }
        }
        return readSidebarScrollPos(mw)
    }

    /// Picks the newly created conversation strictly from rows that are BOTH unseen in `beforeIds`
    /// and currently selected, preventing pinned older chats from being mistaken for the new one.
    public static func pickNewConversationId(
        _ items: [(id: String, selected: Bool)],
        beforeIds: Set<String>
    ) -> String? {
        items.first(where: { $0.selected && !beforeIds.contains($0.id) })?.id
    }

    internal static func findNewConversationId(
        _ axApp: AXUIElement,
        beforeIds: Set<String>,
        timeoutSec: Double
    ) -> (id: String, scrolled: Bool, scrollBefore: Double?) {
        func selectedNewId() -> String? {
            guard let w = getMainWindow(axApp) else { return nil }
            let items = listSidebarConversations(w)
                .filter { !beforeIds.contains($0.id) }
                .map { item -> (id: String, selected: Bool) in
                    let sel = isElementOrRowSelected(item.element)
                    return (item.id, sel.btnSelected || sel.btnValueSelected || sel.parentRowSelected)
                }
            return pickNewConversationId(items, beforeIds: beforeIds)
        }
        var found: String? = nil
        if waitUntil(timeoutSec: timeoutSec, intervalMs: 120, {
            found = selectedNewId()
            return found != nil
        }) {
            return (found ?? "", false, nil)
        }
        guard let mw = getMainWindow(axApp), let origPos = readSidebarScrollPos(mw) else {
            return ("", false, nil)
        }
        var didScroll = false
        for target in sidebarScrollTargets(from: origPos) {
            guard let w = getMainWindow(axApp), setSidebarScrollPos(w, value: target) else { break }
            didScroll = true
            usleep(AXTuning.sidebarScrollSettleUs)
            if let id = selectedNewId() {
                return (id, didScroll, origPos)
            }
        }
        return ("", didScroll, origPos)
    }

    // MARK: - Backup Limit & Tool Confirmation Helpers

    internal static func isContinueActionButton(_ el: AXUIElement) -> Bool {
        guard axString(el, kAXRoleAttribute) == "AXButton" else { return false }
        let id = axString(el, "AXIdentifier")
        let d = axString(el, kAXDescriptionAttribute)
        return id == "tab_stop_继续" || id == "tab_stop_Continue" ||
               d == "继续" || d == "Continue" ||
               d.hasPrefix("继续，") || d.hasPrefix("继续,") ||
               d.hasPrefix("Continue,") || d.hasPrefix("Continue，")
    }

    internal static func isBackupLimitCardGroup(_ el: AXUIElement) -> Bool {
        guard axString(el, kAXRoleAttribute) == "AXGroup" else { return false }
        if textIndicatesBackupLimit(axString(el, kAXDescriptionAttribute)) {
            return true
        }
        let hasSettingsLink = axFind(el, maxDepth: 3, pred: { child in
            axString(child, kAXRoleAttribute) == "AXLink" &&
            axString(child, "AXIdentifier") == "gemini://settings/tasks"
        }) != nil
        if hasSettingsLink { return true }
        return axFind(el, maxDepth: 2, pred: { child in
            let role = axString(child, kAXRoleAttribute)
            guard role == "AXHeading" || role == "AXStaticText" else { return false }
            return textIndicatesBackupLimit(axString(child, kAXDescriptionAttribute)) ||
                   textIndicatesBackupLimit(axString(child, kAXValueAttribute))
        }) != nil
    }

    internal static func findBackupLimitContinueButton(_ mw: AXUIElement) -> AXUIElement? {
        var cards: [AXUIElement] = []
        axFindAllInContent(mw, maxDepth: AXTuning.defaultMaxAXDepth, pred: { isBackupLimitCardGroup($0) }, out: &cards)
        for card in cards {
            if let btn = axFind(card, maxDepth: 3, pred: { isContinueActionButton($0) }) {
                return btn
            }
        }
        return nil
    }

    internal static func dismissBackupLimitCardIfPresent(
        _ axApp: AXUIElement,
        waitTimeoutSec: Double = 0.0
    ) -> Bool {
        var targetBtn: AXUIElement? = nil
        if waitTimeoutSec > 0 {
            _ = waitUntil(timeoutSec: waitTimeoutSec, intervalMs: AXTuning.defaultPollIntervalMs) {
                guard let w = getMainWindow(axApp) else { return false }
                if let btn = findBackupLimitContinueButton(w) {
                    targetBtn = btn
                    return true
                }
                return false
            }
        } else if let w = getMainWindow(axApp) {
            targetBtn = findBackupLimitContinueButton(w)
        }

        guard let btn = targetBtn else { return false }
        let err = axPress(btn)
        guard err == .success else { return false }

        _ = waitUntil(timeoutSec: AXTuning.backupPromptDismissWaitSec, intervalMs: AXTuning.defaultPollIntervalMs) {
            guard let w = getMainWindow(axApp) else { return true }
            return findBackupLimitContinueButton(w) == nil
        }
        return true
    }

    internal static func allowToolConfirmation(_ window: AXUIElement) -> String? {
        let promptDepth = 18
        let isPrompt: (AXUIElement) -> Bool = { el in
            let role = axString(el, kAXRoleAttribute)
            if role != "AXStaticText" && role != "AXHeading" { return false }
            return [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].contains {
                toolConfirmationName(axString(el, $0)) != nil
            }
        }
        var titles: [AXUIElement] = []
        axFindAllInContent(window, maxDepth: promptDepth, pred: isPrompt, out: &titles)
        guard titles.count == 1, let title = titles.first,
              let name = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap({
                  toolConfirmationName(axString(title, $0))
              }).first else { return nil }
        var container = axParent(title)
        let cardParentLimit = 3
        for _ in 0..<cardParentLimit {
            guard let card = container, !CFEqual(card, window) else { return nil }
            let role = axString(card, kAXRoleAttribute)
            if role != "AXGroup" && role != "AXSheet" { return nil }
            var buttons: [AXUIElement] = []
            axFindAll(card, maxDepth: cardParentLimit, pred: { el in
                guard axString(el, kAXRoleAttribute) == "AXButton",
                      axBool(el, kAXEnabledAttribute) == true else { return false }
                return isAllowConfirmationButton(
                    id: axString(el, kAXIdentifierAttribute),
                    title: axString(el, kAXTitleAttribute),
                    desc: axString(el, kAXDescriptionAttribute)
                )
            }, out: &buttons)
            guard buttons.count <= 1 else { return nil }
            if let button = buttons.first {
                return axPress(button) == .success ? name : nil
            }
            container = axParent(card)
        }
        return nil
    }

    /// Parses Gemini folder-access prompt titles (both EN & ZH) into folder basenames.
    public static func folderAccessNames(_ text: String) -> [String]? {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"^Allow access to (.+?)\s*[?？]$"#,
            #"^(?:要)?允许访问\s*[“「『"]?(.+?)[”」』"]?\s*(?:吗)?\s*[?？]$"#,
        ]
        var captured: String? = nil
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let range = Range(match.range(at: 1), in: title) else { continue }
            captured = String(title[range])
            break
        }
        guard let raw = captured else { return nil }
        let normalized = raw
            .replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: " 和 ", with: ",")
        let names = normalized
            .split(separator: ",")
            .map {
                $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "“”「」『』\"")))
            }
            .filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
    }

    internal static func confirmationButtonLabel(_ el: AXUIElement) -> String {
        let id = axString(el, "AXIdentifier")
        if id.hasPrefix("tab_stop_") {
            return String(id.dropFirst("tab_stop_".count))
        }
        let desc = axString(el, kAXDescriptionAttribute)
        return desc.isEmpty ? axString(el, kAXTitleAttribute) : desc
    }

    internal static func findConfirmationCards(_ window: AXUIElement) -> [(card: ConfirmationCard, buttons: [String: AXUIElement])] {
        let scanDepth = 20
        let cardInnerDepth = 3
        var groups: [AXUIElement] = []
        axFindAllInContent(window, maxDepth: scanDepth, pred: { el in
            axString(el, kAXRoleAttribute) == "AXGroup" && !axString(el, kAXDescriptionAttribute).isEmpty
        }, out: &groups)
        var out: [(card: ConfirmationCard, buttons: [String: AXUIElement])] = []
        for g in groups {
            if isBackupLimitCardGroup(g) { continue }
            let title = axString(g, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
            let hasHeading = axFind(g, maxDepth: 2, pred: { el in
                axString(el, kAXRoleAttribute) == "AXHeading" &&
                [kAXDescriptionAttribute, kAXValueAttribute, kAXTitleAttribute].contains {
                    axString(el, $0).trimmingCharacters(in: .whitespacesAndNewlines) == title
                }
            }) != nil
            guard hasHeading else { continue }

            var btnEls: [AXUIElement] = []
            axFindAll(g, maxDepth: cardInnerDepth, pred: { el in
                axString(el, kAXRoleAttribute) == "AXButton" &&
                axString(el, "AXIdentifier").hasPrefix("tab_stop_") &&
                axBool(el, kAXEnabledAttribute) != false
            }, out: &btnEls)
            guard !btnEls.isEmpty else { continue }

            var labels: [String] = []
            var map: [String: AXUIElement] = [:]
            for b in btnEls {
                let label = confirmationButtonLabel(b)
                if label.isEmpty || map[label] != nil { continue }
                labels.append(label)
                map[label] = b
            }
            guard !labels.isEmpty else { continue }

            var body = ""
            if let t = axFind(g, maxDepth: cardInnerDepth, pred: { el in
                let val = axString(el, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
                return axString(el, kAXRoleAttribute) == "AXStaticText" && !val.isEmpty && val != title
            }) {
                body = axString(t, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let kind: String
            let names: [String]
            if let folderNames = folderAccessNames(title) {
                kind = "folder_access"
                names = folderNames
            } else if let toolName = toolConfirmationName(title) {
                kind = "tool"
                names = [toolName]
            } else {
                kind = "unknown"
                names = []
            }

            out.append((ConfirmationCard(kind: kind, title: title, body: body, names: names, buttons: labels), map))
        }
        return out
    }

    internal static func isConversationIdleAndReady(_ mw: AXUIElement) -> Bool {
        if axFindInContent(mw, maxDepth: 18, pred: { axString($0, "AXIdentifier") == "stop_button" }) != nil {
            return false
        }
        if findBackupLimitContinueButton(mw) != nil {
            return false
        }
        guard let ta = findComposerTextArea(mw) else { return false }
        if let enabled = axBool(ta, kAXEnabledAttribute), !enabled {
            return false
        }
        return true
    }

    // MARK: - Model Selector Helpers (Zero-Popup via AXMenuBar Next Model)

    internal static func findModelSelectorButton(_ window: AXUIElement) -> AXUIElement? {
        if let exact = axFindInContent(window, maxDepth: 18, pred: { el in
            axString(el, "AXIdentifier") == "tab_stop_model_selector"
        }) {
            return exact
        }
        return axFindInContent(window, maxDepth: 18, pred: { el in
            let role = axString(el, kAXRoleAttribute)
            guard role == "AXButton" || role == "AXPopUpButton" || role == "AXMenuButton" else { return false }
            let desc = axString(el, kAXDescriptionAttribute).lowercased()
            let help = axString(el, kAXHelpAttribute).lowercased()
            return desc.contains("选择模型") || desc.contains("select model") || desc.contains("choose model") ||
                   help.contains("下一个模型") || help.contains("next model")
        })
    }

    internal static func readCurrentModelName(_ axApp: AXUIElement) -> String? {
        guard let mw = getMainWindow(axApp), let btn = findModelSelectorButton(mw) else { return nil }
        let name = parseModelName(candidates: [
            axString(btn, kAXDescriptionAttribute),
            axString(btn, kAXTitleAttribute),
            axString(btn, kAXValueAttribute),
        ])
        return name.isEmpty ? nil : name
    }

    internal static func findNextModelMenuItem(_ axApp: AXUIElement) -> AXUIElement? {
        guard let menuBar = asAXUIElement(axAttr(axApp, kAXMenuBarAttribute)) else {
            return nil
        }
        return axFind(menuBar, maxDepth: 6, pred: { el in
            let t = axString(el, kAXTitleAttribute)
            return t == "下一个模型" || t == "Next Model"
        })
    }

    internal static func pressNextModelAndWait(
        _ axApp: AXUIElement,
        nextItem: AXUIElement,
        prevModel: String
    ) -> String {
        _ = axPress(nextItem)
        let deadline = CFAbsoluteTimeGetCurrent() + 1.5
        var cur = prevModel
        while CFAbsoluteTimeGetCurrent() < deadline {
            usleep(40_000)
            if let now = readCurrentModelName(axApp), !now.isEmpty {
                cur = now
                if now != prevModel {
                    return now
                }
            }
        }
        return cur
    }

    internal static func selectModelIfNeeded(
        _ axApp: AXUIElement,
        targetModel: String
    ) -> (ok: Bool, currentModel: String, changed: Bool, availableModels: [String], error: String?) {
        let target = targetModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let startModel = readCurrentModelName(axApp) ?? ""
        if target.isEmpty {
            return (true, startModel, false, [], nil)
        }
        if !startModel.isEmpty && modelMatches(startModel, target: target) {
            return (true, startModel, false, [], nil)
        }
        guard let nextItem = findNextModelMenuItem(axApp) else {
            return (false, startModel, false, [], "未在 Gemini 菜单栏找到「下一个模型 / Next Model」菜单项")
        }
        var seen: [String] = []
        if !startModel.isEmpty { seen.append(startModel) }
        var cur = startModel
        var matched = false
        for _ in 0..<8 {
            let nxt = pressNextModelAndWait(axApp, nextItem: nextItem, prevModel: cur)
            cur = nxt
            if !nxt.isEmpty && !seen.contains(nxt) {
                seen.append(nxt)
            }
            if !nxt.isEmpty && modelMatches(nxt, target: target) {
                matched = true
                break
            }
            if nxt.isEmpty || nxt == startModel {
                break
            }
        }
        if !matched {
            for _ in 0..<8 where !startModel.isEmpty && cur != startModel {
                cur = pressNextModelAndWait(axApp, nextItem: nextItem, prevModel: cur)
            }
            let avail = seen.joined(separator: ", ")
            return (false, cur, false, seen, "当前模式/账号无法切换到模型「\(target)」，当前可切换模型：\(avail)")
        }
        return (true, cur, true, seen, nil)
    }

    internal static func listAvailableModels(_ axApp: AXUIElement) -> (models: [String], currentModel: String?) {
        let startModel = readCurrentModelName(axApp) ?? ""
        guard let nextItem = findNextModelMenuItem(axApp) else {
            return (startModel.isEmpty ? [] : [startModel], startModel.isEmpty ? nil : startModel)
        }
        var seen: [String] = []
        if !startModel.isEmpty {
            seen.append(startModel)
        }
        var cur = startModel
        for _ in 0..<10 {
            let nxt = pressNextModelAndWait(axApp, nextItem: nextItem, prevModel: cur)
            if nxt.isEmpty || nxt == cur {
                break
            }
            cur = nxt
            if !seen.contains(nxt) {
                seen.append(nxt)
            }
            if !startModel.isEmpty && nxt == startModel {
                break
            }
        }
        if !startModel.isEmpty && cur != startModel {
            for _ in 0..<10 where cur != startModel {
                let nxt = pressNextModelAndWait(axApp, nextItem: nextItem, prevModel: cur)
                if nxt.isEmpty || nxt == cur {
                    break
                }
                cur = nxt
            }
        }
        return (seen, startModel.isEmpty ? nil : startModel)
    }

    // MARK: - Desktop Snapshot & Restore

    public static func isGeminiFrontmostApp(
        frontmostBundleID: String?,
        frontmostPID: pid_t?,
        geminiPID: pid_t
    ) -> Bool {
        frontmostBundleID == GeminiConstants.bundleID ||
        (frontmostPID != nil && frontmostPID == geminiPID)
    }

    internal static func isGeminiCurrentlyFrontmost(geminiPID: pid_t) -> Bool {
        let fm = NSWorkspace.shared.frontmostApplication
        if isGeminiFrontmostApp(
            frontmostBundleID: fm?.bundleIdentifier,
            frontmostPID: fm?.processIdentifier,
            geminiPID: geminiPID
        ) {
            return true
        }
        return axBool(AXUIElementCreateApplication(geminiPID), kAXFrontmostAttribute) == true
    }

    internal static func captureDesktopSnapshot(
        geminiPID: pid_t,
        axApp: AXUIElement,
        mw: AXUIElement?
    ) -> DesktopSnapshot {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let geminiState: String
        if let mw, axBool(mw, kAXMinimizedAttribute) == true {
            geminiState = "minimized"
        } else if SystemWatchdog.isGeminiHidden(pid: geminiPID, axApp: axApp) {
            geminiState = "hidden"
        } else if isGeminiCurrentlyFrontmost(geminiPID: geminiPID) {
            geminiState = "front"
        } else {
            geminiState = "behind"
        }

        var prevApp: NSRunningApplication? = nil
        var prevFocused: AXUIElement? = nil
        let prevName = frontmost?.localizedName ?? ""
        if let fm = frontmost,
           !isGeminiFrontmostApp(
               frontmostBundleID: fm.bundleIdentifier,
               frontmostPID: fm.processIdentifier,
               geminiPID: geminiPID
           ),
           !fm.isTerminated {
            prevApp = fm
            let prevAXApp = AXUIElementCreateApplication(fm.processIdentifier)
            if let focusedEl = asAXUIElement(axAttr(prevAXApp, kAXFocusedUIElementAttribute)) {
                prevFocused = focusedEl
            }
        }
        return DesktopSnapshot(
            geminiPrevState: geminiState,
            prevNonGeminiApp: prevApp,
            prevFocusedElement: prevFocused,
            prevAppName: prevName
        )
    }

    @discardableResult
    internal static func restoreDesktopAfterFolderMenu(
        snapshot: DesktopSnapshot,
        geminiPID: pid_t,
        axApp: AXUIElement
    ) -> (restored: Bool, steps: [String], elapsedSec: Double) {
        let t0 = Date()
        let planned = computeDesktopRestoreSteps(
            geminiPrevState: snapshot.geminiPrevState,
            hasPrevNonGeminiApp: snapshot.prevNonGeminiApp != nil,
            hasPrevFocus: snapshot.prevFocusedElement != nil
        )
        let geminiStoleFocus = isGeminiCurrentlyFrontmost(geminiPID: geminiPID)
        var executed: [String] = []
        for step in planned {
            switch step {
            case "minimize_gemini":
                if let mw = getMainWindow(axApp) {
                    if AXUIElementSetAttributeValue(mw, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
                        executed.append(step)
                    }
                }
            case "hide_gemini":
                if AXUIElementSetAttributeValue(axApp, kAXHiddenAttribute as CFString, kCFBooleanTrue) == .success {
                    executed.append(step)
                }
            case "reactivate_prev_app":
                guard geminiStoleFocus || isGeminiCurrentlyFrontmost(geminiPID: geminiPID) else { continue }
                if let prevApp = snapshot.prevNonGeminiApp,
                   restorePreviousNonGeminiApp(prevApp, geminiPID: geminiPID) {
                    executed.append(step)
                }
            case "restore_prev_focus":
                guard geminiStoleFocus || isGeminiCurrentlyFrontmost(geminiPID: geminiPID) else { continue }
                if let focusedEl = snapshot.prevFocusedElement {
                    if AXUIElementSetAttributeValue(focusedEl, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success {
                        executed.append(step)
                    }
                }
            default:
                break
            }
        }
        let elapsed = (Date().timeIntervalSince(t0) * 1000.0).rounded() / 1000.0
        return (!executed.isEmpty || planned.isEmpty, executed, elapsed)
    }

    internal static func restoreDesktopIfFocusStolen(
        snapshot: DesktopSnapshot,
        geminiPID: pid_t,
        axApp: AXUIElement
    ) {
        guard snapshot.geminiPrevState != "front" else { return }
        let stoleFrontmost = isGeminiCurrentlyFrontmost(geminiPID: geminiPID)
        let unhidden = snapshot.geminiPrevState == "hidden" && !SystemWatchdog.isGeminiHidden(pid: geminiPID, axApp: axApp)
        let unminimized: Bool = {
            guard snapshot.geminiPrevState == "minimized", let mw = getMainWindow(axApp) else { return false }
            return axBool(mw, kAXMinimizedAttribute) != true
        }()
        guard stoleFrontmost || unhidden || unminimized else { return }
        _ = restoreDesktopAfterFolderMenu(snapshot: snapshot, geminiPID: geminiPID, axApp: axApp)
    }
}
