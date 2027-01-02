import Foundation

/// Настоящий бэкенд: переводит просьбы экранов в запросы к harness.
/// Запускает его при первой просьбе и поднимает после падения. Просьбы в это время ждут.
actor HarnessBackend: AgentBackend {
    /// Когда пробовать снова.
    struct Restarts: Sendable {
        /// Паузы перед повторами. Закончились: больше не пробуем, пока не попросит пользователь.
        /// В сумме дольше пяти секунд: столько прошлый harness может дорабатывать и держать данные.
        var pauses: [Duration] = [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4)]
        /// Проработал столько: прошлые падения больше не считаем.
        var healthyAfter = Duration.seconds(60)
    }

    /// Появляется с новыми шагами плана, тогда убираем отсюда.
    nonisolated let soon = Set(Feature.allCases)

    private let launch: @Sendable (_ language: String) async throws -> HarnessClient
    private let restarts: Restarts
    private var language: String
    /// Работающий harness или его запуск вместе с повторами.
    private var current: Task<HarnessClient, Error>?
    /// Неудачи подряд.
    private var failures = 0
    /// Почему больше не пробуем.
    private var failure: HarnessError?
    /// Экраны уже что-то пропустили и должны узнать о запуске.
    private var missedEvents = false
    private var isStopped = false
    private var subscribers: [UUID: AsyncStream<BackendEvent>.Continuation] = [:]

    /// `data`: папка с базой и журналом. nil: обычная, в Application Support.
    init(executable: URL, data: URL? = nil, language: String = Localization.code) {
        self.init(language: language) { language in
            try await HarnessClient.launch(executable: executable, arguments: data.map { ["-data", $0.path] } ?? [], language: language)
        }
    }

    init(language: String, restarts: Restarts = Restarts(), launch: @escaping @Sendable (_ language: String) async throws -> HarnessClient) {
        self.language = language
        self.launch = launch
        self.restarts = restarts
    }

    // MARK: - Связь

    private func client() async throws -> HarnessClient {
        if isStopped { throw CancellationError() }
        if let failure { throw failure }
        return try await (current ?? start()).value
    }

    /// Отдельная задача: если тот, кто попросил первым, передумал, остальным harness всё равно нужен.
    private func start() -> Task<HarnessClient, Error> {
        let starting = Task { try await launchUntilWorks() }
        current = starting
        return starting
    }

    private func launchUntilWorks() async throws -> HarnessClient {
        while true {
            if failures > 0 { try await Task.sleep(for: restarts.pauses[failures - 1]) }
            do {
                let client = try await launch(language)
                watch(client)
                return client
            } catch {
                try Task.checkCancellation()
                try count(error as? HarnessError ?? .cannotStart(error.localizedDescription))
            }
        }
    }

    /// Бросает ошибку, если пробовать больше не стоит.
    private func count(_ error: HarnessError) throws {
        failures += 1
        guard !error.mayPass || failures > restarts.pauses.count else { return }
        failure = error
        current = nil
        missedEvents = true
        emit(.unavailable(BackendError(BackendError.explaining(error))))
        throw error
    }

    private func watch(_ client: HarnessClient) {
        if missedEvents { emit(.restarted) }
        missedEvents = false
        let started = ContinuousClock.now
        Task {
            for await event in client.events { emit(event) }
            let exit = await client.ended()
            guard !isStopped else { return }
            if ContinuousClock.now - started >= restarts.healthyAfter { failures = 0 }
            missedEvents = true
            // Поднимаем сразу, не дожидаясь просьбы: по расписанию агенты работают и без открытых экранов.
            if (try? count(.stopped(exit))) != nil { _ = start() }
        }
    }

    func restart() async {
        guard failure != nil, !isStopped else { return }
        failure = nil
        failures = 0
        _ = try? await start().value
    }

    /// Ждёт, пока harness закончит работу.
    func stop() async {
        isStopped = true
        current?.cancel()
        _ = await (try? current?.value)?.stop()
    }

    private struct Nothing: Encodable {}

    private func get<Answer: Decodable>(_ method: String, _ params: some Encodable = Nothing()) async throws -> Answer {
        do { return try await client().call(method, params) } catch { throw BackendError.explaining(error) }
    }

    private func perform(_ method: String, _ params: some Encodable = Nothing()) async throws {
        do { try await client().perform(method, params) } catch { throw BackendError.explaining(error) }
    }

    /// Операция следующих шагов. Harness сам отвечает, что её ещё нет.
    /// Параметры не передаём: среди них бывают ключи.
    private func later<Answer>(_ method: String) async throws -> Answer {
        try await perform(method)
        throw BackendError(message: HarnessError.internalText)
    }

    private func later(_ method: String) async throws { try await perform(method) }

    // MARK: - События

    func events() -> AsyncStream<BackendEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: BackendEvent.self)
        continuation.onTermination = { [weak self] _ in Task { await self?.unsubscribe(id) } }
        subscribers[id] = continuation
        // Запуск мог сорваться раньше, чем экраны начали слушать.
        if let failure { continuation.yield(.unavailable(BackendError(BackendError.explaining(failure)))) }
        return stream
    }

    private func unsubscribe(_ id: UUID) { subscribers[id] = nil }

    private func emit(_ event: BackendEvent) { subscribers.values.forEach { $0.yield(event) } }

    // MARK: - Агенты

    private struct ByID: Encodable { var id: String }

    func agents() async throws -> [Agent] { try await get("agents.list") }

    func agent(id: Agent.ID) async throws -> Agent { try await get("agents.get", ByID(id: id)) }

    func save(_ agent: Agent) async throws -> Agent {
        struct Params: Encodable { var agent: Agent }
        return try await get("agents.save", Params(agent: agent))
    }

    func duplicateAgent(id: Agent.ID) async throws -> Agent { try await get("agents.duplicate", ByID(id: id)) }

    func deleteAgent(id: Agent.ID) async throws { try await perform("agents.delete", ByID(id: id)) }

    func setPaused(_ paused: Bool, agentID: Agent.ID) async throws {
        struct Params: Encodable { var id: String, paused: Bool }
        try await perform("agents.setPaused", Params(id: agentID, paused: paused))
    }

    func versions(agentID: Agent.ID) async throws -> [AgentVersion] { try await get("agents.versions", ByID(id: agentID)) }

    func restore(version: Int, agentID: Agent.ID) async throws -> Agent {
        struct Params: Encodable { var id: String, version: Int }
        return try await get("agents.restore", Params(id: agentID, version: version))
    }

    // MARK: - Черновик

    func catalog() async throws -> AgentCatalog { try await get("catalog.get") }

    func saveDraft(_ draft: AgentDraft) async throws {
        struct Params: Encodable { var draft: AgentDraft }
        try await perform("drafts.save", Params(draft: draft))
    }

    func draft(id: Agent.ID) async throws -> AgentDraft { try await get("drafts.get", ByID(id: id)) }

    func buildDraft(task: String, limits: RunLimits) async throws -> AsyncThrowingStream<DraftUpdate, Error> { try await later("drafts.build") }

    func proposeEdit(_ request: String, draft: AgentDraft) async throws -> DraftEdit { try await later("drafts.proposeEdit") }

    func testRun(draft: AgentDraft, message: String) async throws -> AsyncThrowingStream<RunStep, Error> { try await later("drafts.test") }

    // MARK: - Запуски, группы и разрешения

    /// Элемент списка, который пока всегда пуст.
    private struct Unknown: Decodable {}

    private func emptyList(_ method: String) async throws { let _: [Unknown] = try await get(method) }

    func startRun(agentID: Agent.ID, message: String?) async throws -> Run { try await later("runs.start") }
    func stopRun(id: Run.ID) async throws { try await later("runs.stop") }
    func runs() async throws -> [Run] { try await emptyList("runs.list"); return [] }
    func steps(runID: Run.ID) async throws -> [RunStep] { try await later("runs.steps") }

    func groups() async throws -> [AgentGroup] { try await emptyList("groups.list"); return [] }
    func group(id: AgentGroup.ID) async throws -> AgentGroup { try await later("groups.get") }
    func createGroup() async throws -> AgentGroup { try await later("groups.create") }
    func buildGroup(task: String) async throws -> AgentGroup { try await later("groups.build") }
    func saveGroup(_ group: AgentGroup) async throws { try await later("groups.save") }
    func deleteGroup(id: AgentGroup.ID) async throws { try await later("groups.delete") }
    func startGroup(id: AgentGroup.ID) async throws -> GroupRun { try await later("groups.start") }
    func stopGroup(id: AgentGroup.ID) async throws { try await later("groups.stop") }

    func approvals() async throws -> [Approval] { try await emptyList("approvals.list"); return [] }
    func approve(id: Approval.ID) async throws { try await later("approvals.approve") }
    func reject(id: Approval.ID, reason: String) async throws { try await later("approvals.reject") }

    // MARK: - Подключения

    func connections() async throws -> [Connection] { try await get("connections.list") }
    func check(_ credentials: Credentials) async throws -> ConnectionCheck { try await later("connections.check") }
    func findTelegramChat(token: String) async throws -> TelegramChat { try await later("telegram.findChat") }
    func sendTelegramTest(token: String, chat: TelegramChat) async throws { try await later("telegram.sendTest") }
    func saveConnection(_ credentials: Credentials) async throws -> Connection { try await later("connections.save") }
    func deleteConnection(id: Connection.ID) async throws { try await later("connections.delete") }

    // MARK: - Остальное

    /// Часовой пояс мог смениться, пока harness работал, поэтому передаём его каждый раз.
    private struct Zone: Encodable { var timeZone = TimeZone.autoupdatingCurrent.identifier }

    func templates() async throws -> [AgentTemplate] { try await get("templates.list", Zone()) }
    func statistics() async throws -> Statistics { try await get("statistics.get", Zone()) }
    func overview() async throws -> Overview { try await get("overview.get") }

    func setLanguage(_ code: String) async {
        struct Params: Encodable { var language: String }
        language = code
        // Ещё не запущен: узнает язык при запуске.
        if current != nil { try? await perform("settings.setLanguage", Params(language: code)) }
    }
}
