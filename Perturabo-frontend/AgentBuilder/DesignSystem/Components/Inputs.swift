import SwiftUI

/// Строка инструмента с выбором прав.
struct ToolRow: View {
    @Binding var tool: AgentTool
    var isConnected: Bool
    let connect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: tool.service?.icon ?? "wrench.and.screwdriver").frame(width: 20).secondaryText()
            Text(tool.title)
            Spacer()
            if !isConnected {
                Label("Не подключено", systemImage: "exclamationmark.circle").font(.caption11).secondaryText()
                IfReady(.connections) { Button("Подключить", action: connect).buttonStyle(.secondaryCompact) }
            }
            Picker("Права: \(tool.title)", selection: $tool.permission) {
                ForEach(ToolPermission.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .readableMenu()
            .frame(width: 120)
        }
        .font(.bodyText)
        .frame(minHeight: 32)
    }
}

/// Большое поле «Что должен делать агент?».
struct TaskField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var startsFocused = false
    var submit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Color.textSecondary), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.taskText)
            .lineLimit(4...10)
            .focused($focused)
            .onSubmit(submit)
            .onAppear { if startsFocused { focused = true } }
            .card(highlighted: focused)
            .contentShape(.rect)
            .onTapGesture { focused = true }
    }
}

private struct InputFieldModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.background, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(contrast == .increased ? 0.45 : focused ? 0.35 : 0.12)) }
            .contentShape(.rect)
            .onTapGesture { focused = true }
    }
}

extension View {
    /// Однострочное поле в формах.
    func inputField() -> some View { modifier(InputFieldModifier()) }
}

/// Ряд фильтров над списком.
struct FilterBar<Filter: Hashable & CaseIterable>: View where Filter.AllCases: RandomAccessCollection {
    @Binding var selection: Filter
    let title: (Filter) -> LocalizedStringKey

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Filter.allCases, id: \.self) { filter in
                TabButton(title: title(filter), isSelected: selection == filter) { selection = filter }
            }
        }
    }
}
