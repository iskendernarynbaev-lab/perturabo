import SwiftUI

/// Общий вид списка: загрузка, пустота, ошибка и содержимое.
struct LoadedContent<Value: Collection & Sendable, Loading: View, Empty: View, Content: View>: View {
    let loader: Loader<Value>
    let load: () async throws -> Value
    @ViewBuilder var loading: Loading
    @ViewBuilder var empty: Empty
    @ViewBuilder var content: (Value) -> Content
    @Environment(AppModel.self) private var model
    @State private var attempt = 0

    private struct Key: Equatable { var revision, epoch, attempt: Int }

    var body: some View {
        ZStack(alignment: .top) {
            if let value = loader.value {
                if value.isEmpty { empty.transition(.opacity) } else { VStack(alignment: .leading, spacing: 16) { content(value) }.transition(.opacity) }
            } else if let error = loader.error {
                ErrorMessage(error: error) { loader.clearError(); attempt += 1 }
            } else {
                loading.transition(.opacity)
            }
        }
        .animation(.quick, value: loader.value == nil)
        .task(id: Key(revision: model.revision, epoch: model.epoch, attempt: attempt)) {
            loader.load(epoch: model.epoch, load)
        }
    }
}
