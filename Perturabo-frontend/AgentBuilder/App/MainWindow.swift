import SwiftUI

struct MainWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                TopBar()
                FadeSwitch(key: screen) { content }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Под открытым созданием агента основной экран не должен ловить фокус и VoiceOver.
            .disabled(isCovered)
            .accessibilityHidden(isCovered)
            .confirmationDialog(L("Удалить группу «\(model.groupToDelete?.name ?? "")»?"),
                                isPresented: Binding(get: { model.groupToDelete != nil }, set: { if !$0 { model.groupToDelete = nil } }),
                                presenting: model.groupToDelete) { group in
                Button(L("Удалить"), role: .destructive) { model.delete(group) }
                Button(L("Отмена"), role: .cancel) {}
            } message: { _ in
                Text(verbatim: L("Граф пропадёт, сами агенты останутся."))
            }
            if let editor = model.editor {
                CreateAgentView(editor: editor).id(ObjectIdentifier(editor)).transition(.opacity)
                    .disabled(model.connectionEditor != nil)
                    .accessibilityHidden(model.connectionEditor != nil)
            }
            if model.isShowingApprovals {
                ApprovalsOverlay().transition(.opacity)
            }
            if let connection = model.connectionEditor {
                ConnectionOverlay(editor: connection) { model.closeConnection() }.id(connection.id).transition(.opacity)
            }
        }
        .disabled(model.failure != nil)
        .accessibilityHidden(model.failure != nil)
        // Открытый черновик остаётся под этим экраном и никуда не пропадает.
        .overlay { if let failure = model.failure { FailureScreen(failure: failure).transition(.opacity) } }
        .animation(.easeOut(duration: 0.2), value: model.failure)
        .overlay(alignment: .bottom) {
            if let error = model.actionError, model.failure == nil {
                HStack(spacing: 8) {
                    ErrorMessage(error: error) { model.retryFailedAction() }
                    Button { model.dismissError() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.secondaryCompact).accessibilityLabel("Закрыть")
                }
                .frame(maxWidth: 560)
                .padding(Metrics.windowEdge)
                .appears(from: .bottom)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.editor == nil)
        .animation(.easeOut(duration: 0.2), value: model.isShowingApprovals)
        .animation(.easeOut(duration: 0.2), value: model.connectionEditor?.id)
        .animation(.easeOut(duration: 0.2), value: model.actionError)
        .ignoresSafeArea(.container, edges: .top)
        #if DEBUG
        // Для замера нагрузки: -measure YES держит окно поверх остальных, иначе мозг остановится.
        .onAppear {
            guard UserDefaults.standard.bool(forKey: "measure") else { return }
            Task { NSApp.windows.first { $0.identifier?.rawValue == "main" }?.level = .floating }
        }
        #endif
        // Новый язык: всё, что уже нарисовано, строится заново.
        .id(model.language)
        .background(Color.background.ignoresSafeArea())
        .appTheme(model)
        .confirmationDialog(L("Удалить «\(model.agentToDelete?.name ?? "")»?"),
                            isPresented: Binding(get: { model.agentToDelete != nil }, set: { if !$0 { model.agentToDelete = nil } }),
                            presenting: model.agentToDelete) { agent in
            Button(L("Удалить"), role: .destructive) { model.delete(agent) }
            Button(L("Отмена"), role: .cancel) {}
        } message: { agent in
            Text(verbatim: agent.state == .draft ? L("Вернуть его будет нельзя.")
                 : L("Агент, его версии и чат пропадут. Текущий запуск остановится, журнал запусков останется."))
        }
        .background {
            // onExitCommand молчит, когда ни одно поле не в фокусе, а Esc должен работать всегда.
            Button("") { model.escape() }
                .keyboardShortcut(.cancelAction)
                .opacity(0).focusable(false).allowsHitTesting(false).accessibilityHidden(true)
        }
        // Иначе macOS сама ставит курсор в первое поле, и случайная клавиша меняет, например, цвет.
        .onAppear { Task { NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeFirstResponder(nil) } }
    }

    private var isCovered: Bool { model.editor != nil || model.isShowingApprovals || model.connectionEditor != nil }

    private enum ScreenKey: Hashable { case section(AppSection), route(Route) }
    private var screen: ScreenKey { model.path.last.map(ScreenKey.route) ?? .section(model.section) }

    @ViewBuilder private var content: some View {
        switch model.path.last {
        case let .agent(id): AgentPageView(page: model.page(id)).id(id)
        case let .run(id): RunPageView(feed: model.feed(id)).id(id)
        case let .group(id): GroupPageView(page: model.groupPage(id)).id(id)
        case .newGroup: NewGroupView()
        case nil: section
        }
    }

    @ViewBuilder private var section: some View {
        switch model.section {
        case .home: HomeView()
        case .agents: AgentsView()
        case .groups: GroupsView()
        case .templates: TemplatesView()
        case .runs: RunsView()
        case .connections: ConnectionsView()
        case .settings: SettingsView()
        }
    }
}

/// Бэкенд не поднялся: без него показывать нечего.
private struct FailureScreen: View {
    let failure: BackendError
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: Status.failed.icon).font(.system(size: 32)).secondaryText().accessibilityHidden(true)
            Text("Не удалось запустить").font(.screenTitle).accessibilityAddTraits(.isHeader)
            Text(verbatim: failure.message).secondaryText()
            HStack(spacing: 12) {
                if model.isRestarting {
                    ProgressView().controlSize(.small)
                    Text("Запускаю…").secondaryText()
                } else if failure.action == .retry {
                    Button("Повторить") { model.restartBackend() }.buttonStyle(.primary)
                }
            }
            .frame(height: 36)
            .padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.background)
        .contentShape(.rect)
        .accessibilityAddTraits(.isModal)
    }
}

extension View {
    /// Цвет, шрифт и язык форматов: одинаковы во всех окнах.
    func appTheme(_ model: AppModel) -> some View {
        foregroundStyle(Color.textPrimary)
            .font(.bodyText)
            .tint(Color(model.brain.accent.brainAccent))
            .environment(\.accent, model.brain.accent)
            .environment(\.locale, Format.locale)
            .preferredColorScheme(.dark)
    }
}

private struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 4) {
            LogoMark().stroke(Color(accent.brainAccent), style: .init(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 20)
                .padding(.trailing, 12)
                .accessibilityLabel("AgentBuilder")
            ForEach(AppSection.tabs) { tab in
                TabButton(title: tab.title, isSelected: model.section == tab) { model.go(tab) }
            }
            Spacer()
            if model.backend is MockBackend {
                Text("Тестовые данные")
                    .font(.caption11).secondaryText()
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
                    .padding(.trailing, 8)
                    .help("Приложение пока работает без настоящего бэкенда. Настоящие токены не вводи.")
            }
            Button { model.go(.settings) } label: { Image(systemName: "gearshape") }
                .buttonStyle(TabButtonStyle(isSelected: model.section == .settings))
                .accessibilityLabel("Настройки")
                .help("Настройки")
        }
        // Слева место для кнопок окна.
        .padding(.leading, 88)
        .padding(.trailing, Metrics.windowEdge)
        // Чуть выше середины, на одной линии с кнопками окна.
        .padding(.bottom, 8)
        .frame(height: Metrics.topBarHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
    }
}

/// Простой знак из дорожек: тот же ромб с засечками, что на чипе.
struct LogoMark: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = min(rect.width, rect.height) / 2, d = r * 0.58
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - d))
        p.addLine(to: CGPoint(x: c.x + d, y: c.y))
        p.addLine(to: CGPoint(x: c.x, y: c.y + d))
        p.addLine(to: CGPoint(x: c.x - d, y: c.y))
        p.closeSubpath()
        for (x, y) in [(0.0, -1.0), (1, 0), (0, 1), (-1, 0)] {
            p.move(to: CGPoint(x: c.x + x * r * 0.82, y: c.y + y * r * 0.82))
            p.addLine(to: CGPoint(x: c.x + x * r, y: c.y + y * r))
        }
        p.addEllipse(in: CGRect(x: c.x - 1, y: c.y - 1, width: 2, height: 2))
        return p
    }
}

/// Заголовок и прокрутка, общие для всех экранов, кроме Главной.
struct Screen<Actions: View, Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(title).font(.screenTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    actions
                }
                .frame(minHeight: 36)
                content
            }
            .padding(Metrics.windowEdge)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

extension Screen where Actions == EmptyView {
    init(title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(title: title, actions: { EmptyView() }, content: content)
    }
}
