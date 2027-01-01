import Foundation
import Observation

/// Логика страницы группы: правка графа, отмена, автосохранение и ход запуска.
@MainActor @Observable
final class GroupPage {
    enum Selection: Hashable { case node(GroupNode.ID), link(GroupLink) }

    let id: AgentGroup.ID
    private(set) var group: AgentGroup?
    private(set) var run: GroupRun?
    private(set) var agents: [Agent]?
    private(set) var error: BackendError?
    private(set) var saveError: BackendError?
    var selection: Selection?

    @ObservationIgnored private let backend: any AgentBackend
    @ObservationIgnored private var edits = 0
    @ObservationIgnored private var savedEdits = 0
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(id: AgentGroup.ID, backend: any AgentBackend) {
        self.id = id
        self.backend = backend
    }

    // MARK: Данные

    func load() async {
        let before = edits
        async let loadedGroup = backend.group(id: id)
        async let loadedAgents = backend.agents()
        do {
            let new = try await loadedGroup
            // Ответ, отправленный до правки, не должен её затереть.
            if edits == before, savedEdits == edits { group = new }
            accept(new.lastRun)
            error = nil
        } catch { if group == nil, !(error is CancellationError) { self.error = BackendError(error) } }
        if let new = try? await loadedAgents { agents = new }
    }

    /// События приходят по порядку, а ответ на загрузку может опоздать.
    func accept(_ new: GroupRun?) {
        guard let new else { return }
        if let run, run.id == new.id ? !run.state.isActive : run.startedAt > new.startedAt { return }
        run = new
    }

    var isRunning: Bool { run?.state.isActive == true }
    var selectedNode: GroupNode? { if case let .node(id) = selection { group?.node(id) } else { nil } }

    func agent(of node: GroupNode) -> Agent? { agents?.first { $0.id == node.agentID } }
    func issue(of node: GroupNode) -> AgentGroup.Issue? { agents.flatMap { group?.issue(of: node, agents: $0) } }
    func step(of node: GroupNode) -> GroupRun.Step? { run?.steps[node.id] }

    var canStart: Bool {
        guard let group, !group.nodes.isEmpty, !isRunning else { return false }
        return group.nodes.allSatisfy { issue(of: $0) == nil }
    }

    // MARK: Правка

    /// Тексты: отменой занимается само поле ввода.
    func edit(_ change: (inout AgentGroup) -> Void) {
        guard var new = group else { return }
        change(&new)
        guard new != group else { return }
        group = new
        edits += 1
        scheduleSave()
    }

    /// Граф: ⌘Z возвращает прежний вид.
    func change(_ undo: UndoManager?, _ change: (inout AgentGroup) -> Void) {
        guard let old = group else { return }
        edit(change)
        if group != old { register(undo, old) }
    }

    private func register(_ undo: UndoManager?, _ old: AgentGroup) {
        undo?.registerUndo(withTarget: self) { [weak undo] page in
            MainActor.assumeIsolated { page.restore(old, undo) }
        }
    }

    private func restore(_ old: AgentGroup, _ undo: UndoManager?) {
        guard let current = group else { return }
        register(undo, current)
        edit { new in
            new.links = old.links
            new.nodes = old.nodes.map { node in
                // Написанное после этого шага не теряем.
                guard let now = current.node(node.id) else { return node }
                var node = node
                node.title = now.title
                node.instructions = now.instructions
                return node
            }
        }
        dropMissingSelection()
    }

    private func dropMissingSelection() {
        switch selection {
        case let .node(id): if group?.node(id) == nil { selection = nil }
        case let .link(link): if group?.links.contains(link) != true { selection = nil }
        case nil: break
        }
    }

    func move(_ node: GroupNode.ID, x: Double, y: Double, _ undo: UndoManager?) {
        change(undo) { group in
            guard let i = group.nodes.firstIndex(where: { $0.id == node }) else { return }
            group.nodes[i].x = max(0, x.rounded())
            group.nodes[i].y = max(0, y.rounded())
        }
    }

    func link(_ from: GroupNode.ID, to: GroupNode.ID, _ undo: UndoManager?) { change(undo) { $0.link(from, to: to) } }

    func unlink(_ link: GroupLink, _ undo: UndoManager?) {
        change(undo) { $0.links.removeAll { $0 == link } }
        dropMissingSelection()
    }

    /// agent == nil: помощник только для этой группы.
    func add(_ agent: Agent?, after source: GroupNode.ID?, x: Double, y: Double, _ undo: UndoManager?) {
        guard let group else { return }
        let spot = group.freeSpot(nearX: x, y: y)
        let node = GroupNode(id: UUID().uuidString, agentID: agent?.id, title: agent?.name ?? L("Помощник"), x: spot.x, y: spot.y)
        change(undo) { group in
            group.nodes.append(node)
            if let source { group.link(source, to: node.id) }
        }
        selection = .node(node.id)
    }

    /// Место для нового шага: справа от последнего.
    var nextSpot: (x: Double, y: Double) {
        guard let last = group?.nodes.max(by: { $0.x < $1.x }) else {
            return (AgentGroup.Layout.margin, AgentGroup.Layout.middle - AgentGroup.Layout.height / 2)
        }
        return (last.x + AgentGroup.Layout.width + AgentGroup.Layout.gapX, last.y)
    }

    func deleteSelection(_ undo: UndoManager?) {
        switch selection {
        case let .node(id):
            change(undo) { $0.remove(id) }
            selection = nil
        case let .link(link): unlink(link, undo)
        case nil: break
        }
    }

    // MARK: Сохранение

    private func scheduleSave() {
        guard saving == nil else { return }
        saving = Task {
            while savedEdits != edits {
                // Ждём, пока закончат печатать или двигать.
                var seen: Int
                repeat { seen = edits; try? await Task.sleep(for: .milliseconds(400)) } while seen != edits
                guard await saveNow() else { break }
            }
            saving = nil
        }
    }

    private func saveNow() async -> Bool {
        guard let group else { return true }
        let sent = edits
        do {
            try await backend.saveGroup(group)
            savedEdits = max(savedEdits, sent)
            saveError = nil
            return true
        } catch {
            saveError = BackendError(error)
            return false
        }
    }

    func retrySave() { saveError = nil; scheduleSave() }

    // MARK: Запуск

    func start() async throws {
        // Запускаем то, что на экране, а не то, что успело сохраниться.
        if savedEdits != edits, !(await saveNow()), let saveError { throw saveError }
        let new = try await backend.startGroup(id: id)
        // Событие могло прийти раньше ответа и уже показать первые шаги.
        if run?.id != new.id { accept(new) }
    }

    func stop() async throws { try await backend.stopGroup(id: id) }
}
