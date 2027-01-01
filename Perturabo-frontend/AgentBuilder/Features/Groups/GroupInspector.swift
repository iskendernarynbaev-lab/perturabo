import SwiftUI

/// Справа от графа: выбранный шаг, а без выбора задача группы и её результат.
struct GroupInspector: View {
    let page: GroupPage
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let node = page.selectedNode { step(node) } else { overview }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(page.selectedNode?.id)
    }

    // MARK: Группа

    @ViewBuilder private var overview: some View {
        if let run = page.run { result(run) }
        section("Задача") {
            area("Что должна сделать группа", text: Binding(get: { page.group?.task ?? "" }, set: { value in page.edit { $0.task = value } }))
        }
        section("Как собрать граф") {
            hint("plus.circle", "Нажми на кружок справа от агента, чтобы добавить следующего.")
            hint("arrow.right", "Потяни кружок к другому агенту, чтобы передать ему результат.")
            hint("arrow.triangle.branch", "Агенты без связи между собой работают одновременно.")
            hint("delete.left", "Выбери агента или стрелку и нажми Delete, чтобы убрать.")
        }
        Button(role: .destructive) { model.groupToDelete = page.group } label: { Label("Удалить группу", systemImage: "trash") }
            .buttonStyle(.secondaryCompact)
    }

    @ViewBuilder private func result(_ run: GroupRun) -> some View {
        section("Последний запуск") {
            HStack {
                StatusBadge(status: run.state.status)
                Spacer()
                Text(verbatim: "\(run.finishedCount) / \(run.steps.count)").font(.data).secondaryText()
                    .accessibilityLabel("Готово шагов: \(run.finishedCount) из \(run.steps.count)")
            }
            if run.state == .waitingForAnswer {
                Button("Ответить") { model.showApprovals(for: run.id) }.buttonStyle(.secondaryCompact)
            }
            if let failure = run.failure {
                Text(failure.message)
                Button("Повторить") { model.perform { try await page.start() } }.buttonStyle(.secondaryCompact).disabled(!page.canStart)
            }
            if run.state == .completed {
                ForEach(page.group?.finalNodes ?? []) { node in
                    if let output = run.steps[node.id]?.output, !output.isEmpty { outputText(output) }
                }
            }
            if run.state.isActive { Text("Правки графа войдут в следующий запуск.").font(.caption11).secondaryText() }
        }
    }

    // MARK: Шаг

    @ViewBuilder private func step(_ node: GroupNode) -> some View {
        section("Шаг") {
            TextField("Название шага", text: text(node, \.title), prompt: Text("Название шага").foregroundStyle(Color.textSecondary)).inputField()
        }
        section("Кто выполняет") {
            Picker("Кто выполняет", selection: Binding(get: { node.agentID }, set: { value in
                page.change(undo) { group in
                    guard let i = group.nodes.firstIndex(where: { $0.id == node.id }) else { return }
                    group.nodes[i].agentID = value
                }
            })) {
                Text("Помощник").tag(Agent.ID?.none)
                ForEach((page.agents ?? []).filter { $0.state != .draft }) { Text($0.name).tag(Optional($0.id)) }
                if let id = node.agentID, page.agent(of: node) == nil { Text("Агент удалён").tag(Optional(id)) }
            }
            .labelsHidden().readableMenu()
            if let agent = page.agent(of: node) {
                Text(agent.task).font(.caption11).secondaryText()
                Button("Открыть агента") { model.open(agent) }.buttonStyle(.secondaryCompact)
            }
        }
        section("Что сделать") {
            area(node.agentID == nil ? "Напиши инструкцию для этого шага" : "Необязательно: уточнение к инструкциям агента", text: text(node, \.instructions))
        }
        links(node)
        if let step = page.step(of: node) {
            section("Последний запуск") {
                StatusBadge(status: step.state.status)
                if step.state == .waitingForAnswer, let run = page.run {
                    Button("Ответить") { model.showApprovals(for: run.id) }.buttonStyle(.secondaryCompact)
                }
                if let failure = step.failure { Text(failure) }
                if !step.output.isEmpty { outputText(step.output) }
            }
        }
        Button(role: .destructive) { page.deleteSelection(undo) } label: { Label("Убрать из группы", systemImage: "trash") }
            .buttonStyle(.secondaryCompact)
    }

    /// То же, что стрелки на холсте, но доступно с клавиатуры и в VoiceOver.
    @ViewBuilder private func links(_ node: GroupNode) -> some View {
        if let group = page.group {
            let sources = group.sources(of: node.id), targets = group.targets(of: node.id)
            let free = group.nodes.filter { group.problem(linking: node.id, to: $0.id) == nil }
            if !sources.isEmpty {
                section("Получает результат от") { ForEach(sources) { linkRow($0.title, GroupLink(from: $0.id, to: node.id)) } }
            }
            section("Передаёт результат") {
                ForEach(targets) { linkRow($0.title, GroupLink(from: node.id, to: $0.id)) }
                if targets.isEmpty { Text("Никому: это последний шаг.").font(.caption11).secondaryText() }
                if !free.isEmpty {
                    Menu("Передать ещё") {
                        ForEach(free) { target in Button(target.title) { page.link(node.id, to: target.id, undo) } }
                    }
                    .readableMenu().fixedSize()
                }
            }
        }
    }

    private func linkRow(_ title: String, _ link: GroupLink) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            Button { page.unlink(link, undo) } label: { Image(systemName: "xmark") }
                .buttonStyle(AppButtonStyle(kind: .plain, compact: true)).accessibilityLabel("Убрать связь: \(title)")
        }
    }

    // MARK: Части

    private func text(_ node: GroupNode, _ path: WritableKeyPath<GroupNode, String>) -> Binding<String> {
        Binding(get: { page.group?.node(node.id)?[keyPath: path] ?? "" }, set: { value in
            page.edit { group in
                guard let i = group.nodes.firstIndex(where: { $0.id == node.id }) else { return }
                group.nodes[i][keyPath: path] = value
            }
        })
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.label).secondaryText().accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func area(_ prompt: LocalizedStringKey, text: Binding<String>) -> some View {
        TextField(prompt, text: text, prompt: Text(prompt).foregroundStyle(Color.textSecondary), axis: .vertical)
            .textFieldStyle(.plain).lineLimit(3...8).padding(10)
            .background(Color.background, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.12)) }
    }

    private func hint(_ icon: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: icon).frame(width: 18) }.font(.caption11).secondaryText()
    }

    private func outputText(_ text: String) -> some View {
        Text(text).font(.code).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.background, in: .rect(cornerRadius: 8))
    }
}
