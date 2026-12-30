import CastorProtocol
@testable import CastorUI
import Foundation
import Testing

@Suite("CastorTheme", .serialized)
struct CastorThemeTests {
    @Test("AppAppearancePreference and AppThemePreset parse canonical names, aliases, and reject unknown")
    func parsing() {
        #expect(AppAppearancePreference.parse("auto") == .system)
        #expect(AppAppearancePreference.parse("system") == .system)
        #expect(AppAppearancePreference.parse("light") == .light)
        #expect(AppAppearancePreference.parse("Dark") == .dark)
        #expect(AppAppearancePreference.parse("unknown") == nil)

        #expect(AppThemePreset.parse("graphite") == .graphite)
        #expect(AppThemePreset.parse("nordic") == .nordic)
        #expect(AppThemePreset.parse("warm-paper") == .paper)
        #expect(AppThemePreset.parse("pine_mist") == .forest)
        #expect(AppThemePreset.parse("twilight") == .violet)
        #expect(AppThemePreset.parse("neon-rainbow") == nil)
    }

    @Test("Transient overrides update activePalette cleanly without mutating saved preferences")
    func transientOverrides() {
        CastorTheme.setTransientOverride(appearance: nil, preset: nil)
        defer { CastorTheme.setTransientOverride(appearance: nil, preset: nil) }

        let basePreset = CastorTheme.themePreset
        CastorTheme.setTransientOverride(appearance: .dark, preset: .paper)
        #expect(CastorTheme.appearancePreference == .dark)
        #expect(CastorTheme.themePreset == .paper)
        #expect(CastorTheme.activePalette == AppThemePreset.paper.palette)

        CastorTheme.setTransientOverride(appearance: nil, preset: nil)
        #expect(CastorTheme.themePreset == basePreset)
    }

    @Test("Persists theme and appearance choices to UserDefaults cleanly")
    func preferencePersistence() {
        let prevAppearance = UserDefaults.standard.object(forKey: CastorTheme.appearanceDefaultsKey)
        let prevPreset = UserDefaults.standard.object(forKey: CastorTheme.presetDefaultsKey)
        defer {
            if let prevAppearance {
                UserDefaults.standard.set(prevAppearance, forKey: CastorTheme.appearanceDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: CastorTheme.appearanceDefaultsKey)
            }
            if let prevPreset {
                UserDefaults.standard.set(prevPreset, forKey: CastorTheme.presetDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: CastorTheme.presetDefaultsKey)
            }
            if let restoredAp = (prevAppearance as? String).flatMap(AppAppearancePreference.parse) {
                CastorTheme.setAppearancePreference(restoredAp)
            } else {
                CastorTheme.setAppearancePreference(.system)
            }
            if let restoredPreset = (prevPreset as? String).flatMap(AppThemePreset.parse) {
                CastorTheme.setThemePreset(restoredPreset)
            } else {
                CastorTheme.setThemePreset(.graphite)
            }
        }

        CastorTheme.setAppearancePreference(.light)
        CastorTheme.setThemePreset(.violet)

        #expect(CastorTheme.appearancePreference == .light)
        #expect(CastorTheme.themePreset == .violet)
        #expect(UserDefaults.standard.string(forKey: CastorTheme.appearanceDefaultsKey) == "light")
        #expect(UserDefaults.standard.string(forKey: CastorTheme.presetDefaultsKey) == "violet")
    }
}
