import SwiftUI

/// Лимиты одного запуска: одинаковы у агента и в настройках.
struct LimitsForm: View {
    @Binding var limits: RunLimits

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            row("Шагов за запуск", $limits.maxSteps, RunLimits.stepsRange)
            row("Минут за запуск", $limits.maxMinutes, RunLimits.minutesRange)
            GridRow {
                Text("Сумма за запуск, $").secondaryText()
                TextField("Сумма за запуск, $", value: clamped($limits.maxCost, RunLimits.costRange), format: .number.precision(.fractionLength(2)).locale(Format.locale))
                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 72)
            }
        }
    }

    private func clamped<T: Comparable>(_ value: Binding<T>, _ range: ClosedRange<T>) -> Binding<T> {
        Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) })
    }

    private func row(_ title: LocalizedStringKey, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        GridRow {
            Text(title).secondaryText()
            HStack(spacing: 4) {
                TextField(title, value: clamped(value, range), format: .number)
                    .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 72)
                Stepper(title, value: value, in: range).labelsHidden()
            }
        }
    }
}
