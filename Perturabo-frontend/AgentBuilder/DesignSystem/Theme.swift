import SwiftUI

extension Color {
    init(_ c: RGBColor) { self.init(.sRGB, red: c.r / 255, green: c.g / 255, blue: c.b / 255) }
    static let background = Color(RGBColor.background)
    static let card = Color(RGBColor.card)
    static let cardHover = Color(RGBColor.cardHover)
    static let textPrimary = Color(RGBColor(r: 245, g: 245, b: 247))
    static let textSecondary = Color(RGBColor(r: 161, g: 161, b: 170))
}

/// Три голоса одной семьи San Francisco, поэтому кириллица и латиница совпадают по характеру:
/// - широкий SF Pro: заголовки и большие числа, прямые и техничные, как дорожки на мозге;
/// - обычный SF Pro: всё, что читают;
/// - SF Mono: данные машины: шаги, время, стоимость, JQL.
extension Font {
    static let hero = Font.system(size: 34, weight: .bold).width(.expanded)
    static let screenTitle = Font.system(size: 22, weight: .semibold).width(.expanded)
    static let formTitle = Font.system(size: 16, weight: .semibold).width(.expanded)
    static let number = Font.system(size: 26, weight: .semibold).width(.expanded).monospacedDigit()
    static let cardTitle = Font.system(size: 15, weight: .semibold)
    static let taskText = Font.system(size: 15)
    static let bodyText = Font.system(size: 13)
    static let button = Font.system(size: 13, weight: .medium)
    static let primaryButton = Font.system(size: 13, weight: .semibold)
    static let label = Font.system(size: 11, weight: .medium)
    static let caption11 = Font.system(size: 11)
    static let code = Font.system(size: 12, design: .monospaced)
    static let data = Font.system(size: 11, design: .monospaced)
}

enum Metrics {
    static let cardPadding: CGFloat = 16
    static let cardGap: CGFloat = 12
    static let windowEdge: CGFloat = 24
    static let cardRadius: CGFloat = 14
    static let buttonRadius: CGFloat = 10
    static let topBarHeight: CGFloat = 42
}

extension Animation {
    static let quick = Animation.easeOut(duration: 0.18)
}

private struct AccentKey: EnvironmentKey { static let defaultValue = RGBColor.defaultAccent }

extension EnvironmentValues {
    /// Выбранный пользователем цвет. Оттенки берутся из него: `accent.text`, `accent.hover` и так далее.
    var accent: RGBColor {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

// MARK: - Карточка

private struct CardModifier: ViewModifier {
    var hovered: Bool
    var highlighted: Bool
    var padding: CGFloat
    @Environment(\.accent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(hovered ? Color.cardHover : .card, in: .rect(cornerRadius: Metrics.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.cardRadius)
                    .strokeBorder(highlighted ? Color(accent.text) : .white.opacity(contrast == .increased ? 0.35 : 0.08))
            }
            .animation(.quick, value: hovered)
    }
}

extension View {
    func card(hovered: Bool = false, highlighted: Bool = false, padding: CGFloat = Metrics.cardPadding) -> some View {
        modifier(CardModifier(hovered: hovered, highlighted: highlighted, padding: padding))
    }

    /// Второстепенный текст. При «Увеличить контраст» становится светлее.
    func secondaryText() -> some View { modifier(SecondaryText()) }
}

private struct SecondaryText: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.foregroundStyle(contrast == .increased ? Color.textPrimary.opacity(0.9) : .textSecondary)
    }
}
