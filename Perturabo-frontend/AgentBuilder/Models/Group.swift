import Foundation

/// Группа агентов для сложной задачи: граф, по которому результат одного шага переходит к следующему.
struct AgentGroup: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var task: String
    var nodes: [GroupNode] = []
    var links: [GroupLink] = []
    var updatedAt: Date
    /// Заполняет бэкенд.
    var lastRun: GroupRun?
}

struct GroupNode: Identifiable, Hashable, Sendable {
    let id: String
    /// nil: помощник, который есть только в этой группе.
    var agentID: Agent.ID?
    var title: String
    /// Что сделать на этом шаге. У готового агента можно не заполнять: у него есть свои инструкции.
    var instructions = ""
    /// Левый верхний угол на холсте.
    var x = 0.0
    var y = 0.0
}

struct GroupLink: Hashable, Sendable, Identifiable {
    let from: GroupNode.ID
    let to: GroupNode.ID
    var id: Self { self }
}

/// Один запуск группы. Каждый шаг начинается, когда готовы все, от кого он получает данные.
struct GroupRun: Identifiable, Hashable, Sendable {
    struct Step: Hashable, Sendable {
        var state = RunState.queued
        var output = ""
        var failure: String?
    }

    let id: String
    let groupID: AgentGroup.ID
    var state = RunState.running
    let startedAt: Date
    var finishedAt: Date?
    var steps: [GroupNode.ID: Step]
    var failure: BackendError?

    var runningCount: Int { steps.values.filter { $0.state == .running }.count }
    var finishedCount: Int { steps.values.filter { $0.state == .completed }.count }
}

// MARK: - Правила графа

extension AgentGroup {
    enum LinkProblem: Hashable { case same, exists, cycle }

    func node(_ id: GroupNode.ID) -> GroupNode? { nodes.first { $0.id == id } }
    func sources(of id: GroupNode.ID) -> [GroupNode] { nodes.filter { links.contains(GroupLink(from: $0.id, to: id)) } }
    func targets(of id: GroupNode.ID) -> [GroupNode] { nodes.filter { links.contains(GroupLink(from: id, to: $0.id)) } }
    /// Последние шаги: их результат и есть ответ группы.
    var finalNodes: [GroupNode] { nodes.filter { node in !links.contains { $0.from == node.id } } }

    func problem(linking from: GroupNode.ID, to: GroupNode.ID) -> LinkProblem? {
        if from == to { return .same }
        if links.contains(GroupLink(from: from, to: to)) { return .exists }
        return isReachable(from, startingAt: to) ? .cycle : nil
    }

    private func isReachable(_ goal: GroupNode.ID, startingAt start: GroupNode.ID) -> Bool {
        var seen: Set<GroupNode.ID> = [], queue = [start]
        while let id = queue.popLast() {
            if id == goal { return true }
            if seen.insert(id).inserted { queue += links.filter { $0.from == id }.map(\.to) }
        }
        return false
    }

    @discardableResult mutating func link(_ from: GroupNode.ID, to: GroupNode.ID) -> LinkProblem? {
        if let problem = problem(linking: from, to: to) { return problem }
        links.append(GroupLink(from: from, to: to))
        return nil
    }

    mutating func remove(_ id: GroupNode.ID) {
        nodes.removeAll { $0.id == id }
        links.removeAll { $0.from == id || $0.to == id }
    }

    /// Номер столбца: самый длинный путь от начала.
    var levels: [GroupNode.ID: Int] {
        var result = Dictionary(nodes.map { ($0.id, 0) }, uniquingKeysWith: { a, _ in a })
        // Кругов нет, поэтому столько проходов хватает всегда.
        for _ in nodes {
            for link in links { result[link.to] = max(result[link.to] ?? 0, (result[link.from] ?? 0) + 1) }
        }
        return result
    }

    enum Layout {
        static let width = 184.0
        static let height = 84.0
        static let gapX = 70.0
        static let gapY = 32.0
        static let margin = 32.0
        static let middle = 230.0
    }

    /// Расставляет шаги столбцами слева направо.
    mutating func arrange() {
        let levels = levels
        var middles: [GroupNode.ID: Double] = [:]
        let tallest = Dictionary(grouping: nodes) { levels[$0.id] ?? 0 }.values.map(\.count).max() ?? 0
        let step = Layout.height + Layout.gapY
        let middle = max(Layout.middle, Layout.margin + Double(tallest) * step / 2)
        for level in 0...(levels.values.max() ?? 0) {
            let column = nodes.enumerated().filter { levels[$0.element.id] == level }.map { index, node in
                // Ближе к тем, от кого получает данные: так линии меньше пересекаются.
                let from = sources(of: node.id).compactMap { middles[$0.id] }
                return (index: index, id: node.id, order: from.isEmpty ? middle : from.reduce(0, +) / Double(from.count))
            }.sorted { ($0.order, $0.index) < ($1.order, $1.index) }
            for (row, item) in column.enumerated() {
                let center = middle + (Double(row) - Double(column.count - 1) / 2) * step
                middles[item.id] = center
                nodes[item.index].x = Layout.margin + Double(level) * (Layout.width + Layout.gapX)
                nodes[item.index].y = center - Layout.height / 2
            }
        }
    }

    /// Свободное место рядом с точкой: новый шаг не ложится на старый.
    func freeSpot(nearX x: Double, y: Double) -> (x: Double, y: Double) {
        let x = max(0, x)
        var y = max(0, y)
        while nodes.contains(where: { abs($0.x - x) < Layout.width + 8 && abs($0.y - y) < Layout.height + 8 }) { y += Layout.height + Layout.gapY }
        return (x, y)
    }

    enum Issue: Hashable { case agentDeleted, needsInstructions }

    func issue(of node: GroupNode, agents: [Agent]) -> Issue? {
        if let id = node.agentID { return agents.contains { $0.id == id } ? nil : .agentDeleted }
        return node.instructions.allSatisfy(\.isWhitespace) ? .needsInstructions : nil
    }
}
