import Ferret9Core
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zh
    case en

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统 / System"
        case .zh: return "简体中文"
        case .en: return "English"
        }
    }

    var shortLabel: String {
        switch self {
        case .system: return isEnglish ? "Auto (EN)" : "自动 (中文)"
        case .zh: return "中文"
        case .en: return "EN"
        }
    }

    var isEnglish: Bool {
        switch self {
        case .zh: return false
        case .en: return true
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return !preferred.hasPrefix("zh")
        }
    }
}

func L(_ zh: String, _ en: String, en isEnglish: Bool) -> String {
    isEnglish ? en : zh
}
