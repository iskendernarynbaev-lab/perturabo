import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, ru, en
    var id: Self { self }
}

/// Язык интерфейса. Меняется сразу, без перезапуска.
enum Localization {
    /// Код языка: «ru» или «en».
    private(set) static var code = "ru"
    private(set) static var bundle = Bundle.main

    static func use(_ language: AppLanguage) {
        switch language {
        case .ru, .en: code = language.rawValue
        case .system: code = Locale.preferredLanguages.lazy.map { $0.prefix(2) }.first { ["ru", "en"].contains($0) }.map(String.init) ?? "en"
        }
        bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }
}

/// Строка из каталога на выбранном языке. Для мест, куда SwiftUI не передаёт язык сам: модели, меню, окна подтверждения.
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: Localization.bundle, locale: Format.locale)
}
