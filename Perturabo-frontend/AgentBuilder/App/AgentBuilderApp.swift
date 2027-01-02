import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Preferences.keepsRunning }
}

@main
struct AgentBuilderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel
    #if DEBUG
    /// nil: приложение работает с настоящим harness.
    private let mock: MockBackend?
    #endif

    init() {
        Localization.use(Preferences.language)
        #if DEBUG
        BrainSnapshot.runIfRequested()
        // Для проверки: AgentBuilder -scenario busy -section agents
        let scenario = UserDefaults.standard.string(forKey: "scenario").flatMap(MockScenario.init) ?? .normal
        // С настоящим harness: AgentBuilder -harness /путь/к/harness -data /папка
        let harness = UserDefaults.standard.string(forKey: "harness").map {
            HarnessBackend(executable: URL(filePath: $0), data: UserDefaults.standard.string(forKey: "data").map { URL(filePath: $0) })
        }
        let mock = harness == nil ? MockBackend(scenario: scenario) : nil
        self.mock = mock
        let model = AppModel(backend: harness ?? mock ?? MockBackend())
        if let section = UserDefaults.standard.string(forKey: "section").flatMap(AppSection.init) { model.go(section) }
        #else
        let model = AppModel(backend: MockBackend())
        #endif
        _model = State(initialValue: model)
    }

    var body: some Scene {
        Window("AgentBuilder", id: "main") {
            MainWindow()
                .frame(minWidth: 1040, minHeight: 680)
                .environment(model)
        }
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.hiddenTitleBar)
        .commands {
            AppCommands(model: model)
            #if DEBUG
            DebugCommands(model: model, mock: mock)
            #endif
        }

        MenuBarExtra { MenuBarContent(model: model) } label: { MenuBarIcon(model: model) }

        #if DEBUG
        Window(L("Компоненты"), id: "components") {
            ComponentGallery().environment(model)
        }
        .defaultSize(width: 860, height: 800)
        .commandsRemoved()
        #endif
    }
}

private struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            let _ = model.language
            Button(L("Создать агента")) { openWindow.main(); model.createAgent() }.keyboardShortcut("n")
        }
        CommandGroup(replacing: .appSettings) {
            let _ = model.language
            Button(L("Настройки…")) { openWindow.main(); model.go(.settings) }.keyboardShortcut(",")
        }
        CommandGroup(after: .textEditing) {
            let _ = model.language
            Button(L("Найти агента")) { openWindow.main(); model.findAgent() }.keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            let _ = model.language
            ForEach(Array(AppSection.tabs.enumerated()), id: \.element) { index, tab in
                Button(tab.name) { openWindow.main(); model.go(tab) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
        }
    }
}
