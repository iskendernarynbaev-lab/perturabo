import SwiftUI

/// Состояние всегда показываем иконкой и словом: цвет акцента может быть любым.
struct Status: Hashable {
    let icon: String
    let title: String

    static var running: Status { Status(icon: "bolt.fill", title: L("Работает")) }
    static var queued: Status { Status(icon: "hourglass", title: L("В очереди")) }
    static var waiting: Status { Status(icon: "hand.raised.fill", title: L("Нужен ответ")) }
    static var completed: Status { Status(icon: "checkmark.circle.fill", title: L("Готово")) }
    static var stopped: Status { Status(icon: "stop.circle", title: L("Остановлен")) }
    static var limit: Status { Status(icon: "gauge.with.needle", title: L("Достиг лимита")) }
    static var failed: Status { Status(icon: "exclamationmark.triangle.fill", title: L("Ошибка")) }
    static var interrupted: Status { Status(icon: "bolt.slash", title: L("Прерван")) }
    static var paused: Status { Status(icon: "pause.circle", title: L("На паузе")) }
    static var draft: Status { Status(icon: "pencil", title: L("Черновик")) }
    /// Нет в таблице ТЗ: сохранённый агент, который сейчас ничего не делает.
    static var idle: Status { Status(icon: "circle.dashed", title: L("Не запущен")) }

    static var all: [Status] { [running, queued, waiting, completed, stopped, limit, failed, interrupted, paused, draft, idle] }
}

extension AgentState {
    var status: Status {
        switch self {
        case .draft: .draft
        case .idle: .idle
        case .running: .running
        case .waitingForAnswer: .waiting
        case .paused: .paused
        }
    }
}

extension RunState {
    var status: Status {
        switch self {
        case .queued: .queued
        case .running: .running
        case .waitingForAnswer: .waiting
        case .completed: .completed
        case .stopped: .stopped
        case .limitReached: .limit
        case .failed: .failed
        case .interrupted: .interrupted
        }
    }
}

extension ConnectionState {
    var status: Status {
        switch self {
        case .notConnected: Status(icon: "circle.dashed", title: L("Не подключено"))
        case .checking: Status(icon: "hourglass", title: L("Проверяем"))
        case .connected: Status(icon: "checkmark.circle.fill", title: L("Подключено"))
        case .needsNewToken: Status(icon: "exclamationmark.triangle.fill", title: L("Нужна замена токена"))
        }
    }
}

struct StatusBadge: View {
    let status: Status
    @Environment(\.accent) private var accent

    private var isProminent: Bool { [Status.running, .waiting].contains(status) }

    var body: some View {
        Label(status.title, systemImage: status.icon)
            .labelStyle(.titleAndIcon)
            .font(.label)
            .foregroundStyle(isProminent ? Color(accent.text) : .textSecondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
    }
}
