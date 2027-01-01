#if DEBUG
import SwiftUI

/// Все компоненты на одном экране, чтобы видеть их вместе и с любым цветом.
struct ComponentGallery: View {
    @Environment(AppModel.self) private var model
    @State private var task = ""
    @State private var tool = MockData.jiraTool
    @State private var otherTool = MockData.telegramTool
    @State private var forms: [ConnectionEditor] = []
    private let now = Date.now

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                group("Строка меню") {
                    // Те же пункты, что в меню значка, и они тоже работают.
                    VStack(alignment: .leading, spacing: 8) {
                        MenuBarIcon(model: model)
                        MenuBarContent(model: model)
                    }
                    .card()
                }
                group("Формы подключения") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), alignment: .top)], alignment: .leading, spacing: Metrics.cardGap) {
                        ForEach(forms) { ConnectionForm(editor: $0) {} }
                    }
                    .onAppear { if forms.isEmpty { forms = Self.sampleForms() } }
                }
                group("Кнопки") {
                    HStack(spacing: 12) {
                        Button("Главная") {}.buttonStyle(.primary)
                        Button("Вторичная") {}.buttonStyle(.secondary)
                        Button("Тихая") {}.buttonStyle(.quiet)
                        Button("Неактивная") {}.buttonStyle(.primary).disabled(true)
                        Button("Маленькая") {}.buttonStyle(.secondaryCompact)
                    }
                }
                group("Состояния") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 12) {
                        ForEach(Status.all, id: \.self) { StatusBadge(status: $0) }
                    }
                }
                group("Карточки") {
                    HStack(alignment: .top, spacing: Metrics.cardGap) {
                        StatCard(title: "Запуски сегодня", value: 7, week: week) {}
                        StatCard(title: "Ждут ответа", value: 1, highlighted: true) {}
                    }
                    HStack(alignment: .top, spacing: Metrics.cardGap) {
                        AgentCard(agent: MockData.jiraAgent(now: now), open: {}, run: {}) { EmptyView() }
                        TemplateCard(template: MockData.templates(now: now)[0]) {}
                    }
                }
                group("Поле задачи") { TaskField(prompt: "Что должен делать агент?", text: $task) }
                group("Инструменты") {
                    VStack(spacing: 8) {
                        ToolRow(tool: $tool, isConnected: true) {}
                        ToolRow(tool: $otherTool, isConnected: false) {}
                    }
                    .card()
                }
                group("Шаги запуска") {
                    ForEach(MockData.sampleSteps(runID: "demo", start: now)) { RunStepRow(step: $0) }
                }
                group("Подтверждение") {
                    ApprovalCard(approval: MockData.approval(runID: "demo", agentName: "Сводка Jira", now: now), approve: {}, reject: { _ in })
                }
                group("Ошибка, пустота, загрузка") {
                    ErrorMessage(error: BackendError(message: "Нет сети. Проверь подключение к интернету.", action: .retry)) {}
                    EmptyState(icon: "sparkles", title: "Здесь появятся твои агенты", actionTitle: "Создать агента")
                    LoadingCards(count: 3)
                }
            }
            .padding(Metrics.windowEdge)
        }
        .background(Color.background)
        .appTheme(model)
    }

    /// Отказ, успешная проверка, ожидание сообщения, найденный чат.
    private static func sampleForms() -> [ConnectionEditor] {
        func form(_ service: ConnectionService, secret: String, pace: Double) -> ConnectionEditor {
            let editor = ConnectionEditor(service: service, current: nil, backend: MockBackend(scenario: .empty, pace: pace))
            editor.site = "team.atlassian.net"
            editor.email = "me@team.com"
            editor.secret = secret
            editor.check()
            return editor
        }
        let waiting = ConnectionEditor(service: .telegram, current: nil, backend: MockBackend(scenario: .empty, pace: 1))
        waiting.secret = "demo"
        waiting.check()
        return [form(.jira, secret: "wrong", pace: 0.01), form(.jira, secret: "demo", pace: 0.01), waiting, form(.telegram, secret: "demo", pace: 0.01)]
    }

    private var week: [Statistics.Day] {
        [3, 5, 2, 6, 4, 3, 7].enumerated().map { .init(date: now.addingTimeInterval(Double($0.offset - 6) * 86_400), runs: $0.element) }
    }

    private func group(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.cardTitle).secondaryText()
            content()
        }
    }
}
#endif
