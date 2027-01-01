import SwiftUI

struct AgentsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Screen(title: "Агенты") {
            Button("Создать агента") { model.createAgent() }.buttonStyle(.primary)
        } content: {
            LoadedContent(loader: model.lists.agents, load: model.backend.agents) {
                LoadingCards(height: 150)
            } empty: {
                EmptyState(icon: "sparkles", title: "Здесь появятся твои агенты", message: "Опиши задачу или начни с шаблона.",
                           actionTitle: "Открыть шаблоны") { model.go(.templates) }
            } content: { all in
                let agents = all.filter { model.agentFilter.matches($0) && $0.matches(search: model.agentSearch) }
                HStack {
                    FilterBar(selection: $model.agentFilter, title: \.title)
                    Spacer()
                    SearchField(text: $model.agentSearch, wantsFocus: $model.wantsSearchFocus)
                }
                if agents.isEmpty {
                    if model.agentSearch.isEmpty {
                        EmptyState(icon: "line.3.horizontal.decrease", title: "Здесь пока пусто", message: "Выбери другой фильтр.")
                    } else {
                        EmptyState(icon: "magnifyingglass", title: "Ничего не нашлось", message: "Попробуй другое слово или фильтр.",
                                   actionTitle: "Сбросить поиск") { model.agentSearch = ""; model.agentFilter = .all }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.cardGap)], spacing: Metrics.cardGap) {
                    ForEach(agents) { AgentTile(agent: $0).transition(.opacity) }
                }
                .animation(.quick, value: agents.map(\.id))
            }
        }
    }
}

private struct SearchField: View {
    @Binding var text: String
    @Binding var wantsFocus: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").secondaryText().accessibilityHidden(true)
            TextField("Поиск", text: $text, prompt: Text("Найти агента").foregroundStyle(Color.textSecondary)).textFieldStyle(.plain).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).secondaryText().accessibilityLabel("Сбросить поиск")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 240, height: 28)
        .background(Color.card, in: .rect(cornerRadius: Metrics.buttonRadius))
        .overlay { RoundedRectangle(cornerRadius: Metrics.buttonRadius).strokeBorder(.white.opacity(focused ? 0.35 : 0.1)) }
        .onChange(of: wantsFocus, initial: true) {
            guard wantsFocus else { return }
            wantsFocus = false
            focused = true
        }
    }
}
