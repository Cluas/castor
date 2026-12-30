import AppKit
import Foundation
import os
import SwiftUI

public enum AppAppearancePreference: String, CaseIterable, Sendable, Equatable {
    case system = "auto"
    case light = "light"
    case dark = "dark"

    public static func parse(_ raw: String) -> AppAppearancePreference? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "auto", "system", "default":
            return .system
        case "light", "aqua":
            return .light
        case "dark", "darkaqua", "dark_aqua":
            return .dark
        default:
            return nil
        }
    }

    public var title: String {
        switch self {
        case .system: return L("System", zh: "跟随系统")
        case .light: return L("Light", zh: "浅色")
        case .dark: return L("Dark", zh: "深色")
        }
    }

    public var nsAppearanceName: NSAppearance.Name? {
        switch self {
        case .system: return nil
        case .light: return .aqua
        case .dark: return .darkAqua
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public struct CastorColorSpec: Sendable, Equatable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    public var color: Color {
        Color(nsColor: nsColor)
    }
}

public struct ThemePaletteDefinition: Sendable, Equatable {
    public let lightChassis: CastorColorSpec
    public let darkChassis: CastorColorSpec
    public let lightToolbar: CastorColorSpec
    public let darkToolbar: CastorColorSpec
    public let lightSidebarFallback: CastorColorSpec
    public let darkSidebarFallback: CastorColorSpec
    public let lightSidebarTint: CastorColorSpec
    public let darkSidebarTint: CastorColorSpec
    public let lightListCanvas: CastorColorSpec
    public let darkListCanvas: CastorColorSpec
    public let lightDetailCanvas: CastorColorSpec
    public let darkDetailCanvas: CastorColorSpec
    public let lightSubsurface: CastorColorSpec
    public let darkSubsurface: CastorColorSpec
    public let lightElevated: CastorColorSpec
    public let darkElevated: CastorColorSpec
    public let lightGroupedElevated: CastorColorSpec
    public let darkGroupedElevated: CastorColorSpec
    public let lightAccent: CastorColorSpec
    public let darkAccent: CastorColorSpec
    public let lightCtaBackground: CastorColorSpec
    public let darkCtaBackground: CastorColorSpec
    public let lightCtaForeground: CastorColorSpec
    public let darkCtaForeground: CastorColorSpec
}

public enum AppThemePreset: String, CaseIterable, Sendable, Equatable {
    case graphite
    case nordic
    case paper
    case forest
    case violet

    public static func parse(_ raw: String) -> AppThemePreset? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "_")
            .lowercased()
        switch normalized {
        case "graphite", "default", "titanium":
            return .graphite
        case "nordic", "slate", "ocean", "blue":
            return .nordic
        case "paper", "warm", "warm_paper", "sand":
            return .paper
        case "forest", "pine", "pine_mist", "sage", "green":
            return .forest
        case "violet", "twilight", "indigo", "purple":
            return .violet
        default:
            return nil
        }
    }

    public var title: String {
        switch self {
        case .graphite: return L("Obsidian", zh: "黑曜石")
        case .nordic: return L("Nordic", zh: "北欧深蓝")
        case .paper: return L("Warm Paper", zh: "暖纸咖啡")
        case .forest: return L("Pine Mist", zh: "森系松墨")
        case .violet: return L("Twilight", zh: "暮光紫曜")
        }
    }

    public var swatchLight: Color { palette.lightListCanvas.color }
    public var swatchDark: Color { palette.darkDetailCanvas.color }
    public var swatchAccent: Color { palette.darkAccent.color }

    public var palette: ThemePaletteDefinition {
        switch self {
        case .graphite:
            return ThemePaletteDefinition(
                lightChassis: CastorColorSpec(0.953, 0.957, 0.965),
                darkChassis: CastorColorSpec(0.035, 0.035, 0.043),
                lightToolbar: CastorColorSpec(0.976, 0.980, 0.984),
                darkToolbar: CastorColorSpec(0.055, 0.055, 0.063),
                lightSidebarFallback: CastorColorSpec(0.945, 0.949, 0.957),
                darkSidebarFallback: CastorColorSpec(0.067, 0.067, 0.078),
                lightSidebarTint: CastorColorSpec(0.0, 0.0, 0.0, 0.0),
                darkSidebarTint: CastorColorSpec(0.0, 0.0, 0.0, 0.0),
                lightListCanvas: CastorColorSpec(0.961, 0.965, 0.973),
                darkListCanvas: CastorColorSpec(0.067, 0.067, 0.078),   // #111114
                lightDetailCanvas: CastorColorSpec(1.000, 1.000, 1.000),
                darkDetailCanvas: CastorColorSpec(0.043, 0.043, 0.051), // #0B0B0D
                lightSubsurface: CastorColorSpec(0.949, 0.953, 0.961),
                darkSubsurface: CastorColorSpec(0.122, 0.122, 0.145),   // #1F1F25
                lightElevated: CastorColorSpec(0.980, 0.980, 0.988),
                darkElevated: CastorColorSpec(0.090, 0.090, 0.106),     // #17171B
                lightGroupedElevated: CastorColorSpec(0.953, 0.957, 0.969),
                darkGroupedElevated: CastorColorSpec(0.133, 0.133, 0.161),
                lightAccent: CastorColorSpec(0.000, 0.478, 1.000),
                darkAccent: CastorColorSpec(0.039, 0.518, 1.000),
                lightCtaBackground: CastorColorSpec(0.094, 0.094, 0.106),
                darkCtaBackground: CastorColorSpec(0.961, 0.961, 0.969),
                lightCtaForeground: CastorColorSpec(1.000, 1.000, 1.000),
                darkCtaForeground: CastorColorSpec(0.043, 0.043, 0.051)
            )

        case .nordic:
            return ThemePaletteDefinition(
                lightChassis: CastorColorSpec(0.898, 0.929, 0.976),
                darkChassis: CastorColorSpec(0.024, 0.047, 0.090),
                lightToolbar: CastorColorSpec(0.933, 0.957, 0.992),
                darkToolbar: CastorColorSpec(0.043, 0.075, 0.133),
                lightSidebarFallback: CastorColorSpec(0.898, 0.929, 0.976),
                darkSidebarFallback: CastorColorSpec(0.055, 0.098, 0.180),
                lightSidebarTint: CastorColorSpec(0.145, 0.388, 0.922, 0.050),
                darkSidebarTint: CastorColorSpec(0.231, 0.510, 0.965, 0.080),
                lightListCanvas: CastorColorSpec(0.902, 0.933, 0.976),  // #E6EEF9
                darkListCanvas: CastorColorSpec(0.055, 0.098, 0.180),   // #0E192E
                lightDetailCanvas: CastorColorSpec(0.957, 0.973, 1.000), // #F4F8FF
                darkDetailCanvas: CastorColorSpec(0.031, 0.063, 0.118), // #08101E
                lightSubsurface: CastorColorSpec(0.875, 0.914, 0.969),
                darkSubsurface: CastorColorSpec(0.106, 0.173, 0.294),
                lightElevated: CastorColorSpec(0.980, 0.990, 1.000),
                darkElevated: CastorColorSpec(0.078, 0.137, 0.239),     // #14233D
                lightGroupedElevated: CastorColorSpec(0.914, 0.945, 0.988),
                darkGroupedElevated: CastorColorSpec(0.125, 0.204, 0.337),
                lightAccent: CastorColorSpec(0.145, 0.388, 0.922),      // #2563EB
                darkAccent: CastorColorSpec(0.376, 0.647, 0.980),       // #60A5FA
                lightCtaBackground: CastorColorSpec(0.118, 0.227, 0.541),
                darkCtaBackground: CastorColorSpec(0.914, 0.949, 1.000),
                lightCtaForeground: CastorColorSpec(1.000, 1.000, 1.000),
                darkCtaForeground: CastorColorSpec(0.031, 0.063, 0.118)
            )

        case .paper:
            return ThemePaletteDefinition(
                lightChassis: CastorColorSpec(0.929, 0.898, 0.843),
                darkChassis: CastorColorSpec(0.055, 0.043, 0.035),
                lightToolbar: CastorColorSpec(0.957, 0.937, 0.902),
                darkToolbar: CastorColorSpec(0.090, 0.071, 0.055),
                lightSidebarFallback: CastorColorSpec(0.937, 0.910, 0.859),
                darkSidebarFallback: CastorColorSpec(0.106, 0.082, 0.063),
                lightSidebarTint: CastorColorSpec(0.761, 0.427, 0.176, 0.060),
                darkSidebarTint: CastorColorSpec(0.878, 0.545, 0.286, 0.075),
                lightListCanvas: CastorColorSpec(0.937, 0.910, 0.859),  // #EFE8DB
                darkListCanvas: CastorColorSpec(0.106, 0.082, 0.063),   // #1B1510
                lightDetailCanvas: CastorColorSpec(0.980, 0.965, 0.933), // #FAF6EE
                darkDetailCanvas: CastorColorSpec(0.071, 0.055, 0.043), // #120E0B
                lightSubsurface: CastorColorSpec(0.918, 0.882, 0.820),
                darkSubsurface: CastorColorSpec(0.180, 0.141, 0.114),
                lightElevated: CastorColorSpec(0.996, 0.988, 0.969),
                darkElevated: CastorColorSpec(0.145, 0.114, 0.090),     // #251D17
                lightGroupedElevated: CastorColorSpec(0.933, 0.902, 0.847),
                darkGroupedElevated: CastorColorSpec(0.204, 0.161, 0.129),
                lightAccent: CastorColorSpec(0.761, 0.427, 0.176),      // #C26D2D
                darkAccent: CastorColorSpec(0.878, 0.545, 0.286),       // #E08B49
                lightCtaBackground: CastorColorSpec(0.216, 0.161, 0.122),
                darkCtaBackground: CastorColorSpec(0.965, 0.933, 0.882),
                lightCtaForeground: CastorColorSpec(0.996, 0.988, 0.973),
                darkCtaForeground: CastorColorSpec(0.071, 0.055, 0.043)
            )

        case .forest:
            return ThemePaletteDefinition(
                lightChassis: CastorColorSpec(0.882, 0.933, 0.902),
                darkChassis: CastorColorSpec(0.020, 0.051, 0.035),
                lightToolbar: CastorColorSpec(0.925, 0.961, 0.937),
                darkToolbar: CastorColorSpec(0.039, 0.090, 0.067),
                lightSidebarFallback: CastorColorSpec(0.894, 0.941, 0.910),
                darkSidebarFallback: CastorColorSpec(0.051, 0.118, 0.086),
                lightSidebarTint: CastorColorSpec(0.082, 0.502, 0.239, 0.055),
                darkSidebarTint: CastorColorSpec(0.204, 0.827, 0.600, 0.070),
                lightListCanvas: CastorColorSpec(0.894, 0.941, 0.910),  // #E4F0E8
                darkListCanvas: CastorColorSpec(0.051, 0.118, 0.086),   // #0D1E16
                lightDetailCanvas: CastorColorSpec(0.957, 0.980, 0.965), // #F4FAF6
                darkDetailCanvas: CastorColorSpec(0.027, 0.071, 0.051), // #07120D
                lightSubsurface: CastorColorSpec(0.867, 0.925, 0.886),
                darkSubsurface: CastorColorSpec(0.102, 0.208, 0.157),
                lightElevated: CastorColorSpec(0.984, 0.996, 0.988),
                darkElevated: CastorColorSpec(0.075, 0.169, 0.125),     // #132B20
                lightGroupedElevated: CastorColorSpec(0.902, 0.949, 0.918),
                darkGroupedElevated: CastorColorSpec(0.122, 0.243, 0.184),
                lightAccent: CastorColorSpec(0.082, 0.502, 0.239),      // #15803D
                darkAccent: CastorColorSpec(0.204, 0.827, 0.600),       // #34D399
                lightCtaBackground: CastorColorSpec(0.078, 0.278, 0.180),
                darkCtaBackground: CastorColorSpec(0.902, 0.973, 0.933),
                lightCtaForeground: CastorColorSpec(1.000, 1.000, 1.000),
                darkCtaForeground: CastorColorSpec(0.027, 0.071, 0.051)
            )

        case .violet:
            return ThemePaletteDefinition(
                lightChassis: CastorColorSpec(0.914, 0.902, 0.973),
                darkChassis: CastorColorSpec(0.031, 0.027, 0.063),
                lightToolbar: CastorColorSpec(0.949, 0.941, 0.988),
                darkToolbar: CastorColorSpec(0.051, 0.043, 0.098),
                lightSidebarFallback: CastorColorSpec(0.925, 0.914, 0.980),
                darkSidebarFallback: CastorColorSpec(0.071, 0.059, 0.129),
                lightSidebarTint: CastorColorSpec(0.388, 0.357, 1.000, 0.055),
                darkSidebarTint: CastorColorSpec(0.545, 0.522, 1.000, 0.085),
                lightListCanvas: CastorColorSpec(0.925, 0.914, 0.980),  // #ECE9FA
                darkListCanvas: CastorColorSpec(0.071, 0.059, 0.129),   // #120F21
                lightDetailCanvas: CastorColorSpec(0.969, 0.965, 0.996), // #F7F6FE
                darkDetailCanvas: CastorColorSpec(0.043, 0.035, 0.078), // #0B0914
                lightSubsurface: CastorColorSpec(0.902, 0.890, 0.969),
                darkSubsurface: CastorColorSpec(0.137, 0.118, 0.235),
                lightElevated: CastorColorSpec(0.988, 0.988, 1.000),
                darkElevated: CastorColorSpec(0.102, 0.086, 0.180),     // #1A162E
                lightGroupedElevated: CastorColorSpec(0.933, 0.922, 0.984),
                darkGroupedElevated: CastorColorSpec(0.157, 0.137, 0.267),
                lightAccent: CastorColorSpec(0.388, 0.357, 1.000),      // #635BFF
                darkAccent: CastorColorSpec(0.545, 0.522, 1.000),       // #8B85FF
                lightCtaBackground: CastorColorSpec(0.176, 0.157, 0.420),
                darkCtaBackground: CastorColorSpec(0.933, 0.925, 0.996),
                lightCtaForeground: CastorColorSpec(1.000, 1.000, 1.000),
                darkCtaForeground: CastorColorSpec(0.043, 0.035, 0.078)
            )
        }
    }
}

public enum CastorTheme {
    public static let appearanceDefaultsKey = "castor.appAppearance"
    public static let presetDefaultsKey = "castor.appTheme"
    public static let didChangeNotification = Notification.Name("dev.castor.theme.didChange")

    private struct State: Sendable {
        var appearance: AppAppearancePreference
        var preset: AppThemePreset
        var transientAppearance: AppAppearancePreference?
        var transientPreset: AppThemePreset?
    }

    private static let stateLock = OSAllocatedUnfairLock<State>(
        initialState: State(
            appearance: UserDefaults.standard.string(forKey: appearanceDefaultsKey)
                .flatMap(AppAppearancePreference.parse) ?? .system,
            preset: UserDefaults.standard.string(forKey: presetDefaultsKey)
                .flatMap(AppThemePreset.parse) ?? .graphite,
            transientAppearance: nil,
            transientPreset: nil
        )
    )

    public static var appearancePreference: AppAppearancePreference {
        stateLock.withLock { $0.transientAppearance ?? $0.appearance }
    }

    public static var themePreset: AppThemePreset {
        stateLock.withLock { $0.transientPreset ?? $0.preset }
    }

    public static var activePalette: ThemePaletteDefinition {
        themePreset.palette
    }

    public static func setAppearancePreference(_ preference: AppAppearancePreference) {
        UserDefaults.standard.set(preference.rawValue, forKey: appearanceDefaultsKey)
        stateLock.withLock { $0.appearance = preference }
        notifyChange()
    }

    public static func setThemePreset(_ preset: AppThemePreset) {
        UserDefaults.standard.set(preset.rawValue, forKey: presetDefaultsKey)
        stateLock.withLock { $0.preset = preset }
        notifyChange()
    }

    public static func setTransientOverride(
        appearance: AppAppearancePreference? = nil,
        preset: AppThemePreset? = nil
    ) {
        stateLock.withLock {
            $0.transientAppearance = appearance
            $0.transientPreset = preset
        }
    }

    @MainActor
    public static func applyToApplication() {
        guard let app = NSApp else { return }
        if let name = appearancePreference.nsAppearanceName {
            app.appearance = NSAppearance(named: name)
        } else {
            app.appearance = nil
        }
        for window in app.windows {
            if let name = appearancePreference.nsAppearanceName {
                window.appearance = NSAppearance(named: name)
            } else {
                window.appearance = nil
            }
        }
    }

    private static func notifyChange() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }
}
