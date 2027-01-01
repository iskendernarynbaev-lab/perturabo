import Foundation

/// Настройки вида между запусками.
enum Preferences {
    private static var store: UserDefaults { .standard }

    static var accent: RGBColor {
        get { store.string(forKey: "accentHex").flatMap(RGBColor.init(hex:)) ?? .defaultAccent }
        set { store.set(newValue.hex, forKey: "accentHex") }
    }

    static var quality: BrainQuality {
        get { store.string(forKey: "brainQuality").flatMap(BrainQuality.init) ?? .auto }
        set { store.set(newValue.rawValue, forKey: "brainQuality") }
    }

    static var language: AppLanguage {
        get { store.string(forKey: "language").flatMap(AppLanguage.init) ?? .system }
        set {
            store.set(newValue.rawValue, forKey: "language")
            // Системные пункты меню и окна macOS берут язык отсюда при следующем запуске.
            if newValue == .system { store.removeObject(forKey: "AppleLanguages") } else { store.set([newValue.rawValue], forKey: "AppleLanguages") }
        }
    }

    /// Закрытое окно не останавливает агентов: приложение остаётся в строке меню.
    static var keepsRunning: Bool {
        get { store.object(forKey: "keepsRunning") as? Bool ?? true }
        set { store.set(newValue, forKey: "keepsRunning") }
    }

    /// Лимиты, с которыми создаются новые агенты.
    static var limits: RunLimits {
        get { store.data(forKey: "defaultLimits").flatMap { try? JSONDecoder().decode(RunLimits.self, from: $0) }?.clamped ?? RunLimits() }
        set { store.set(try? JSONEncoder().encode(newValue), forKey: "defaultLimits") }
    }

    static var followsCursor: Bool {
        get { store.object(forKey: "brainFollowsCursor") as? Bool ?? true }
        set { store.set(newValue, forKey: "brainFollowsCursor") }
    }
}
