import Foundation

/// Ведёт себя как настоящий бэкенд: отвечает с задержкой, отдаёт шаги по одному, в сценарии «Ошибки» ошибается.
actor MockBackend: AgentBackend {
    var data: MockData
    private(set) var scenario: MockScenario
    /// Множитель задержек: в тестах почти ноль.
    private let pace: Double
    private var subscribers: [UUID: AsyncStream<BackendEvent>.Continuation] = [:]
    private var work: [Run.ID: Task<Void, Never>] = [:]
    var failedOnce: Set<String> = []
    var groupWork: [AgentGroup.ID: Task<Void, Never>] = [:]
    /// Ответы на запросы разрешений из групп.
    var groupAnswers: [Approval.ID: Bool] = [:]
    private var counter = 0

    init(scenario: MockScenario = .normal, pace: Double = 1) {
        self.scenario = scenario
        self.pace = pace
        data = .make(scenario, now: .now)
    }

    /// Только для меню «Отладка».
    func load(_ scenario: MockScenario) {
        work.values.forEach { $0.cancel() }
        work = [:]
        groupWork.values.forEach { $0.cancel() }
        groupWork = [:]
        groupAnswers = [:]
        failedOnce = []
        self.scenario = scenario
        data = .make(scenario, now: .now)
        emit(.reset)
        resumeLiveRuns()
    }

    // MARK: - Общее

    func emit(_ event: BackendEvent) { subscribers.values.forEach { $0.yield(event) } }

    func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds * pace)) }

    func respond() async throws {
        try await pause(scenario == .slow ? 5 : Double.random(in: 0.15...0.4))
    }

    /// Загрузка списка. В сценарии «Ошибки» первая попытка не удаётся, «Повторить» помогает.
    func respondToLoad(_ key: String) async throws {
        try await respond()
        if scenario == .errors, failedOnce.insert(key).inserted {
            throw BackendError(message: t("Нет сети. Проверь подключение к интернету."), action: .retry)
        }
    }

    func newID(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-new-\(counter)"
    }

    private func index(agent id: Agent.ID) throws -> Int {
        guard let i = data.agents.firstIndex(where: { $0.id == id }) else { throw BackendError(message: t("Агент не найден.")) }
        return i
    }

    /// Переводит тестовые данные, не теряя созданных агентов.
    func setLanguage(_ code: String) { data.convertLanguage() }

    func events() -> AsyncStream<BackendEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: BackendEvent.self)
        continuation.onTermination = { [weak self] _ in Task { await self?.unsubscribe(id) } }
        subscribers[id] = continuation
        resumeLiveRuns()
        return stream
    }

    private func unsubscribe(_ id: UUID) { subscribers[id] = nil }

    // MARK: - Агенты

    func agents() async throws -> [Agent] {
        try await respondToLoad("agents")
        return data.agents.map(withLastRun)
    }

    func agent(id: Agent.ID) async throws -> Agent {
        try await respond()
        return withLastRun(data.agents[try index(agent: id)])
    }

    private func withLastRun(_ agent: Agent) -> Agent {
        var agent = agent
        agent.lastRunAt = data.runs.filter { $0.agentID == agent.id }.map(\.startedAt).max()
        return agent
    }

    func save(_ agent: Agent) async throws -> Agent {
        try await respond()
        var saved = agent
        saved.updatedAt = .now
        if let i = data.agents.firstIndex(where: { $0.id == agent.id }) {
            saved.version = data.agents[i].version + 1
            // Правка не останавливает то, что уже работает.
            if data.agents[i].state != .draft { saved.state = data.agents[i].state }
            data.agents[i] = saved
        } else {
            saved.version = 1
            data.agents.insert(saved, at: 0)
        }
        data.drafts[saved.id] = nil
        data.versions[saved.id, default: []].insert(AgentVersion(number: saved.version, date: saved.updatedAt, agent: saved), at: 0)
        emit(.agentChanged(saved))
        return saved
    }

    func duplicateAgent(id: Agent.ID) async throws -> Agent {
        try await respond()
        let s = data.agents[try index(agent: id)]
        let copy = Agent(id: newID("agent"), name: s.name + t(" (копия)"), task: s.task, instructions: s.instructions, model: s.model,
                         tools: s.tools, trigger: s.trigger, limits: s.limits, memory: s.memory, recipe: s.recipe,
                         state: s.state == .draft ? .draft : .idle, version: 1, updatedAt: .now)
        data.agents.insert(copy, at: 0)
        data.versions[copy.id] = [AgentVersion(number: 1, date: copy.updatedAt, agent: copy)]
        emit(.agentChanged(copy))
        return copy
    }

    func deleteAgent(id: Agent.ID) async throws {
        try await respond()
        _ = try index(agent: id)
        stopActiveRuns(agentID: id)
        data.agents.removeAll { $0.id == id }
        data.versions[id] = nil
        data.drafts[id] = nil
        emit(.agentDeleted(id))
    }

    func setPaused(_ paused: Bool, agentID: Agent.ID) async throws {
        try await respond()
        _ = try index(agent: agentID)
        if paused { stopActiveRuns(agentID: agentID) }
        setState(paused ? .paused : .idle, agentID: agentID)
    }

    func versions(agentID: Agent.ID) async throws -> [AgentVersion] {
        try await respondToLoad("versions")
        return data.versions[agentID] ?? []
    }

    func restore(version: Int, agentID: Agent.ID) async throws -> Agent {
        guard let old = data.versions[agentID]?.first(where: { $0.number == version }) else {
            throw BackendError(message: t("Версия не найдена."))
        }
        var agent = old.agent
        agent.state = data.agents[try index(agent: agentID)].state
        return try await save(agent)
    }

    private func setState(_ state: AgentState, agentID: Agent.ID) {
        guard let i = data.agents.firstIndex(where: { $0.id == agentID }) else { return }
        data.agents[i].state = state
        emit(.agentChanged(data.agents[i]))
    }

    // MARK: - Черновик

    func buildDraft(task: String, limits: RunLimits) async throws -> AsyncThrowingStream<DraftUpdate, Error> {
        try await respondToLoad("draft")
        let isJira = task.localizedCaseInsensitiveContains("jira")
        var full = MockData.jiraAgent(now: .now)
        if !isJira {
            full.tools = []
            full.trigger = .chat
            full.instructions = t("Выполни задачу: \(task)\nОтвечай коротко. Если данных не хватает, спроси.",
                                  "Do this task: \(task)\nKeep answers short. If something is missing, ask.")
        }
        let words = task.split(separator: " ").prefix(4).joined(separator: " ")
        let id = newID("agent")
        let connected = Set(data.connections.filter { $0.state == .connected }.map(\.service))
        let target = full

        return stream { [self] yield in
            var draft = AgentDraft(agent: .blank(id: id, task: task, limits: limits))
            for field in AgentField.allCases {
                try await pause(scenario == .slow ? 5 : 0.6)
                switch field {
                case .name: draft.agent.name = isJira ? target.name : words
                case .instructions: draft.agent.instructions = target.instructions
                case .tools:
                    draft.agent.tools = target.tools
                    draft.missing = target.tools.compactMap(\.service).filter { !connected.contains($0) }
                case .trigger:
                    draft.agent.trigger = target.trigger
                    if isJira { draft.guesses.append(DraftGuess(id: "time", field: .trigger, text: t("присылать в 09:00 по будням"))) }
                case .model, .limits: break
                }
                yield(.field(field, draft))
            }
            yield(.finished(draft))
        }
    }

    func catalog() async throws -> AgentCatalog {
        try await respond()
        return AgentCatalog(tools: [MockData.jiraTool, MockData.telegramTool], models: [t("Быстрая (тест)"), t("Точная (тест)")])
    }

    func saveDraft(_ draft: AgentDraft) async throws {
        try await respond()
        var draft = draft
        draft.agent.state = .draft
        draft.agent.updatedAt = .now
        if let i = data.agents.firstIndex(where: { $0.id == draft.agent.id }) {
            // Запоздавшее автосохранение не превращает готового агента обратно в черновик.
            guard data.agents[i].state == .draft else { return }
            data.agents[i] = draft.agent
        } else {
            data.agents.insert(draft.agent, at: 0)
        }
        data.drafts[draft.agent.id] = draft
        emit(.agentChanged(draft.agent))
    }

    func draft(id: Agent.ID) async throws -> AgentDraft {
        try await respond()
        return try data.drafts[id] ?? AgentDraft(agent: data.agents[index(agent: id)])
    }

    /// Понимает время («в 18:30»), названия сервисов и всё остальное дописывает в инструкции.
    func proposeEdit(_ request: String, draft: AgentDraft) async throws -> DraftEdit {
        try await respond()
        var result = draft
        var fields: [AgentField] = []
        if let match = request.firstMatch(of: /\b([01]?\d|2[0-3]):([0-5]\d)\b/), let hour = Int(match.1), let minute = Int(match.2) {
            var schedule = AgentSchedule(times: [], weekdays: AgentSchedule.workdays, timeZone: .current)
            if case let .schedule(s) = draft.agent.trigger { schedule = s }
            schedule.times = [.init(hour: hour, minute: minute)]
            result.agent.trigger = .schedule(schedule)
            fields.append(.trigger)
        }
        for tool in [MockData.jiraTool, MockData.telegramTool]
        where request.localizedCaseInsensitiveContains(tool.title) && !draft.agent.tools.contains(where: { $0.name == tool.name }) {
            result.agent.tools.append(tool)
            if !fields.contains(.tools) { fields.append(.tools) }
        }
        if fields.isEmpty {
            result.agent.instructions += (draft.agent.instructions.isEmpty ? "" : "\n") + t("Учти: \(request)", "Keep in mind: \(request)")
            fields = [.instructions]
        }
        let changes = fields.map { field in
            DraftEdit.Change(field: field, before: field.text(of: draft.agent), after: field.text(of: result.agent),
                             overwritesManualEdit: draft.editedByHand.contains(field))
        }
        return DraftEdit(changes: changes, result: result)
    }

    func testRun(draft: AgentDraft, message: String) async throws -> AsyncThrowingStream<RunStep, Error> {
        try await respond()
        let id = newID("test")
        var steps: [RunStep] = []
        if draft.agent.tools.contains(where: { $0.service == .jira && $0.permission != .denied }) {
            steps = MockData.sampleSteps(runID: id, start: .now)
            steps[3].output = t("Не отправлено, это тест")
            steps[3].isDryRun = true
            if !draft.agent.tools.contains(where: { $0.service == .telegram && $0.permission != .denied }) { steps.removeLast() }
        } else {
            steps = Array(MockData.sampleSteps(runID: id, start: .now).prefix(1))
            steps[0].input = message
            steps[0].output = t("Можно ответить сразу")
        }
        steps.append(RunStep(id: "\(id)-answer", kind: .message, title: t("Ответ"), input: message,
                             output: steps.count > 1 ? MockData.jiraMessage : t("Это тестовый ответ на «\(message)».", "This is a test answer to “\(message)”."),
                             startedAt: .now, duration: 0.3, cost: Decimal(string: "0.002")!))
        let all = steps
        return stream { [self] yield in
            for step in all {
                try await pause(scenario == .slow ? 5 : 0.8)
                yield(step)
            }
        }
    }

    /// Поток, работа которого прекращается, когда экран перестал слушать.
    private func stream<T: Sendable>(_ body: @escaping @Sendable (@Sendable (T) -> Void) async throws -> Void) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Запуски

    func startRun(agentID: Agent.ID, message: String?) async throws -> Run {
        try await respond()
        let agent = data.agents[try index(agent: agentID)]
        switch agent.state {
        case .running, .waitingForAnswer: throw BackendError(message: t("«\(agent.name)» уже работает.", "“\(agent.name)” is already running."))
        case .draft: throw BackendError(message: t("Сначала сохрани черновик «\(agent.name)».", "Save the draft “\(agent.name)” first."))
        case .paused, .idle: break
        }
        try checkReady(agent)
        let run = Run(id: newID("run"), agentID: agentID, agentName: agent.name, agentVersion: agent.version, state: .running,
                      startedAt: .now, finishedAt: nil, stepCount: 0, cost: 0, message: message)
        data.runs.insert(run, at: 0)
        data.steps[run.id] = []
        setState(.running, agentID: agentID)
        emit(.runChanged(run))

        let asks = agent.tools.contains { $0.name == "telegram.send" && $0.permission == .ask }
        work[run.id] = Task { await play(run, agent: agent, asks: asks) }
        return run
    }

    /// Подключения на месте, агент не на паузе.
    func checkReady(_ agent: Agent) throws {
        for service in agent.tools.filter({ $0.permission != .denied }).compactMap(\.service) {
            let state = data.connections.first { $0.service == service }?.state
            if state == .needsNewToken { throw BackendError(message: t("Токен истёк: \(service.title).", "Token expired: \(service.title)."), action: .reconnect(service)) }
            if state != .connected { throw BackendError(message: t("Нужно подключить: \(service.title).", "Connect \(service.title) first."), action: .reconnect(service)) }
        }
        if agent.state == .paused { throw BackendError(message: t("«\(agent.name)» на паузе. Сначала сними паузу.", "“\(agent.name)” is paused. Resume it first.")) }
    }

    private func play(_ run: Run, agent: Agent, asks: Bool) async {
        var steps = MockData.sampleSteps(runID: run.id, start: .now)
        if let message = run.message {
            steps[0].input = message
            // Без Jira агенту в чате нечего искать и отправлять: он просто отвечает.
            if !agent.tools.contains(where: { $0.service == .jira && $0.permission != .denied }) {
                steps[0].output = t("Можно ответить сразу")
                steps = [steps[0]]
            }
        }
        for step in steps {
            guard (try? await pause(1.5)) != nil, !Task.isCancelled else { return }
            if asks, step.title == "telegram.send" {
                let approval = MockData.approval(runID: run.id, agentName: agent.name, now: .now)
                data.approvals.append(approval)
                update(run.id) { $0.state = .waitingForAnswer }
                emit(.approvalRequested(approval))
                return
            }
            add(step, to: run.id)
        }
        if let message = run.message {
            guard (try? await pause(0.8)) != nil, !Task.isCancelled else { return }
            addAnswer(steps.count > 1 ? MockData.jiraMessage : t("Это тестовый ответ на «\(message)».", "This is a test answer to “\(message)”."), to: run.id)
        }
        finish(run.id, .completed)
    }

    /// Ответ в чат. У запусков кнопкой и по расписанию его нет.
    private func addAnswer(_ text: String, to runID: Run.ID) {
        guard let message = data.runs.first(where: { $0.id == runID })?.message else { return }
        add(RunStep(id: "\(runID)-answer", kind: .message, title: t("Ответ"), input: message, output: text, startedAt: .now, duration: 0.3,
                    cost: Decimal(string: "0.002")!), to: runID)
    }

    private func add(_ step: RunStep, to runID: Run.ID) {
        var step = step
        step.startedAt = .now
        data.steps[runID, default: []].append(step)
        emit(.stepAdded(runID, step))
        update(runID) { $0.stepCount += 1; $0.cost += step.cost }
    }

    private func update(_ runID: Run.ID, _ change: (inout Run) -> Void) {
        guard let i = data.runs.firstIndex(where: { $0.id == runID }) else { return }
        let old = data.runs[i].state
        change(&data.runs[i])
        let run = data.runs[i]
        if run.state != old {
            switch run.state {
            case .running: setState(.running, agentID: run.agentID)
            case .waitingForAnswer: setState(.waitingForAnswer, agentID: run.agentID)
            case .queued: break
            default: setState(.idle, agentID: run.agentID)
            }
        }
        emit(.runChanged(run))
    }

    private func finish(_ runID: Run.ID, _ state: RunState) {
        work[runID]?.cancel()
        work[runID] = nil
        for approval in data.approvals where approval.runID == runID {
            data.approvals.removeAll { $0.id == approval.id }
            emit(.approvalResolved(approval.id))
        }
        update(runID) { $0.state = state; $0.finishedAt = .now }
        if let run = data.runs.first(where: { $0.id == runID }) { emit(.runFinished(run)) }
    }

    private func stopActiveRuns(agentID: Agent.ID) {
        for run in data.runs where run.agentID == agentID && run.state.isActive { finish(run.id, .stopped) }
    }

    /// Запуски, которые в сценарии уже идут: новый шаг раз в несколько секунд, сами не заканчиваются.
    private func resumeLiveRuns() {
        for run in data.runs where run.state == .running && work[run.id] == nil {
            work[run.id] = Task {
                for n in (run.stepCount + 1)...29 {
                    guard (try? await pause(Double.random(in: 3...6))) != nil, !Task.isCancelled else { return }
                    var step = MockData.sampleSteps(runID: run.id, start: .now)[n % 3]
                    step = RunStep(id: "\(run.id)-\(n)", kind: step.kind, title: step.title, input: step.input, output: step.output,
                                   startedAt: .now, duration: step.duration, cost: step.cost)
                    add(step, to: run.id)
                }
            }
        }
    }

    func stopRun(id: Run.ID) async throws {
        try await respond()
        guard let run = data.runs.first(where: { $0.id == id }) else { throw BackendError(message: t("Запуск не найден.")) }
        if run.state.isActive { finish(id, .stopped) }
    }

    func runs() async throws -> [Run] {
        try await respondToLoad("runs")
        return data.runs
    }

    func steps(runID: Run.ID) async throws -> [RunStep] {
        try await respondToLoad("steps")
        return data.steps[runID] ?? []
    }

    // MARK: - Подтверждения

    func approvals() async throws -> [Approval] {
        try await respondToLoad("approvals")
        return data.approvals
    }

    func approve(id: Approval.ID) async throws {
        let approval = try await take(id)
        if answerGroup(approval, allowed: true) { return }
        guard var step = MockData.sampleSteps(runID: approval.runID, start: .now).last else { return }
        update(approval.runID) { $0.state = .running }
        step.input = approval.details
        add(step, to: approval.runID)
        addAnswer(t("Готово, сообщение отправлено."), to: approval.runID)
        finish(approval.runID, .completed)
    }

    func reject(id: Approval.ID, reason: String) async throws {
        let approval = try await take(id)
        if answerGroup(approval, allowed: false) { return }
        update(approval.runID) { $0.state = .running }
        add(RunStep(id: "\(approval.runID)-rejected", kind: .approval, title: approval.action, input: approval.details,
                    output: reason.isEmpty ? t("Отказано") : t("Отказано: \(reason)", "Denied: \(reason)"), startedAt: .now, duration: 0, cost: 0), to: approval.runID)
        addAnswer(t("Хорошо, ничего не отправляю."), to: approval.runID)
        finish(approval.runID, .completed)
    }

    private func take(_ id: Approval.ID) async throws -> Approval {
        try await respond()
        guard let approval = data.approvals.first(where: { $0.id == id }) else {
            throw BackendError(message: t("Этот запрос уже закрыт."))
        }
        data.approvals.removeAll { $0.id == id }
        emit(.approvalResolved(id))
        return approval
    }

    // MARK: - Подключения

    func connections() async throws -> [Connection] {
        try await respondToLoad("connections")
        return data.connections
    }

    /// Секреты не сохраняются и никуда не уходят: проверяем только, что поля заполнены.
    func check(_ credentials: Credentials) async throws -> ConnectionCheck {
        try await respondToLoad("check")
        try await pause(0.8)
        // Чтобы посмотреть на отказ: введи вместо токена «wrong».
        if credentials.secret == "wrong" {
            throw BackendError(message: t("\(credentials.service.title) не принимает этот токен. Проверь, что он скопирован целиком.",
                                          "\(credentials.service.title) does not accept this token. Check that you copied all of it."))
        }
        switch credentials {
        case let .jira(site, email, token, _):
            guard !site.isEmpty, !email.isEmpty, !token.isEmpty else { throw BackendError(message: t("Заполни адрес, почту и токен.")) }
            return ConnectionCheck(summary: site)
        case let .telegram(token, _):
            guard !token.isEmpty else { throw BackendError(message: t("Вставь токен бота.")) }
            return ConnectionCheck(summary: "@my_agent_bot")
        case let .model(provider, key):
            guard !key.isEmpty else { throw BackendError(message: t("Вставь ключ модели.")) }
            return ConnectionCheck(summary: provider)
        }
    }

    func findTelegramChat(token: String) async throws -> TelegramChat {
        try await pause(3)
        return TelegramChat(id: "my-chat", title: t("Мой чат"))
    }

    /// Ничего не отправляет: настоящего Telegram здесь нет.
    func sendTelegramTest(token: String, chat: TelegramChat) async throws { try await respond() }

    func saveConnection(_ credentials: Credentials) async throws -> Connection {
        try await respond()
        var connection = Connection(id: credentials.service.rawValue, service: credentials.service, name: "", state: .connected)
        switch credentials {
        case let .jira(site, email, _, expiresAt):
            connection.name = site
            connection.account = email
            connection.tokenExpiresAt = expiresAt
        case let .telegram(_, chat):
            guard let chat else { throw BackendError(message: t("Сначала напиши своему боту.")) }
            connection.name = chat.title
            connection.account = "@my_agent_bot"
        case let .model(provider, _): connection.name = provider
        }
        replace(connection)
        return connection
    }

    func deleteConnection(id: Connection.ID) async throws {
        try await respond()
        guard let old = data.connections.first(where: { $0.id == id }) else { return }
        replace(Connection(id: old.id, service: old.service, name: "", state: .notConnected))
    }

    private func replace(_ connection: Connection) {
        data.connections = data.connections.map { $0.id == connection.id ? connection : $0 }
        emit(.connectionChanged(connection))
    }

    // MARK: - Шаблоны и статистика

    func templates() async throws -> [AgentTemplate] {
        try await respondToLoad("templates")
        return MockData.templates(now: .now)
    }

    func overview() async throws -> Overview {
        try await respond()
        return Overview(running: data.agents.filter { $0.state == .running }.count, waiting: data.approvals,
                        recentRuns: Array(data.runs.sorted { $0.startedAt > $1.startedAt }.prefix(3)),
                        canPause: data.agents.contains { $0.state != .draft && $0.state != .paused }
                            || data.groups.contains { $0.lastRun?.state.isActive == true })
    }

    func statistics() async throws -> Statistics {
        try await respond()
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        let perDay = Dictionary(grouping: data.runs) { calendar.startOfDay(for: $0.startedAt) }
        let week = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .map { Statistics.Day(date: $0, runs: perDay[$0]?.count ?? 0) }
        return Statistics(created: data.agents.count, running: data.agents.filter { $0.state == .running }.count,
                          runsToday: perDay[today]?.count ?? 0, waiting: data.approvals.count, week: week)
    }
}
