import SwiftUI

struct DraftView: View {
    let editor: DraftEditor
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: Metrics.cardGap) {
                        if !editor.isDraft { NameCard(editor: editor) }
                        TaskCard(editor: editor)
                        ForEach(AgentField.allCases.filter { $0 != .name && editor.ready.contains($0) }, id: \.self) { field in
                            card(field)
                                .appears(rising: 12)
                        }
                        if editor.phase == .building { progress }
                    }
                    .padding(Metrics.windowEdge)
                    .animation(.easeOut(duration: 0.25), value: editor.ready)
                }
                .frame(maxWidth: .infinity)
                Rectangle().fill(.white.opacity(0.06)).frame(width: 1)
                TestChatView(editor: editor).frame(width: 420)
            }
            if editor.phase == .editing, !model.isSoon(.building) { EditBar(editor: editor) }
        }
    }

    @ViewBuilder private func card(_ field: AgentField) -> some View {
        switch field {
        case .name: EmptyView()
        case .instructions: InstructionsCard(editor: editor)
        case .tools: ToolsCard(editor: editor)
        case .trigger: TriggerCard(editor: editor)
        case .model: ModelCard(editor: editor)
        case .limits: LimitsCard(editor: editor)
        }
    }

    private var progress: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Собираю черновик…").secondaryText()
            Spacer()
            Button("Отменить") { editor.cancelBuild() }.buttonStyle(.secondaryCompact)
        }
        .card(padding: 12)
    }
}

// MARK: - Карточки

/// Заголовок, краткий вид, правка и догадки: одинаковы у всех полей.
private struct FieldCard<Summary: View, Form: View>: View {
    let field: AgentField
    let editor: DraftEditor
    @ViewBuilder var summary: Summary
    @ViewBuilder var form: Form

    private var isOpen: Bool { editor.expanded.contains(field) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(field.title).font(.cardTitle)
                Spacer()
                if editor.phase == .editing {
                    Button(isOpen ? "Готово" : "Изменить") {
                        withAnimation(.quick) { if isOpen { editor.expanded.remove(field) } else { editor.expanded.insert(field) } }
                    }
                    .buttonStyle(AppButtonStyle(kind: .plain, compact: true))
                    .accessibilityLabel("\(isOpen ? L("Готово") : L("Изменить")): \(field.title)")
                }
            }
            .frame(height: 24)
            if isOpen { form } else { summary }
            GuessRows(field: field, editor: editor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct GuessRows: View {
    let field: AgentField
    let editor: DraftEditor
    @Environment(\.accent) private var accent

    var body: some View {
        if editor.phase == .editing {
            ForEach(editor.draft.guesses.filter { $0.field == field }) { guess in
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars").foregroundStyle(Color(accent.text)).accessibilityHidden(true)
                    Text("Предположил: \(guess.text)")
                    Spacer()
                    Button("Оставить") { withAnimation(.quick) { editor.keep(guess) } }.buttonStyle(.secondaryCompact)
                    Button("Изменить") { withAnimation(.quick) { editor.change(guess) } }.buttonStyle(.secondaryCompact)
                }
                .padding(10)
                .background(Color(accent.brainAccent).opacity(0.10), in: .rect(cornerRadius: Metrics.buttonRadius))
            }
        }
    }
}

/// У черновика имя в заголовке окна, у готового агента здесь.
private struct NameCard: View {
    let editor: DraftEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Имя").font(.cardTitle).frame(height: 24)
            TextField("Имя агента", text: editor.binding(.name, \.name), prompt: Text("Имя агента").foregroundStyle(Color.textSecondary))
                .textFieldStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct TaskCard: View {
    let editor: DraftEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Задача").font(.cardTitle).frame(height: 24)
            TextField("Что должен делать агент?",
                      text: Binding(get: { editor.draft.agent.task }, set: { new in editor.editOther { $0.task = new } }),
                      prompt: Text("Что должен делать агент?").foregroundStyle(Color.textSecondary), axis: .vertical)
                .textFieldStyle(.plain)
                .disabled(editor.phase == .building)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct InstructionsCard: View {
    let editor: DraftEditor

    var body: some View {
        FieldCard(field: .instructions, editor: editor) {
            if editor.draft.agent.instructions.isEmpty {
                Text("Инструкций пока нет").secondaryText()
            } else {
                Text(editor.draft.agent.instructions).textSelection(.enabled)
            }
        } form: {
            TextEditor(text: editor.binding(.instructions, \.instructions))
                .font(.bodyText)
                .scrollContentBackground(.hidden)
                .frame(height: 160)
                .padding(8)
                .background(Color.background, in: .rect(cornerRadius: Metrics.buttonRadius))
                .accessibilityLabel("Инструкции")
        }
    }
}

private struct ToolsCard: View {
    let editor: DraftEditor
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Инструменты").font(.cardTitle)
                Spacer()
                if editor.phase == .editing, !editor.unusedTools.isEmpty {
                    Menu("Добавить") {
                        ForEach(editor.unusedTools) { tool in
                            Button(tool.title) { editor.edit(.tools) { $0.tools.append(tool) } }
                        }
                    }
                    .fixedSize()
                }
            }
            .frame(height: 24)
            if editor.draft.agent.tools.isEmpty {
                Text("Без инструментов: агент только отвечает в чате").secondaryText()
            }
            ForEach(editor.draft.agent.tools) { tool in
                HStack(spacing: 4) {
                    ToolRow(tool: binding(tool), isConnected: !isMissing(tool)) { if let service = tool.service { model.connect(service) } }
                    Button { editor.edit(.tools) { $0.tools.removeAll { $0.id == tool.id } } } label: { Image(systemName: "xmark") }
                        .buttonStyle(AppButtonStyle(kind: .plain, compact: true))
                        .accessibilityLabel("Убрать: \(tool.title)").help("Убрать")
                }
                if tool.name == "jira.search" { JiraScopeRow(jql: jql(tool)) }
            }
            if !editor.draft.missing.isEmpty, editor.phase == .editing {
                Text("Сохранить агента можно и сейчас, но запустить получится после подключения.").font(.caption11).secondaryText()
            }
        }
        .disabled(editor.phase == .building)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func isMissing(_ tool: AgentTool) -> Bool { tool.service.map(editor.draft.missing.contains) ?? false }

    private func jql(_ tool: AgentTool) -> Binding<String> {
        let tool = binding(tool)
        return Binding(get: { tool.wrappedValue.parameters["jql"] ?? JiraScope.mine.jql }, set: { tool.wrappedValue.parameters["jql"] = $0 })
    }

    private func binding(_ tool: AgentTool) -> Binding<AgentTool> {
        Binding(get: { editor.draft.agent.tools.first { $0.id == tool.id } ?? tool }, set: { new in
            editor.edit(.tools) { agent in
                if let i = agent.tools.firstIndex(where: { $0.id == tool.id }) { agent.tools[i] = new }
            }
        })
    }
}

/// Какие задачи Jira попадут в сводку.
private struct JiraScopeRow: View {
    @Binding var jql: String
    private enum Mode { case mine, project, custom }
    @State private var mode = Mode.mine
    @State private var project = ""

    var body: some View {
        HStack(spacing: 8) {
            Text("Задачи").secondaryText()
            Picker("Задачи", selection: $mode) {
                Text("Назначенные мне").tag(Mode.mine)
                Text("Из проекта").tag(Mode.project)
                Text(verbatim: "JQL").tag(Mode.custom)
            }
            .labelsHidden().readableMenu().fixedSize()
            switch mode {
            case .mine: EmptyView()
            case .project: TextField("Ключ проекта", text: $project, prompt: Text(verbatim: "ABC")).inputField().frame(maxWidth: 140)
            case .custom: TextField("Запрос JQL", text: $jql).font(.code).inputField()
            }
        }
        .padding(.leading, 32)
        .onAppear(perform: read)
        .onChange(of: mode) { write() }
        .onChange(of: project) { write() }
        .onChange(of: jql) { if mode != .custom, jql != written { read() } }
    }

    /// Пустой ключ проекта ещё не запрос: до ввода остаётся прежнее значение.
    private var written: String {
        switch mode {
        case .mine: JiraScope.mine.jql
        case .project: project.trimmingCharacters(in: .whitespaces).isEmpty ? jql : JiraScope.project(project.trimmingCharacters(in: .whitespaces)).jql
        case .custom: jql
        }
    }

    private func write() { if jql != written { jql = written } }

    private func read() {
        switch JiraScope(jql: jql) {
        case .mine: mode = .mine
        case let .project(key): project = key; mode = .project
        case .custom: mode = .custom
        }
    }
}

private struct TriggerCard: View {
    let editor: DraftEditor

    var body: some View {
        FieldCard(field: .trigger, editor: editor) {
            VStack(alignment: .leading, spacing: 4) {
                Text(editor.draft.agent.trigger.summary)
                if case let .schedule(schedule) = editor.draft.agent.trigger { NextRunText(schedule: schedule) }
            }
        } form: {
            TriggerForm(trigger: editor.binding(.trigger, \.trigger))
        }
    }
}

private struct ModelCard: View {
    let editor: DraftEditor

    var body: some View {
        FieldCard(field: .model, editor: editor) {
            Text(editor.draft.agent.model ?? L("По умолчанию"))
        } form: {
            Picker("Модель", selection: editor.binding(.model, \.model)) {
                Text("По умолчанию").tag(String?.none)
                ForEach(editor.catalog.models, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .readableMenu().frame(maxWidth: 320)
            Toggle("Помнить прошлые запуски", isOn: Binding(get: { editor.draft.agent.memory }, set: { new in editor.editOther { $0.memory = new } }))
                .toggleStyle(.switch).controlSize(.small)
        }
    }
}

private struct LimitsCard: View {
    let editor: DraftEditor

    var body: some View {
        FieldCard(field: .limits, editor: editor) {
            Text(editor.draft.agent.limits.summary)
        } form: {
            LimitsForm(limits: editor.binding(.limits, \.limits))
        }
    }
}
