import Foundation

enum AgentField: String, Sendable, CaseIterable, Codable {
    case name, instructions, tools, trigger, model, limits
}

struct AgentDraft: Hashable, Sendable, Codable {
    var agent: Agent
    var guesses: [DraftGuess] = []
    /// Сервисы, без которых агента нельзя запустить.
    var missing: [ConnectionService] = []
    /// Поля, изменённые вручную: без согласия не перезаписываются.
    var editedByHand: Set<AgentField> = []
}

struct DraftGuess: Identifiable, Hashable, Sendable, Codable {
    let id: String
    var field: AgentField
    var text: String
}

/// Черновик приходит по частям, карточка за карточкой.
enum DraftUpdate: Sendable {
    case field(AgentField, AgentDraft)
    case finished(AgentDraft)
}

/// Предложенная правка: сначала «было / стало», применяет пользователь.
struct DraftEdit: Hashable, Sendable {
    struct Change: Identifiable, Hashable, Sendable {
        var field: AgentField
        var before: String
        var after: String
        /// Поле правили вручную, нужно отдельное согласие.
        var overwritesManualEdit: Bool
        var id: AgentField { field }
    }

    var changes: [Change]
    var result: AgentDraft
}

struct AgentCatalog: Hashable, Sendable, Decodable {
    var tools: [AgentTool] = []
    var models: [String] = []
}

extension AgentDraft {
    /// Берёт из `other` только перечисленные поля.
    mutating func take(_ fields: Set<AgentField>, from other: AgentDraft) {
        for field in fields {
            switch field {
            case .name: agent.name = other.agent.name
            case .instructions: agent.instructions = other.agent.instructions
            case .tools: agent.tools = other.agent.tools
            case .trigger: agent.trigger = other.agent.trigger
            case .model: agent.model = other.agent.model
            case .limits: agent.limits = other.agent.limits
            }
        }
    }
}

extension Agent {
    /// Сервисы, которые нужны инструментам, но не подключены.
    func missingServices(connected: Set<ConnectionService>) -> [ConnectionService] {
        var seen: Set<ConnectionService> = []
        return tools.filter { $0.permission != .denied }.compactMap(\.service).filter { !connected.contains($0) && seen.insert($0).inserted }
    }

    static func blank(id: String = UUID().uuidString, task: String = "", limits: RunLimits = RunLimits()) -> Agent {
        Agent(id: id, name: "", task: task, instructions: "", model: nil, tools: [], trigger: .chat, limits: limits, memory: false,
              state: .draft, version: 0, updatedAt: .now)
    }
}
