import Foundation
import os

public enum AppLanguage: String, CaseIterable, Sendable, Equatable {
    case en = "en"
    case zhHans = "zh-Hans"

    public static func parse(_ raw: String) -> AppLanguage? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        switch normalized {
        case "en", "en-us", "en-gb", "english":
            return .en
        case "zh", "zh-cn", "zh-hans", "zh-hans-cn", "zh-sg", "chinese":
            return .zhHans
        default:
            return nil
        }
    }
}

public enum AppLanguagePreference: String, CaseIterable, Sendable, Equatable {
    case system = "auto"
    case en = "en"
    case zhHans = "zh-Hans"

    public static func parse(_ raw: String) -> AppLanguagePreference? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        switch normalized {
        case "auto", "system", "default":
            return .system
        default:
            return AppLanguage.parse(normalized).map {
                switch $0 {
                case .en: return .en
                case .zhHans: return .zhHans
                }
            }
        }
    }

    public var resolvedLanguage: AppLanguage? {
        switch self {
        case .system: return nil
        case .en: return .en
        case .zhHans: return .zhHans
        }
    }
}

public enum CastorLocalization {
    public static let defaultsKey = "castor.appLanguage"
    public static let didChangeNotification = Notification.Name("dev.castor.localization.didChange")

    private struct State: Sendable {
        var preference: AppLanguagePreference
        var transientOverride: AppLanguage?
        var cachedSystemLanguage: AppLanguage
        var observingLocale: Bool
    }

    private static let stateLock = OSAllocatedUnfairLock<State>(
        initialState: State(
            preference: UserDefaults.standard.string(forKey: defaultsKey)
                .flatMap(AppLanguagePreference.parse) ?? .system,
            transientOverride: nil,
            cachedSystemLanguage: resolveSystemLanguage(preferredLanguages: Locale.preferredLanguages),
            observingLocale: false
        )
    )

    private static func ensureLocaleObserver() {
        let shouldRegister = stateLock.withLock { state -> Bool in
            if state.observingLocale { return false }
            state.observingLocale = true
            return true
        }
        guard shouldRegister else { return }
        NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            let resolved = resolveSystemLanguage(preferredLanguages: Locale.preferredLanguages)
            stateLock.withLock { state in
                state.cachedSystemLanguage = resolved
            }
            notifyChange()
        }
    }

    public static var language: AppLanguage {
        ensureLocaleObserver()
        let state = stateLock.withLock { $0 }
        if let transient = state.transientOverride {
            return transient
        }
        if let envRaw = ProcessInfo.processInfo.environment["CASTOR_LANG"],
           let envLang = AppLanguage.parse(envRaw) {
            return envLang
        }
        switch state.preference {
        case .en:
            return .en
        case .zhHans:
            return .zhHans
        case .system:
            return state.cachedSystemLanguage
        }
    }

    public static var preference: AppLanguagePreference {
        stateLock.withLock { $0.preference }
    }

    public static func setPreference(_ newPreference: AppLanguagePreference) {
        UserDefaults.standard.set(newPreference.rawValue, forKey: defaultsKey)
        stateLock.withLock { state in
            state.transientOverride = nil
            state.preference = newPreference
        }
        notifyChange()
    }

    public static func setTransientLanguage(_ lang: AppLanguage?) {
        stateLock.withLock { state in
            state.transientOverride = lang
        }
        notifyChange()
    }

    public static func resolveSystemLanguage(preferredLanguages: [String]) -> AppLanguage {
        for raw in preferredLanguages {
            let normalized = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_", with: "-")
                .lowercased()
            if normalized.hasPrefix("zh") {
                return .zhHans
            }
            if normalized.hasPrefix("en") {
                return .en
            }
        }
        return .en
    }

    private static func notifyChange() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: didChangeNotification, object: nil)
            }
        }
    }
}

@inline(__always)
internal func L(_ en: String, zh: String) -> String {
    CastorLocalization.language == .zhHans ? zh : en
}
