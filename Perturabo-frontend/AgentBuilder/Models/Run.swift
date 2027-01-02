import Foundation

struct Run: Identifiable, Hashable, Sendable {
    let id: String
    let agentID: String
    var agentName: String
    /// Запуск помнит версию, с которой начался.
    let agentVersion: Int
    var state: RunState
    let startedAt: Date
    var finishedAt: Date?
    var stepCount: Int
    var cost: Decimal
    var failure: BackendError?
    /// Что написали агенту в чате. nil: запуск кнопкой или по расписанию.
    var message: String?
}

enum RunState: String, Sendable, CaseIterable {
    case queued, running, waitingForAnswer, completed, stopped, limitReached, failed, interrupted

    var isActive: Bool { self == .queued || self == .running || self == .waitingForAnswer }
}

struct RunStep: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case model, tool, approval, message }

    let id: String
    var kind: Kind
    var title: String
    var input: String
    var output: String
    var startedAt: Date
    var duration: TimeInterval
    var cost: Decimal
    /// Действие показано, но не выполнено: тестовый запуск.
    var isDryRun = false
}

struct Approval: Identifiable, Hashable, Sendable {
    let id: String
    let runID: String
    let agentName: String
    var action: String
    var recipient: String
    /// Полный текст того, что агент хочет отправить.
    var details: String
    let createdAt: Date
}

/// Коротко о том, что происходит: для строки меню.
struct Overview: Hashable, Sendable {
    var running = 0
    var waiting: [Approval] = []
    var recentRuns: [Run] = []
    /// Есть кого поставить на паузу.
    var canPause = false
}

struct Statistics: Hashable, Sendable, Decodable {
    struct Day: Identifiable, Hashable, Sendable, Decodable {
        let date: Date
        var runs: Int
        var id: Date { date }
    }

    var created = 0
    var running = 0
    var runsToday = 0
    var waiting = 0
    var week: [Day] = []
}
