import SwiftUI

struct ConnectionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Screen(title: "Подключения") {
            LoadedContent(loader: model.lists.connections, load: model.backend.connections) {
                LoadingCards(count: 3, height: 172, minWidth: 300)
            } empty: {
                EmptyState(icon: "link", title: "Подключений пока нет")
            } content: { connections in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.cardGap)], spacing: Metrics.cardGap) {
                    ForEach(connections) { ConnectionCard(connection: $0) }
                }
            }
        }
    }
}

private struct ConnectionCard: View {
    let connection: Connection
    @Environment(AppModel.self) private var model
    @State private var isConfirming = false

    private var isConnected: Bool { connection.state != .notConnected }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(connection.service.title, systemImage: connection.service.icon).font(.cardTitle)
                Spacer()
                StatusBadge(status: connection.state.status)
            }
            Group {
                if isConnected {
                    Text(connection.name)
                    Text(details)
                } else {
                    Text(purpose)
                    Text(verbatim: " ")
                }
            }
            .secondaryText().lineLimit(1)
            HStack(spacing: 8) {
                IfReady(.connections) {
                    switch connection.state {
                    case .notConnected: Button("Подключить") { model.connect(connection.service) }.buttonStyle(.secondaryCompact)
                    case .needsNewToken: Button("Заменить токен") { model.connect(connection.service) }.buttonStyle(.primaryCompact)
                    case .connected, .checking: Button("Заменить токен") { model.connect(connection.service) }.buttonStyle(.secondaryCompact)
                    }
                }
                if isConnected {
                    Button("Отключить") { isConfirming = true }.buttonStyle(AppButtonStyle(kind: .plain, compact: true))
                }
            }
            .disabled(connection.state == .checking)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(highlighted: connection.state == .needsNewToken)
        .confirmationDialog(L("Отключить \(connection.service.title)?"), isPresented: $isConfirming) {
            Button(L("Отключить"), role: .destructive) {
                model.perform { try await model.backend.deleteConnection(id: connection.id) }
            }
            Button(L("Отмена"), role: .cancel) {}
        } message: {
            Text(verbatim: L("Агенты, которым нужно это подключение, не смогут запускаться."))
        }
    }

    private var purpose: LocalizedStringKey {
        switch connection.service {
        case .jira: "Чтобы читать задачи"
        case .telegram: "Чтобы присылать сообщения"
        case .model: "Чтобы агенты могли думать"
        }
    }

    private var details: String {
        guard let date = connection.tokenExpiresAt else { return connection.account ?? " " }
        let days = Calendar.current.dateComponents([.day], from: .now, to: date).day ?? 0
        if date < .now { return L("Токен истёк \(Format.day(date))") }
        return days < 14 ? L("Токен скоро истечёт: \(Format.day(date))") : L("Токен действует до \(Format.day(date))")
    }
}
