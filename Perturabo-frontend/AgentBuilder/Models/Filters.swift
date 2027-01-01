import SwiftUI

enum AgentFilter: CaseIterable {
    case all, running, paused, drafts

    var title: LocalizedStringKey {
        switch self {
        case .all: "Все"
        case .running: "Работают"
        case .paused: "На паузе"
        case .drafts: "Черновики"
        }
    }

    func matches(_ agent: Agent) -> Bool {
        switch self {
        case .all: true
        case .running: agent.state == .running
        case .paused: agent.state == .paused
        case .drafts: agent.state == .draft
        }
    }
}

extension Agent {
    /// Каждое слово запроса должно найтись в имени или задаче, без учёта регистра и «ё».
    func matches(search: String) -> Bool {
        let text = Self.searchable(name + " " + task)
        return Self.searchable(search).split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }

    private static func searchable(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }
}

struct RunQuery: Hashable {
    enum Period: CaseIterable {
        case all, today
        var title: LocalizedStringKey { self == .all ? "Все" : "Сегодня" }
    }

    var period = Period.all
    var agentID: Agent.ID?
    var state: RunState?

    static let today = RunQuery(period: .today)

    func matches(_ run: Run) -> Bool {
        (period == .all || Calendar.current.isDateInToday(run.startedAt))
            && (agentID == nil || run.agentID == agentID)
            && (state == nil || run.state == state)
    }
}
