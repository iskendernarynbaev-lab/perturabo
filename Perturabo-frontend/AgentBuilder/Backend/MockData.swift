import Foundation

enum MockScenario: String, CaseIterable, Identifiable, Sendable {
    case empty, normal, needsAnswer, busy, errors, slow
    var id: Self { self }

    var title: String {
        switch self {
        case .empty: L("Пусто")
        case .normal: L("Обычный день")
        case .needsAnswer: L("Нужен ответ")
        case .busy: L("Много работы")
        case .errors: L("Ошибки")
        case .slow: L("Медленно")
        }
    }
}

/// Начальные данные каждого сценария.
struct MockData {
    var agents: [Agent] = []
    var runs: [Run] = []
    var steps: [Run.ID: [RunStep]] = [:]
    var approvals: [Approval] = []
    var connections: [Connection] = ConnectionService.allCases.map {
        Connection(id: $0.rawValue, service: $0, name: "", state: .notConnected)
    }
    var drafts: [Agent.ID: AgentDraft] = [:]
    var versions: [Agent.ID: [AgentVersion]] = [:]
    var groups: [AgentGroup] = []

    static var jiraMessage: String { t(MockText.jiraMessage) }

    static let weekdayMorning = AgentTrigger.schedule(AgentSchedule(
        times: [.init(hour: 9, minute: 0)], weekdays: AgentSchedule.workdays, timeZone: .current))

    static let jiraTool = AgentTool(name: "jira.search", title: "Jira", permission: .auto, service: .jira,
                                    parameters: ["jql": "assignee = currentUser() AND statusCategory != Done"])
    static let telegramTool = AgentTool(name: "telegram.send", title: "Telegram", permission: .auto, service: .telegram,
                                        parameters: ["chat": "selected"])

    static func agent(_ id: String, _ name: String, task: String, instructions: String = "", tools: [AgentTool] = [],
                      trigger: AgentTrigger = .chat, state: AgentState = .idle, now: Date) -> Agent {
        Agent(id: id, name: name, task: task, instructions: instructions.isEmpty ? task : instructions, model: nil, tools: tools,
              trigger: trigger, limits: RunLimits(), memory: false, state: state, version: 1, updatedAt: now.addingTimeInterval(-86_400))
    }

    static func jiraAgent(now: Date) -> Agent {
        agent("jira", t("Сводка Jira"), task: t("Каждое утро присылай в Telegram сводку моих задач из Jira"),
              instructions: t("Возьми незавершённые задачи из Jira, сравни с прошлой сводкой, сгруппируй по статусам и отправь в Telegram. В начале одной фразой скажи, на что обратить внимание."),
              tools: [jiraTool, telegramTool], trigger: weekdayMorning, now: now)
    }

    static func templates(now: Date) -> [AgentTemplate] {
        [
            AgentTemplate(id: "jira-telegram", title: t("Сводка Jira в Telegram"),
                          summary: t("В заданное время собирает твои задачи и изменения и присылает сводку."),
                          services: [.jira, .telegram], blank: jiraAgent(now: now)),
            AgentTemplate(id: "news", title: t("Сводка новостей по теме"),
                          summary: t("Следит за темой и коротко пересказывает главное."), services: [.telegram]),
            AgentTemplate(id: "docs", title: t("Ответы по моим документам"),
                          summary: t("Отвечает на вопросы по файлам, которые ты выбрал."), services: [.model]),
        ]
    }

    static func sampleSteps(runID: String, start: Date) -> [RunStep] {
        [
            RunStep(id: "\(runID)-1", kind: .model, title: t("Решает, что сделать"), input: t("Собери сводку по задачам"),
                    output: t("Нужно запросить задачи в Jira"), startedAt: start, duration: 1.4, cost: Decimal(string: "0.004")!),
            RunStep(id: "\(runID)-2", kind: .tool, title: "jira.search", input: #"{"jql": "assignee = currentUser()"}"#,
                    output: t("Найдено задач: 4"), startedAt: start.addingTimeInterval(1.4), duration: 0.8, cost: 0),
            RunStep(id: "\(runID)-3", kind: .model, title: t("Пишет вступление"), input: t("4 задачи, 2 изменения"),
                    output: t("Главное: ABC-20 новая и со сроком завтра."), startedAt: start.addingTimeInterval(2.2), duration: 2.1,
                    cost: Decimal(string: "0.009")!),
            RunStep(id: "\(runID)-4", kind: .tool, title: "telegram.send", input: jiraMessage, output: t("Отправлено"),
                    startedAt: start.addingTimeInterval(4.3), duration: 0.5, cost: 0),
        ]
    }

    static func make(_ scenario: MockScenario, now: Date) -> MockData {
        var data = MockData()
        if scenario == .empty { return data }

        data.connections = [
            Connection(id: "jira", service: .jira, name: "mycompany.atlassian.net", state: .connected,
                       tokenExpiresAt: now.addingTimeInterval(200 * 86_400)),
            Connection(id: "telegram", service: .telegram, name: t("Мой чат"), state: .connected),
            Connection(id: "model", service: .model, name: t("Модель по умолчанию"), state: .connected),
        ]
        data.agents = [
            jiraAgent(now: now),
            agent("mail", t("Разбор почты"), task: t("Разбирай входящие письма и отмечай важные"), now: now),
            agent("jobs", t("Поиск вакансий"), task: t("Ищи новые вакансии по моим условиям"), now: now),
            agent("news", t("Новости отрасли"), task: t("Раз в неделю собирай главные новости"), state: .paused, now: now),
        ]

        data.groups = [reportGroup(now: now)]

        // История за неделю: сегодня и шесть дней назад.
        for (daysAgo, count) in [3, 5, 2, 6, 4, 3, 5].enumerated() {
            for i in 0..<count {
                let start = now.addingTimeInterval(-Double(daysAgo) * 86_400 - Double(i) * 1_500 - 300)
                data.addRun(id: "run-\(daysAgo)-\(i)", agent: data.agents[i % 3], state: i == 4 ? .stopped : .completed, start: start)
            }
        }

        switch scenario {
        case .empty: break
        case .normal, .slow:
            data.start(agent: 1, now: now)
        case .needsAnswer:
            data.agents[0].tools[1].permission = .ask
            data.start(agent: 0, state: .waitingForAnswer, now: now)
        case .busy:
            for i in 1...9 {
                data.agents.append(agent("extra-\(i)", t("Агент \(i)", "Agent \(i)"), task: t("Проверка большого списка"), now: now))
            }
            for i in data.agents.indices where data.agents[i].state == .idle { data.start(agent: i, now: now) }
        case .errors:
            data.connections[0].state = .needsNewToken
            data.connections[0].tokenExpiresAt = now.addingTimeInterval(-86_400)
            data.agents[0].state = .paused
            data.addRun(id: "run-expired", agent: data.agents[0], state: .failed, start: now.addingTimeInterval(-240),
                        failure: BackendError(message: t("Токен Jira истёк."), action: .reconnect(.jira)))
            data.addRun(id: "run-offline", agent: data.agents[1], state: .failed, start: now.addingTimeInterval(-180),
                        failure: BackendError(message: t("Нет сети. Проверь подключение к интернету."), action: .retry))
            data.addRun(id: "run-limit", agent: data.agents[2], state: .limitReached, start: now.addingTimeInterval(-120),
                        failure: BackendError(message: t("Достигнут лимит: 30 шагов.")))
        }
        data.runs.sort { $0.startedAt > $1.startedAt }
        for a in data.agents { data.versions[a.id] = [AgentVersion(number: 1, date: a.updatedAt, agent: a)] }
        return data
    }

    private mutating func addRun(id: String, agent: Agent, state: RunState, start: Date, failure: BackendError? = nil) {
        let all = Self.sampleSteps(runID: id, start: start)
        var steps = state == .completed ? all : Array(all.prefix(3))
        if state == .limitReached {
            // Агент ходит по кругу, пока не упрётся в 30 шагов.
            steps = (0..<30).map { n in
                let s = all[n % 3]
                return RunStep(id: "\(id)-\(n + 1)", kind: s.kind, title: s.title, input: s.input, output: s.output,
                               startedAt: start.addingTimeInterval(Double(n) * 1.5), duration: s.duration, cost: s.cost)
            }
        }
        self.steps[id] = steps
        runs.append(Run(id: id, agentID: agent.id, agentName: agent.name, agentVersion: 1, state: state, startedAt: start,
                        finishedAt: state.isActive ? nil : start.addingTimeInterval(max(5, Double(steps.count) * 1.5)), stepCount: steps.count,
                        cost: steps.reduce(0) { $0 + $1.cost }, failure: failure))
    }

    private mutating func start(agent index: Int, state: RunState = .running, now: Date) {
        let id = "live-\(agents[index].id)"
        addRun(id: id, agent: agents[index], state: state, start: now.addingTimeInterval(-30))
        agents[index].state = state == .waitingForAnswer ? .waitingForAnswer : .running
        if state == .waitingForAnswer { approvals.append(Self.approval(runID: id, agentName: agents[index].name, now: now)) }
    }

    static func approval(runID: String, agentName: String, now: Date) -> Approval {
        Approval(id: "approval-\(runID)", runID: runID, agentName: agentName, action: t("Отправить сообщение в Telegram"),
                 recipient: t("Мой чат"), details: jiraMessage, createdAt: now)
    }
}
