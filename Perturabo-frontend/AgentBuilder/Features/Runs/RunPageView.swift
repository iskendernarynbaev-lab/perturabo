import SwiftUI

/// Лента шагов одного запуска.
struct RunPageView: View {
    let feed: RunFeed
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.cardGap) {
                HStack(spacing: 12) {
                    BackButton()
                    Text(feed.run?.agentName ?? " ").font(.screenTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
                    if let run = feed.run { StatusBadge(status: run.state.status) }
                    Spacer()
                    if let run = feed.run {
                        if run.state.isActive {
                            Button { model.perform { try await model.backend.stopRun(id: run.id) } } label: { Label("Стоп", systemImage: "stop.fill") }
                                .buttonStyle(.secondary)
                        }
                        Button("Открыть агента") { model.open(.agent(run.agentID)) }.buttonStyle(.secondary)
                    }
                }
                .frame(minHeight: 36)
                .padding(.bottom, 8)
                if let run = feed.run {
                    summary(run)
                    banner(run)
                    if let message = run.message {
                        Text("Сообщение: \(message)").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).card(padding: 12)
                    }
                }
                if let error = feed.error {
                    ErrorMessage(error: error) { Task { await feed.load() } }
                } else if !feed.isLoaded, feed.steps.isEmpty {
                    LoadingCards(count: 4, height: 44, minWidth: 900)
                } else if feed.steps.isEmpty, feed.run?.state.isActive == false {
                    EmptyState(icon: "list.bullet", title: "Шагов нет", message: "Запуск закончился раньше первого шага.")
                }
                ForEach(feed.steps) { step in
                    RunStepRow(step: step).appears(rising: 8)
                }
                if feed.run?.state == .running { WorkingLabel().padding(.leading, 12) }
            }
            .padding(Metrics.windowEdge)
            .animation(.easeOut(duration: 0.2), value: feed.steps.count)
        }
        .task { await feed.load() }
    }

    private func summary(_ run: Run) -> some View {
        HStack(spacing: 32) {
            fact("Начало", Text(Format.moment(run.startedAt)))
            fact("Длительность", RunDuration(run: run))
            fact("Шаги", Text(verbatim: "\(run.stepCount)"))
            fact("Стоимость", Text(Format.money(run.cost)))
            fact("Версия агента", Text(verbatim: "\(run.agentVersion)"))
            Spacer(minLength: 0)
        }
        .card()
    }

    private func fact(_ title: LocalizedStringKey, _ value: some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption11).secondaryText()
            value.font(.code)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func banner(_ run: Run) -> some View {
        if run.state == .waitingForAnswer {
            WaitingBanner(runID: run.id)
        } else if let failure = run.failure {
            // «Повторить» начинает новый запуск и сразу показывает его.
            ErrorMessage(error: failure) {
                model.perform { model.open(try await model.backend.startRun(agentID: run.agentID, message: run.message)) }
            }
        }
    }
}
