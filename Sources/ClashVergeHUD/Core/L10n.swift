import Foundation

/// Lightweight, zero-dependency runtime localization engine (English + Simplified Chinese).
/// Follows macOS system language by default and updates immediately when toggled in Settings.
enum L10n {
    private final class Storage: @unchecked Sendable {
        private let lock = NSLock()
        private var _overrideLanguage: AppLanguage = .system

        var language: AppLanguage {
            get {
                lock.lock()
                defer { lock.unlock() }
                return _overrideLanguage
            }
            set {
                lock.lock()
                _overrideLanguage = newValue
                lock.unlock()
            }
        }
    }

    private static let storage = Storage()

    static var language: AppLanguage {
        get { storage.language }
        set { storage.language = newValue }
    }

    static var isChinese: Bool {
        switch language {
        case .en:
            return false
        case .zhHans:
            return true
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh")
        }
    }

    @inline(__always)
    static func t(_ en: String, _ zh: String) -> String {
        isChinese ? zh : en
    }

    static func regionName(_ region: ProxyRegion) -> String {
        isChinese ? region.shortNameZH : region.shortNameEN
    }

    static func languageOptionLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .system: return t("System", "跟随系统")
        case .en: return "English"
        case .zhHans: return "简体中文"
        }
    }
}
