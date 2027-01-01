import SwiftUI

/// Появление со сдвигом. При «Уменьшить движение» остаётся только прозрачность.
private struct Appearing: ViewModifier {
    let movement: AnyTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .opacity.combined(with: movement))
    }
}

private struct PressScale: ViewModifier {
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View { content.scaleEffect(reduceMotion ? 1 : scale) }
}

/// Плавная смена экрана. Старый и новый лежат друг на друге, поэтому вёрстка не прыгает.
struct FadeSwitch<Key: Hashable, Content: View>: View {
    let key: Key
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: .top) { content.id(key).transition(.opacity) }
            .animation(.quick, value: key)
    }
}

extension View {
    func appears(from edge: Edge) -> some View { modifier(Appearing(movement: .move(edge: edge))) }
    func appears(rising y: CGFloat) -> some View { modifier(Appearing(movement: .offset(y: y))) }
    func pressScale(_ scale: CGFloat) -> some View { modifier(PressScale(scale: scale)) }
    /// Выпадающие списки пишут цветом акцента: берём оттенок, который читается на их подложке.
    func readableMenu() -> some View { modifier(ReadableMenu()) }
}

private struct ReadableMenu: ViewModifier {
    @Environment(\.accent) private var accent
    func body(content: Content) -> some View { content.tint(Color(accent.onSoft)) }
}
