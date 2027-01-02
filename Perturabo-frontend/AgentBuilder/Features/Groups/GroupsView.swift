import SwiftUI

struct GroupsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Screen(title: "Группы") {
            IfReady(.groups) { Button("Создать группу") { model.open(.newGroup) }.buttonStyle(.primary) }
        } content: {
            LoadedContent(loader: model.lists.groups, load: model.backend.groups) {
                LoadingCards(count: 3, height: 220, minWidth: 300)
            } empty: {
                EmptyState(icon: "point.3.connected.trianglepath.dotted", title: "Для сложных задач собери группу",
                           message: "Несколько агентов работают вместе и передают друг другу результат.",
                           actionTitle: model.isSoon(.groups) ? nil : "Создать группу") { model.open(.newGroup) }
            } content: { groups in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.cardGap)], spacing: Metrics.cardGap) {
                    ForEach(groups) { GroupCard(group: $0).transition(.opacity) }
                }
                .animation(.quick, value: groups.map(\.id))
            }
        }
    }
}

private struct GroupCard: View {
    let group: AgentGroup
    @Environment(AppModel.self) private var model

    private var isActive: Bool { group.lastRun?.state.isActive == true }

    var body: some View {
        Button { model.open(.group(group.id)) } label: {
            VStack(alignment: .leading, spacing: 8) {
                GroupPreview(group: group).frame(height: 72).frame(maxWidth: .infinity)
                StatusBadge(status: group.lastRun?.state.status ?? .idle)
                Text(group.name.isEmpty ? L("Без имени") : group.name).font(.cardTitle).lineLimit(1)
                Text(group.task).font(.bodyText).secondaryText().lineLimit(2, reservesSpace: true)
                Text("\(group.nodes.count) агентов").font(.caption11).secondaryText().frame(height: 28)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle())
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 4) {
                MoreMenu { menu }
                if isActive {
                    Button("Стоп") { model.perform { try await model.backend.stopGroup(id: group.id) } }
                } else {
                    Button("Запустить") { model.perform { try await model.backend.startGroup(id: group.id) } }.disabled(group.nodes.isEmpty)
                }
            }
            .buttonStyle(.secondaryCompact)
            .padding(Metrics.cardPadding)
        }
        .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        Button(L("Открыть")) { model.open(.group(group.id)) }
        Divider()
        Button(L("Удалить…"), role: .destructive) { model.groupToDelete = group }
    }
}

/// Уменьшенный граф на карточке.
private struct GroupPreview: View {
    let group: AgentGroup
    @Environment(\.accent) private var accent

    var body: some View {
        Canvas { context, size in
            let w = AgentGroup.Layout.width, h = AgentGroup.Layout.height
            guard let left = group.nodes.map(\.x).min(), let top = group.nodes.map(\.y).min(),
                  let right = group.nodes.map({ $0.x + w }).max(), let bottom = group.nodes.map({ $0.y + h }).max() else { return }
            let scale = min(size.width / (right - left), size.height / (bottom - top), 0.3)
            context.translateBy(x: (size.width - (right - left) * scale) / 2, y: (size.height - (bottom - top) * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -left, y: -top)
            for link in group.links {
                guard let a = group.node(link.from), let b = group.node(link.to) else { continue }
                context.stroke(LinkCurve(from: a.output, to: b.input).path, with: .color(.white.opacity(0.3)), lineWidth: 1.2 / scale)
            }
            for node in group.nodes {
                let active = group.lastRun?.steps[node.id]?.state == .running
                context.fill(Path(roundedRect: node.frame, cornerRadius: 16), with: .color(Color(accent.brainAccent).opacity(active ? 1 : 0.5)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Описание сложной задачи. Дальше её раскладывают на агентов или собирают группу руками.
struct NewGroupView: View {
    @Environment(AppModel.self) private var model
    @State private var work: Task<Void, Never>?
    @State private var error: BackendError?

    private let examples = [
        L("Сравни трёх конкурентов и подготовь выводы для встречи"),
        L("Собери отчёт за неделю по задачам из Jira и письмам"),
        L("Изучи тему, проверь факты и напиши статью"),
    ]

    private var canBuild: Bool { work == nil && !model.newGroupTask.allSatisfy(\.isWhitespace) }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    BackButton()
                    Text("Какую задачу решает группа?").font(.screenTitle).accessibilityAddTraits(.isHeader)
                }
                TaskField(prompt: "Опиши сложную задачу своими словами", text: $model.newGroupTask, startsFocused: true) { build() }
                    .disabled(work != nil)
                HStack(spacing: 12) {
                    Button("Разложить на агентов") { build() }
                        .buttonStyle(.primary).disabled(!canBuild).keyboardShortcut(.return, modifiers: .command)
                    if work != nil { ProgressView().controlSize(.small); Text("Строю граф…").secondaryText() }
                    Spacer()
                    Button("Собрать вручную") { start { try await model.backend.createGroup() } }.buttonStyle(.quiet).disabled(work != nil)
                }
                if let error { ErrorMessage(error: error) { build() } }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Например").font(.caption11).secondaryText()
                    ForEach(examples, id: \.self) { example in
                        Button { model.newGroupTask = example } label: {
                            HStack {
                                Text(example)
                                Spacer()
                                Image(systemName: "arrow.up.left").font(.caption11).secondaryText().accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(CardButtonStyle())
                    }
                }
                .disabled(work != nil)
                .padding(.top, 8)
            }
            .frame(width: 640)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .onDisappear { work?.cancel() }
    }

    private func build() {
        guard canBuild else { return }
        let task = model.newGroupTask.trimmingCharacters(in: .whitespacesAndNewlines)
        start { try await model.backend.buildGroup(task: task) }
    }

    private func start(_ make: @escaping () async throws -> AgentGroup) {
        error = nil
        work = Task {
            do {
                let group = try await make()
                guard !Task.isCancelled else { return }
                model.newGroupTask = ""
                model.replaceNewGroup(with: group)
            } catch {
                if !Task.isCancelled { self.error = BackendError(error) }
            }
            work = nil
        }
    }
}
