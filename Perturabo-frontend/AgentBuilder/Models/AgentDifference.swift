import Foundation

/// Одно поле, которое отличается между версиями агента.
struct AgentDifference: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let before: String
    let after: String
}

extension AgentField {
    /// Значение поля словами: для «было / стало».
    func text(of agent: Agent) -> String {
        switch self {
        case .name: agent.name
        case .instructions: agent.instructions
        case .tools: agent.tools.isEmpty ? L("Нет инструментов") : agent.tools.map(\.summary).joined(separator: "\n")
        case .trigger:
            if case let .schedule(s) = agent.trigger { "\(agent.trigger.summary) (\(s.timeZone.identifier))" } else { agent.trigger.summary }
        case .model: agent.model ?? L("По умолчанию")
        case .limits: agent.limits.summary
        }
    }
}

extension AgentTool {
    var summary: String {
        let jql = parameters["jql"].map(JiraScope.init(jql:)) ?? .mine
        return jql == .mine ? "\(title): \(permission.title)" : "\(title): \(permission.title), \(jql.jql)"
    }
}

extension Agent {
    /// Только то, что задаёт пользователь: без состояния, номера версии и дат.
    func hasSameContent(as other: Agent) -> Bool {
        var copy = other
        copy.state = state
        copy.version = version
        copy.updatedAt = updatedAt
        copy.lastRunAt = lastRunAt
        return self == copy
    }

    func differences(to newer: Agent) -> [AgentDifference] {
        var all = AgentField.allCases.map { AgentDifference(id: $0.title, title: $0.title, before: $0.text(of: self), after: $0.text(of: newer)) }
        all.insert(AgentDifference(id: "task", title: L("Задача"), before: task, after: newer.task), at: 1)
        let on = L("Помнит прошлые запуски"), off = L("Не помнит прошлые запуски")
        all.append(AgentDifference(id: "memory", title: L("Память"), before: memory ? on : off, after: newer.memory ? on : off))
        return all.filter { $0.before != $0.after }
    }
}

extension [RunStep] {
    /// Последнее сообщение агента: его ответ.
    var answer: RunStep? { last { $0.kind == .message } }
    var work: [RunStep] { filter { $0.kind != .message } }
    var totalDuration: TimeInterval { reduce(0) { $0 + $1.duration } }
    var totalCost: Decimal { reduce(0) { $0 + $1.cost } }
}
