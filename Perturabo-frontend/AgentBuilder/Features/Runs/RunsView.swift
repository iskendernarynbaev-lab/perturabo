import SwiftUI

struct RunsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Screen(title: "Запуски") {
            LoadedContent(loader: model.lists.runs, load: model.backend.runs) {
                LoadingCards(count: 6, height: 44, minWidth: 900)
            } empty: {
                EmptyState(icon: "clock.arrow.circlepath", title: "Запусков ещё не было")
            } content: { all in
                let runs = all.filter(model.runQuery.matches)
                HStack(spacing: 12) {
                    FilterBar(selection: $model.runQuery.period, title: \.title)
                    Spacer()
                    Picker("Агент", selection: $model.runQuery.agentID) {
                        Text("Все агенты").tag(Agent.ID?.none)
                        ForEach(agents(all), id: \.id) { Text(verbatim: $0.name).tag(Agent.ID?.some($0.id)) }
                    }
                    .labelsHidden().readableMenu().fixedSize()
                    Picker("Состояние", selection: $model.runQuery.state) {
                        Text("Любое состояние").tag(RunState?.none)
                        ForEach(RunState.allCases, id: \.self) { Text(verbatim: $0.status.title).tag(RunState?.some($0)) }
                    }
                    .labelsHidden().readableMenu().fixedSize()
                }
                if runs.isEmpty {
                    EmptyState(icon: "line.3.horizontal.decrease", title: "Здесь пока пусто", message: "Выбери другой фильтр.",
                               actionTitle: "Сбросить фильтры") { model.runQuery = RunQuery() }
                } else {
                    RunTable(runs: runs)
                }
            }
        }
    }

    /// Имена из журнала: там есть и удалённые агенты. У агента берём последнее имя.
    private func agents(_ runs: [Run]) -> [(id: Agent.ID, name: String)] {
        var names: [Agent.ID: String] = [:]
        for run in runs where names[run.agentID] == nil { names[run.agentID] = run.agentName }
        return names.map { (id: $0.key, name: $0.value) }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}

/// Таблица запусков. Строка открывает ленту шагов.
struct RunTable: View {
    let runs: [Run]
    var showsAgent = true
    @Environment(AppModel.self) private var model

    var body: some View {
        LazyVStack(spacing: 0) {
            RunRow.columns(showsAgent ? Text("Агент") : nil, Text("Состояние"), Text("Начало"), Text("Длительность"), Text("Шаги"), Text("Стоимость"),
                           chevron: false)
                .font(.caption11).secondaryText()
            ForEach(runs) { run in
                Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
                Button { model.open(run) } label: { RunRow(run: run, showsAgent: showsAgent) }.buttonStyle(RowButtonStyle())
            }
        }
        .clipShape(.rect(cornerRadius: Metrics.cardRadius))
        .card(padding: 0)
    }
}

private struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .background(.white.opacity(configuration.isPressed ? 0.08 : hovered ? 0.04 : 0))
                .overlay { if focused { Rectangle().strokeBorder(Color.textPrimary.opacity(0.9), lineWidth: 2) } }
                .focusEffectDisabled()
                .contentShape(.rect)
                .onHover { hovered = $0 }
        }
    }
}

private struct RunRow: View {
    let run: Run
    let showsAgent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Self.columns(showsAgent ? Text(run.agentName) : nil, StatusBadge(status: run.state.status), Text(Format.moment(run.startedAt)).font(.code),
                         RunDuration(run: run).font(.code), Text(verbatim: "\(run.stepCount)").font(.code), Text(Format.money(run.cost)).font(.code),
                         chevron: true)
            if let failure = run.failure {
                Text(failure.message).font(.caption11).secondaryText().padding([.horizontal, .bottom], 16)
            }
        }
    }

    static func columns(_ name: Text?, _ state: some View, _ start: some View, _ duration: some View,
                        _ steps: some View, _ cost: some View, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            if let name { name.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            state.frame(width: 140, alignment: .leading)
            start.frame(width: 140, alignment: .leading)
            duration.frame(width: 110, alignment: .leading)
            if name == nil { Spacer(minLength: 0) }
            steps.frame(width: 50, alignment: .trailing)
            cost.frame(width: 90, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption11).secondaryText().opacity(chevron ? 1 : 0).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }
}

/// У идущего запуска время растёт на глазах.
struct RunDuration: View {
    let run: Run

    var body: some View {
        if let end = run.finishedAt {
            Text(Format.duration(end.timeIntervalSince(run.startedAt)))
        } else {
            TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                Text(Format.duration(max(0, context.date.timeIntervalSince(run.startedAt)).rounded()))
            }
        }
    }
}
