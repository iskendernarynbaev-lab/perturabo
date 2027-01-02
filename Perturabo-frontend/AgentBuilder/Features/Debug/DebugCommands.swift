#if DEBUG
import SwiftUI

struct DebugCommands: Commands {
    let model: AppModel
    let mock: MockBackend?
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = model.language
        CommandMenu(L("Отладка")) {
            if let mock {
                Section(L("Сценарий")) {
                    ForEach(MockScenario.allCases) { scenario in
                        Button(scenario.title) { Task { await mock.load(scenario) } }
                    }
                }
            }
            Section(L("Мозг")) {
                Button(L("Завершить запуск")) { model.brain.send(.runCompleted) }
                Button(L("Ошибка")) { model.brain.send(.runFailed) }
                Button(L("Запросить ответ")) { model.brain.needsAnswer.toggle() }
            }
            Divider()
            Button(L("Компоненты")) { openWindow(id: "components") }
        }
    }
}
#endif
