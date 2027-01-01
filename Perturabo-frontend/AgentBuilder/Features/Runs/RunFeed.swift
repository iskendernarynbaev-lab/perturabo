import Foundation
import Observation

/// Один запуск и его шаги. Загружается один раз, дальше живёт событиями.
@MainActor @Observable
final class RunFeed: Identifiable {
    let id: Run.ID
    private(set) var run: Run?
    private(set) var steps: [RunStep] = []
    private(set) var isLoaded = false
    private(set) var error: BackendError?
    @ObservationIgnored private let backend: any AgentBackend

    init(id: Run.ID, run: Run? = nil, backend: any AgentBackend) {
        self.id = id
        self.run = run
        self.backend = backend
    }

    func load() async {
        error = nil
        do {
            async let allRuns = backend.runs()
            async let allSteps = backend.steps(runID: id)
            let (runs, loaded) = try await (allRuns, allSteps)
            guard let found = runs.first(where: { $0.id == id }) else { throw BackendError(message: L("Запуск не найден.")) }
            // Пока грузили, по событиям могло прийти более новое.
            if run.map({ $0.stepCount <= found.stepCount && ($0.state.isActive || !found.state.isActive) }) ?? true { run = found }
            let known = Set(loaded.map(\.id))
            steps = loaded + steps.filter { !known.contains($0.id) }
            isLoaded = true
        } catch {
            guard !Task.isCancelled, !isLoaded else { return }
            self.error = BackendError(error)
        }
    }

    func handle(_ event: BackendEvent) {
        switch event {
        case let .stepAdded(runID, step) where runID == id:
            if !steps.contains(where: { $0.id == step.id }) { steps.append(step) }
        case let .runChanged(new) where new.id == id, let .runFinished(new) where new.id == id: run = new
        default: break
        }
    }
}
