import SwiftUI

/// Обычный вид, наведение, нажатие, фокус с клавиатуры и неактивный вид в одном месте.
struct AppButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, plain }
    var kind: Kind
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, compact: compact)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let compact: Bool
        @State private var hovered = false
        @Environment(\.accent) private var accent
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused

        @Environment(\.colorSchemeContrast) private var contrast

        private var active: Bool { hovered && enabled }

        var body: some View {
            configuration.label
                .font(kind == .primary ? .primaryButton : .button)
                .lineLimit(1)
                .padding(.horizontal, compact ? 12 : 16)
                .frame(height: compact ? 28 : 36)
                .foregroundStyle(foreground)
                .background(background, in: .rect(cornerRadius: Metrics.buttonRadius))
                .overlay {
                    if kind == .secondary {
                        RoundedRectangle(cornerRadius: Metrics.buttonRadius).strokeBorder(.white.opacity(contrast == .increased ? 0.45 : active ? 0.22 : 0.12))
                    }
                }
                .focusRing(focused, radius: Metrics.buttonRadius)
                // Свечение только у главной кнопки.
                .shadow(color: Color(accent).opacity(kind == .primary && enabled ? (active ? 0.6 : 0.45) : 0), radius: active ? 16 : 11)
                .pressScale(configuration.isPressed ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.4)
                .contentShape(.rect)
                .onHover { hovered = $0 }
                .animation(.quick, value: hovered)
                .animation(.quick, value: configuration.isPressed)
        }

        private var foreground: Color {
            switch kind {
            case .primary: Color(active ? accent.hover.onAccent : accent.onAccent)
            case .secondary: .textPrimary
            case .plain: active ? .textPrimary : .textSecondary
            }
        }

        private var background: Color {
            switch kind {
            case .primary: Color(active ? accent.hover : accent)
            case .secondary: active ? .cardHover : .card
            case .plain: active ? .white.opacity(0.06) : .clear
            }
        }
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static var primary: AppButtonStyle { .init(kind: .primary) }
    static var secondary: AppButtonStyle { .init(kind: .secondary) }
    static var quiet: AppButtonStyle { .init(kind: .plain) }
    static var primaryCompact: AppButtonStyle { .init(kind: .primary, compact: true) }
    static var secondaryCompact: AppButtonStyle { .init(kind: .secondary, compact: true) }
}

/// Карточка, на которую можно нажать.
struct CardButtonStyle: ButtonStyle {
    var highlighted = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, highlighted: highlighted) }

    private struct Face: View {
        let configuration: Configuration
        let highlighted: Bool
        @State private var hovered = false
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .card(hovered: hovered && enabled, highlighted: highlighted)
                .focusRing(focused, radius: Metrics.cardRadius)
                .pressScale(configuration.isPressed ? 0.985 : 1)
                .contentShape(.rect(cornerRadius: Metrics.cardRadius))
                .onHover { hovered = $0 }
                .animation(.quick, value: configuration.isPressed)
        }
    }
}

extension View {
    func focusRing(_ visible: Bool, radius: CGFloat) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: radius + 3)
                .strokeBorder(Color.textPrimary.opacity(visible ? 0.9 : 0), lineWidth: 2)
                .padding(-4)
                .allowsHitTesting(false)
        }
        .focusEffectDisabled()
    }
}
