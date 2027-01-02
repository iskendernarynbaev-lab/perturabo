import SwiftUI

/// Создание агента поверх всего окна: сначала описание задачи, потом черновик.
struct CreateAgentView: View {
    @Bindable var editor: DraftEditor
    @Environment(AppModel.self) private var model
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if editor.phase == .describing {
                DescribeTaskView(editor: editor).transition(.opacity)
            } else {
                DraftView(editor: editor).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.background)
        .animation(.easeOut(duration: 0.2), value: editor.phase == .describing)
        .task(id: model.revision) { await editor.loadContext() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { model.closeEditor() } label: { Label("Назад", systemImage: "chevron.left") }
                .buttonStyle(AppButtonStyle(kind: .plain, compact: true))
            if editor.phase != .describing {
                TextField("Имя агента", text: editor.binding(.name, \.name), prompt: Text("Имя агента").foregroundStyle(Color.textSecondary))
                    .textFieldStyle(.plain)
                    .font(.cardTitle)
                    .frame(maxWidth: 320)
                    .disabled(editor.phase == .building)
                StatusBadge(status: .draft)
                Text(saveText).font(.caption11).secondaryText()
            }
            Spacer()
            if editor.phase == .editing {
                Button { isConfirmingDelete = true } label: { Image(systemName: "trash") }
                    .buttonStyle(AppButtonStyle(kind: .plain, compact: true))
                    .accessibilityLabel("Удалить черновик").help("Удалить черновик")
                Button("Сохранить") { model.finishEditor() }
                    .buttonStyle(.primaryCompact)
                    .disabled(!editor.canSave)
                    .keyboardShortcut("s")
                    .help(editor.canSave ? "Сохранить агента" : "Нужны имя и инструкции")
            }
        }
        // Слева место для кнопок окна.
        .padding(.leading, 84)
        .padding(.trailing, Metrics.windowEdge)
        .frame(height: 48)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
        .confirmationDialog(L("Удалить черновик?"), isPresented: $isConfirmingDelete) {
            Button(L("Удалить"), role: .destructive) { model.deleteDraft() }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            Text(verbatim: L("Вернуть его будет нельзя."))
        }
    }

    private var saveText: LocalizedStringKey {
        switch editor.saveStatus {
        case .untouched: ""
        case .saving: "Сохраняю…"
        case .saved: "Черновик сохранён"
        case .failed: "Не удалось сохранить черновик"
        }
    }
}

extension DraftEditor {
    /// Связь поля ввода с агентом: правка сразу помечается как ручная.
    func binding<T>(_ field: AgentField, _ path: WritableKeyPath<Agent, T>) -> Binding<T> {
        Binding(get: { self.draft.agent[keyPath: path] }, set: { value in self.edit(field) { $0[keyPath: path] = value } })
    }
}

// MARK: - Описание задачи

private struct DescribeTaskView: View {
    @Bindable var editor: DraftEditor
    @Environment(AppModel.self) private var model

    private let examples = [
        L("Каждое утро присылай в Telegram сводку моих задач из Jira"),
        L("Отвечай на вопросы о нашем продукте коротко и по делу"),
        L("Помогай писать вежливые ответы на письма клиентов"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Что должен делать агент?").font(.screenTitle).accessibilityAddTraits(.isHeader)
                TaskField(prompt: "Опиши задачу своими словами", text: $editor.taskText, startsFocused: true) { if !model.isSoon(.building) { editor.build() } }
                HStack(spacing: 12) {
                    Button("Собрать черновик") { editor.build() }
                        .buttonStyle(.primary)
                        .disabled(!editor.canBuild || model.isSoon(.building))
                        .keyboardShortcut(.return, modifiers: .command)
                    IfReady(.building) {}
                    Spacer()
                    Button("Выбрать шаблон") { model.go(.templates) }.buttonStyle(.quiet)
                    Button("Заполнить вручную") { editor.fillManually() }.buttonStyle(.quiet)
                }
                if let error = editor.buildError {
                    ErrorMessage(error: error) { editor.build() }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Например").font(.caption11).secondaryText()
                    ForEach(examples, id: \.self) { example in
                        Button { editor.taskText = example } label: {
                            HStack {
                                Text(example)
                                Spacer()
                                Image(systemName: "arrow.up.left").font(.caption11).secondaryText().accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(CardButtonStyle())
                    }
                }
                .padding(.top, 8)
            }
            .frame(width: 640)
            .padding(.vertical, 64)
            .frame(maxWidth: .infinity)
        }
    }
}
