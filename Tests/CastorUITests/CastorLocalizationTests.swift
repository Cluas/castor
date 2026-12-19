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
    }
}
