import SwiftUI

/// Запросы разрешения поверх окна, по одному. После ответа появляется следующий.
struct ApprovalsOverlay: View {
    @Environment(AppModel.self) private var model
    @State private var loader = Loader<[Approval]>()
    /// Уже отвеченные: не показываем их, пока список не обновился.
    @State private var answered: Set<Approval.ID> = []

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .contentShape(.rect)
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            LoadedContent(loader: loader, load: model.backend.approvals) {
                LoadingCards(count: 1, height: 320)
            } empty: {
                nothing
            } content: { all in
                let waiting = all.filter { !answered.contains($0.id) }
                if let current = waiting.first(where: { $0.runID == model.approvalFocus }) ?? waiting.first {
                    ApprovalCard(approval: current) {
                        answer(current) { try await model.backend.approve(id: current.id) }
                    } reject: { reason in
                        answer(current) { try await model.backend.reject(id: current.id, reason: reason) }
                    }
                    .id(current.id)
                    if waiting.count > 1 {
                        Text("Ещё ждут ответа: \(waiting.count - 1)").secondaryText().frame(maxWidth: .infinity)
                    }
                } else {
                    nothing
                }
            }
            .frame(width: 520)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.secondaryCompact)
                .accessibilityLabel("Закрыть")
                .padding(Metrics.windowEdge)
        }
        .accessibilityAddTraits(.isModal)
    }

    private var nothing: some View {
        EmptyState(icon: "checkmark.circle", title: "Никто не ждёт ответа", message: "Когда агенту понадобится разрешение, запрос появится здесь.",
                   actionTitle: "Закрыть", action: close)
            .card()
    }

    private func close() { model.isShowingApprovals = false }

    private func answer(_ approval: Approval, _ action: @escaping () async throws -> Void) {
        answered.insert(approval.id)
        model.perform {
            do { try await action() } catch {
                // Ответ не дошёл: запрос снова на экране, ошибка внизу окна.
                answered.remove(approval.id)
                throw error
            }
            if (loader.value ?? []).allSatisfy({ answered.contains($0.id) }) { close() }
        }
    }
}
