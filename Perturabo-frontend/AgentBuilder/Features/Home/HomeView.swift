import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    private var isEmpty: Bool { model.statistics?.created == 0 }

    var body: some View {
        GeometryReader { proxy in
            let layout = HomeLayout(size: proxy.size, hasStats: !isEmpty)
            ZStack(alignment: .topLeading) {
                BrainView(state: model.brain, placement: layout.brain, isCovered: model.editor != nil)
                intro
                    .padding([.leading, .top], Metrics.windowEdge)
                if !isEmpty, !layout.isNarrow {
                    ForEach(HomeStat.allCases, id: \.self) { stat in
                        HomeStatCard(stat: stat)
                            .frame(width: HomeLayout.cardWidth)
                            .modifier(Floating(brain: model.brain, depth: stat.depth))
                            .position(layout.center(of: stat))
                    }
                }
                VStack(alignment: .leading, spacing: Metrics.cardGap) {
                    if !isEmpty, layout.isNarrow {
                        HStack(spacing: Metrics.cardGap) {
                            ForEach(HomeStat.allCases, id: \.self) { HomeStatCard(stat: $0) }
                        }
                    }
                    if isEmpty { StarterTemplates() } else { RecentAgents() }
                }
                .padding(Metrics.windowEdge)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .animation(.easeOut(duration: 0.25), value: isEmpty)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Создай агента,\nкоторый работает\nза тебя")
                .font(.hero)
                .shadow(color: .background, radius: 12)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                Button("Создать агента") { model.createAgent() }.buttonStyle(.primary)
                Button("Открыть шаблоны") { model.go(.templates) }.buttonStyle(.secondary)
            }
        }
        .fixedSize()
    }
}

// MARK: - Расположение

/// Мозг и карточки считаются от размера окна, чтобы карточки всегда стояли у края мозга.
private struct HomeLayout {
    static let cardWidth: CGFloat = 176
    private static let cardHeight: CGFloat = 86
    private static let introWidth: CGFloat = 414
    private static let bottomHeight: CGFloat = 224
    /// Ширина мозга относительно высоты его области.
    private static let brainAspect: CGFloat = 0.97
    /// Насколько карточка заходит на мозг.
    private static let overlap: CGFloat = 44

    let isNarrow: Bool
    let brain: BrainPlacement
    private let size: CGSize
    private let stage: CGFloat
    private let centerX: CGFloat
    private let halfWidth: CGFloat

    init(size: CGSize, hasStats: Bool) {
        self.size = size
        isNarrow = size.width < 1180
        let sideCards = hasStats && !isNarrow
        stage = max(size.height - Self.bottomHeight - (hasStats && isNarrow ? Self.cardHeight + Metrics.cardGap : 0), 200)

        let sides = sideCards ? 2 * (Self.cardWidth - Self.overlap) : 0
        let freeWidth = size.width - Self.introWidth - 2 * Metrics.windowEdge - sides
        let region = min(stage * 1.1, freeWidth / Self.brainAspect)
        halfWidth = region * Self.brainAspect / 2
        // По возможности по центру окна, но не под заголовком.
        centerX = max(size.width / 2, Self.introWidth + Metrics.windowEdge + sides / 2 + halfWidth)
        // Мозг в своей области стоит чуть ниже середины, поэтому область поднимаем.
        let centerY = stage / 2 - region * 0.015
        brain = BrainPlacement(center: CGPoint(x: centerX / max(size.width, 1), y: centerY / max(size.height, 1)),
                               scale: region / max(size.height, 1))
    }

    func center(of stat: HomeStat) -> CGPoint {
        let dx = halfWidth - Self.overlap + Self.cardWidth / 2
        let x = stat.isLeading ? centerX - dx : min(centerX + dx, size.width - Metrics.windowEdge - Self.cardWidth / 2)
        return CGPoint(x: x, y: stage * (stat.isUpper ? 0.17 : 0.80))
    }
}

/// Сдвиг вслед за курсором, слабее мозга: появляется глубина.
private struct Floating: ViewModifier {
    let brain: BrainState
    let depth: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: brain.tilt.width * depth, y: brain.tilt.height * depth * 0.7)
    }
}

// MARK: - Статистика

private enum HomeStat: CaseIterable {
    case created, running, today, waiting

    var isLeading: Bool { self == .created || self == .today }
    var isUpper: Bool { self == .created || self == .running }
    /// Разная глубина, чтобы карточки не двигались одним листом.
    var depth: CGFloat {
        switch self {
        case .created: 6
        case .running: 9
        case .today: 10
        case .waiting: 7
        }
    }
}

private struct HomeStatCard: View {
    let stat: HomeStat
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.statistics {
            switch stat {
            case .created: StatCard(title: "Создано", value: s.created) { model.go(.agents) }
            case .running: StatCard(title: "Работают", value: s.running) { model.go(.agents, agents: .running) }
            case .today: StatCard(title: "Запуски сегодня", value: s.runsToday, week: s.week) { model.go(.runs, runs: .today) }
            case .waiting:
                StatCard(title: "Ждут ответа", value: s.waiting, highlighted: s.waiting > 0) { model.showApprovals() }
            }
        } else {
            RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(Color.card.opacity(0.7)).frame(height: 86)
                .accessibilityLabel("Загружается")
        }
    }
}

// MARK: - Нижний ряд

private struct BottomRow<Content: View>: View {
    let title: LocalizedStringKey
    let link: LocalizedStringKey
    let open: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(link, action: open).buttonStyle(AppButtonStyle(kind: .plain, compact: true))
            }
            content
        }
    }
}

private struct RecentAgents: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        BottomRow(title: "Последние агенты", link: "Все агенты") { model.go(.agents) } content: {
            LoadedContent(loader: model.lists.agents, load: model.backend.agents) {
                LoadingCards(count: 3, height: 150, minWidth: 300)
            } empty: {
                EmptyView()
            } content: { all in
                let agents = recent(all)
                HStack(spacing: Metrics.cardGap) {
                    ForEach(agents) { agent in
                        AgentTile(agent: agent)
                    }
                    // Один или два агента не растягиваются на всю ширину.
                    ForEach(agents.count..<3, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }

    private func recent(_ agents: [Agent]) -> [Agent] {
        Array(agents.sorted { ($0.lastRunAt ?? $0.updatedAt) > ($1.lastRunAt ?? $1.updatedAt) }.prefix(3))
    }
}

private struct StarterTemplates: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        BottomRow(title: "Здесь появятся твои агенты", link: "Все шаблоны") { model.go(.templates) } content: {
            Text("Опиши задачу или начни с готового шаблона.").secondaryText()
            LoadedContent(loader: model.lists.templates, load: model.backend.templates) {
                LoadingCards(count: 3, height: 112, minWidth: 300)
            } empty: {
                EmptyView()
            } content: { templates in
                HStack(spacing: Metrics.cardGap) {
                    ForEach(templates.prefix(3)) { template in TemplateCard(template: template) { model.createAgent(from: template) } }
                }
            }
        }
    }
}
