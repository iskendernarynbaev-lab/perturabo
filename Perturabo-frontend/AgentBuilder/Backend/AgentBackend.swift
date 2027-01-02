import Foundation

/// Всё, что экраны могут попросить. Экраны знают только этот протокол:
/// за ним HarnessBackend, а для отладки и тестов MockBackend.
protocol AgentBackend: Sendable {
    /// Чего этот бэкенд пока не умеет. Экраны показывают там «Скоро».
    var soon: Set<Feature> { get }

    // Агенты
    func agents() async throws -> [Agent]
    func agent(id: Agent.ID) async throws -> Agent
    @discardableResult func save(_ agent: Agent) async throws -> Agent
    @discardableResult func duplicateAgent(id: Agent.ID) async throws -> Agent
    func deleteAgent(id: Agent.ID) async throws
    func setPaused(_ paused: Bool, agentID: Agent.ID) async throws
    func versions(agentID: Agent.ID) async throws -> [AgentVersion]
    @discardableResult func restore(version: Int, agentID: Agent.ID) async throws -> Agent

    // Черновик
    /// Инструменты и модели, из которых можно выбирать.
    func catalog() async throws -> AgentCatalog
    /// Незаконченный черновик виден в списке агентов с состоянием `.draft`. Обычный `save` превращает его в агента.
    func saveDraft(_ draft: AgentDraft) async throws
    func draft(id: Agent.ID) async throws -> AgentDraft
    func buildDraft(task: String, limits: RunLimits) async throws -> AsyncThrowingStream<DraftUpdate, Error>
    func proposeEdit(_ request: String, draft: AgentDraft) async throws -> DraftEdit
    func testRun(draft: AgentDraft, message: String) async throws -> AsyncThrowingStream<RunStep, Error>

    // Запуски
    @discardableResult func startRun(agentID: Agent.ID, message: String?) async throws -> Run
    func stopRun(id: Run.ID) async throws
    func runs() async throws -> [Run]
    func steps(runID: Run.ID) async throws -> [RunStep]

    // Группы
    func groups() async throws -> [AgentGroup]
    func group(id: AgentGroup.ID) async throws -> AgentGroup
    /// Пустая группа, чтобы собрать её вручную.
    func createGroup() async throws -> AgentGroup
    /// Раскладывает сложную задачу на агентов и связи между ними.
    func buildGroup(task: String) async throws -> AgentGroup
    func saveGroup(_ group: AgentGroup) async throws
    func deleteGroup(id: AgentGroup.ID) async throws
    @discardableResult func startGroup(id: AgentGroup.ID) async throws -> GroupRun
    func stopGroup(id: AgentGroup.ID) async throws

    // Подтверждения
    func approvals() async throws -> [Approval]
    func approve(id: Approval.ID) async throws
    func reject(id: Approval.ID, reason: String) async throws

    // Подключения
    func connections() async throws -> [Connection]
    func check(_ credentials: Credentials) async throws -> ConnectionCheck
    /// Ждёт, пока боту напишут, и возвращает чат.
    func findTelegramChat(token: String) async throws -> TelegramChat
    func sendTelegramTest(token: String, chat: TelegramChat) async throws
    @discardableResult func saveConnection(_ credentials: Credentials) async throws -> Connection
    func deleteConnection(id: Connection.ID) async throws

    func templates() async throws -> [AgentTemplate]
    func statistics() async throws -> Statistics
    func overview() async throws -> Overview

    /// Язык ответов, шаблонов и ошибок: «ru» или «en».
    func setLanguage(_ code: String) async

    /// Общий поток событий. У каждого подписчика свой.
    func events() async -> AsyncStream<BackendEvent>

    /// Ещё одна попытка после события `unavailable`.
    func restart() async
    /// Приложение закрывается. Дальше просить ничего нельзя.
    func stop() async
}

/// Часть приложения, которая может быть ещё не готова.
enum Feature: CaseIterable, Sendable {
    /// Сборка черновика по описанию и правка словами.
    case building
    /// Запуски, чат, тест и расписание.
    case runs
    case groups
    case connections
}

extension AgentBackend {
    var soon: Set<Feature> { [] }
    func restart() async {}
    func stop() async {}

    @discardableResult func startRun(agentID: Agent.ID) async throws -> Run { try await startRun(agentID: agentID, message: nil) }

    /// Ставит на паузу всех, кого можно, и останавливает группы. Ошибка с одним агентом не мешает остальным.
    func pauseAll() async throws {
        var failure: Error?
        for agent in try await agents() where agent.state != .draft && agent.state != .paused {
            do { try await setPaused(true, agentID: agent.id) } catch { failure = error }
        }
        for group in try await groups() where group.lastRun?.state.isActive == true {
            do { try await stopGroup(id: group.id) } catch { failure = error }
        }
        if let failure { throw failure }
    }
}

enum BackendEvent: Sendable {
    case agentChanged(Agent)
    case agentDeleted(Agent.ID)
    case runChanged(Run)
    case stepAdded(Run.ID, RunStep)
    case runFinished(Run)
    case approvalRequested(Approval)
    case approvalResolved(Approval.ID)
    case connectionChanged(Connection)
    case groupChanged(AgentGroup)
    case groupDeleted(AgentGroup.ID)
    case groupRunChanged(GroupRun)
    /// Бэкенд не работает и сам уже не поднимется.
    case unavailable(BackendError)
    /// Бэкенд снова работает. Часть событий могла потеряться: списки стоит перечитать, открытое не трогать.
    case restarted
    /// Данные сменились целиком, всё нужно загрузить заново.
    case reset
}

/// Ошибка с понятным текстом и, если возможно, действием.
struct BackendError: LocalizedError, Hashable, Sendable {
    enum Action: Hashable, Sendable {
        case retry
        case reconnect(ConnectionService)
    }

    var message: String
    var action: Action?
    var errorDescription: String? { message }

    /// Любую ошибку приводим к виду, который можно показать.
    init(_ error: Error) {
        self = error as? BackendError ?? BackendError(message: error.localizedDescription, action: .retry)
    }

    init(message: String, action: Action? = nil) {
        self.message = message
        self.action = action
    }
}
