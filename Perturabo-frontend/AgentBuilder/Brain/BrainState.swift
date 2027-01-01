import Foundation
import Observation

enum BrainQuality: String, CaseIterable, Identifiable {
    case auto, high, economy
    var id: Self { self }
}

enum BrainEvent {
    case runCompleted
    case runFailed
}

/// Всё, что мозг получает снаружи (ТЗ, раздел 7). Положение курсора представление читает само.
@Observable
final class BrainState {
    var accent = RGBColor.defaultAccent
    var runningAgents = 0
    var needsAnswer = false
    var quality = BrainQuality.auto
    var followsCursor = true
    var reduceMotion = false
    /// Наклон мозга за курсором, -1...1 по каждой оси. Пишет рендер, читают карточки вокруг.
    var tilt = CGSize.zero
    /// Частота кадров для панели отладки, обновляется раз в секунду.
    var measuredFPS = 0

    @ObservationIgnored private var events: [BrainEvent] = []

    func send(_ event: BrainEvent) { events.append(event) }

    func takeEvents() -> [BrainEvent] {
        defer { events.removeAll() }
        return events
    }
}
