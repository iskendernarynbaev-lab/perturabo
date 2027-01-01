import Foundation
import Observation

/// Загрузка одного списка: ждём, показываем, либо объясняем ошибку.
/// Пока один запрос идёт, новые не отменяют его, а превращаются в один повтор: иначе при частых событиях список не загрузится никогда.
@MainActor @Observable
final class Loader<Value: Sendable> {
    private(set) var value: Value?
    private(set) var error: BackendError?
    @ObservationIgnored private var epoch = -1
    @ObservationIgnored private var pending: (() async throws -> Value)?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// При обычном обновлении старые данные остаются на экране, при смене набора данных (`epoch`) исчезают.
    func load(epoch: Int, _ operation: @escaping () async throws -> Value) {
        if epoch != self.epoch {
            self.epoch = epoch
            value = nil
            error = nil
            work?.cancel()
            work = nil
        }
        pending = operation
        guard work == nil else { return }
        work = Task {
            // Отменённая загрузка не должна забрать запрос, предназначенный новой.
            while !Task.isCancelled, let operation = pending {
                pending = nil
                do {
                    let new = try await operation()
                    guard !Task.isCancelled else { return }
                    value = new
                    error = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    if value == nil, !(error is CancellationError) { self.error = BackendError(error) }
                }
            }
            if !Task.isCancelled { work = nil }
        }
    }

    func clearError() { error = nil }
}
