import Foundation

// Тексты ошибок harness на языке интерфейса. Сам harness присылает только коды.

extension BackendError {
    /// Отмену не трогаем: её показывать не нужно.
    static func explaining(_ error: Error) -> Error {
        switch error {
        case let problem as HarnessProblem: BackendError(message: problem.text, action: problem.action)
        case let failure as HarnessError: BackendError(message: failure.text, action: failure.canRetry ? .retry : nil)
        default: error
        }
    }
}

extension HarnessProblem {
    /// nil в `knownText` значит, что код новее приложения.
    var text: String { knownText ?? HarnessError.internalText }

    var knownText: String? {
        func value(_ name: String) -> String { params[name] ?? "" }
        switch code {
        case "hello_required": return HarnessError.internalText
        case "protocol_mismatch": return L("Части приложения разных версий. Установи его заново.")
        case "not_ready": return L("Эта возможность появится позже.")
        case "agent_not_found": return L("Агент не найден.")
        case "version_not_found": return L("Версия не найдена.")
        case "draft_not_saved": return L("Сначала сохрани черновик как агента.")
        case "name_required": return L("Укажи имя агента.")
        case "instructions_required": return L("Напиши инструкции для агента.")
        case "limit_out_of_range":
            let low = value("min"), high = value("max")
            switch value("limit") {
            case "maxSteps": return L("Шагов за запуск может быть от \(low) до \(high).")
            case "maxMinutes": return L("Минут за запуск может быть от \(low) до \(high).")
            case "maxCost": return L("Сумма за запуск может быть от \(dollars(low)) до \(dollars(high)).")
            default: return nil
            }
        case "schedule_empty": return L("Выбери хотя бы одно время и один день недели.")
        case "time_zone_unknown": return L("Неизвестный часовой пояс: \(value("timeZone")).")
        case "tool_repeated": return L("Инструмент добавлен дважды: \(value("tool")).")
        case "tool_unknown": return L("Такого инструмента нет: \(value("tool")).")
        case "model_unknown": return L("Эта модель недоступна: \(value("model")). Выбери другую.")
        case "offline": return L("Нет сети. Проверь подключение к интернету.")
        case "token_expired": return L("Токен больше не действует. Замени его.")
        default: return nil
        }
    }

    private func dollars(_ text: String) -> String { HarnessJSON.money(from: text).map(Format.money) ?? text }
}

extension HarnessError {
    static var internalText: String { L("Внутренняя ошибка. Попробуй ещё раз.") }

    /// Код, с которым harness выходит, если данные создала более новая версия.
    private static let newerData: Int32 = 4
    /// Данные уже заняты другим harness.
    private static let locked: Int32 = 3

    var text: String {
        switch self {
        case .cannotStart: L("Не удалось запустить службу агентов. Установи приложение заново.")
        case let .stopped(exit) where exit.code == Self.locked: L("Агенты уже работают в другой копии приложения. Закрой её и попробуй ещё раз.")
        case let .stopped(exit) where exit.code == Self.newerData: L("Данные созданы в более новой версии приложения. Обнови его.")
        case .stopped: L("Служба агентов остановилась. Попробуй ещё раз.")
        case .failed, .unreadable: Self.internalText
        }
    }

    var canRetry: Bool {
        if case let .stopped(exit) = self { return exit.code != Self.newerData }
        return true
    }

    /// Стоит ли запускать снова без участия пользователя. Занятые данные скоро может отпустить прошлый harness.
    var mayPass: Bool {
        if case .cannotStart = self { return false }
        return canRetry
    }
}
