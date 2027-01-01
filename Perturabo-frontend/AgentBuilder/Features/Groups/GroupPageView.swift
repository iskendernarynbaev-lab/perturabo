import SwiftUI

struct GroupPageView: View {
    let page: GroupPage
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    @State private var isAdding = false
    @State private var zoom = 1.0
    @State private var fitRequest = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            if let error = page.saveError {
                ErrorMessage(error: error) { page.retrySave() }.padding([.horizontal, .bottom], Metrics.windowEdge)
            }
            if page.group != nil {
                HStack(spacing: 0) {
                    GroupCanvas(page: page, zoom: $zoom, fitRequest: fitRequest)
                        .overlay(alignment: .bottomLeading) { tools.padding(12) }
                    Rectangle().fill(.white.opacity(0.06)).frame(width: 1)
                    GroupInspector(page: page).frame(width: 280)
                }
                .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
            } else if let error = page.error {
                ErrorMessage(error: error) { Task { await page.load() } }.padding(Metrics.windowEdge)
                Spacer()
            } else {
                LoadingCards(count: 3, height: 84, minWidth: 184).padding(Metrics.windowEdge)
                Spacer()
            }
        }
        .task(id: model.revision) { await page.load() }
        // Отмена действует, пока открыт граф.
        .onDisappear { undo?.removeAllActions(withTarget: page) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            BackButton()
            TextField("Название группы", text: Binding(get: { page.group?.name ?? "" }, set: { value in page.edit { $0.name = value } }),
                      prompt: Text("Название группы").foregroundStyle(Color.textSecondary))
                .textFieldStyle(.plain).font(.screenTitle).frame(maxWidth: 360)
                .disabled(page.group == nil)
            if let run = page.run { StatusBadge(status: run.state.status) }
            Spacer()
            Button { isAdding = true } label: { Label("Добавить агента", systemImage: "plus") }
                .buttonStyle(.secondary)
                .disabled(page.group == nil)
                .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                    AgentPicker(agents: page.agents ?? []) { agent in
                        isAdding = false
                        let spot = page.nextSpot
                        page.add(agent, after: nil, x: spot.x, y: spot.y, undo)
                    }
                    .appTheme(model)
                }
            if page.isRunning {
                Button { model.perform { try await page.stop() } } label: { Label("Стоп", systemImage: "stop.fill") }.buttonStyle(.secondary)
            } else {
                Button { model.perform { try await page.start() } } label: { Label("Запустить", systemImage: "play.fill") }
                    .buttonStyle(.primary).disabled(!page.canStart)
                    .keyboardShortcut("r")
                    .help(page.canStart ? "Запустить группу (⌘R)" : "Сначала добавь агентов и заполни все шаги")
            }
        }
        .padding(Metrics.windowEdge)
    }

    private var tools: some View {
        HStack(spacing: 4) {
            tool("minus.magnifyingglass", "Уменьшить") { zoom = GroupCanvas.clamp(zoom - 0.1) }.keyboardShortcut("-")
            Text(verbatim: "\(Int((zoom * 100).rounded()))%").font(.data).secondaryText().frame(width: 38)
            tool("plus.magnifyingglass", "Увеличить") { zoom = GroupCanvas.clamp(zoom + 0.1) }.keyboardShortcut("+")
            tool("arrow.up.left.and.arrow.down.right", "Показать весь граф") { fitRequest += 1 }.keyboardShortcut("0")
            tool("rectangle.3.group", "Расставить ровно") {
                withAnimation(.easeOut(duration: 0.25)) { page.change(undo) { $0.arrange() } }
                fitRequest += 1
            }
            tool("arrow.uturn.backward", "Отменить (⌘Z)") { undo?.undo() }
        }
        .padding(4)
        .background(Color.card, in: .rect(cornerRadius: Metrics.buttonRadius + 4))
        .overlay { RoundedRectangle(cornerRadius: Metrics.buttonRadius + 4).strokeBorder(.white.opacity(0.1)) }
    }

    private func tool(_ icon: String, _ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(TabButtonStyle(isSelected: false)).accessibilityLabel(title).help(title)
    }
}

/// Кого добавить: помощника для этой группы или готового агента.
struct AgentPicker: View {
    let agents: [Agent]
    let pick: (Agent?) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                row(icon: "sparkles", title: L("Новый помощник"), detail: L("Только для этой группы")) { pick(nil) }
                let ready = agents.filter { $0.state != .draft }
                if !ready.isEmpty {
                    Text("Мои агенты").font(.caption11).secondaryText().padding(.horizontal, 10).padding(.top, 8)
                    ForEach(ready) { agent in row(icon: "person.crop.square", title: agent.name, detail: agent.task) { pick(agent) } }
                }
            }
            .padding(8)
        }
        .frame(width: 280)
        .frame(maxHeight: 320)
    }

    private func row(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).secondaryText()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.button).lineLimit(1)
                    Text(detail).font(.caption11).secondaryText().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(PickerRowStyle())
    }
}

private struct PickerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label.padding(.horizontal, 10)
                .background(.white.opacity(hovered ? 0.08 : 0), in: .rect(cornerRadius: 8))
                .focusRing(focused, radius: 8)
                .onHover { hovered = $0 }
        }
    }
}
