import CastorProtocol
@testable import CastorUI
import Foundation
import Testing

@Suite("CastorLocalization", .serialized)
struct CastorLocalizationTests {
    @Test("AppLanguage and AppLanguagePreference parse English, Chinese, auto, and reject unknown")
    func languageParsing() {
        #expect(AppLanguage.parse("en") == .en)
        #expect(AppLanguage.parse("en_US") == .en)
        #expect(AppLanguage.parse("en-GB") == .en)
        #expect(AppLanguage.parse("zh") == .zhHans)
        #expect(AppLanguage.parse("zh-CN") == .zhHans)
        #expect(AppLanguage.parse("zh_Hans") == .zhHans)
        #expect(AppLanguage.parse("zh-Hans-CN") == .zhHans)
        #expect(AppLanguage.parse("fr") == nil)

        #expect(AppLanguagePreference.parse("auto") == .system)
        #expect(AppLanguagePreference.parse("system") == .system)
        #expect(AppLanguagePreference.parse("en") == .en)
        #expect(AppLanguagePreference.parse("zh-CN") == .zhHans)
        #expect(AppLanguagePreference.parse("ja") == nil)
    }

    @Test("resolveSystemLanguage respects ordered macOS preferredLanguages")
    func resolveSystemLanguageOrder() {
        #expect(CastorLocalization.resolveSystemLanguage(preferredLanguages: ["zh-Hans-CN", "en-US"]) == .zhHans)
        #expect(CastorLocalization.resolveSystemLanguage(preferredLanguages: ["zh_CN", "en"]) == .zhHans)
        #expect(CastorLocalization.resolveSystemLanguage(preferredLanguages: ["en-US", "zh-Hans-CN"]) == .en)
        #expect(CastorLocalization.resolveSystemLanguage(preferredLanguages: ["fr-FR", "zh-Hans"]) == .zhHans)
        #expect(CastorLocalization.resolveSystemLanguage(preferredLanguages: ["fr-FR"]) == .en)
        #expect(CastorLocalization.resolveSystemLanguage(preferredLanguages: []) == .en)
    }

    @Test("Transient language switches UI formatters, tabs, and phase labels without side effects")
    @MainActor
    func transientLanguageSwitching() {
        CastorLocalization.setTransientLanguage(nil)
        defer { CastorLocalization.setTransientLanguage(nil) }

        CastorLocalization.setTransientLanguage(.en)
        #expect(TaskPhase.running.displayLabel == "Running")
        #expect(SlotStatus.idle.displayLabel == "Ready")
        #expect(ConsoleDisplayFormatter.friendlyErrorTitle(.tccDenied) == "Accessibility Permission Needed")
        #expect(ConsoleDisplayFormatter.shortSessionLabel("sidebar.conversation.c_01JCASTOR992") == "Chat #TOR992")
        #expect(ConsoleDurationFormatter.format(seconds: 75) == "1m 15s")
        #expect(ConsoleStore.ConsoleTab.integrations.title == "Integrations")

        CastorLocalization.setTransientLanguage(.zhHans)
        #expect(TaskPhase.running.displayLabel == "执行中")
        #expect(SlotStatus.idle.displayLabel == "就绪")
        #expect(ConsoleDisplayFormatter.friendlyErrorTitle(.tccDenied) == "需要授予辅助功能权限")
        #expect(ConsoleDisplayFormatter.shortSessionLabel("sidebar.conversation.c_01JCASTOR992") == "会话 #TOR992")
        #expect(ConsoleDurationFormatter.format(seconds: 75) == "1分15秒")
        #expect(ConsoleStore.ConsoleTab.integrations.title == "系统集成")

        let missingEvent = TaskEventRecord(
            taskId: "t-1",
            ts: Date(),
            eventType: "phase.failed",
            message: "Conversation c_abc became idle without done.json or result.md after nudge"
        )
        let invalidEvent = TaskEventRecord(
            taskId: "t-1",
            ts: Date(),
            eventType: "phase.failed",
            message: "Conversation c_abc became idle with invalid done.json after nudge: Nonce mismatch"
        )
        #expect(ConsoleDisplayFormatter.friendlyEvent(missingEvent).message.contains("未生成任务结果文件"))
        #expect(ConsoleDisplayFormatter.friendlyEvent(invalidEvent).message.contains("完成回执格式无效（Nonce mismatch）"))

        CastorLocalization.setTransientLanguage(.en)
        #expect(ConsoleDisplayFormatter.friendlyEvent(missingEvent).message.contains("without writing task output files"))
        #expect(ConsoleDisplayFormatter.friendlyEvent(invalidEvent).message.contains("invalid completion receipt (Nonce mismatch)"))
        #expect(SlotStatus.busy.displayLabel == "Running")

        CastorLocalization.setTransientLanguage(.zhHans)
        #expect(SlotStatus.busy.displayLabel == "执行中")
    }

    @Test("ConsoleDisplayFormatter cleans markdown titles and avoids duplicate previews")
    func titleAndPreviewFormatting() {
        let rawPrompt = "## **Fix [API client](https://example.com)** `GET /v1` — (tsk_123)\n- Check `retry` behavior\n- Verify tests"
        let cleaned = ConsoleDisplayFormatter.cleanTitle(rawPrompt)
        #expect(cleaned == "Fix API client GET /v1 — (tsk_123)")

        let preview = ConsoleDisplayFormatter.cleanPreview(summary: nil, briefText: rawPrompt, titleText: cleaned)
        #expect(!preview.contains("Fix API client"))
        #expect(preview.contains("Check retry behavior"))
        #expect(preview.contains("Verify tests"))

        let singleLine = "Summarize README.md"
        #expect(ConsoleDisplayFormatter.cleanPreview(summary: nil, briefText: singleLine, titleText: singleLine).isEmpty)
    }

    @Test("MarkdownBlockParser handles inline pipes in tables and repeated parse cache")
    func markdownTablePipeAndCache() {
        let md = """
        | Column | Expression |
        | :--- | :--- |
        | Test | `a | b` |
        """
        let blocks1 = MarkdownBlockParser.parse(md)
        let blocks2 = MarkdownBlockParser.parse(md)
        #expect(blocks1 == blocks2)
        guard case .table(let headers, let rows) = blocks1.first else {
            Issue.record("Expected parsed table block")
            return
        }
        #expect(headers == ["Column", "Expression"])
        #expect(rows == [["Test", "`a | b`"]])
    }
}
