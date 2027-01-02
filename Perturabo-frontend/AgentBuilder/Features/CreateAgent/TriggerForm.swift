import SwiftUI

/// Запуск из чата или по расписанию: времена, дни недели, часовой пояс.
struct TriggerForm: View {
    @Binding var trigger: AgentTrigger
    /// Расписание не теряется, если переключиться на чат и обратно.
    @State private var lastSchedule = AgentSchedule(times: [.init(hour: 9, minute: 0)], weekdays: AgentSchedule.workdays, timeZone: .current)

    private var isScheduled: Binding<Bool> {
        Binding(get: { trigger != .chat }, set: { on in
            if case let .schedule(s) = trigger { lastSchedule = s }
            trigger = on ? .schedule(lastSchedule) : .chat
        })
    }

    private var schedule: Binding<AgentSchedule> {
        Binding(get: { if case let .schedule(s) = trigger { s } else { lastSchedule } }, set: { trigger = .schedule($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Запуск", selection: isScheduled) {
                Text("Из чата").tag(false)
                Text("По расписанию").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            if isScheduled.wrappedValue {
                times
                weekdays
                Picker("Часовой пояс", selection: schedule.timeZone) {
                    ForEach(zones, id: \.identifier) { Text(Self.title($0)).tag($0) }
                }
                .readableMenu().frame(maxWidth: 380)
                NextRunText(schedule: schedule.wrappedValue)
            }
        }
    }

    private var times: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(schedule.wrappedValue.times.indices, id: \.self) { index in
                HStack(spacing: 4) {
                    DatePicker("Время", selection: time(index), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .environment(\.timeZone, Self.utc.timeZone)
                    if schedule.wrappedValue.times.count > 1 {
                        Button { schedule.wrappedValue.times.remove(at: index) } label: { Image(systemName: "xmark") }
                            .buttonStyle(AppButtonStyle(kind: .plain, compact: true))
                            .accessibilityLabel("Убрать время")
                    }
                }
            }
            Button("Добавить время") { addTime() }.buttonStyle(.secondaryCompact)
        }
    }

    private var weekdays: some View {
        HStack(spacing: 4) {
            ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                let isOn = schedule.wrappedValue.weekdays.contains(day)
                TabButton(title: LocalizedStringKey(Format.calendar.shortWeekdaySymbols[day - 1]), isSelected: isOn) {
                    if isOn { schedule.wrappedValue.weekdays.remove(day) } else { schedule.wrappedValue.weekdays.insert(day) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Дни недели")
    }

    // MARK: Время

    /// Время храним часами и минутами. Для поля ввода берём условную дату в UTC, где нет перевода часов.
    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func time(_ index: Int) -> Binding<Date> {
        Binding(get: {
            let times = schedule.wrappedValue.times
            guard times.indices.contains(index) else { return .now }
            return Self.utc.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: times[index].hour, minute: times[index].minute)) ?? .now
        }, set: { date in
            guard schedule.wrappedValue.times.indices.contains(index) else { return }
            let c = Self.utc.dateComponents([.hour, .minute], from: date)
            schedule.wrappedValue.times[index] = .init(hour: c.hour ?? 0, minute: c.minute ?? 0)
        })
    }

    private func addTime() {
        let last = schedule.wrappedValue.times.max() ?? .init(hour: 9, minute: 0)
        schedule.wrappedValue.times.append(.init(hour: last.hour < 18 ? 18 : (last.hour + 1) % 24, minute: last.minute))
    }

    // MARK: Часовой пояс

    private var zones: [TimeZone] {
        let common = ["Europe/Kaliningrad", "Europe/Moscow", "Europe/Samara", "Asia/Yekaterinburg", "Asia/Almaty", "Asia/Bishkek", "Asia/Tashkent",
                      "Asia/Novosibirsk", "Asia/Krasnoyarsk", "Asia/Irkutsk", "Asia/Vladivostok", "Asia/Dubai", "Asia/Tbilisi", "Europe/London",
                      "Europe/Berlin", "America/New_York", "America/Los_Angeles", "UTC"].compactMap(TimeZone.init(identifier:))
        let own = [schedule.wrappedValue.timeZone, TimeZone(identifier: TimeZone.current.identifier) ?? .current]
        var seen: Set<String> = []
        return (own + common).filter { seen.insert($0.identifier).inserted }
    }

    private static func title(_ zone: TimeZone) -> String {
        let minutes = zone.secondsFromGMT() / 60
        let offset = String(format: "UTC%@%d%@", minutes < 0 ? "−" : "+", abs(minutes) / 60, minutes % 60 == 0 ? "" : String(format: ":%02d", abs(minutes) % 60))
        let name = zone.localizedName(for: .generic, locale: Format.locale) ?? zone.identifier
        return "\(name) (\(offset))"
    }
}

struct NextRunText: View {
    let schedule: AgentSchedule
    @Environment(AppModel.self) private var model

    var body: some View {
        // Обновляется раз в минуту, чтобы не показывать уже прошедшее время.
        TimelineView(.everyMinute) { context in
            if let next = schedule.nextRun(after: max(context.date, .now)) {
                if model.isSoon(.runs) {
                    Text("Запуск по расписанию появится позже").secondaryText()
                } else {
                    Text("Следующий запуск: \(Format.nextRun(next, in: schedule.timeZone))").secondaryText()
                }
            } else {
                Label("Выбери хотя бы один день недели", systemImage: Status.failed.icon)
            }
        }
    }
}
