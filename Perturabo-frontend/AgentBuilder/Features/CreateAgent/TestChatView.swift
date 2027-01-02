import SwiftUI

/// Тестовый чат: те же шаги, что и в обычном запуске, но без последствий.
struct TestChatView: View {
    let editor: DraftEditor
    @Environment(AppModel.self) private var model
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Тест").font(.cardTitle)
                Spacer()
                Text("Ничего не отправляется по-настоящему").font(.caption11).secondaryText()
            }
            .padding(.horizontal, 16).frame(height: 44)
            if model.isSoon(.runs) {
                EmptyState(icon: "text.bubble", title: "Скоро", message: "Здесь можно будет проверить агента до сохранения.")
                    .padding(.horizontal, 24)
                    .frame(maxHeight: .infinity)
            } else if editor.turns.isEmpty {
                EmptyState(icon: "text.bubble", title: "Проверь агента до сохранения",
                           message: editor.phase == .building ? "Чат откроется, когда черновик будет готов." : "Напиши ему что-нибудь и посмотри на каждый шаг.")
                    .padding(.horizontal, 24)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(editor.turns) { TurnView(turn: $0, editor: editor) }
                    }
                    .padding(16)
                }
                .defaultScrollAnchor(.bottom)
            }
            input
        }
    }

    private var input: some View {
        ChatInput(text: $message, isRunning: editor.isTesting, canSend: editor.canTest && !message.allSatisfy(\.isWhitespace),
                  stopTitle: "Остановить тест") {
            editor.test(message)
            message = ""
        } stop: {
            editor.stopTest()
        }
        .padding(16)
        .disabled(editor.phase != .editing || model.isSoon(.runs))
    }
}

private struct TurnView: View {
    let turn: DraftEditor.TestTurn
    let editor: DraftEditor
    @State private var isFixing = false
    @State private var complaint = ""
    @FocusState private var focused: Bool

    var body: some View {
        ChatTurn(message: turn.message, steps: turn.steps) {
            if !isFixing {
                Button("Не так") { isFixing = true; focused = true }.buttonStyle(.secondaryCompact)
            }
        } footer: {
            if isFixing { fix }
            if let error = turn.error {
                ErrorMessage(error: error) { editor.test(turn.message) }
            } else if turn.isRunning {
                WorkingLabel()
            } else if turn.steps.answer == nil {
                Text("Тест остановлен").font(.caption11).secondaryText()
            }
        }
    }

    private var fix: some View {
        HStack(spacing: 8) {
            TextField("Что исправить?", text: $complaint).textFieldStyle(.roundedBorder).focused($focused).onSubmit(send)
            Button("Предложить правку", action: send).buttonStyle(.secondaryCompact)
                .disabled(complaint.allSatisfy(\.isWhitespace) || editor.isProposing)
            Button { isFixing = false } label: { Image(systemName: "xmark") }
                .buttonStyle(AppButtonStyle(kind: .plain, compact: true)).accessibilityLabel("Отменить")
        }
    }

    private func send() {
        guard !complaint.allSatisfy(\.isWhitespace), !editor.isProposing else { return }
        editor.propose(complaint)
        complaint = ""
        isFixing = false
    }
}
