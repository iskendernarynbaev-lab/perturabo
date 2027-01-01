import SwiftUI

/// Вкладка или фильтр: выбранный вариант подсвечен акцентом.
struct TabButton: View {
    let title: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(TabButtonStyle(isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct TabButtonStyle: ButtonStyle {
    let isSelected: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isSelected: isSelected) }

    private struct Face: View {
        let configuration: Configuration
        let isSelected: Bool
        @State private var hovered = false
        @Environment(\.accent) private var accent
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .font(.button)
                .foregroundStyle(isSelected || hovered ? Color.textPrimary : .textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(isSelected ? Color(accent.brainAccent).opacity(0.14) : .white.opacity(hovered ? 0.06 : 0),
                            in: .rect(cornerRadius: Metrics.buttonRadius))
                .focusRing(focused, radius: Metrics.buttonRadius)
                .contentShape(.rect)
                .onHover { hovered = $0 }
                .animation(.quick, value: hovered)
        }
    }
}
