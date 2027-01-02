import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Что закончить перед выходом.
    static var shutDown: (() async -> Void)?
    private var hasReplied = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let shutDown = Self.shutDown else { return .terminateNow }
        Self.shutDown = nil
        Task {
            await shutDown()
            reply()
        }
        // Зависший бэкенд не должен держать приложение. Он и сам закончит, когда закроется его ввод.
        let timer = Timer(timeInterval: 8, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.reply() } }
        RunLoop.main.add(timer, forMode: .common)
        return .terminateLater
    }

    @MainActor private func reply() {
        guard !hasReplied else { return }
        hasReplied = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Preferences.keepsRunning }
}

@main
struct AgentBuilderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel
    #if DEBUG
    /// nil: приложение работает с harness.
    private let mock: MockBackend?
    #endif

    private static let harness = Bundle.main.bundleURL.appending(path: "Contents/Helpers/harness")

    init() {
        Localization.use(Preferences.language)
        #if DEBUG
        BrainSnapshot.runIfRequested()
        // Тестовые данные вместо harness: AgentBuilder -scenario busy -section agents
        let scenario = UserDefaults.standard.string(forKey: "scenario").flatMap(MockScenario.init)
        let mock = scenario.map { MockBackend(scenario: $0) }
        self.mock = mock
        // Другая папка с данными: AgentBuilder -data /папка
        let data = UserDefaults.standard.string(forKey: "data").map { URL(filePath: $0) }
        let model = AppModel(backend: mock ?? HarnessBackend(executable: Self.harness, data: data))
        if let section = UserDefaults.standard.string(forKey: "section").flatMap(AppSection.init) { model.go(section) }
        #else
        let model = AppModel(backend: HarnessBackend(executable: Self.harness))
        #endif
        AppDelegate.shutDown = { await model.shutDown() }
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
