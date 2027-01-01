import SwiftUI

/// «Было» и «стало» рядом. Изменённые строки отмечены знаком, а не только цветом.
struct BeforeAfter: View {
    let before: String
    let after: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            side("Было", before, comparedTo: after, isNew: false)
            side("Стало", after, comparedTo: before, isNew: true)
        }
    }

    private func side(_ title: LocalizedStringKey, _ text: String, comparedTo other: String, isNew: Bool) -> some View {
        let old = Set(other.components(separatedBy: "\n"))
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption11).secondaryText()
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                let changed = !old.contains(line)
                HStack(alignment: .top, spacing: 6) {
                    Text(verbatim: changed ? (isNew ? "+" : "−") : " ").font(.code).frame(width: 10)
                    Text(line)
                }
                .foregroundStyle(changed ? Color.textPrimary : .textSecondary)
                .fontWeight(changed && isNew ? .medium : .regular)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.background, in: .rect(cornerRadius: Metrics.buttonRadius))
    }
}
