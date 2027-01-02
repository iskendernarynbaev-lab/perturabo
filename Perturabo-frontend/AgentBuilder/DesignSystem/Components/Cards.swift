import Charts
import SwiftUI

struct StatCard: View {
    let title: LocalizedStringKey
    let value: Int
    var week: [Statistics.Day] = []
    var highlighted = false
    let action: () -> Void
    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.bodyText).secondaryText().lineLimit(1)
                HStack(alignment: .bottom, spacing: 8) {
                    Text(verbatim: "\(value)")
                        .font(.number)
                        .contentTransition(.numericText(value: Double(value)))
                        .animation(.easeOut(duration: 0.25), value: value)
                    Spacer(minLength: 0)
                    if !week.isEmpty {
                        Chart(week) { day in
                            BarMark(x: .value("День", day.date, unit: .day), y: .value("Запуски", day.runs), width: .fixed(5))
                                .foregroundStyle(Color(accent.brainAccent).opacity(day.id == week.last?.id ? 1 : 0.4))
                                .cornerRadius(2)
                        }
                        .chartXAxis(.hidden).chartYAxis(.hidden)
                        .frame(width: 64, height: 28)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle(highlighted: highlighted))
        .accessibilityElement(children: .combine)
    }
}

struct AgentCard<MenuItems: View>: View {
    let agent: Agent
    let open: () -> Void
    let run: () -> Void
    @ViewBuilder var menu: MenuItems

    private var isBusy: Bool { agent.state == .running || agent.state == .waitingForAnswer }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    StatusBadge(status: agent.state.status)
                    Spacer()
                    if let last = agent.lastRunAt {
                        Text(Format.moment(last)).font(.data).secondaryText()
                            .help("Последний запуск")
                            .accessibilityLabel("Последний запуск: \(Format.moment(last))")
                    }
                }
                Text(agent.name.isEmpty ? L("Без имени") : agent.name).font(.cardTitle).lineLimit(1)
                Text(agent.task).font(.bodyText).secondaryText().lineLimit(2, reservesSpace: true)
                Label(agent.trigger.summary, systemImage: agent.trigger == .chat ? "text.bubble" : "clock")
                    .font(.caption11).secondaryText()
                    .frame(height: 28)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle())
        // Отдельная кнопка поверх карточки, чтобы нажатия не смешивались.
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 4) {
                MoreMenu { menu }
                if agent.state == .draft {
                    Button("Продолжить", action: open)
                } else {
                    IfReady(.runs) { Button("Запустить", action: run).disabled(isBusy || agent.state == .paused) }
                }
            }
            .buttonStyle(.secondaryCompact)
            .padding(Metrics.cardPadding)
        }
    }
}

struct TemplateCard: View {
    let template: AgentTemplate
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(template.title).font(.cardTitle).lineLimit(1)
                    Spacer()
                    if template.blank == nil { Text("Скоро").font(.caption11).secondaryText() }
                }
                Text(template.summary).font(.bodyText).secondaryText().lineLimit(2, reservesSpace: true)
                HStack(spacing: 12) {
                    ForEach(template.services, id: \.self) { Label($0.title, systemImage: $0.icon) }
                }
                .font(.caption11).secondaryText()
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle())
        .disabled(template.blank == nil)
        .opacity(template.blank == nil ? 0.6 : 1)
    }
}

/// Агент просит разрешения. Enter ничего не разрешает: у кнопок нет действия по умолчанию.
struct ApprovalCard: View {
    let approval: Approval
    let approve: () -> Void
    let reject: (String) -> Void
    @State private var isRejecting = false
    @State private var reason = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusBadge(status: .waiting)
            VStack(alignment: .leading, spacing: 4) {
                Text(approval.action).font(.cardTitle)
                Text("\(approval.agentName) · кому: \(approval.recipient)").font(.bodyText).secondaryText()
            }
            ScrollView {
                Text(approval.details).font(.code).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(maxHeight: 300)
            .background(Color.background, in: .rect(cornerRadius: Metrics.buttonRadius))
            if isRejecting {
                TextField("Почему (необязательно)", text: $reason).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 8) {
                if isRejecting {
                    Button("Отказать") { reject(reason) }.buttonStyle(.secondary)
                    Button("Назад") { isRejecting = false }.buttonStyle(.quiet)
                } else {
                    Button("Разрешить", action: approve).buttonStyle(.secondary)
                    Button("Отказать") { isRejecting = true }.buttonStyle(.secondary)
                }
            }
        }
        .card(highlighted: true)
    }
}
