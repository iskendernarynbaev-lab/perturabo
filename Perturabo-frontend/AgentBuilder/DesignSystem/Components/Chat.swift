import SwiftUI

/// Сообщение пользователя, шаги агента и его ответ. Одинаково в тесте и в обычном чате.
struct ChatTurn<Trailing: View, Footer: View>: View {
    let message: String
    let steps: [RunStep]
    /// Справа от итогов ответа.
    @ViewBuilder var trailing: Trailing
    /// Под ходом: ошибка, ожидание, форма.
    @ViewBuilder var footer: Footer
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(accent.brainAccent).opacity(0.14), in: .rect(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("Ты: \(message)")
            ForEach(steps.work) { RunStepRow(step: $0) }
            if let answer = steps.answer {
                Text(answer.output).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(padding: 12)
                HStack {
                    Text("Шагов: \(steps.count) · \(Format.duration(steps.totalDuration)) · \(Format.money(steps.totalCost))")
                        .font(.data).secondaryText()
                    Spacer()
                    trailing
                }
            }
            footer
        }
        .animation(.easeOut(duration: 0.2), value: steps.count)
    }
}

/// Пока агент работает, на месте «Отправить» стоит «Стоп».
struct ChatInput: View {
    @Binding var text: String
    let isRunning: Bool
    let canSend: Bool
    let stopTitle: LocalizedStringKey
    let send: () -> Void
    let stop: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Напиши агенту…", text: $text, prompt: Text("Напиши агенту…").foregroundStyle(Color.textSecondary), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit { if canSend { send() } }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.card, in: .rect(cornerRadius: Metrics.buttonRadius))
                .overlay { RoundedRectangle(cornerRadius: Metrics.buttonRadius).strokeBorder(.white.opacity(focused ? 0.3 : 0.1)) }
            if isRunning {
                Button(action: stop) { Image(systemName: "stop.fill") }
                    .buttonStyle(.secondaryCompact).accessibilityLabel(stopTitle).help(stopTitle)
            } else {
                Button(action: send) { Image(systemName: "arrow.up") }
                    .buttonStyle(.primaryCompact)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSend)
                    .accessibilityLabel("Отправить").help("Отправить (⌘↩)")
            }
        }
    }
}

struct WorkingLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Работает…").font(.caption11).secondaryText()
        }
    }
}
