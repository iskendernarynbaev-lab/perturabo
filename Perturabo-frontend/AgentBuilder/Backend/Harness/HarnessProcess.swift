import Foundation

/// Собирает строки из кусков, на которые канал делит сообщения.
struct LineBuffer {
    private var data = Data()

    /// Возвращает законченные строки без перевода строки. Незаконченная ждёт продолжения.
    mutating func append(_ chunk: Data) -> [Data] {
        var lines: [Data] = [], rest = chunk[...]
        while let end = rest.firstIndex(of: 0x0A) {
            lines.append(data + rest[..<end])
            data = Data()
            rest = rest[rest.index(after: end)...]
        }
        data.append(rest)
        return lines
    }
}

/// Дочерний процесс и три его канала. О содержании строк не знает.
final class HarnessProcess: @unchecked Sendable {
    /// Чем закончилась работа.
    struct Exit: Hashable, Sendable {
        /// Код выхода; nil, если процесс убит сигналом.
        var code: Int32?
        /// Конец stderr: там harness пишет причину.
        var reason: String
    }

    /// Строки из stdout. Поток заканчивается, когда процесс закрыл вывод.
    let lines: AsyncStream<Data>

    private let process = Process()
    private let input = Pipe()
    // Запись ждёт, пока процесс прочтёт, поэтому идёт в своей очереди, по порядку.
    private let writing = DispatchQueue(label: "harness.write")
    private let finished: Task<Exit, Never>

    init(executable: URL, arguments: [String]) throws {
        let output = Pipe(), errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // Без этого запись в закрытый канал убивает само приложение.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let (status, statusReady) = AsyncStream.makeStream(of: Int32?.self)
        process.terminationHandler = { process in
            statusReady.yield(process.terminationReason == .exit ? process.terminationStatus : nil)
            statusReady.finish()
        }
        try process.run()

        let (lines, linesReady) = AsyncStream.makeStream(of: Data.self)
        self.lines = lines
        var buffer = LineBuffer()
        Self.read(output) { chunk in
            for line in buffer.append(chunk) { linesReady.yield(line) }
        } end: {
            linesReady.finish()
        }

        let (chunks, chunksReady) = AsyncStream.makeStream(of: Data.self)
        Self.read(errors) { chunksReady.yield($0) } end: { chunksReady.finish() }
        finished = Task {
            var tail = Data()
            for await chunk in chunks { tail = Data((tail + chunk).suffix(4096)) }
            var code: Int32?
            for await value in status { code = value }
            return Exit(code: code, reason: String(decoding: tail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Читает до конца в отдельном потоке: чтение из канала ждёт данных.
    private static func read(_ pipe: Pipe, chunk: @escaping (Data) -> Void, end: @escaping () -> Void) {
        Thread.detachNewThread {
            let descriptor = pipe.fileHandleForReading.fileDescriptor
            var bytes = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = Darwin.read(descriptor, &bytes, bytes.count)
                if count > 0 { chunk(Data(bytes[..<count])) } else if count == 0 || errno != EINTR { break }
            }
            end()
        }
    }

    /// Ошибка записи значит, что процесса уже нет. Об этом скажет конец `lines`.
    func write(_ line: Data) {
        writing.async { [input] in try? input.fileHandleForWriting.write(contentsOf: line + [0x0A]) }
    }

    /// Ждёт, пока процесс закончится сам.
    func exit() async -> Exit { await finished.value }

    /// Закрытый stdin просит harness закончить. Не послушался: сначала просим сигналом, потом убиваем.
    func stop(patience: Duration) async -> Exit {
        writing.async { [input] in try? input.fileHandleForWriting.close() }
        let force = Task { [process] in
            try await Task.sleep(for: patience)
            process.terminate()
            try await Task.sleep(for: .seconds(2))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        defer { force.cancel() }
        return await finished.value
    }
}
