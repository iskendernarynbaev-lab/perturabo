import SwiftUI

/// «Изменить словами» внизу окна. Сначала показывает «было / стало» и ждёт решения.
struct EditBar: View {
    let editor: DraftEditor
    @State private var request = ""

    var body: some View {
        VStack(spacing: 12) {
            if let proposal = editor.proposal {
                ProposalView(proposal: proposal, editor: editor).id(proposal)
            } else if let error = editor.proposalError {
                ErrorMessage(error: error) { send() }
            }
            HStack(spacing: 12) {
                TextField("Изменить словами", text: $request,
                          prompt: Text("Изменить словами: «сделай сводку короче», «присылай в 18:30»").foregroundStyle(Color.textSecondary))
                    .textFieldStyle(.plain)
                    .onSubmit(send)
                if editor.isProposing {
                    ProgressView().controlSize(.small)
                    Button("Отменить") { editor.dismissProposal() }.buttonStyle(.secondaryCompact)
                } else {
                    Button("Показать правку", action: send).buttonStyle(.secondaryCompact).disabled(request.allSatisfy(\.isWhitespace))
                }
            }
            .frame(height: 28)
        }
        .padding(.horizontal, Metrics.windowEdge).padding(.vertical, 12)
        .background(Color.card)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
        .animation(.easeOut(duration: 0.2), value: editor.proposal)
        // Текст остаётся, если правку отменили: его можно уточнить.
        .onChange(of: editor.appliedCount) { request = "" }
    }

    private func send() { editor.propose(request) }
}

private struct ProposalView: View {
    let proposal: DraftEdit
    let editor: DraftEditor
    @State private var allowed: Set<AgentField> = []

    private func isManual(_ change: DraftEdit.Change) -> Bool { editor.draft.editedByHand.contains(change.field) }
    private var canApply: Bool { proposal.changes.contains { !isManual($0) || allowed.contains($0.field) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(proposal.changes) { change in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(change.field.title).font(.cardTitle)
                            BeforeAfter(before: change.before, after: change.after)
                            if isManual(change) {
                                Toggle("Это поле ты правил вручную. Всё равно заменить", isOn: Binding(
                                    get: { allowed.contains(change.field) },
                                    set: { if $0 { allowed.insert(change.field) } else { allowed.remove(change.field) } }))
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Применить") { editor.applyProposal(overwriting: allowed) }.buttonStyle(.primaryCompact).disabled(!canApply)
                Button("Отменить") { editor.dismissProposal() }.buttonStyle(.secondaryCompact)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
