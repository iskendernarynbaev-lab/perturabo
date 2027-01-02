import Foundation

struct Agent: Identifiable, Hashable, Sendable, Codable {
    let id: String
    var name: String
    var task: String
    var instructions: String
    /// nil: модель по умолчанию из настроек.
    var model: String?
    var tools: [AgentTool]
    var trigger: AgentTrigger
    var limits: RunLimits
    var memory: Bool
    /// Готовый сценарий harness, например сводка Jira. nil: обычный агент.
    var recipe: String?
    var state: AgentState
    var version: Int
    var updatedAt: Date
    /// Заполняет бэкенд по журналу запусков.
    var lastRunAt: Date?
}

enum AgentState: String, Sendable, CaseIterable, Codable {
    case draft, idle, running, waitingForAnswer, paused
}

struct AgentTool: Identifiable, Hashable, Sendable, Codable {
    /// Имя для harness, например `jira.search`.
    let name: String
    var title: String
    var permission: ToolPermission
    /// Какое подключение нужно; nil, если никакое.
    var service: ConnectionService?
    var parameters: [String: String] = [:]
    var id: String { name }
}

enum ToolPermission: String, Sendable, CaseIterable, Codable {
    case auto, ask, denied
}

enum AgentTrigger: Hashable, Sendable {
    case chat
    case schedule(AgentSchedule)
}

struct AgentSchedule: Hashable, Sendable {
    struct Time: Hashable, Sendable, Comparable {
        var hour: Int
        var minute: Int
        static func < (a: Self, b: Self) -> Bool { (a.hour, a.minute) < (b.hour, b.minute) }
    }

    var times: [Time]
    /// Как в `Calendar`: 1 воскресенье, 2 понедельник ... 7 суббота.
    var weekdays: Set<Int>
    var timeZone: TimeZone

    static let workdays: Set<Int> = [2, 3, 4, 5, 6]

    func nextRun(after date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return weekdays.flatMap { day in
            times.compactMap { time in
                calendar.nextDate(after: date, matching: DateComponents(hour: time.hour, minute: time.minute, weekday: day),
                                  matchingPolicy: .nextTime)
            }
        }.min()
    }
}

struct RunLimits: Hashable, Sendable {
    static let stepsRange = 1...200
    static let minutesRange = 1...120
    static let costRange = Decimal(string: "0.01")!...100

    var maxSteps = 30
    var maxMinutes = 10
    var maxCost = Decimal(string: "0.5")!

    /// Сохранённое могли испортить: держим значения в допустимых границах.
    var clamped: RunLimits {
        func fit<T: Comparable>(_ value: T, _ range: ClosedRange<T>) -> T { min(max(value, range.lowerBound), range.upperBound) }
        return RunLimits(maxSteps: fit(maxSteps, Self.stepsRange), maxMinutes: fit(maxMinutes, Self.minutesRange), maxCost: fit(maxCost, Self.costRange))
    }
}

struct AgentVersion: Identifiable, Hashable, Sendable, Decodable {
    let number: Int
    let date: Date
    let agent: Agent
    var id: Int { number }
}

struct AgentTemplate: Identifiable, Hashable, Sendable, Decodable {
    let id: String
    var title: String
    var summary: String
    var services: [ConnectionService]
    /// nil: шаблон пока только показан, «Скоро».
    var blank: Agent?
}
