import XCTest

final class HarnessClientTests: XCTestCase {
    // MARK: - Поддельный harness

    /// Сценарий на sh. `line` читает очередное сообщение приложения.
    private func fake(_ script: String, greeting: String = #"{"jsonrpc":"2.0","id":1,"result":{"protocol":1,"version":"fake"}}"#) async throws -> HarnessClient {
        let client = try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", """
        say() { printf '%s\\n' "$1"; }
        line() { IFS= read -r message; }
        line
        say '\(greeting)'
        \(script)
        """], language: "ru")
        addTeardownBlock { await client.stop(patience: .milliseconds(200)) }
        return client
    }

    private func failure(_ body: () async throws -> Void) async -> Error? {
        do { try await body(); return nil } catch { return error }
    }

    /// Ничего не должно ждать вечно.
    private func soon<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await body() }
            group.addTask { try await Task.sleep(for: .seconds(10)); return nil }
            defer { group.cancelAll() }
            let first = try await group.next() ?? nil
            return try XCTUnwrap(first, "не дождались")
        }
    }

    func testHelloIsSentFirst() async throws {
        let client = try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", """
        IFS= read -r message
        case "$message" in
          *'"method":"hello"'*) case "$message" in *'"protocol":1'*) case "$message" in *'"language":"en"'*)
            printf '{"jsonrpc":"2.0","id":1,"result":{"protocol":1,"version":"7"}}\\n';; esac;; esac;;
        esac
        cat > /dev/null
        """], language: "en")
        let hello = await client.hello
        XCTAssertEqual(hello, .init(version: "7"))
        let exit = await client.stop()
        XCTAssertEqual(exit, .init(code: 0, reason: ""))
    }

    func testAnswersInAnyOrder() async throws {
        // Ответ содержит имя метода, поэтому видно, не перепутаны ли адресаты.
        let client = try await fake(#"""
        reply() {
          id=$(printf '%s' "$1" | sed 's/.*"id":\([0-9]*\).*/\1/'); method=$(printf '%s' "$1" | sed 's/.*"method":"\([a-z]*\)".*/\1/')
          say '{"jsonrpc":"2.0","id":'$id',"result":"'$method'"}'; }
        line; one="$message"; line; two="$message"; line
        reply "$message"; reply "$two"; reply "$one"
        cat > /dev/null
        """#)
        async let a = client.call("a", as: String.self)
        async let b = client.call("b", as: String.self)
        async let c = client.call("c", as: String.self)
        let got = try await [a, b, c]
        XCTAssertEqual(got, ["a", "b", "c"])
    }

    func testAnswerInPieces() async throws {
        // Русская буква занимает два байта, и граница куска попадает внутрь неё.
        let client = try await fake("""
        line
        printf '{"jsonrpc":"2.0","id":2,"res'; sleep 0.05
        printf 'ult":"\\320'; sleep 0.05
        printf '\\226"}\\n{"jsonrpc":"2.0","id":3,"result":"сра'
        line
        printf 'зу"}\\n'
        cat > /dev/null
        """)
        let first = try await client.call("a", as: String.self)
        let second = try await client.call("b", as: String.self)
        XCTAssertEqual([first, second], ["Ж", "сразу"])
    }

    func testUnknownLinesDoNotBreakTheRest() async throws {
        let client = try await fake("""
        line
        say 'мусор'
        say ''
        say '{"jsonrpc":"2.0","id":99,"result":1}'
        say '{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"invalid JSON"}}'
        say '{"jsonrpc":"2.0","method":"later","params":{}}'
        say '{"jsonrpc":"2.0","method":"event","params":{"kind":"later"}}'
        say '{"jsonrpc":"2.0","id":2,"result":5,"later":{"x":1}}'
        cat > /dev/null
        """)
        let got = try await client.call("a", as: Int.self)
        XCTAssertEqual(got, 5)
    }

    func testErrors() async throws {
        let client = try await fake("""
        line; say '{"jsonrpc":"2.0","id":2,"error":{"code":-32000,"message":"x","data":{"code":"offline","params":{"a":"b"},"action":{"kind":"retry"}}}}'
        line; say '{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"internal error"}}'
        line; say '{"jsonrpc":"2.0","id":4,"error":{"code":-32000,"message":"странный отказ"}}'
        line; say '{"jsonrpc":"2.0","id":5,"result":"не число"}'
        line; say '{"jsonrpc":"2.0","id":6,"result":null}'
        cat > /dev/null
        """)
        let problem = await failure { try await client.perform("a") }
        XCTAssertEqual(problem as? HarnessProblem, HarnessProblem(code: "offline", params: ["a": "b"], action: .retry))
        let internalError = await failure { try await client.perform("b") }
        XCTAssertEqual(internalError as? HarnessError, .failed(code: -32603, message: "internal error"))
        let strange = await failure { try await client.perform("c") }
        XCTAssertEqual(strange as? HarnessError, .failed(code: -32000, message: "странный отказ"))
        let unreadable = await failure { _ = try await client.call("d", as: Int.self) }
        guard case .unreadable? = unreadable as? HarnessError else { return XCTFail("\(String(describing: unreadable))") }
        try await client.perform("e") // после ошибок разговор продолжается
    }

    func testEventsKeepOrder() async throws {
        let client = try await fake("""
        for i in 1 2 3; do say '{"jsonrpc":"2.0","method":"event","params":{"kind":"agentDeleted","id":"'$i'"}}'; done
        """)
        var ids: [String] = []
        for await event in client.events { if case let .agentDeleted(id) = event { ids.append(id) } }
        XCTAssertEqual(ids, ["1", "2", "3"]) // поток закончился вместе с процессом
    }

    // MARK: - Отмена

    func testCancelAsksHarnessAndWaitsForAnswer() async throws {
        let client = try await fake("""
        line; say '{"jsonrpc":"2.0","method":"event","params":{"kind":"agentDeleted","id":"получил"}}'
        line
        case "$message" in
          *'"method":"cancel"'*) case "$message" in *'"params":{"id":2}'*) say '{"jsonrpc":"2.0","id":2,"error":{"code":-32800,"message":"cancelled"}}';; esac;;
        esac
        cat > /dev/null
        """)
        let task = Task { try await client.perform("slow") }
        for await _ in client.events { break } // запрос дошёл до harness
        task.cancel()
        let error = try await soon { await task.result.failure }
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
    }

    func testFinishedInSpiteOfCancel() async throws {
        let client = try await fake("""
        line; say '{"jsonrpc":"2.0","method":"event","params":{"kind":"agentDeleted","id":"получил"}}'
        line
        say '{"jsonrpc":"2.0","id":2,"result":"успел"}'
        cat > /dev/null
        """)
        let task = Task { try await client.call("save", as: String.self) }
        for await _ in client.events { break } // запрос дошёл до harness
        task.cancel()
        let got = try await soon { try await task.value }
        XCTAssertEqual(got, "успел")
    }

    func testAlreadyCancelledTaskSendsNothing() async throws {
        let client = try await fake("""
        line; say "$(printf '%s' "$message" | sed 's/.*"method":"\\([a-z]*\\)".*/{"jsonrpc":"2.0","id":2,"result":"\\1"}/')"
        cat > /dev/null
        """)
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            try await client.perform("never")
        }
        task.cancel()
        let error = await task.result.failure
        XCTAssertTrue(error is CancellationError)
        let first = try await client.call("next", as: String.self)
        XCTAssertEqual(first, "next")
    }

    // MARK: - Конец процесса

    func testCrashDuringRequests() async throws {
        let client = try await fake("""
        line; line
        echo 'out of memory' >&2
        exit 4
        """)
        async let first = failure { try await client.perform("a") }
        async let second = failure { try await client.perform("b") }
        let stopped = HarnessError.stopped(.init(code: 4, reason: "out of memory"))
        let errors = await [first, second]
        XCTAssertEqual(errors.map { $0 as? HarnessError }, [stopped, stopped])
        // И новые запросы не ждут ответа от того, кого уже нет.
        let late = try await soon { await self.failure { try await client.perform("c") } as? HarnessError }
        XCTAssertEqual(late, stopped)
    }

    func testKilledProcessHasNoCode() async throws {
        let client = try await fake("line; kill -9 $$")
        let error = await failure { try await client.perform("a") }
        XCTAssertEqual(error as? HarnessError, .stopped(.init(code: nil, reason: "")))
    }

    func testWritingToClosedInputDoesNotKillApp() async throws {
        let client = try await fake("exec 0<&-; sleep 0.3")
        let big = String(repeating: "x", count: 300_000)
        let error = await failure { try await client.perform("a", ["text": big]) }
        XCTAssertEqual(error as? HarnessError, .stopped(.init(code: 0, reason: "")))
    }

    func testCannotStart() async {
        let missing = await failure { _ = try await HarnessClient.launch(executable: URL(filePath: "/no/such/harness"), language: "ru") }
        guard case .cannotStart? = missing as? HarnessError else { return XCTFail("\(String(describing: missing))") }
        let refused = await failure {
            _ = try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "echo занято >&2; exit 3"], language: "ru")
        }
        XCTAssertEqual(refused as? HarnessError, .stopped(.init(code: 3, reason: "занято")))
    }

    func testStubbornProcessIsStopped() async throws {
        let client = try await fake("while :; do sleep 0.05; done")
        let exit = try await soon { await client.stop(patience: .milliseconds(100)) }
        XCTAssertNil(exit.code)
    }

    func testBigMessages() async throws {
        let client = try await fake("""
        line; printf '{"jsonrpc":"2.0","id":2,"result":"'; printf '%s' "$message" | tail -c +30 | tr -d '{}"\\\\:,.'; say '"}'
        cat > /dev/null
        """)
        let big = String(repeating: "я", count: 1_000_000)
        let got = try await soon { try await client.call("a", ["text": big], as: String.self) }
        XCTAssertEqual(got.filter { $0 == "я" }.count, 1_000_000)
    }

    // MARK: - Настоящий harness

    private func real(data: URL) async throws -> HarnessClient {
        guard let path = ProcessInfo.processInfo.environment["HARNESS"] else { throw XCTSkip("harness не собран") }
        let client = try await HarnessClient.launch(executable: URL(filePath: path), arguments: ["-data", data.path], language: "ru")
        addTeardownBlock { await client.stop() }
        return client
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Папка с harness \(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private struct ID: Encodable { var id: String }
    private struct AgentParams: Encodable { var agent: Agent }

    func testRealHarnessKeepsAgent() async throws {
        let data = try temporaryFolder()
        var agent = MockData.jiraAgent(now: .now)
        agent.version = 0
        agent.recipe = "jira_digest"
        var client = try await real(data: data)
        let saved = try await client.call("agents.save", AgentParams(agent: agent), as: Agent.self)
        XCTAssertTrue(saved.hasSameContent(as: agent))
        XCTAssertEqual(saved.version, 1)
        var events = client.events.makeAsyncIterator()
        guard case let .agentChanged(changed)? = await events.next() else { return XCTFail("события нет") }
        XCTAssertEqual(changed, saved)
        let exit = await client.stop()
        XCTAssertEqual(exit, .init(code: 0, reason: ""))

        client = try await real(data: data)
        let all = try await client.call("agents.list", as: [Agent].self)
        XCTAssertEqual(all, [saved])
        let missing = await failure { try await client.perform("agents.delete", ID(id: "нет")) }
        XCTAssertEqual(missing as? HarnessProblem, HarnessProblem(code: "agent_not_found"))
    }

    func testSecondRealHarnessIsRefused() async throws {
        let data = try temporaryFolder()
        let first = try await real(data: data)
        let error = await failure { _ = try await self.real(data: data) }
        guard case let .stopped(exit)? = error as? HarnessError else { return XCTFail("\(String(describing: error))") }
        XCTAssertEqual(exit.code, 3)
        XCTAssertTrue(exit.reason.contains("another harness"), exit.reason)
        _ = try await first.call("agents.list", as: [Agent].self) // первому это не мешает
    }
}

private extension Result {
    var failure: Failure? { if case let .failure(error) = self { error } else { nil } }
}

final class LineBufferTests: XCTestCase {
    func testLinesDoNotDependOnChunks() {
        let text = Data("раз\n\nдва — длинная\nхвост".utf8)
        for size in 1...text.count {
            var buffer = LineBuffer(), lines: [Data] = [], rest = text
            while !rest.isEmpty {
                lines += buffer.append(rest.prefix(size))
                rest = Data(rest.dropFirst(size))
            }
            XCTAssertEqual(lines.map { String(decoding: $0, as: UTF8.self) }, ["раз", "", "два — длинная"])
            XCTAssertEqual(buffer.append(Data([0x0A])), [Data("хвост".utf8)])
        }
    }
}
