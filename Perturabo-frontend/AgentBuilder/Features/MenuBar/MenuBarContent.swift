import SwiftUI

extension OpenWindowAction {
    /// Показывает главное окно, даже если оно закрыто или свёрнуто.
    @MainActor func main() {
        self(id: "main")
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.deminiaturize(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Меню значка: что происходит сейчас и быстрые действия.
struct MenuBarContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = model.language
        if let overview = model.overview.value {
            Text(verbatim: overview.running > 0 ? L("Работает агентов: \(overview.running)") : L("Сейчас никто не работает"))
            if !overview.waiting.isEmpty {
                Section(L("Ждут ответа")) {
                    ForEach(overview.waiting) { approval in
                        Button("\(approval.agentName): \(approval.action)") {
                            openWindow.main()
                            model.showApprovals(for: approval.runID)
                        }
                    }
                }
            }
            if !overview.recentRuns.isEmpty {
                Section(L("Последние запуски")) {
                    ForEach(overview.recentRuns) { run in
                        Button("\(run.agentName): \(run.state.status.title), \(Format.moment(run.startedAt))") {
                            openWindow.main()
                            model.go(.runs)
                            model.open(run)
                        }
                    }
                }
            }
        } else {
            Text(verbatim: model.overview.error?.message ?? L("Загружаю…"))
        }
        Divider()
        Button(L("Открыть приложение")) { openWindow.main() }
        Button(L("Приостановить всех")) {
            // Ошибка видна только в окне, поэтому при неудаче открываем его.
            model.perform { [backend = model.backend] in try await backend.pauseAll() } onError: { openWindow.main() }
        }
        .disabled(model.overview.value?.canPause != true)
        Divider()
        Button(L("Выйти")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// Значок. Если кто-то ждёт ответа, рядом число: видно, не открывая меню.
struct MenuBarIcon: View {
    let model: AppModel

    var body: some View {
        let _ = model.language
        let waiting = model.overview.value?.waiting.count ?? 0
        HStack {
            Image(nsImage: Self.logo)
            if waiting > 0 { Text(verbatim: "\(waiting)") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(waiting > 0 ? "AgentBuilder, " + L("ждут ответа: \(waiting)") : "AgentBuilder")
    }

    /// Шаблонная картинка: macOS сама красит её под светлую и тёмную строку меню.
    private static let logo: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(LogoMark().path(in: rect.insetBy(dx: 1, dy: 1)).cgPath)
            context.setLineWidth(1.5)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
