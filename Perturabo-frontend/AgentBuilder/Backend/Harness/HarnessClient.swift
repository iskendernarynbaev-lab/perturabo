import Foundation

/// Сбой самого harness, а не отказ с понятной причиной.
enum HarnessError: Error, Hashable, Sendable {
    /// Не удалось даже запустить программу.
    case cannotStart(String)
    /// Процесс закончился, ответа не будет.
    case stopped(HarnessProcess.Exit)
    /// Ответ об ошибке, которую пользователю не объяснить: код и текст для журнала.
    case failed(code: Int, message: String)
    /// Ответ не похож на то, что ждали.
    case unreadable(String)
}

/// Разговор с одним запущенным harness: запросы, ответы, события, отмена.
/// Закончился процесс, закончился и клиент: для нового запуска нужен новый.
actor HarnessClient {
    static let protocolVersion = 1

    struct Hello: Decodable, Hashable, Sendable { var version: String }

    /// Об изменениях данных, по порядку. Поток один и заканчивается вместе с процессом.
    nonisolated let events: AsyncStream<BackendEvent>
    private(set) var hello = Hello(version: "")

    private let process: HarnessProcess
    private let eventsReady: AsyncStream<BackendEvent>.Continuation
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var lastID = 0
    private var exit: HarnessProcess.Exit?

    /// Запускает harness и здоровается. Готовый клиент уже принимает любые запросы.
    /// Молчит дольше `patience`: процесс завис, останавливаем. Запас нужен на обновление большой базы.
    static func launch(executable: URL, arguments: [String] = [], language: String, patience: Duration = .seconds(30)) async throws -> HarnessClient {
        let process: HarnessProcess
        do { process = try HarnessProcess(executable: executable, arguments: arguments) } catch {
            throw HarnessError.cannotStart(error.localizedDescription)
        }
        let client = HarnessClient(process)
        let watchdog = Task {
            try await Task.sleep(for: patience)
            await client.stop(patience: .zero)
        }
        defer { watchdog.cancel() }
        do { try await client.greet(language: language) } catch {
            await client.stop()
            throw error
        }
        return client
    }

    private init(_ process: HarnessProcess) {
        self.process = process
        (events, eventsReady) = AsyncStream.makeStream()
        Task { await listen() }
    }

    private func greet(language: String) async throws {
        struct Params: Encodable { var `protocol`: Int, language: String }
        hello = try await call("hello", Params(protocol: Self.protocolVersion, language: language))
    }

    // MARK: - Запросы

    struct NoParams: Encodable {}

    /// Отправляет запрос и ждёт ответа. Отменённая задача просит harness остановиться и всё равно
    /// дожидается ответа: иначе неизвестно, успело ли изменение записаться.
    func call<Result: Decodable>(_ method: String, _ params: some Encodable = NoParams(), as: Result.Type = Result.self) async throws -> Result {
        let line = try await send(method, params)
        do { return try HarnessJSON.decoder().decode(Answer<Result>.self, from: line).result } catch {
            throw HarnessError.unreadable("\(method): \(error)")
        }
    }

    /// Запрос, у которого важен только успех.
    func perform(_ method: String, _ params: some Encodable = NoParams()) async throws { _ = try await send(method, params) }

    private func send(_ method: String, _ params: some Encodable) async throws -> Data {
        try Task.checkCancellation()
        if let exit { throw HarnessError.stopped(exit) }
        lastID += 1
        let id = lastID
        let line = try HarnessJSON.encoder().encode(Request(id: id, method: method, params: params))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting[id] = continuation
                process.write(line)
            }
        } onCancel: {
            Task { await cancel(id) }
        }
    }

    private func cancel(_ id: Int) {
        struct Params: Encodable { var id: Int }
        guard waiting[id] != nil, let line = try? HarnessJSON.encoder().encode(Request(id: nil, method: "cancel", params: Params(id: id))) else { return }
        process.write(line)
    }

    private struct Request<Params: Encodable>: Encodable {
        var jsonrpc = "2.0"
        /// nil: уведомление, ответа на него нет.
        var id: Int?
        var method: String
        var params: Params
    }

    // MARK: - Ответы и события

    private struct Answer<Value: Decodable>: Decodable { var result: Value }

    private struct Envelope: Decodable {
        struct Failure: Decodable { var code: Int, message: String }
        var id: Int?
        var method: String?
        var error: Failure?
    }

    private struct ProblemMessage: Decodable {
        struct Failure: Decodable { var data: HarnessProblem }
        var error: Failure
    }

    private struct EventMessage: Decodable { var params: HarnessEvent }

    private func listen() async {
        for await line in process.lines { receive(line) }
        let exit = await process.exit()
        self.exit = exit
        let left = waiting
        waiting = [:]
        left.values.forEach { $0.resume(throwing: HarnessError.stopped(exit)) }
        eventsReady.finish()
    }

    private func receive(_ line: Data) {
        // Непонятная строка не повод терять остальные: ответы по-прежнему узнаём по номеру.
        guard let message = try? HarnessJSON.decoder().decode(Envelope.self, from: line) else { return }
        if message.method == "event" {
            if let event = try? HarnessJSON.decoder().decode(EventMessage.self, from: line).params.event { eventsReady.yield(event) }
            return
        }
        guard let id = message.id, let continuation = waiting.removeValue(forKey: id) else { return }
        guard let error = message.error else { return continuation.resume(returning: line) }
        switch error.code {
        case -32800: continuation.resume(throwing: CancellationError())
        case -32000:
            let problem = try? HarnessJSON.decoder().decode(ProblemMessage.self, from: line).error.data
            continuation.resume(throwing: problem ?? HarnessError.failed(code: error.code, message: error.message))
        default: continuation.resume(throwing: HarnessError.failed(code: error.code, message: error.message))
        }
    }

    // MARK: - Конец

    /// Ждёт, пока процесс закончится.
    func ended() async -> HarnessProcess.Exit { await process.exit() }

    /// Просит harness закончить и ждёт. Сам он завершает работу не дольше пяти секунд.
    @discardableResult func stop(patience: Duration = .seconds(7)) async -> HarnessProcess.Exit { await process.stop(patience: patience) }
}
