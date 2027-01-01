import SwiftUI

/// Шаг запуска. Раскрывается и показывает вход и результат.
struct RunStepRow: View {
    let step: RunStep
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.quick) { isOpen.toggle() } } label: {
                HStack(spacing: 12) {
                    Image(systemName: step.kind.icon).frame(width: 20).secondaryText()
                    Text(step.title).font(step.kind == .tool ? .code : .bodyText)
                    if step.isDryRun { Text("не отправлено, это тест").font(.caption11).secondaryText() }
                    Spacer()
                    Text(verbatim: details).font(.data).secondaryText()
                    Image(systemName: "chevron.right").font(.caption11).secondaryText().rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? Text("Раскрыто") : Text("Свёрнуто"))
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    block("Вход", step.input)
                    block("Результат", step.output)
                }
                .padding([.horizontal, .bottom], 12)
            }
        }
        .card(padding: 0)
    }

    private var details: String {
        let time = Format.duration(step.duration)
        return step.cost > 0 ? "\(time) · \(Format.money(step.cost))" : time
    }

    private func block(_ title: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption11).secondaryText()
            Text(text).font(.code).textSelection(.enabled)
        }
        .padding(.leading, 32)
    }
}
