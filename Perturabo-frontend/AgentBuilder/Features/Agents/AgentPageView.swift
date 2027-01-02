import SwiftUI

extension AgentPage.Tab {
    var title: LocalizedStringKey {
        switch self {
        case .overview: "Обзор"
        case .chat: "Чат"
        case .settings: "Настройки"
        case .versions: "Версии"
        }
    }
}

struct AgentPageView: View {
    @Bindable var page: AgentPage
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let agent = page.agent {
                VStack(spacing: 0) {
                    header(agent)
                    FadeSwitch(key: page.tab) {
                        switch page.tab {
                        case .overview: AgentOverview(page: page, agent: agent)
                        case .chat: AgentChat(page: page, agent: agent)
                        case .settings: if let settings = page.settings { AgentSettings(page: page, editor: settings) }
                        case .versions: AgentVersions(page: page, agent: agent)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    BackButton()
                    if let error = page.error { ErrorMessage(error: error) { page.refresh() } } else { LoadingCards(count: 3, minWidth: 300) }
                }
                .padding(Metrics.windowEdge)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .task(id: model.revision) { page.refresh() }
    }

    private func header(_ agent: Agent) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BackButton()
                Text(agent.name).font(.screenTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
                StatusBadge(status: agent.state.status)
                Spacer()
                if page.activeRun != nil {
                    Button { model.perform { try await page.stop() } } label: { Label("Стоп", systemImage: "stop.fill") }.buttonStyle(.secondary)
                } else {
                    IfReady(.runs) { Button("Запустить") { model.perform { try await page.start() } }.buttonStyle(.primary).disabled(agent.state == .paused) }
                }
                Button(agent.state == .paused ? "Снять с паузы" : "Пауза") { model.setPaused(agent.state != .paused, agent) }
                    .buttonStyle(.secondary)
                    .help("На паузе агент не запускается. Текущий запуск остановится.")
                MoreMenu { AgentMenuItems(agent: agent) }
            }
            HStack(spacing: 4) {
                ForEach(AgentPage.Tab.allCases, id: \.self) { tab in
                    TabButton(title: tab.title, isSelected: page.tab == tab) { page.tab = tab }
                        .overlay(alignment: .topTrailing) {
                            if tab == .settings, page.settings?.hasChanges == true {
                                Circle().fill(Color.textPrimary).frame(width: 6, height: 6).padding(4)
                                    .accessibilityLabel("Есть несохранённые изменения")
                            }
                        }
                }
            }
        }
        .padding([.horizontal, .top], Metrics.windowEdge).padding(.bottom, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
    }
}

struct BackButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.back() } label: { Image(systemName: "chevron.left") }
            .buttonStyle(.secondaryCompact).accessibilityLabel("Назад").help("Назад (Esc)")
    }
}

// MARK: - Обзор

private struct AgentOverview: View {
    let page: AgentPage
    let agent: Agent
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.cardGap) {
                if agent.state == .waitingForAnswer, let run = page.activeRun {
                    WaitingBanner(runID: run.id)
                }
                ForEach(page.missing, id: \.self) { service in
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                        Text("Не подключено: \(service.title). Без этого агент не запустится.")
                        Spacer()
                        IfReady(.connections) { Button("Подключить") { model.connect(service) }.buttonStyle(.secondaryCompact) }
                    }
                    .card(padding: 12)
                }
                HStack(alignment: .top, spacing: Metrics.cardGap) {
                    block("Что делает") { Text(agent.task).textSelection(.enabled) }
                    block("Следующий запуск") { nextRun }
                }
                .fixedSize(horizontal: false, vertical: true)
                recent
            }
            .padding(Metrics.windowEdge)
        }
    }

    private func block(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.cardTitle)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    @ViewBuilder private var nextRun: some View {
        switch agent.trigger {
        case .chat: Text("Запускается кнопкой или сообщением в чате").secondaryText()
        case let .schedule(schedule):
            Text(agent.trigger.summary)
            if agent.state == .paused { Text("На паузе: по расписанию не запустится").secondaryText() } else { NextRunText(schedule: schedule) }
        }
    }

    @ViewBuilder private var recent: some View {
        HStack {
            Text("Последние запуски").font(.cardTitle)
            Spacer()
            if !page.runs.isEmpty {
                Button("Все запуски") { model.go(.runs, runs: RunQuery(agentID: agent.id)) }.buttonStyle(AppButtonStyle(kind: .plain, compact: true))
            }
        }
        .padding(.top, 8)
        if let error = page.runsError {
            ErrorMessage(error: error) { page.refresh() }
        } else if !page.hasLoadedRuns {
            LoadingCards(count: 3, height: 40, minWidth: 900)
        } else if page.runs.isEmpty {
            EmptyState(icon: "clock.arrow.circlepath", title: "Запусков ещё не было")
        } else {
            RunTable(runs: page.recentRuns, showsAgent: false)
        }
    }
}

/// Агент ждёт разрешения.
struct WaitingBanner: View {
    let runID: Run.ID
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            StatusBadge(status: .waiting)
            Text("Агент просит разрешения")
            Spacer()
            Button("Посмотреть запрос") { model.showApprovals(for: runID) }.buttonStyle(.secondaryCompact)
        }
        .card(highlighted: true, padding: 12)
    }
}

// MARK: - Чат

private struct AgentChat: View {
    @Bindable var page: AgentPage
    let agent: Agent
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if model.isSoon(.runs) {
                EmptyState(icon: "text.bubble", title: "Скоро", message: "Здесь можно будет поговорить с агентом.").frame(maxHeight: .infinity)
            } else if let error = page.runsError {
                ErrorMessage(error: error) { page.refresh() }.padding(Metrics.windowEdge)
                Spacer()
            } else if !page.hasLoadedRuns {
                WorkingLabel().frame(maxHeight: .infinity)
            } else if page.conversation.isEmpty {
                EmptyState(icon: "text.bubble", title: "Напиши агенту", message: "Он ответит здесь, и будет виден каждый его шаг. Действия настоящие, не тестовые.")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        ForEach(page.conversation) { run in AgentChatTurn(page: page, feed: model.feed(run.id, run: run), message: run.message ?? "") }
                    }
                    .frame(maxWidth: 720).frame(maxWidth: .infinity)
                    .padding(Metrics.windowEdge)
                }
                .defaultScrollAnchor(.bottom)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let hint { Text(hint).font(.caption11).secondaryText() }
                ChatInput(text: $page.message, isRunning: page.activeRun != nil, canSend: page.canSend, stopTitle: "Остановить запуск") {
                    model.perform { try await page.send() }
                } stop: {
                    model.perform { try await page.stop() }
                }
                .disabled(agent.state == .paused || model.isSoon(.runs))
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, Metrics.windowEdge).padding(.vertical, 16)
        }
    }

    private var hint: LocalizedStringKey? {
        if agent.state == .paused { return "Агент на паузе. Сними паузу, чтобы написать ему." }
        if let run = page.activeRun, run.message == nil { return "Агент сейчас занят другим запуском." }
        return nil
    }
}

private struct AgentChatTurn: View {
    let page: AgentPage
    let feed: RunFeed
    let message: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ChatTurn(message: message, steps: feed.steps) {
            Button("Подробности") { model.open(.run(feed.id)) }.buttonStyle(AppButtonStyle(kind: .plain, compact: true))
        } footer: {
            if let error = feed.error {
                ErrorMessage(error: error) { Task { await feed.load() } }
            } else if let run = feed.run {
                switch run.state {
                case .queued, .running: WorkingLabel()
                case .waitingForAnswer: WaitingBanner(runID: run.id)
                case .completed: EmptyView()
                case .stopped, .limitReached, .failed, .interrupted:
                    if let failure = run.failure {
                        ErrorMessage(error: failure) { model.perform { try await page.start(message: message) } }
                    } else {
                        StatusBadge(status: run.state.status)
                    }
                }
            }
        }
        .task { await feed.load() }
    }
}

// MARK: - Настройки

private struct AgentSettings: View {
    let page: AgentPage
    let editor: DraftEditor
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if editor.hasChanges {
                HStack(spacing: 12) {
                    Text("Изменения появятся в новой версии. То, что уже запущено, доработает по старой.").secondaryText()
                    Spacer()
                    Button("Отменить изменения") { editor.revert() }.buttonStyle(.secondaryCompact)
                    Button("Сохранить") { model.perform { try await page.saveSettings() } }
                        .buttonStyle(.primaryCompact).disabled(!editor.canSave).keyboardShortcut("s")
                        .help(editor.canSave ? "Сохранить агента" : "Нужны имя и инструкции")
                }
                .padding(.horizontal, Metrics.windowEdge).padding(.vertical, 10)
                .background(Color.card)
                .appears(from: .top)
            }
            DraftView(editor: editor)
        }
        .animation(.easeOut(duration: 0.2), value: editor.hasChanges)
        .clipped()
    }
}

// MARK: - Версии

private struct AgentVersions: View {
    @Bindable var page: AgentPage
    let agent: Agent
    @Environment(AppModel.self) private var model
    @State private var restoring: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.cardGap) {
                if let versions = page.versions {
                    Text("Каждое сохранение создаёт версию. К любой можно вернуться.").secondaryText()
                    ForEach(versions) { row($0) }
                } else if let error = page.versionsError {
                    ErrorMessage(error: error) { Task { await page.loadVersions() } }
                } else {
                    LoadingCards(count: 3, height: 56, minWidth: 900)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Metrics.windowEdge)
        }
        .task(id: agent.version) { await page.loadVersions() }
        .confirmationDialog(L("Вернуть версию \(restoring ?? 0)?"), isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            presenting: restoring) { number in
            Button(L("Вернуть")) { restore(number) }
            Button(L("Отмена"), role: .cancel) {}
        } message: { _ in
            Text(verbatim: L("Несохранённые изменения в «Настройках» пропадут."))
        }
    }

    private func row(_ version: AgentVersion) -> some View {
        let isCurrent = version.number == agent.version, isOpen = page.compared == version.number && !isCurrent
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text("Версия \(version.number)").font(.cardTitle)
                Text(Format.moment(version.date)).font(.data).secondaryText()
                Spacer()
                if isCurrent {
                    Label("Текущая", systemImage: "checkmark").secondaryText().frame(height: 28)
                } else {
                    Button(isOpen ? "Скрыть сравнение" : "Сравнить") { withAnimation(.quick) { page.compared = isOpen ? nil : version.number } }
                        .buttonStyle(.secondaryCompact)
                    Button("Вернуть") { if page.settings?.hasChanges == true { restoring = version.number } else { restore(version.number) } }
                        .buttonStyle(.secondaryCompact)
                }
            }
            if isOpen {
                let changes = version.agent.differences(to: agent)
                Text("Слева версия \(version.number), справа текущая").font(.caption11).secondaryText()
                if changes.isEmpty { Text("Отличий от текущей нет") }
                ForEach(changes) { change in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(change.title).font(.label).secondaryText()
                        BeforeAfter(before: change.before, after: change.after)
                    }
                }
            }
        }
        .card(padding: 12)
    }

    private func restore(_ number: Int) { model.perform { try await page.restore(version: number) } }
}
