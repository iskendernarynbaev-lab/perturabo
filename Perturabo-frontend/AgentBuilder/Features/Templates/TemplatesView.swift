import SwiftUI

struct TemplatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Screen(title: "Шаблоны") {
            LoadedContent(loader: model.lists.templates, load: model.backend.templates) {
                LoadingCards(count: 3)
            } empty: {
                EmptyState(icon: "square.grid.2x2", title: "Шаблонов пока нет")
            } content: { templates in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Metrics.cardGap)], spacing: Metrics.cardGap) {
                    ForEach(templates) { template in TemplateCard(template: template) { model.createAgent(from: template) } }
                }
            }
        }
    }
}
