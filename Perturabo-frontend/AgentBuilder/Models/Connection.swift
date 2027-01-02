import Foundation

enum ConnectionService: String, Sendable, CaseIterable, Codable {
    case jira, telegram, model
}

enum ConnectionState: String, Sendable, Decodable {
    case notConnected, checking, connected, needsNewToken
}

struct Connection: Identifiable, Hashable, Sendable, Decodable {
    let id: String
    let service: ConnectionService
    var name: String
    var state: ConnectionState
    var tokenExpiresAt: Date?
    /// Почта Jira или имя бота.
    var account: String?
}

/// Данные для входа. Живут только в форме и в вызове проверки, нигде не сохраняются.
enum Credentials: Sendable {
    case jira(site: String, email: String, token: String, expiresAt: Date?)
    /// Чат известен после того, как боту написали.
    case telegram(token: String, chat: TelegramChat?)
    case model(provider: String, key: String)

    var service: ConnectionService {
        switch self {
        case .jira: .jira
        case .telegram: .telegram
        case .model: .model
        }
    }

    var secret: String {
        switch self {
        case let .jira(_, _, token, _): token
        case let .telegram(token, _): token
        case let .model(_, key): key
        }
    }
}

/// Секрет не должен попасть в журнал, даже если данные напечатают целиком.
extension Credentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "Credentials(\(service.rawValue))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

struct TelegramChat: Hashable, Sendable {
    let id: String
    var title: String
}

struct ConnectionCheck: Hashable, Sendable {
    /// Например, имя пользователя Jira или имя бота Telegram.
    var summary: String
}
