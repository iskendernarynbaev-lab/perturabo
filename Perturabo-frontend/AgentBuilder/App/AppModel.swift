import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case home, agents, groups, templates, runs, connections, settings
    var id: Self { self }

    /// Вкладки верхней панели. Настройки открываются отдельной кнопкой.
    static let tabs: [AppSection] = [.home, .agents, .groups, .templates, .runs, .connections]

    var title: LocalizedStringKey {
        switch self {
        case .home: "Главная"
        case .agents: "Агенты"
        case .groups: "Группы"
        case .templates: "Шаблоны"
        case .runs: "Запуски"
        case .connections: "Подключения"
        case .settings: "Настройки"
        }
    }

    /// То же для меню: туда язык окна не доходит.
    var name: String {
        switch self {
        case .home: L("Главная")
        case .agents: L("Агенты")
        case .groups: L("Группы")
        case .templates: L("Шаблоны")
        case .runs: L("Запуски")
        case .connections: L("Подключения")
        case .settings: L("Настройки")
        }
    }
}

/// Страница поверх раздела. «Назад» возвращает туда, откуда пришли.
enum Route: Hashable {
    case agent(Agent.ID)
    case run(Run.ID)
    case group(AgentGroup.ID)
    case newGroup
}

/// Загруженные списки. Живут дольше экранов: при возврате список виден сразу и тихо обновляется.
@MainActor
struct Lists {
    let agents = Loader<[Agent]>()
    let groups = Loader<[AgentGroup]>()
    let runs = Loader<[Run]>()
    let templates = Loader<[AgentTemplate]>()
    let connections = Loader<[Connection]>()
}

/// Общее состояние окна: раздел, мозг, статистика и подписка на события.
@MainActor @Observable
final class AppModel {
    let backend: any AgentBackend
    let brain = BrainState()
    let lists = Lists()

    private(set) var section = AppSection.home
    private(set) var statistics: Statistics?
    /// Бэкенд не работает: вместо экранов показываем причину.
    private(set) var failure: BackendError?
    private(set) var isRestarting = false
    /// Данные для строки меню.
    let overview = Loader<Overview>()
    /// Растёт, когда данные изменились: экраны тихо перечитывают списки.
    private(set) var revision = 0
    /// Растёт, когда данные сменились целиком: экраны начинают с загрузки.
    private(set) var epoch = 0
    /// Язык интерфейса. Окна перерисовываются сразу, черновики и раздел остаются.
    var language = Preferences.language {
        didSet {
            guard language != oldValue else { return }
            Preferences.language = language
            Localization.use(language)
            Task {
                await backend.setLanguage(Localization.code)
                revision += 1
            }
        }
    }
    var keepsRunning = Preferences.keepsRunning { didSet { Preferences.keepsRunning = keepsRunning } }
    var defaultLimits = Preferences.limits { didSet { Preferences.limits = defaultLimits } }
    var agentFilter = AgentFilter.all
    var agentSearch = ""
    /// ⌘F: поле поиска забирает фокус, как только появится на экране.
    var wantsSearchFocus = false
    var runQuery = RunQuery()
    private(set) var path: [Route] = []
    /// Агент, про удаление которого спрашиваем.
    var agentToDelete: Agent?
    var groupToDelete: AgentGroup?
    /// Задача новой группы: не теряется, если уйти с экрана.
    var newGroupTask = ""
    /// Запрос этого запуска показываем первым.
    private(set) var approvalFocus: Run.ID?
    /// Открытое создание агента, поверх основного экрана.
    private(set) var editor: DraftEditor?
    /// Открытая форма подключения, поверх всего остального.
    private(set) var connectionEditor: ConnectionEditor?
    var isShowingApprovals = false
    /// Ошибка действия, показывается внизу окна.
    private(set) var actionError: BackendError?
    @ObservationIgnored private var pages: [Agent.ID: AgentPage] = [:]
    @ObservationIgnored private var feeds: [Run.ID: RunFeed] = [:]
    @ObservationIgnored private var groupPages: [AgentGroup.ID: GroupPage] = [:]
    /// Сколько агентов сейчас работает в каждой группе: их видно на мозге.
    @ObservationIgnored private var runningInGroups: [AgentGroup.ID: Int] = [:]
    @ObservationIgnored private var failedAction: (() async throws -> Void)?
    /// Незаконченные черновики этого сеанса: возвращаются вместе с тестовым чатом.
    @ObservationIgnored private var editors: [Agent.ID: DraftEditor] = [:]
    /// Текст задачи, который ввели, но ещё не собрали.
    @ObservationIgnored private var undescribed: DraftEditor?
    @ObservationIgnored private var refresh: Task<Void, Never>?

    init(backend: any AgentBackend) {
        self.backend = backend
        brain.accent = Preferences.accent
        brain.quality = Preferences.quality
        brain.followsCursor = Preferences.followsCursor
        // Не привязано к окну: строке меню события нужны и когда оно закрыто.
        Task { await listen() }
    }

    /// Без явного фильтра список открывается целиком.
    func go(_ section: AppSection, agents: AgentFilter = .all, runs: RunQuery = RunQuery()) {
        self.section = section
        agentFilter = agents
        agentSearch = ""
        runQuery = runs
        path = []
        isShowingApprovals = false
        closeConnection()
        closeEditor()
        dismissError()
    }

    func findAgent() {
        if section != .agents || !path.isEmpty || editor != nil { go(.agents) }
        wantsSearchFocus = true
    }

    // MARK: Страницы

    func open(_ route: Route) {
        dismissError()
        if let i = path.firstIndex(of: route) { path.removeSubrange((i + 1)...) } else { path.append(route) }
    }

    /// Черновик продолжаем, у готового агента открываем страницу.
    func open(_ agent: Agent, tab: AgentPage.Tab = .overview) {
        if agent.state == .draft { openDraft(id: agent.id); return }
        page(agent.id).tab = tab
        open(.agent(agent.id))
    }

    func open(_ run: Run) {
        _ = feed(run.id, run: run)
        open(.run(run.id))
    }

    func back() { _ = path.popLast() }

    func page(_ id: Agent.ID) -> AgentPage {
        if let page = pages[id] { return page }
        let page = AgentPage(id: id, backend: backend)
        pages[id] = page
        return page
    }

    func feed(_ id: Run.ID, run: Run? = nil) -> RunFeed {
        if let feed = feeds[id] { return feed }
        let feed = RunFeed(id: id, run: run, backend: backend)
        feeds[id] = feed
        return feed
    }

    func groupPage(_ id: AgentGroup.ID) -> GroupPage {
        if let page = groupPages[id] { return page }
        let page = GroupPage(id: id, backend: backend)
        groupPages[id] = page
        return page
    }

    /// Созданная группа встаёт на место экрана «Новая группа».
    func replaceNewGroup(with group: AgentGroup) {
        path.removeAll { $0 == .newGroup }
        open(.group(group.id))
    }

    func delete(_ group: AgentGroup) { perform { [backend] in try await backend.deleteGroup(id: group.id) } }

    func showApprovals(for run: Run.ID? = nil) {
        approvalFocus = run
        isShowingApprovals = true
    }

    // MARK: Агенты

    func run(_ agent: Agent) { perform { [backend] in try await backend.startRun(agentID: agent.id) } }

    func setPaused(_ paused: Bool, _ agent: Agent) { perform { [backend] in try await backend.setPaused(paused, agentID: agent.id) } }

    func duplicate(_ agent: Agent) { perform { [backend] in try await backend.duplicateAgent(id: agent.id) } }

    func delete(_ agent: Agent) { perform { [backend] in try await backend.deleteAgent(id: agent.id) } }

    // MARK: Подключения

    func connect(_ service: ConnectionService) {
        perform { [self] in
            let current = try await backend.connections().first { $0.service == service }
            closeConnection()
            connectionEditor = ConnectionEditor(service: service, current: current, backend: backend) { [weak self] in self?.closeConnection() }
        }
    }

    func closeConnection() {
        connectionEditor?.close()
        connectionEditor = nil
    }

    // MARK: Создание агента

    func createAgent() {
        guard editor == nil else { return }
        isShowingApprovals = false
        let new = undescribed ?? DraftEditor(backend: backend)
        new.defaultLimits = defaultLimits
        editor = new
    }

    func createAgent(from template: AgentTemplate) {
        guard let blank = template.blank else { return }
        closeEditor()
        editor = DraftEditor(backend: backend, template: blank, limits: defaultLimits)
    }

    func openDraft(id: Agent.ID) {
        if let known = editors[id] { editor = known; return }
        perform { [self] in
            let draft = try await backend.draft(id: id)
            guard editor == nil else { return }
            editor = DraftEditor(backend: backend, draft: draft)
        }
    }

    func closeEditor() {
        guard let editor else { return }
        editor.suspend()
        if editor.phase == .editing { editors[editor.draft.agent.id] = editor; undescribed = nil } else { undescribed = editor }
        self.editor = nil
    }

    func finishEditor() {
        perform { [self] in
            guard let editor else { return }
            try await editor.finish()
            forget(editor)
            go(.agents)
        }
    }

    func deleteDraft() {
        perform { [self] in
            guard let editor else { return }
            try await editor.discard()
            forget(editor)
        }
    }

    private func forget(_ editor: DraftEditor) {
        editors[editor.draft.agent.id] = nil
        undescribed = nil
        if self.editor === editor { self.editor = nil }
    }

    /// Esc закрывает верхний слой.
    func escape() {
        if failure != nil { return }
        if connectionEditor != nil { closeConnection() }
        else if isShowingApprovals { isShowingApprovals = false }
        else if let editor { if !editor.dismissTopLayer() { closeEditor() } }
        else if actionError != nil { dismissError() }
        else if case let .group(id) = path.last, groupPage(id).selection != nil { groupPage(id).selection = nil }
        else if !path.isEmpty { back() }
        else if section == .agents { agentSearch = "" }
    }

    // MARK: События

    /// Живёт, пока работает приложение.
    private func listen() async {
        let events = await backend.events()
        // Отдельно: при сбое первые числа не придут, а узнать о нём нужно сразу.
        Task { await refreshStatistics() }
        for await event in events { handle(event) }
    }

    private func handle(_ event: BackendEvent) {
        switch event {
        case let .stepAdded(id, _): feeds[id]?.handle(event)
        case let .runChanged(run), let .runFinished(run): feeds[run.id]?.handle(event)
        default: break
        }
        switch event {
        case let .agentDeleted(id):
            pages[id] = nil
            editors[id] = nil
            path.removeAll { $0 == .agent(id) }
        case let .groupDeleted(id):
            groupPages[id] = nil
            runningInGroups[id] = nil
            path.removeAll { $0 == .group(id) }
        case let .groupRunChanged(run):
            groupPages[run.groupID]?.accept(run)
            runningInGroups[run.groupID] = run.runningCount
            if run.state == .completed { brain.send(.runCompleted) }
            if run.state == .failed { brain.send(.runFailed) }
        case .stepAdded: return
        case let .unavailable(error):
            failure = error
            return
        case .restarted:
            failure = nil
            dismissError()
        case let .runFinished(run):
            switch run.state {
            case .completed: brain.send(.runCompleted)
            case .failed: brain.send(.runFailed)
            default: break
            }
        case .reset:
            epoch += 1
            statistics = nil
            closeConnection()
            editor?.suspend()
            editor = nil
            editors = [:]
            pages = [:]
            feeds = [:]
            groupPages = [:]
            runningInGroups = [:]
            path = []
            undescribed = nil
            dismissError()
        default: break
        }
        scheduleRefresh()
    }

    /// Несколько событий подряд дают одно обновление. Не сдвигаем срок, иначе частые события его отложат навсегда.
    private func scheduleRefresh() {
        guard refresh == nil else { return }
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(150))
            refresh = nil
            revision += 1
            await refreshStatistics()
        }
    }

    private func refreshStatistics() async {
        let epoch = epoch
        overview.load(epoch: epoch, backend.overview)
        guard let new = try? await backend.statistics() else {
            // Без первых чисел Главная так и осталась бы заглушкой: пробуем ещё раз.
            if statistics == nil, failure == nil, epoch == self.epoch {
                try? await Task.sleep(for: .seconds(3))
                scheduleRefresh()
            }
            return
        }
        guard epoch == self.epoch else { return }
        statistics = new
        brain.runningAgents = new.running + runningInGroups.values.reduce(0, +)
        brain.needsAnswer = new.waiting > 0
    }

    // MARK: Бэкенд

    func isSoon(_ feature: Feature) -> Bool { backend.soon.contains(feature) }

    func restartBackend() {
        guard !isRestarting else { return }
        isRestarting = true
        Task {
            await backend.restart()
            isRestarting = false
        }
    }

    /// Приложение закрывается: дописываем черновики и даём бэкенду закончить.
    func shutDown() async {
        closeEditor()
        for editor in editors.values { await editor.settled() }
        await backend.stop()
    }

    // MARK: Действия

    /// Выполняет действие и показывает ошибку, если оно не удалось.
    func perform(_ action: @escaping () async throws -> Void, onError: @escaping () -> Void = {}) {
        dismissError()
        Task {
            do { try await action() } catch {
                actionError = BackendError(error)
                failedAction = action
                onError()
            }
        }
    }

    /// Короткое объяснение внизу окна, само исчезает.
    func hint(_ text: String) {
        let hint = BackendError(message: text)
        dismissError()
        actionError = hint
        Task {
            try? await Task.sleep(for: .seconds(4))
            if actionError == hint { dismissError() }
        }
    }

    func retryFailedAction() { if let failedAction { perform(failedAction) } }

    func dismissError() {
        actionError = nil
        failedAction = nil
    }
}
