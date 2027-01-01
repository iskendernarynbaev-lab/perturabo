import SwiftUI

/// Карточка агента со всеми действиями: на Главной и в списке.
struct AgentTile: View {
    let agent: Agent
    @Environment(AppModel.self) private var model

    var body: some View {
        AgentCard(agent: agent, open: { model.open(agent) }, run: { model.run(agent) }) { AgentMenuItems(agent: agent, showsOpen: true) }
            .contextMenu { AgentMenuItems(agent: agent, showsOpen: true) }
    }
}

struct AgentMenuItems: View {
    let agent: Agent
    var showsOpen = false
    @Environment(AppModel.self) private var model

    var body: some View {
        if showsOpen { Button(L("Открыть")) { model.open(agent) } }
        Button(L("Дублировать")) { model.duplicate(agent) }
        if showsOpen, agent.state != .draft {
            Button(agent.state == .paused ? L("Снять с паузы") : L("Пауза")) { model.setPaused(agent.state != .paused, agent) }
        }
        Divider()
        Button(L("Удалить…"), role: .destructive) { model.agentToDelete = agent }
    }
}

/// Кнопка «…» с меню.
struct MoreMenu<Items: View>: View {
    @ViewBuilder var items: Items

    var body: some View {
        Menu { items } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .fixedSize()
            .secondaryText()
            .accessibilityLabel("Ещё").help("Ещё")
    }
}
