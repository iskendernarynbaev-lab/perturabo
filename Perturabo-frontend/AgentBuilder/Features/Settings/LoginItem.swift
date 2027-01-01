import Foundation
import Observation
import ServiceManagement

enum LoginItemState { case off, on, needsApproval }

/// Запуск при входе в систему. За протоколом, чтобы тесты не меняли настройки Mac.
protocol LoginItemService {
    var state: LoginItemState { get }
    func register() throws
    func unregister() throws
}

struct SystemLoginItem: LoginItemService {
    var state: LoginItemState {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Правда хранится в macOS: пользователь может изменить её и в Системных настройках.
@MainActor @Observable
final class LoginItem {
    private(set) var state: LoginItemState
    private(set) var failed = false
    @ObservationIgnored private let service: any LoginItemService

    init(service: any LoginItemService = SystemLoginItem()) {
        self.service = service
        state = service.state
    }

    func refresh() { state = service.state }

    func set(_ isOn: Bool) {
        failed = false
        do {
            if isOn { try service.register() } else { try service.unregister() }
        } catch {
            // Если macOS ждёт разрешения, это не ошибка: покажем, где его дать.
            failed = service.state != .needsApproval
        }
        refresh()
    }
}
