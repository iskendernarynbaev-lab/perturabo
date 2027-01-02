import Foundation
import Observation

/// Логика создания агента: описание, сборка, правка, тест и сохранение. Экраны только показывают её состояние.
@MainActor @Observable
final class DraftEditor {
    enum Phase { case describing, building, editing }
    enum SaveStatus { case untouched, saving, saved, failed }

    /// Один вопрос в тестовом чате и всё, что агент на него сделал.
    struct TestTurn: Identifiable {
        let id = UUID()
        let message: String
        var steps: [RunStep] = []
        var isRunning = true
        var error: BackendError?
    }

    private(set) var phase: Phase
    /// Сохранённый агент, которого правят. nil: это черновик, он сохраняется сам.
    private(set) var base: Agent?
    var isDraft: Bool { base == nil }
    var hasChanges: Bool { base.map { !draft.agent.hasSameContent(as: $0) } ?? false }
    var taskText = ""
    /// Лимиты новых агентов из настроек.
    var defaultLimits = RunLimits()
    private(set) var draft: AgentDraft
    /// Какие карточки уже собраны.
    private(set) var ready: Set<AgentField>
    /// Какие карточки раскрыты для правки.
    var expanded: Set<AgentField> = []
    private(set) var buildError: BackendError?
    private(set) var saveStatus = SaveStatus.untouched

    private(set) var catalog = AgentCatalog()
    private(set) var connected: Set<ConnectionService>?

    private(set) var turns: [TestTurn] = []
    private(set) var proposal: DraftEdit?
    private(set) var isProposing = false
    /// Растёт после каждой применённой правки: поле ввода очищается.
    private(set) var appliedCount = 0
    private(set) var proposalError: BackendError?

    @ObservationIgnored private let backend: any AgentBackend
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var testing: Task<Void, Never>?
    @ObservationIgnored private var proposing: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var isDirty = false
    /// Черновик точно записан, значит его нужно удалять.
    @ObservationIgnored private var isStored = false

    init(backend: any AgentBackend, saveDelay: Duration = .milliseconds(600)) {
        self.backend = backend
        self.saveDelay = saveDelay
        phase = .describing
        draft = AgentDraft(agent: .blank())
        ready = []
    }

    /// Продолжение сохранённого черновика.
    convenience init(backend: any AgentBackend, draft: AgentDraft) {
        self.init(backend: backend)
        self.draft = draft
        taskText = draft.agent.task
        showAll()
        saveStatus = .saved
        isStored = true
    }

    /// Шаблон сразу открывается заполненным. В список он попадёт после первой правки.
    convenience init(backend: any AgentBackend, template: Agent, limits: RunLimits = RunLimits()) {
        self.init(backend: backend)
        var agent = Agent.blank(task: template.task)
        agent.name = template.name
        agent.instructions = template.instructions
        agent.model = template.model
        agent.tools = template.tools
        agent.trigger = template.trigger
        agent.limits = limits
        agent.memory = template.memory
        agent.recipe = template.recipe
        draft = AgentDraft(agent: agent)
        taskText = agent.task
        showAll()
    }

    /// Правка готового агента: изменения уходят в новую версию только по кнопке.
    convenience init(backend: any AgentBackend, agent: Agent) {
        self.init(backend: backend)
        base = agent
        draft = AgentDraft(agent: agent)
        taskText = agent.task
        showAll()
    }

    /// Агент изменился снаружи. Несохранённые правки не трогаем.
    func rebase(on agent: Agent) {
        guard !hasChanges else { return }
        let sameContent = draft.agent.hasSameContent(as: agent)
        base = agent
        draft.agent = agent
        if !sameContent { dismissProposal(); draft.editedByHand = []; updateMissing() }
    }

    func revert() {
        guard let base else { return }
        dismissProposal()
        draft = AgentDraft(agent: base)
        expanded = []
        updateMissing()
    }

    private func showAll() {
        ready = Set(AgentField.allCases)
        phase = .editing
    }

    // MARK: - Описание и сборка

    var canBuild: Bool { !taskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func build() {
        guard phase == .describing, canBuild else { return }
        let task = taskText.trimmingCharacters(in: .whitespacesAndNewlines)
        buildError = nil
        ready = []
        draft = AgentDraft(agent: .blank(task: task, limits: defaultLimits))
        phase = .building
        building = Task {
            do {
                for try await update in try await backend.buildDraft(task: task, limits: defaultLimits) {
                    try Task.checkCancellation()
                    switch update {
                    case let .field(field, partial):
                        draft = partial
                        ready.insert(field)
                    case let .finished(result):
                        draft = result
                    }
                }
                try Task.checkCancellation()
                showAll()
                touch()
            } catch {
                guard !Task.isCancelled else { return }
                phase = .describing
                buildError = BackendError(error)
            }
        }
    }

    /// Текст задачи остаётся, собранное отбрасываем.
    func cancelBuild() {
        guard phase == .building else { return }
        building?.cancel()
        phase = .describing
        ready = []
    }

    func fillManually() {
        draft = AgentDraft(agent: .blank(task: taskText.trimmingCharacters(in: .whitespacesAndNewlines), limits: defaultLimits))
        expanded = [.instructions]
        buildError = nil
        showAll()
    }

    // MARK: - Правка вручную

    /// Отмечает поле как изменённое руками, если значение действительно изменилось.
    func edit(_ field: AgentField, _ change: (inout Agent) -> Void) {
        let before = draft.agent
        change(&draft.agent)
        guard draft.agent != before else { return }
        draft.editedByHand.insert(field)
        draft.guesses.removeAll { $0.field == field }
        updateMissing()
        touch()
    }

    /// Задача и память ни с какой карточкой черновика не связаны.
    func editOther(_ change: (inout Agent) -> Void) {
        let before = draft.agent
        change(&draft.agent)
        if draft.agent != before { touch() }
    }

    func keep(_ guess: DraftGuess) {
        draft.guesses.removeAll { $0.id == guess.id }
        touch()
    }

    func change(_ guess: DraftGuess) {
        expanded.insert(guess.field)
        keep(guess)
    }

    // MARK: - Инструменты и подключения

    func loadContext() async {
        if catalog.tools.isEmpty, let new = try? await backend.catalog() { catalog = new }
        guard let connections = try? await backend.connections() else { return }
        connected = Set(connections.filter { $0.state == .connected }.map(\.service))
        updateMissing()
    }

    private func updateMissing() {
        guard let connected else { return }
        draft.missing = draft.agent.missingServices(connected: connected)
    }

    var unusedTools: [AgentTool] { catalog.tools.filter { t in !draft.agent.tools.contains { $0.name == t.name } } }

    // MARK: - Правка словами

    func propose(_ request: String) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .editing, !request.isEmpty, !isProposing else { return }
        proposal = nil
        proposalError = nil
        isProposing = true
        proposing = Task {
            do {
                let edit = try await backend.proposeEdit(request, draft: draft)
                guard !Task.isCancelled else { return }
                proposal = edit
            } catch {
                guard !Task.isCancelled else { return }
                proposalError = BackendError(error)
            }
            isProposing = false
        }
    }

    /// `overwriting`: поля, изменённые вручную, которые пользователь разрешил заменить.
    func applyProposal(overwriting allowed: Set<AgentField> = []) {
        guard let proposal else { return }
        // Поле могли поправить руками уже после предложения, поэтому проверяем ещё раз.
        let fields = Set(proposal.changes.map(\.field)).filter { !draft.editedByHand.contains($0) || allowed.contains($0) }
        draft.take(fields, from: proposal.result)
        draft.guesses.removeAll { fields.contains($0.field) }
        self.proposal = nil
        appliedCount += 1
        updateMissing()
        touch()
    }

    func dismissProposal() {
        proposing?.cancel()
        isProposing = false
        proposal = nil
        proposalError = nil
    }

    // MARK: - Тест

    var isTesting: Bool { turns.last?.isRunning == true }
    var canTest: Bool { phase == .editing && !isTesting && !isBlank(draft.agent.instructions) }

    func test(_ message: String) {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canTest, !message.isEmpty else { return }
        turns.append(TestTurn(message: message))
        let index = turns.count - 1
        testing = Task {
            do {
                for try await step in try await backend.testRun(draft: draft, message: message) { turns[index].steps.append(step) }
            } catch {
                if !Task.isCancelled { turns[index].error = BackendError(error) }
            }
            turns[index].isRunning = false
        }
    }

    func stopTest() { testing?.cancel() }

    // MARK: - Сохранение

    var canSave: Bool { phase == .editing && !isBlank(draft.agent.name) && !isBlank(draft.agent.instructions) }

    private func isBlank(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }

    /// Черновик изменился: сохраняем после короткой паузы в наборе.
    private func touch() {
        guard isDraft else { return }
        isDirty = true
        let previous = stopSaving()
        saving = Task {
            // Записи идут строго друг за другом: старая не должна лечь поверх новой.
            await previous?.value
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            await saveNow()
        }
    }

    /// Отменяет автосохранение. Уже отправленная запись может успеть, поэтому конца задачи нужно дождаться.
    private func stopSaving() -> Task<Void, Never>? {
        saving?.cancel()
        return saving
    }

    func saveNow() async {
        guard isDirty else { return }
        isDirty = false
        saveStatus = .saving
        do {
            try await backend.saveDraft(draft)
            isStored = true
            saveStatus = isDirty ? .saving : .saved
        } catch {
            guard !Task.isCancelled else { isDirty = true; return }
            isDirty = true
            saveStatus = .failed
        }
    }

    /// Экран закрывают: останавливаем работу и дописываем несохранённое.
    func suspend() {
        cancelBuild()
        stopTest()
        dismissProposal()
        guard phase == .editing, isDirty || saveStatus == .saving else { return }
        let previous = stopSaving()
        saving = Task {
            await previous?.value
            // Отменённое сохранение могло записать не последнюю версию.
            isDirty = true
            await saveNow()
        }
    }

    /// Ждёт, пока запишется всё, что уже отправлено на запись.
    func settled() async { await saving?.value }

    /// Черновик становится агентом.
    func finish() async throws {
        guard canSave else { return }
        // Запоздавшее автосохранение снова сделало бы агента черновиком.
        await stopSaving()?.value
        var agent = draft.agent
        agent.name = agent.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isDraft {
            let edited = draft.agent
            let saved = try await backend.save(agent)
            base = saved
            // Во время сохранения могли печатать дальше: такие правки остаются несохранёнными.
            if draft.agent == edited { draft = AgentDraft(agent: saved, missing: draft.missing) }
            return
        }
        agent.state = .idle
        do { try await backend.save(agent) } catch {
            touch()
            throw error
        }
        stopTest()
        isDirty = false
    }

    func discard() async throws {
        // Запоздавшее автосохранение вернуло бы удалённый черновик.
        await stopSaving()?.value
        isDirty = false
        stopTest()
        if isStored { try await backend.deleteAgent(id: draft.agent.id) }
    }

    /// Esc: сначала закрывает то, что открыто поверх черновика.
    func dismissTopLayer() -> Bool {
        if proposal != nil || isProposing || proposalError != nil { dismissProposal(); return true }
        if phase == .building { cancelBuild(); return true }
        return false
    }
}
