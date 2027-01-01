import Foundation

/// Какие задачи попадают в сводку. В агенте хранится только готовый JQL.
enum JiraScope: Hashable, Sendable {
    case mine
    case project(String)
    case custom(String)

    private static let open = "statusCategory != Done"
    private static let mineJQL = "assignee = currentUser() AND \(open)"

    init(jql: String) {
        if jql == Self.mineJQL { self = .mine; return }
        if let match = jql.wholeMatch(of: /project = "([^"]*)" AND statusCategory != Done/) { self = .project(String(match.1)); return }
        self = .custom(jql)
    }

    var jql: String {
        switch self {
        case .mine: Self.mineJQL
        // Кавычка в названии проекта не должна ломать запрос.
        case let .project(key): "project = \"\(key.replacingOccurrences(of: "\"", with: ""))\" AND \(Self.open)"
        case let .custom(jql): jql
        }
    }
}
