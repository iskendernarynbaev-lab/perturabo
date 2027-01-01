import Foundation

// Названия для интерфейса.

extension ConnectionService {
    var title: String {
        switch self {
        case .jira: "Jira"
        case .telegram: "Telegram"
        case .model: L("Модель")
        }
    }

    var icon: String {
        switch self {
        case .jira: "checklist"
        case .telegram: "paperplane"
        case .model: "cpu"
        }
    }
}

extension ToolPermission {
    var title: String {
        switch self {
        case .auto: L("сам")
        case .ask: L("спросить")
        case .denied: L("запрещено")
        }
    }
}

extension RunStep.Kind {
    var icon: String {
        switch self {
        case .model: "cpu"
        case .tool: "wrench.and.screwdriver"
        case .approval: "hand.raised"
        case .message: "text.bubble"
        }
    }
}

extension AgentTrigger {
    var summary: String {
        switch self {
        case .chat: L("Запуск из чата")
        case let .schedule(s):
            s.times.sorted().map { String(format: "%02d:%02d", $0.hour, $0.minute) }.joined(separator: ", ") + ", " + s.daysSummary
        }
    }
}

extension AgentSchedule {
    var daysSummary: String {
        if weekdays == Self.workdays { return L("пн-пт") }
        if weekdays.count == 7 { return L("каждый день") }
        let names = Format.calendar.shortWeekdaySymbols
        return [2, 3, 4, 5, 6, 7, 1].filter(weekdays.contains).map { names[$0 - 1] }.joined(separator: ", ")
    }
}

extension AgentField {
    var title: String {
        switch self {
        case .name: L("Имя")
        case .instructions: L("Инструкции")
        case .tools: L("Инструменты")
        case .trigger: L("Запуск")
        case .model: L("Модель")
        case .limits: L("Лимиты")
        }
    }
}

extension RunLimits {
    var summary: String { [L("\(maxSteps) шагов"), L("\(maxMinutes) мин"), Format.money(maxCost)].joined(separator: ", ") }
}

/// Единый вид дат, денег и длительностей.
enum Format {
    /// Для английского британские форматы: 24 часа и «4 January», как в расписании.
    static var locale: Locale { Locale(identifier: Localization.code == "ru" ? "ru_RU" : "en_GB") }

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = locale
        return c
    }

    static func money(_ value: Decimal) -> String {
        "$" + value.formatted(.number.precision(.fractionLength(2...3)).locale(Locale(identifier: "en_US")))
    }

    static func moment(_ date: Date) -> String {
        calendar.isDateInToday(date)
            ? date.formatted(.dateTime.hour().minute().locale(locale))
            : date.formatted(.dateTime.day().month().hour().minute().locale(locale))
    }

    /// «4 января 2027»
    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide).year().locale(locale)) }

    /// «пн, 4 января, 09:00» в часовом поясе расписания.
    static func nextRun(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = zone
        f.dateFormat = "EE, d MMMM, HH:mm"
        return f.string(from: date)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 10 { return seconds.formatted(.number.precision(.fractionLength(0...1)).locale(locale)) + " " + L("с") }
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s) " + L("с") : L("\(s / 60) мин") + " \(s % 60) " + L("с")
    }
}
