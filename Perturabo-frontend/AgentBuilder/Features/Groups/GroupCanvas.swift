import SwiftUI

extension GroupNode {
    var frame: CGRect { CGRect(x: x, y: y, width: AgentGroup.Layout.width, height: AgentGroup.Layout.height) }
    var input: CGPoint { CGPoint(x: frame.minX, y: frame.midY) }
    var output: CGPoint { CGPoint(x: frame.maxX, y: frame.midY) }
}

/// Линия от выхода одного шага ко входу другого.
struct LinkCurve {
    let from: CGPoint
    let to: CGPoint

    private var bend: CGFloat { max(36, min(abs(to.x - from.x) / 2, 120)) }

    var path: Path {
        var p = Path()
        p.move(to: from)
        p.addCurve(to: to, control1: CGPoint(x: from.x + bend, y: from.y), control2: CGPoint(x: to.x - bend, y: to.y))
        return p
    }

    var arrow: Path {
        var p = Path()
        p.move(to: CGPoint(x: to.x - 8, y: to.y - 5))
        p.addLine(to: to)
        p.addLine(to: CGPoint(x: to.x - 8, y: to.y + 5))
        return p
    }

    var middle: CGPoint { CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2) }
}

/// Холст: шаги двигаются мышью, стрелка тянется от правого кружка.
struct GroupCanvas: View {
    let page: GroupPage
    @Binding var zoom: Double
    let fitRequest: Int
    @Environment(\.undoManager) private var undo
    @Environment(\.accent) private var accent
    @Environment(AppModel.self) private var model
    @State private var moving: (id: GroupNode.ID, offset: CGSize)?
    @State private var linking: (from: GroupNode.ID, point: CGPoint)?
    /// Где добавить следующего агента и от кого вести стрелку.
    @State private var adding: (from: GroupNode.ID, x: Double, y: Double)?
    @State private var zoomStart: Double?
    @State private var hasFitted = false
    @FocusState private var focused: GroupPage.Selection?

    static func clamp(_ zoom: Double) -> Double { min(max(zoom, 0.3), 1.6) }
    private static let space = "graph"

    private var nodes: [GroupNode] {
        (page.group?.nodes ?? []).map { node in
            guard let moving, moving.id == node.id else { return node }
            var node = node
            node.x = max(0, node.x + moving.offset.width)
            node.y = max(0, node.y + moving.offset.height)
            return node
        }
    }

    private func bounds(_ nodes: [GroupNode]) -> CGSize {
        CGSize(width: (nodes.map(\.frame.maxX).max() ?? 0) + AgentGroup.Layout.margin, height: (nodes.map(\.frame.maxY).max() ?? 0) + AgentGroup.Layout.margin)
    }

    var body: some View {
        GeometryReader { viewport in
            let nodes = nodes, used = bounds(nodes)
            let size = CGSize(width: max(viewport.size.width / zoom, used.width), height: max(viewport.size.height / zoom, used.height))
            ScrollView([.horizontal, .vertical]) {
                graph(nodes, size: size)
                    .scaleEffect(zoom, anchor: .topLeading)
                    .frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
            }
            .overlay { if nodes.isEmpty { empty } }
            .gesture(MagnifyGesture().onChanged { value in
                let start = zoomStart ?? zoom
                zoomStart = start
                zoom = Self.clamp(start * value.magnification)
            }.onEnded { _ in zoomStart = nil })
            .onAppear { if !hasFitted { hasFitted = true; fit(in: viewport.size) } }
            // Новый агент за краем: показываем весь граф.
            .onChange(of: page.group?.nodes.count ?? 0) { old, new in
                guard new > old else { return }
                let used = bounds(page.group?.nodes ?? [])
                if used.width * zoom > viewport.size.width || used.height * zoom > viewport.size.height {
                    withAnimation(.quick) { fit(in: viewport.size) }
                }
            }
            .onChange(of: fitRequest) { withAnimation(.quick) { fit(in: viewport.size) } }
        }
        .onChange(of: focused) { if let focused { page.selection = focused } }
        // С фокусом на выбранном работают Delete и стрелки.
        .onChange(of: page.selection) { focused = page.selection }
        .onDeleteCommand { page.deleteSelection(undo) }
    }

    private func fit(in size: CGSize) {
        guard let nodes = page.group?.nodes, !nodes.isEmpty else { zoom = 1; return }
        let used = bounds(nodes)
        zoom = Self.clamp(min(size.width / used.width, size.height / used.height, 1))
    }

    private var empty: some View {
        EmptyState(icon: "point.3.connected.trianglepath.dotted", title: "Добавь первого агента",
                   message: "Потом потяни стрелку от кружка справа, чтобы передать результат дальше.")
            .allowsHitTesting(false)
    }

    private func graph(_ nodes: [GroupNode], size: CGSize) -> some View {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ZStack(alignment: .topLeading) {
            DotGrid()
                .contentShape(.rect)
                .onTapGesture { page.selection = nil }
            ForEach(page.group?.links ?? []) { link in
                if let from = byID[link.from], let to = byID[link.to] { linkView(link, LinkCurve(from: from.output, to: to.input)) }
            }
            if let linking, let from = byID[linking.from] {
                let curve = LinkCurve(from: from.output, to: linking.point)
                curve.path.stroke(Color(accent.text), style: .init(lineWidth: 2, dash: [5, 4])).allowsHitTesting(false)
                curve.arrow.stroke(Color(accent.text), lineWidth: 2).allowsHitTesting(false)
            }
            ForEach(nodes) { node in nodeView(node) }
            if let adding {
                Color.clear.frame(width: 1, height: 1)
                    .popover(isPresented: Binding(get: { self.adding != nil }, set: { if !$0 { self.adding = nil } }), arrowEdge: .leading) {
                        AgentPicker(agents: page.agents ?? []) { agent in
                            self.adding = nil
                            page.add(agent, after: adding.from, x: adding.x, y: adding.y, undo)
                        }
                        .appTheme(model)
                    }
                    .position(x: adding.x, y: adding.y + AgentGroup.Layout.height / 2)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
    }

    // MARK: Шаг

    private func nodeView(_ node: GroupNode) -> some View {
        GroupNodeView(node: node, agentName: page.agent(of: node)?.name, issue: page.issue(of: node), step: page.step(of: node),
                      isSelected: page.selection == .node(node.id), highlight: highlight(node))
            .focusable()
            .focused($focused, equals: .node(node.id))
            .focusEffectDisabled()
            .onTapGesture { page.selection = .node(node.id) }
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                .onChanged { moving = (node.id, $0.translation) }
                .onEnded { value in
                    moving = nil
                    // node уже сдвинут на экране, поэтому считаем от сохранённого места.
                    guard let saved = page.group?.node(node.id) else { return }
                    page.move(node.id, x: saved.x + value.translation.width, y: saved.y + value.translation.height, undo)
                })
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                let step = 20.0
                let (dx, dy): (Double, Double) = switch press.key {
                case .upArrow: (0, -step)
                case .downArrow: (0, step)
                case .leftArrow: (-step, 0)
                default: (step, 0)
                }
                page.move(node.id, x: node.x + dx, y: node.y + dy, undo)
                return .handled
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(page.selection == .node(node.id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { page.selection = .node(node.id) }
            .overlay(alignment: .trailing) { port(node).offset(x: 14) }
            .offset(x: node.x, y: node.y)
    }

    /// Кружок справа: потянуть, чтобы связать, или нажать, чтобы добавить следующего.
    private func port(_ node: GroupNode) -> some View {
        Button { addNext(to: node) } label: {
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color(accent.onAccent))
                .frame(width: 18, height: 18)
                .background(Color(accent), in: .circle)
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { linking = (node.id, $0.location) }
            .onEnded { value in
                linking = nil
                if let target = target(at: value.location) {
                    if page.group?.problem(linking: node.id, to: target.id) == .cycle {
                        model.hint(L("Так получится круг: агенты ждали бы друг друга вечно."))
                    }
                    page.link(node.id, to: target.id, undo)
                } else {
                    adding = (node.id, value.location.x, max(0, value.location.y - AgentGroup.Layout.height / 2))
                }
            })
        .help("Потяни к другому агенту или нажми, чтобы добавить следующего")
        .accessibilityLabel("Добавить следующего после «\(node.title)»")
    }

    private func addNext(to node: GroupNode) {
        adding = (node.id, node.x + AgentGroup.Layout.width + AgentGroup.Layout.gapX, node.y)
    }

    private func target(at point: CGPoint) -> GroupNode? { page.group?.nodes.last { $0.frame.insetBy(dx: -14, dy: -10).contains(point) } }

    private func highlight(_ node: GroupNode) -> GroupNodeView.Highlight {
        guard let linking, linking.from != node.id, let group = page.group else { return .none }
        if group.problem(linking: linking.from, to: node.id) != nil { return .blocked }
        return target(at: linking.point)?.id == node.id ? .target : .none
    }

    // MARK: Связь

    @ViewBuilder private func linkView(_ link: GroupLink, _ curve: LinkCurve) -> some View {
        let isSelected = page.selection == .link(link)
        let isDone = page.run?.steps[link.from]?.state == .completed
        let isFlowing = isDone && page.run?.steps[link.to]?.state == .running
        let color = isSelected ? Color.textPrimary : isDone ? Color(accent.text) : .white.opacity(0.35)
        ZStack(alignment: .topLeading) {
            if isFlowing { FlowingLine(path: curve.path, color: color) } else { curve.path.stroke(color, lineWidth: isSelected ? 2.5 : 1.5) }
            curve.arrow.stroke(color, style: .init(lineWidth: isSelected ? 2.5 : 1.5, lineCap: .round, lineJoin: .round))
        }
        .contentShape(curve.path.strokedPath(.init(lineWidth: 16)))
        .focusable()
        .focused($focused, equals: .link(link))
        .focusEffectDisabled()
        .onTapGesture { page.selection = .link(link) }
        .accessibilityHidden(true)
        if isSelected {
            Button { page.unlink(link, undo) } label: { Image(systemName: "xmark") }
                .buttonStyle(.secondaryCompact).accessibilityLabel("Убрать связь").help("Убрать связь (Delete)")
                .position(curve.middle)
        }
    }
}

/// Бегущий пунктир: сюда сейчас передают результат.
private struct FlowingLine: View {
    let path: Path
    let color: Color
    @State private var phase = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        path.stroke(color, style: .init(lineWidth: 2, lineCap: .round, dash: [6, 6], dashPhase: phase))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.6).repeatForever(autoreverses: false)) { phase = -12 }
            }
    }
}

private struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            var dots = Path()
            for x in stride(from: 16.0, to: size.width, by: 24) {
                for y in stride(from: 16.0, to: size.height, by: 24) { dots.addRect(CGRect(x: x, y: y, width: 1.5, height: 1.5)) }
            }
            context.fill(dots, with: .color(.white.opacity(0.09)))
        }
        .accessibilityHidden(true)
    }
}

struct GroupNodeView: View {
    enum Highlight { case none, target, blocked }

    let node: GroupNode
    let agentName: String?
    let issue: AgentGroup.Issue?
    let step: GroupRun.Step?
    let isSelected: Bool
    let highlight: Highlight
    @Environment(\.accent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    private var isActive: Bool { step?.state == .running || step?.state == .waitingForAnswer }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(node.title.isEmpty ? L("Без имени") : node.title).font(.button).lineLimit(1)
            Label(agentName ?? L("Помощник"), systemImage: node.agentID == nil ? "sparkles" : "person.crop.square")
                .font(.caption11).secondaryText().lineLimit(1)
            Spacer(minLength: 0)
            if let issue {
                Label(issue.title, systemImage: "exclamationmark.circle").font(.label).lineLimit(1)
            } else if let step {
                StatusBadge(status: step.state.status)
            }
        }
        .padding(12)
        .frame(width: AgentGroup.Layout.width, height: AgentGroup.Layout.height, alignment: .topLeading)
        .background(hovered ? Color.cardHover : .card, in: .rect(cornerRadius: Metrics.cardRadius))
        .overlay { RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(border, lineWidth: isSelected || highlight == .target ? 2 : 1) }
        .shadow(color: Color(accent).opacity(isActive ? 0.45 : 0), radius: 14)
        .opacity(highlight == .blocked ? 0.4 : 1)
        .contentShape(.rect(cornerRadius: Metrics.cardRadius))
        .onHover { hovered = $0 }
        .animation(.quick, value: hovered)
        .animation(.quick, value: step?.state)
    }

    private var border: Color {
        if highlight == .target || isActive { return Color(accent.text) }
        if isSelected { return .textPrimary.opacity(0.9) }
        return .white.opacity(contrast == .increased ? 0.45 : 0.14)
    }
}

extension AgentGroup.Issue {
    var title: String {
        switch self {
        case .agentDeleted: L("Агент удалён")
        case .needsInstructions: L("Нужна инструкция")
        }
    }
}
