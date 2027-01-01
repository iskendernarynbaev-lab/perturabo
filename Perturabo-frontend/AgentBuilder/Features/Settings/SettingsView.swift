import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Screen(title: "Настройки") {
            HStack(alignment: .top, spacing: Metrics.cardGap) {
                VStack(spacing: Metrics.cardGap) {
                    LanguageCard()
                    ColorCard(brain: model.brain)
                    BrainCard(brain: model.brain)
                }
                .frame(width: 320)
                VStack(spacing: Metrics.cardGap) {
                    BrainView(state: model.brain)
                        .frame(maxWidth: .infinity).frame(height: 420)
                        .clipShape(.rect(cornerRadius: Metrics.cardRadius))
                        .overlay { RoundedRectangle(cornerRadius: Metrics.cardRadius).strokeBorder(.white.opacity(0.08)) }
                    HStack(alignment: .top, spacing: Metrics.cardGap) {
                        GeneralCard()
                        DefaultLimitsCard()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct LanguageCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            Text("Язык").font(.cardTitle)
            Picker("Язык", selection: $model.language) {
                Text("Как в системе").tag(AppLanguage.system)
                // Каждый язык назван сам на себе, чтобы его нашли в любом интерфейсе.
                Text(verbatim: "Русский").tag(AppLanguage.ru)
                Text(verbatim: "English").tag(AppLanguage.en)
            }
            .labelsHidden().readableMenu()
            Text("Часть системных меню сменит язык после перезапуска.").font(.caption11).secondaryText()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct GeneralCard: View {
    @Environment(AppModel.self) private var model
    @State private var login = LoginItem()

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            Text("Общие").font(.cardTitle)
            toggle("Запускать при входе в систему", Binding(get: { login.state != .off }, set: { login.set($0) }))
            if login.state == .needsApproval {
                Text("macOS ждёт твоего разрешения.").font(.caption11).secondaryText()
                Button("Открыть Системные настройки") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.secondaryCompact)
            } else if login.failed {
                Text("Не получилось изменить. Попробуй в Системных настройках: «Основные», «Объекты входа».").font(.caption11).secondaryText()
            }
            toggle("Работать при закрытом окне", $model.keepsRunning)
            Text(model.keepsRunning ? "Значок остаётся в строке меню, агенты продолжают работать."
                 : "Приложение закроется вместе с окном, агенты остановятся.")
                .font(.caption11).secondaryText()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
        // Разрешение могли дать или забрать в Системных настройках.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }

    private func toggle(_ title: LocalizedStringKey, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).controlSize(.small)
    }
}

private struct DefaultLimitsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            Text("Лимиты по умолчанию").font(.cardTitle)
            LimitsForm(limits: $model.defaultLimits)
            Text("Для новых агентов. У готовых лимиты не изменятся.").font(.caption11).secondaryText()
            Button("Вернуть обычные") { model.defaultLimits = RunLimits() }
                .buttonStyle(.secondaryCompact)
                .disabled(model.defaultLimits == RunLimits())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}

private struct ColorCard: View {
    @Bindable var brain: BrainState
    @State private var hex = ""
    @FocusState private var hexFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Внешний вид").font(.cardTitle)
            ChannelRow(name: "R", value: $brain.accent.r)
            ChannelRow(name: "G", value: $brain.accent.g)
            ChannelRow(name: "B", value: $brain.accent.b)
            HStack {
                Text("HEX").secondaryText()
                Spacer()
                TextField("HEX", text: $hex)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.code)
                    .frame(width: 92)
                    .focused($hexFocused)
                    .onSubmit(applyHex)
                    .onChange(of: hexFocused) { if !hexFocused { applyHex() } }
            }
            HStack(spacing: 8) {
                ForEach(RGBColor.presets, id: \.self) { color in
                    Button { brain.accent = color } label: {
                        Circle().fill(Color(color)).frame(width: 24, height: 24)
                            .padding(3)
                            .overlay { Circle().strokeBorder(.white.opacity(brain.accent.hex == color.hex ? 0.9 : 0), lineWidth: 1.5) }
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.hex)
                }
            }
            Button("Сбросить к красному") { brain.accent = .defaultAccent }
                .buttonStyle(.secondaryCompact)
                .disabled(brain.accent.hex == RGBColor.defaultAccent.hex)
        }
        .card()
        .onChange(of: brain.accent, initial: true) {
            if !hexFocused { hex = brain.accent.hex }
            Preferences.accent = brain.accent
        }
    }

    private func applyHex() {
        if let color = RGBColor(hex: hex) { brain.accent = color }
        hex = brain.accent.hex
    }
}

private struct ChannelRow: View {
    let name: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: name).secondaryText().frame(width: 12)
            Slider(value: $value, in: 0...255).accessibilityLabel(name)
            TextField(name, value: Binding(get: { Int(value.rounded()) }, set: { value = Double(min(max($0, 0), 255)) }), format: .number)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 48)
        }
    }
}

private struct BrainCard: View {
    @Bindable var brain: BrainState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Мозг").font(.cardTitle)
            Picker("Качество", selection: $brain.quality) {
                Text("Авто").tag(BrainQuality.auto)
                Text("Высокое").tag(BrainQuality.high)
                Text("Экономное").tag(BrainQuality.economy)
            }
            .readableMenu()
            Toggle(isOn: $brain.followsCursor) { Text("Реагировать на курсор").frame(maxWidth: .infinity, alignment: .leading) }
                .toggleStyle(.switch).controlSize(.small)
            #if DEBUG
            HStack {
                Text("Кадров в секунду")
                Spacer()
                Text(verbatim: "\(brain.measuredFPS)").monospacedDigit()
            }
            .secondaryText()
            #endif
        }
        .card()
        .onChange(of: brain.quality) { Preferences.quality = brain.quality }
        .onChange(of: brain.followsCursor) { Preferences.followsCursor = brain.followsCursor }
    }
}
