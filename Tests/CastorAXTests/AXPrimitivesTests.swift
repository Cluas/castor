import ApplicationServices
import CastorAX
import Foundation
import Testing

@Suite("AXPrimitives Safe Conversions & Pure Matchers")
struct AXPrimitivesTests {
    @Test("Safe CFGetTypeID conversions reject mismatched CF types and accept valid AX types")
    func safeCoreFoundationConversions() {
        #expect(AXPrimitives.asAXUIElement(nil) == nil)
        #expect(AXPrimitives.asAXUIElement("not-an-element" as NSString) == nil)
        #expect(AXPrimitives.asAXUIElement(NSNumber(value: 42)) == nil)

        #expect(AXPrimitives.asAXValue(nil) == nil)
        #expect(AXPrimitives.asAXValue("not-a-value" as NSString) == nil)

        let sysWide = AXUIElementCreateSystemWide()
        #expect(AXPrimitives.asAXUIElement(sysWide) != nil)
        #expect(AXPrimitives.asAXValue(sysWide) == nil)

        var pt = CGPoint(x: 12, y: 34)
        let axPt = AXValueCreate(.cgPoint, &pt)
        #expect(AXPrimitives.asAXValue(axPt) != nil)
        #expect(AXPrimitives.asAXUIElement(axPt) == nil)
    }

    @Test("Tool confirmation title and allow button matchers")
    func toolConfirmationMatchers() {
        #expect(AXPrimitives.toolConfirmationName("要运行“run_shell_command”吗？") == "run_shell_command")
        #expect(AXPrimitives.toolConfirmationName("要运行「write_file」吗?") == "write_file")
        #expect(AXPrimitives.toolConfirmationName("Do you want to run \"bash\"?") == "bash")
        #expect(AXPrimitives.toolConfirmationName("Run “edit_file”?") == "edit_file")
        #expect(AXPrimitives.toolConfirmationName("普通标题") == nil)
        #expect(AXPrimitives.toolConfirmationName("要运行“line1\nline2”吗？") == nil)

        #expect(AXPrimitives.isAllowConfirmationButton(id: "tab_stop_允许", title: "", desc: ""))
        #expect(AXPrimitives.isAllowConfirmationButton(id: "tab_stop_Allow", title: "", desc: ""))
        #expect(AXPrimitives.isAllowConfirmationButton(id: "", title: "允许", desc: ""))
        #expect(AXPrimitives.isAllowConfirmationButton(id: "", title: "", desc: "Allow, button"))
        #expect(AXPrimitives.isAllowConfirmationButton(id: "", title: "", desc: "允许，继续操作"))
        #expect(!AXPrimitives.isAllowConfirmationButton(id: "", title: "允许本次全部", desc: ""))
        #expect(!AXPrimitives.isAllowConfirmationButton(id: "", title: "Allow always", desc: ""))
        #expect(!AXPrimitives.isAllowConfirmationButton(id: "", title: "拒绝", desc: "Deny"))
    }

    @Test("Backup limit text matcher covers Chinese and English variants")
    func backupLimitMatcher() {
        #expect(AXPrimitives.textIndicatesBackupLimit("Backup can’t be completed because you reached the backup limit"))
        #expect(AXPrimitives.textIndicatesBackupLimit("Backup can't be completed"))
        #expect(AXPrimitives.textIndicatesBackupLimit("Continue without a backup"))
        #expect(AXPrimitives.textIndicatesBackupLimit("无法完成备份，已达到备份上限"))
        #expect(AXPrimitives.textIndicatesBackupLimit("备份失败，是否不备份继续？"))
        #expect(!AXPrimitives.textIndicatesBackupLimit(""))
        #expect(!AXPrimitives.textIndicatesBackupLimit("Task completed successfully"))
    }

    @Test("Rename and delete menu item & confirmation button matchers")
    func renameAndDeleteMatchers() {
        #expect(AXPrimitives.isRenameMenuItem(title: "重命名", desc: ""))
        #expect(AXPrimitives.isRenameMenuItem(title: "", desc: "Rename chat"))
        #expect(!AXPrimitives.isRenameMenuItem(title: "删除", desc: "Delete"))

        #expect(AXPrimitives.isDeleteMenuItem(title: "删除", desc: ""))
        #expect(AXPrimitives.isDeleteMenuItem(title: "Delete conversation", desc: ""))
        #expect(!AXPrimitives.isDeleteMenuItem(title: "重命名", desc: "Rename"))

        #expect(AXPrimitives.isDeleteConfirmButton(id: "", title: "确认删除", desc: "", enabled: true))
        #expect(AXPrimitives.isDeleteConfirmButton(id: "", title: "Delete", desc: "", enabled: nil))
        #expect(!AXPrimitives.isDeleteConfirmButton(id: "", title: "Delete", desc: "", enabled: false))
        #expect(!AXPrimitives.isDeleteConfirmButton(id: "", title: "Cancel", desc: "", enabled: true))

        #expect(AXPrimitives.isRenameConfirmButton(id: "tab_stop_确认", title: "", desc: "", enabled: true))
        #expect(AXPrimitives.isRenameConfirmButton(id: "tab_stop_confirm", title: "", desc: "", enabled: true))
        #expect(AXPrimitives.isRenameConfirmButton(id: "", title: "保存", desc: "", enabled: true))
        #expect(!AXPrimitives.isRenameConfirmButton(id: "tab_stop_确认", title: "确认", desc: "", enabled: false))
        #expect(!AXPrimitives.isRenameConfirmButton(id: "", title: "取消", desc: "Cancel", enabled: true))
    }

    @Test("Conversation context menu matcher avoids cross-row false positives")
    func contextMenuMatcher() {
        let target = "sidebar.conversation.abc123"
        // In target cell with matching id
        #expect(AXPrimitives.isMatchingConversationContextMenu(
            menuId: target, hasRenameItem: false, frameWidth: 0, targetConvId: target, inTargetCell: true
        ))
        // In target cell with different menuId rejected
        #expect(!AXPrimitives.isMatchingConversationContextMenu(
            menuId: "sidebar.conversation.other", hasRenameItem: true, frameWidth: 180, targetConvId: target, inTargetCell: true
        ))
        // Outside target cell: exact id + rename item passes
        #expect(AXPrimitives.isMatchingConversationContextMenu(
            menuId: target, hasRenameItem: true, frameWidth: 0, targetConvId: target, inTargetCell: false
        ))
        // Outside target cell: visible menu (width > 0) with rename item passes
        #expect(AXPrimitives.isMatchingConversationContextMenu(
            menuId: "", hasRenameItem: true, frameWidth: 160, targetConvId: target, inTargetCell: false
        ))
        // Outside target cell: hidden menu (width == 0) without id match rejected
        #expect(!AXPrimitives.isMatchingConversationContextMenu(
            menuId: "", hasRenameItem: true, frameWidth: 0, targetConvId: target, inTargetCell: false
        ))
    }

    @Test("Desktop restore plan covers all four Gemini window states")
    func desktopRestorePlan() {
        #expect(
            AXPrimitives.computeDesktopRestoreSteps(geminiPrevState: "minimized", hasPrevNonGeminiApp: true, hasPrevFocus: true) ==
            ["minimize_gemini", "reactivate_prev_app", "restore_prev_focus"]
        )
        #expect(
            AXPrimitives.computeDesktopRestoreSteps(geminiPrevState: "hidden", hasPrevNonGeminiApp: true, hasPrevFocus: false) ==
            ["hide_gemini", "reactivate_prev_app"]
        )
        #expect(
            AXPrimitives.computeDesktopRestoreSteps(geminiPrevState: "behind", hasPrevNonGeminiApp: true, hasPrevFocus: true) ==
            ["reactivate_prev_app", "restore_prev_focus"]
        )
        #expect(
            AXPrimitives.computeDesktopRestoreSteps(geminiPrevState: "front", hasPrevNonGeminiApp: false, hasPrevFocus: false) ==
            []
        )
    }

    @Test("Gemini frontmost app detector matches bundle ID or PID")
    func geminiFrontmostDetector() {
        #expect(AXPrimitives.isGeminiFrontmostApp(
            frontmostBundleID: GeminiConstants.bundleID,
            frontmostPID: 999,
            geminiPID: 123
        ))
        #expect(AXPrimitives.isGeminiFrontmostApp(
            frontmostBundleID: nil,
            frontmostPID: 123,
            geminiPID: 123
        ))
        #expect(!AXPrimitives.isGeminiFrontmostApp(
            frontmostBundleID: "com.apple.Terminal",
            frontmostPID: 456,
            geminiPID: 123
        ))
        #expect(!AXPrimitives.isGeminiFrontmostApp(
            frontmostBundleID: nil,
            frontmostPID: nil,
            geminiPID: 123
        ))
    }

    @Test("Model parsing, sidebar status, and conversation body mount disambiguation")
    func miscPureMatchers() {
        #expect(AXPrimitives.parseModelName(candidates: ["Pro，选择模型"]) == "Pro")
        #expect(AXPrimitives.parseModelName(candidates: ["", "Thinking, Select model"]) == "Thinking")
        #expect(AXPrimitives.parseModelName(candidates: ["Neon, Choose model"]) == "Neon")
        #expect(AXPrimitives.parseModelName(candidates: ["Pro，Choose model"]) == "Pro")
        #expect(AXPrimitives.modelMatches("Gemini 2.5 Pro", target: "pro"))
        #expect(!AXPrimitives.modelMatches("Flash", target: "Pro"))

        #expect(AXPrimitives.isSidebarItemBusy("修复测试 进行中"))
        #expect(AXPrimitives.isSidebarItemBusy("Fix bug - In Progress"))
        #expect(AXPrimitives.isSidebarItemNeedsAttention("部署脚本 需要注意"))
        #expect(AXPrimitives.isSidebarItemNeedsAttention("Deploy - Needs Attention"))
        #expect(!AXPrimitives.isSidebarItemBusyOrNeedsAttention("普通已完成对话"))

        // Automated body & same-basename mount disambiguation
        let bodyCastor = "CTP/1 task=.castor/tasks/t1/task.json nonce=abc (mount=/Users/alice/a/work)"
        let allConnected = ["/Users/alice/a/work", "/Users/alice/b/work"]
        #expect(AXPrimitives.conversationBodyMatchesMount(bodyCastor, mountCanonical: "/Users/alice/a/work", allConnected: allConnected))
        #expect(!AXPrimitives.conversationBodyMatchesMount(bodyCastor, mountCanonical: "/Users/alice/b/work", allConnected: allConnected))
        #expect(!AXPrimitives.conversationBodyMatchesMount("Hey Gemini, write a poem", mountCanonical: "/Users/alice/a/work", allConnected: allConnected))
    }

    @Test("CTP/1 new_menu relative-path body matches mount without requiring absolute mountCanonical in body")
    func ctpNewMenuBodyMatching() {
        let newMenuBody = "CTP/1 task=.castor/tasks/20261218-001/task.json nonce=deadbeef"
        let parentNewMenuBody = "CTP/1 task=subproject/.castor/tasks/20261218-002/task.json nonce=cafebabe"
        let uniqueConnected = ["/Users/alice/code/castor", "/Users/alice/work"]

        // Unique basename: relative-path CTP/1 header (no mountCanonical in body) must match for followup/steer/nudge/resume
        #expect(AXPrimitives.conversationBodyMatchesMount(
            newMenuBody,
            mountCanonical: "/Users/alice/code/castor",
            allConnected: uniqueConnected
        ))
        #expect(AXPrimitives.conversationBodyMatchesMount(
            parentNewMenuBody,
            mountCanonical: "/Users/alice/work",
            allConnected: uniqueConnected
        ))

        // Same-basename ambiguity: without absolute mount path in body, matching is conservatively rejected
        let ambiguousConnected = ["/Users/alice/a/castor", "/Users/alice/b/castor"]
        #expect(!AXPrimitives.conversationBodyMatchesMount(
            newMenuBody,
            mountCanonical: "/Users/alice/a/castor",
            allConnected: ambiguousConnected
        ))

        // Non-automated human chat still rejected even when basename is unique
        #expect(!AXPrimitives.conversationBodyMatchesMount(
            "Please summarize this README",
            mountCanonical: "/Users/alice/code/castor",
            allConnected: uniqueConnected
        ))
    }

    @Test("Sidebar scroll targets, pinned-safe new conversation detection, and EN/ZH folder access regex")
    func sidebarScrollPinnedDetectionAndFolderAccessNames() {
        let targetsFromZero = AXPrimitives.sidebarScrollTargets(from: 0.0)
        #expect(!targetsFromZero.isEmpty)
        #expect(targetsFromZero.allSatisfy { $0 > 0.0 && $0 <= 1.0 })
        #expect(targetsFromZero.contains(1.0))

        let targetsNearEnd = AXPrimitives.sidebarScrollTargets(from: 0.9)
        #expect(targetsNearEnd.first ?? 0 > 0.9)
        #expect(targetsNearEnd.contains(1.0))
        #expect(targetsNearEnd.contains(0.0)) // wraps back from top toward origPos

        // Pinned chat sits at index 0 cleanly ignored because only selected && !beforeIds.contains matches
        let before: Set<String> = ["pinned_0", "old_1"]
        let afterRows: [(id: String, selected: Bool)] = [
            (id: "pinned_0", selected: false),
            (id: "old_1", selected: false),
            (id: "new_2", selected: true),
        ]
        #expect(AXPrimitives.pickNewConversationId(afterRows, beforeIds: before) == "new_2")

        // Even if a pre-existing chat stays selected, never misidentify it as newly created
        let staleRows: [(id: String, selected: Bool)] = [
            (id: "pinned_0", selected: true),
            (id: "old_1", selected: false),
        ]
        #expect(AXPrimitives.pickNewConversationId(staleRows, beforeIds: before) == nil)

        // Folder access regex EN & ZH
        #expect(AXPrimitives.folderAccessNames("Allow access to castor?") == ["castor"])
        #expect(AXPrimitives.folderAccessNames("Allow access to \"alpha\" and beta?") == ["alpha", "beta"])
        #expect(AXPrimitives.folderAccessNames("允许访问 “castor” 吗？") == ["castor"])
        #expect(AXPrimitives.folderAccessNames("要允许访问 castor 和 repo？") == ["castor", "repo"])
        #expect(AXPrimitives.folderAccessNames("Run shell command ls?") == nil)
    }

    @Test("Permission tier detection maps macOS 27.3+, 27.0-27.2, and <=26 accurately")
    func permissionTierDetection() {
        #expect(AXPrimitives.currentPermissionTier(version: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)) == .macOS27_3Plus)
        #expect(AXPrimitives.currentPermissionTier(version: OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0)) == .macOS27_3Plus)
        #expect(AXPrimitives.currentPermissionTier(version: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)) == .macOS27_0To27_2)
        #expect(AXPrimitives.currentPermissionTier(version: OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)) == .macOS27_0To27_2)
        #expect(AXPrimitives.currentPermissionTier(version: OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0)) == .legacyMacOS26OrEarlier)
    }
}
