import Foundation
import Observation

/// Логика страницы агента. Живёт, пока открыто приложение: несохранённые правки и текст в чате не теряются.
@MainActor @Observable
final class AgentPage {
    enum Tab: CaseIterable { case overview, chat, settings, versions }

    let id: Agent.ID
    var tab = Tab.overview
    private(set) var agent: Agent?
    private(set) var error: BackendError?
    private(set) var runs: [Run] = []
    private(set) var runsError: BackendError?
    private(set) var hasLoadedRuns = false
    /// Вкладка «Настройки»: те же карточки, что в черновике.
    private(set) var settings: DraftEditor?

    private(set) var versions: [AgentVersion]?
    private(set) var versionsError: BackendError?
    /// Версия, раскрытая для сравнения с текущей.
    var compared: Int?

    var message = ""
    private(set) var isSending = false

    @ObservationIgnored private let backend: any AgentBackend
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherRefresh = false

    init(id: Agent.ID, backend: any AgentBackend) {
        self.id = id
        self.backend = backend
    }

    // MARK: Данные

    /// Частые события не отменяют начатую загрузку, а дают один повтор.
    func refresh() {
        guard refreshing == nil else { needsAnotherRefresh = true; return }
        refreshing = Task {
            repeat {
                needsAnotherRefresh = false
                await load()
            } while needsAnotherRefresh
            refreshing = nil
        }
    }

    func load() async {
        async let loadedAgent = backend.agent(id: id)
        async let loadedRuns = backend.runs()
        do {
            accept(try await loadedAgent)
            error = nil
        } catch { if agent == nil { self.error = BackendError(error) } }
        do {
            runs = try await loadedRuns.filter { $0.agentID == id }
            hasLoadedRuns = true
            runsError = nil
        } catch { if !hasLoadedRuns { runsError = BackendError(error) } }
        await settings?.loadContext()
    }

    private func accept(_ new: Agent) {
        // Ответ, отправленный до сохранения, может прийти после него.
        if let agent, new.version < agent.version { return }
        agent = new
        if let settings { settings.rebase(on: new) } else { settings = DraftEditor(backend: backend, agent: new) }
    }

    func loadVersions() async {
        do {
            versions = try await backend.versions(agentID: id)
            versionsError = nil
        } catch { if !Task.isCancelled, versions == nil { versionsError = BackendError(error) } }
    }

    // MARK: Что показать

    var activeRun: Run? { runs.first { $0.state.isActive } }
    var recentRuns: [Run] { Array(runs.prefix(5)) }
    /// Разговор по порядку: старое сверху.
    var conversation: [Run] { runs.filter { $0.message != nil }.sorted { $0.startedAt < $1.startedAt } }

    var missing: [ConnectionService] {
        guard let agent, let connected = settings?.connected else { return [] }
        return agent.missingServices(connected: connected)
    }

    var canSend: Bool {
        !isSending && activeRun == nil && agent != nil && agent?.state != .paused && !message.allSatisfy(\.isWhitespace)
    }

    // MARK: Действия

    func start(message: String? = nil) async throws {
        let run = try await backend.startRun(agentID: id, message: message)
        if !runs.contains(where: { $0.id == run.id }) { runs.insert(run, at: 0) }
    }

    /// Текст остаётся в поле, если отправить не удалось.
    func send() async throws {
        guard canSend else { return }
        let sent = message
        isSending = true
        defer { isSending = false }
        try await start(message: sent.trimmingCharacters(in: .whitespacesAndNewlines))
        if message == sent { message = "" }
    }

    func stop() async throws {
        if let activeRun { try await backend.stopRun(id: activeRun.id) }
    }

    func saveSettings() async throws {
        guard let settings else { return }
        try await settings.finish()
        agent = settings.base ?? agent
    }

    /// Возвращённая версия сохраняется как новая. Несохранённые правки пропадают, об этом экран спрашивает заранее.
    func restore(version: Int) async throws {
        let restored = try await backend.restore(version: version, agentID: id)
        settings?.revert()
        accept(restored)
        compared = nil
    }
}
