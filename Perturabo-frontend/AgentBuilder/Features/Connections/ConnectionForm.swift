import SwiftUI

/// Форма подключения поверх окна. Открывается и из «Подключений», и из черновика.
struct ConnectionOverlay: View {
    let editor: ConnectionEditor
    let close: () -> Void

    var body: some View {
        ZStack {
            // Клик мимо формы её не закрывает: можно потерять введённое.
            Color.black.opacity(0.6).contentShape(.rect).accessibilityHidden(true)
            ScrollView {
                ConnectionForm(editor: editor, close: close)
                    .frame(width: 480)
                    .frame(maxWidth: .infinity)
                .padding(.vertical, Metrics.windowEdge)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center)
        }
        .accessibilityAddTraits(.isModal)
    }
}

struct ConnectionForm: View {
    @Bindable var editor: ConnectionEditor
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            fields.disabled(editor.isBusy)
            status
            buttons
            Label("Сейчас всё работает на тестовых данных. Не вводи настоящий токен, подойдёт любой текст.", systemImage: "info.circle")
                .font(.caption11).secondaryText()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 24)
        .animation(.easeOut(duration: 0.2), value: editor.phase)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: editor.service.icon).font(.system(size: 18)).frame(width: 28).accessibilityHidden(true)
            Text(editor.isReplacing ? "Заменить токен: \(editor.service.title)" : "Подключить: \(editor.service.title)")
                .font(.formTitle).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(AppButtonStyle(kind: .plain, compact: true)).accessibilityLabel("Закрыть")
        }
    }

    // MARK: Поля

    @ViewBuilder private var fields: some View {
        switch editor.service {
        case .jira:
            VStack(alignment: .leading, spacing: 16) {
                FormField("Адрес сайта", problem: editor.siteProblem ? "Адрес выглядит так: company.atlassian.net" : nil) {
                    TextField("Адрес сайта", text: $editor.site, prompt: Text(verbatim: "company.atlassian.net")).inputField()
                }
                FormField("Почта", problem: editor.emailProblem ? "Проверь адрес почты" : nil) {
                    TextField("Почта", text: $editor.email, prompt: Text(verbatim: "name@company.com")).inputField()
                }
                FormField("API-токен") { secretField("API-токен") }
                FormField("Действует до") {
                    DatePicker("Действует до", selection: $editor.expiresAt, in: Date.now..., displayedComponents: .date).labelsHidden()
                }
            }
        case .telegram:
            VStack(alignment: .leading, spacing: 16) {
                FormField("Токен бота", hint: "Его выдаёт @BotFather, когда создаёшь бота.") { secretField("Токен бота") }
            }
        case .model:
            VStack(alignment: .leading, spacing: 16) {
                FormField("Провайдер") {
                    Picker("Провайдер", selection: $editor.provider) {
                        ForEach(ConnectionEditor.providers, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    .labelsHidden().readableMenu().frame(width: 200)
                }
                FormField("Ключ") { secretField("Ключ") }
            }
        }
    }

    private func secretField(_ title: LocalizedStringKey) -> some View {
        SecureField(title, text: $editor.secret, prompt: Text("Вставь сюда")).inputField().onSubmit { editor.check() }
    }

    // MARK: Ход проверки

    @ViewBuilder private var status: some View {
        switch editor.phase {
        case .editing: EmptyView()
        case .checking: progress("Проверяем…")
        case .saving: progress("Сохраняем…")
        case let .waitingForMessage(bot):
            VStack(alignment: .leading, spacing: 8) {
                Label("Бот найден: \(bot)", systemImage: Status.completed.icon)
                Text("Напиши своему боту любое сообщение").font(.cardTitle)
                progress("Ждём сообщение…")
            }
            .panel()
        case let .ready(summary):
            VStack(alignment: .leading, spacing: 12) {
                Label(editor.service == .telegram ? "Чат найден: \(summary)" : "Всё подходит: \(summary)", systemImage: Status.completed.icon)
                if editor.service == .telegram {
                    HStack(spacing: 12) {
                        Button("Отправить тестовое сообщение") { editor.sendTestMessage() }
                            .buttonStyle(.secondaryCompact).disabled(editor.testMessage == .sending)
                        switch editor.testMessage {
                        case .none: EmptyView()
                        case .sending: ProgressView().controlSize(.small)
                        case .sent: Label("Отправлено", systemImage: "checkmark").secondaryText()
                        }
                    }
                }
            }
            .panel()
        }
        if let error = editor.error {
            // Подключение и так открыто, поэтому только текст: повторить можно кнопкой ниже.
            Label(error.message, systemImage: Status.failed.icon).fixedSize(horizontal: false, vertical: true).panel()
        }
    }

    private func progress(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).secondaryText() }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            switch editor.phase {
            case .editing:
                Button("Проверить") { editor.check() }.buttonStyle(.primary).disabled(!editor.canCheck)
            case .checking, .waitingForMessage:
                Button("Остановить проверку") { editor.cancelWork() }.buttonStyle(.secondary)
            case .ready, .saving:
                Button("Сохранить подключение") { editor.save() }.buttonStyle(.primary).disabled(!editor.canSave)
            }
            Button("Отменить", action: close).buttonStyle(.quiet)
        }
    }
}

private struct FormField<Content: View>: View {
    let title: LocalizedStringKey
    let hint: LocalizedStringKey?
    let problem: LocalizedStringKey?
    let content: Content

    init(_ title: LocalizedStringKey, hint: LocalizedStringKey? = nil, problem: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.hint = hint
        self.problem = problem
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.label).secondaryText().accessibilityHidden(true)
            content
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle").font(.caption11)
            } else if let hint {
                Text(hint).font(.caption11).secondaryText()
            }
        }
    }
}

private extension View {
    func panel() -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.background, in: .rect(cornerRadius: Metrics.buttonRadius))
    }
}
