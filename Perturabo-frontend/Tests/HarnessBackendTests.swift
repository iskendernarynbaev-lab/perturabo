import XCTest

/// Каждая операция с настоящим harness и временной базой.
@MainActor
final class HarnessBackendTests: XCTestCase {
    private func make(language: String = "ru", data: URL? = nil) throws -> HarnessBackend {
        guard let path = ProcessInfo.processInfo.environment["HARNESS"] else { throw XCTSkip("harness не собран") }
        let backend = HarnessBackend(executable: URL(filePath: path), data: try data ?? folder(), language: language)
        addTeardownBlock { await backend.stop() }
        return backend
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "harness \(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func error(_ body: () async throws -> Void) async -> BackendError? {
        do { try await body(); return nil } catch { return error as? BackendError }
    }

    private func agent(_ name: String = "Сводка") -> Agent {
        let example = MockData.jiraAgent(now: .now)
        var agent = Agent.blank(task: example.task)
        agent.name = name
        agent.instructions = example.instructions
        agent.model = example.model
        agent.tools = example.tools
        agent.trigger = example.trigger
        return agent
    }

    func testAgents() async throws {
        let b = try make()
        var saved = try await b.save(agent())
        XCTAssertEqual(saved.version, 1)
        saved.name = "Другое имя"
        saved = try await b.save(saved)
        XCTAssertEqual(saved.version, 2)
        let one = try await b.agent(id: saved.id)
        XCTAssertEqual(one, saved)

        let copy = try await b.duplicateAgent(id: saved.id)
        XCTAssertNotEqual(copy.id, saved.id)
        var all = try await b.agents()
        XCTAssertEqual(Set(all.map(\.id)), [saved.id, copy.id])

        try await b.setPaused(true, agentID: saved.id)
        let paused = try await b.agent(id: saved.id)
        XCTAssertEqual(paused.state, .paused)
        try await b.setPaused(false, agentID: saved.id)
        try await b.pauseAll()
        all = try await b.agents()
        XCTAssertEqual(all.map(\.state), [.paused, .paused])

        let versions = try await b.versions(agentID: saved.id)
        XCTAssertEqual(versions.map(\.number).sorted(), [1, 2])
        let restored = try await b.restore(version: 1, agentID: saved.id)
        XCTAssertEqual(restored.name, "Сводка")
        XCTAssertEqual(restored.version, 3)

        try await b.deleteAgent(id: copy.id)
        all = try await b.agents()
        XCTAssertEqual(all.map(\.id), [saved.id])
    }

    func testDrafts() async throws {
        let b = try make(), draft = AgentDraft(agent: agent("Черновик"), missing: [.jira], editedByHand: [.name])
        try await b.saveDraft(draft)
        let back = try await b.draft(id: draft.agent.id)
        XCTAssertEqual(back.agent.name, "Черновик")
        XCTAssertEqual(back.agent.state, .draft)
        XCTAssertEqual(back.editedByHand, [.name])
        let refused = await error { try await b.setPaused(true, agentID: draft.agent.id) }
        XCTAssertEqual(refused?.message, "Сначала сохрани черновик как агента.")
    }

    func testReferenceData() async throws {
        let b = try make(language: "en")
        let catalog = try await b.catalog()
        XCTAssertFalse(catalog.tools.isEmpty)
        XCTAssertFalse(catalog.models.isEmpty)
        let english = try await b.templates()
        await b.setLanguage("ru")
        let russian = try await b.templates()
        XCTAssertEqual(english.map(\.id), russian.map(\.id))
        XCTAssertNotEqual(english.map(\.title), russian.map(\.title))

        try await b.save(agent())
        let statistics = try await b.statistics()
        XCTAssertEqual(statistics.created, 1)
        XCTAssertEqual(statistics.week.count, 7)
        let connections = try await b.connections()
        XCTAssertEqual(connections.map(\.state), [.notConnected, .notConnected, .notConnected])
        let overview = try await b.overview()
        XCTAssertTrue(overview.canPause)
        let runs = try await b.runs(), groups = try await b.groups(), approvals = try await b.approvals()
        XCTAssertTrue(runs.isEmpty && groups.isEmpty && approvals.isEmpty)
    }

    /// Язык, выбранный до запуска, harness узнаёт при запуске.
    func testLanguageChosenBeforeLaunch() async throws {
        let b = try make(language: "ru"), english = try make(language: "en")
        await b.setLanguage("en")
        let got = try await b.templates(), want = try await english.templates()
        XCTAssertEqual(got.map(\.title), want.map(\.title))
    }

    func testLaterOperationsSaySoon() async throws {
        let b = try make(), draft = AgentDraft(agent: agent()), group = AgentGroup(id: "g", name: "", task: "", updatedAt: .now)
        let credentials = Credentials.telegram(token: "test", chat: nil)
        let calls: [(String, () async throws -> Void)] = [
            ("buildDraft", { _ = try await b.buildDraft(task: "x", limits: RunLimits()) }),
            ("proposeEdit", { _ = try await b.proposeEdit("x", draft: draft) }),
            ("testRun", { _ = try await b.testRun(draft: draft, message: "x") }),
            ("startRun", { _ = try await b.startRun(agentID: "a") }),
            ("stopRun", { try await b.stopRun(id: "a") }),
            ("steps", { _ = try await b.steps(runID: "a") }),
            ("group", { _ = try await b.group(id: "a") }),
            ("createGroup", { _ = try await b.createGroup() }),
            ("buildGroup", { _ = try await b.buildGroup(task: "x") }),
            ("saveGroup", { try await b.saveGroup(group) }),
            ("deleteGroup", { try await b.deleteGroup(id: "a") }),
            ("startGroup", { _ = try await b.startGroup(id: "a") }),
            ("stopGroup", { try await b.stopGroup(id: "a") }),
            ("approve", { try await b.approve(id: "a") }),
            ("reject", { try await b.reject(id: "a", reason: "") }),
            ("check", { _ = try await b.check(credentials) }),
            ("findTelegramChat", { _ = try await b.findTelegramChat(token: "test") }),
            ("sendTelegramTest", { try await b.sendTelegramTest(token: "test", chat: TelegramChat(id: "1", title: "x")) }),
            ("saveConnection", { _ = try await b.saveConnection(credentials) }),
            ("deleteConnection", { try await b.deleteConnection(id: "a") }),
        ]
        for (name, call) in calls {
            let got = await error(call)
            XCTAssertEqual(got, BackendError(message: "Эта возможность появится позже."), name)
        }
    }

    func testProblemsAreExplained() async throws {
        let b = try make()
        var bad = agent()
        bad.limits.maxSteps = 0
        let limits = await error { try await b.save(bad) }
        XCTAssertEqual(limits?.message, "Шагов за запуск может быть от 1 до 200.")
        let missing = await error { _ = try await b.agent(id: "нет") }
        XCTAssertEqual(missing?.message, "Агент не найден.")
    }

    func testEverySubscriberGetsEvents() async throws {
        let b = try make()
        var first = await b.events().makeAsyncIterator(), second = await b.events().makeAsyncIterator()
        let saved = try await b.save(agent())
        for event in [await first.next(), await second.next()] {
            guard case let .agentChanged(changed)? = event else { return XCTFail("\(String(describing: event))") }
            XCTAssertEqual(changed, saved)
        }
    }

    /// Готовность частей приложения не должна расходиться с тем, что на самом деле отвечает harness.
    func testSoonMatchesHarness() async throws {
        let b = try make(), draft = AgentDraft(agent: agent())
        let probes: [Feature: () async throws -> Void] = [
            .building: { _ = try await b.buildDraft(task: "x", limits: RunLimits()) },
            .runs: { _ = try await b.testRun(draft: draft, message: "x") },
            .groups: { _ = try await b.createGroup() },
            .connections: { _ = try await b.check(.telegram(token: "test", chat: nil)) },
        ]
        for feature in Feature.allCases {
            let got = await error(try XCTUnwrap(probes[feature], "\(feature)"))
            XCTAssertEqual(got?.message == "Эта возможность появится позже.", b.soon.contains(feature), "\(feature)")
        }
        XCTAssertTrue(MockBackend(scenario: .normal).soon.isEmpty)
    }

    func testRealHarnessComesBackAfterCrash() async throws {
        guard let path = ProcessInfo.processInfo.environment["HARNESS"] else { throw XCTSkip("harness не собран") }
        let data = try folder(), clients = Box<HarnessClient>()
        let b = HarnessBackend(language: "ru", restarts: .init(pauses: [.milliseconds(50), .seconds(1)])) { language in
            let client = try await HarnessClient.launch(executable: URL(filePath: path), arguments: ["-data", data.path], language: language)
            await clients.add(client)
            return client
        }
        let saved = try await b.save(agent())
        var events = await b.events().makeAsyncIterator()
        await clients.all[0].stop(patience: .zero) // бэкенд этого не просил, для него это падение
        guard case .restarted? = await events.next() else { return XCTFail("экраны не узнали о перезапуске") }
        let all = try await b.agents()
        XCTAssertEqual(all, [saved])
        let launches = await clients.all.count
        XCTAssertEqual(launches, 2)
        await b.stop()
    }

    // MARK: - Без настоящего harness

    func testManyFirstRequestsLaunchOnce() async throws {
        let count = Counter()
        let b = HarnessBackend(language: "ru") { _ in
            await count.add()
            return try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", """
            IFS= read -r m; echo '{"jsonrpc":"2.0","id":1,"result":{"protocol":1,"version":"x"}}'
            while IFS= read -r m; do id=${m#*'"id":'}; id=${id%%[,\\}]*}; echo '{"jsonrpc":"2.0","id":'$id',"result":[]}'; done
            """], language: "ru")
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<20 { group.addTask { _ = try await b.agents() } }
            try await group.waitForAll()
        }
        let launches = await count.value
        XCTAssertEqual(launches, 1)
        await b.stop()
    }

    // MARK: - Перезапуск

    /// Harness на sh: здоровается, а на первый же запрос делает то, что велено.
    private func shell(_ script: String) async throws -> HarnessClient {
        try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", """
        IFS= read -r m; echo '{"jsonrpc":"2.0","id":1,"result":{"protocol":1,"version":"x"}}'
        \(script)
        """], language: "ru")
    }

    private let fast = HarnessBackend.Restarts(pauses: [.milliseconds(5), .milliseconds(5), .milliseconds(5)])

    private func unavailable(_ event: BackendEvent?) -> BackendError? {
        if case let .unavailable(error)? = event { error } else { nil }
    }

    /// Пока harness поднимается, просьбы ждут, а не получают отказ.
    func testRequestsWaitForRetries() async throws {
        let count = Counter()
        let b = HarnessBackend(language: "ru", restarts: fast) { _ in
            await count.add()
            if await count.value < 3 { throw HarnessError.stopped(.init(code: 1, reason: "")) }
            return try await self.shell(#"IFS= read -r m; echo '{"jsonrpc":"2.0","id":2,"result":[]}'; cat > /dev/null"#)
        }
        let agents = try await b.agents()
        XCTAssertTrue(agents.isEmpty)
        let launches = await count.value
        XCTAssertEqual(launches, 3)
        await b.stop()
    }

    func testGivesUpAndRestartsOnRequest() async throws {
        let count = Counter()
        let b = HarnessBackend(language: "ru", restarts: fast) { _ in
            await count.add()
            if await count.value <= 4 { throw HarnessError.stopped(.init(code: 3, reason: "")) }
            return try await self.shell("cat > /dev/null")
        }
        var events = await b.events().makeAsyncIterator()
        let locked = BackendError(message: "Агенты уже работают в другой копии приложения. Закрой её и попробуй ещё раз.", action: .retry)
        let first = await error { _ = try await b.agents() }, second = await error { _ = try await b.agents() }
        XCTAssertEqual([first, second], [locked, locked])
        var launches = await count.value
        XCTAssertEqual(launches, 4, "одна попытка и три повтора, новые просьбы ничего не запускают")
        let told = unavailable(await events.next())
        XCTAssertEqual(told, locked)
        // Кто подписался позже, тоже узнаёт о сбое.
        var late = await b.events().makeAsyncIterator()
        let toldLate = unavailable(await late.next())
        XCTAssertEqual(toldLate, locked)

        await b.restart()
        launches = await count.value
        XCTAssertEqual(launches, 5)
        guard case .restarted? = await events.next() else { return XCTFail("экраны не узнали о запуске") }
        await b.restart() // уже работает
        launches = await count.value
        XCTAssertEqual(launches, 5)
        await b.stop()
    }

    func testHopelessFailuresAreNotRepeated() async {
        for failure in [HarnessError.cannotStart("x"), .stopped(.init(code: 4, reason: ""))] {
            let count = Counter()
            let b = HarnessBackend(language: "ru", restarts: fast) { _ in await count.add(); throw failure }
            _ = await error { _ = try await b.agents() }
            let launches = await count.value
            XCTAssertEqual(launches, 1, "\(failure)")
        }
    }

    /// Здоровается и сразу падает: без предела это длилось бы вечно.
    func testCrashLoopEnds() async throws {
        let count = Counter()
        let b = HarnessBackend(language: "ru", restarts: fast) { _ in await count.add(); return try await self.shell("exit 1") }
        let events = await b.events()
        _ = await error { _ = try await b.agents() }
        for await event in events { if let error = unavailable(event) { XCTAssertEqual(error.action, .retry); break } }
        let launches = await count.value
        XCTAssertEqual(launches, 4)
    }

    /// Давние падения не копятся.
    func testHealthyWorkForgivesOldFailures() async throws {
        let count = Counter()
        let b = HarnessBackend(language: "ru", restarts: .init(pauses: [.milliseconds(5)], healthyAfter: .zero)) { _ in
            await count.add()
            return try await self.shell(await count.value < 6 ? "exit 1" : "cat > /dev/null")
        }
        _ = await error { _ = try await b.agents() }
        for _ in 0..<1000 { if await count.value == 6 { break }; try await Task.sleep(for: .milliseconds(5)) }
        let launches = await count.value
        XCTAssertEqual(launches, 6)
        await b.stop()
    }

    func testNothingStartsAfterStop() async throws {
        let count = Counter()
        let b = HarnessBackend(language: "ru", restarts: fast) { _ in await count.add(); return try await self.shell("cat > /dev/null") }
        let before = Task { try await b.agents() }
        while await count.value == 0 { await Task.yield() }
        await b.stop()
        _ = await before.result
        await b.restart()
        do { _ = try await b.agents(); XCTFail("ответил после остановки") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        try await Task.sleep(for: .milliseconds(50))
        let launches = await count.value
        XCTAssertEqual(launches, 1)
    }

    func testSilentHarnessIsStopped() async {
        let started = ContinuousClock.now
        do {
            _ = try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "exec sleep 30"], language: "ru", patience: .milliseconds(100))
            XCTFail("запустился")
        } catch { XCTAssertEqual(error as? HarnessError, .stopped(.init(code: nil, reason: ""))) }
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5))
    }

    /// Приложение убили без предупреждения: попросить harness закончить некому.
    func testRealHarnessExitsWhenAppDies() async throws {
        guard let path = ProcessInfo.processInfo.environment["HARNESS"] else { throw XCTSkip("harness не собран") }
        let data = try folder(), input = data.appending(path: "input").path
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        XCTAssertEqual(mkfifo(input, 0o600), 0)
        func run(_ script: String) throws -> Process {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", script, path, data.path, input]
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            return process
        }
        let app = try run(#"exec sleep 20 > "$2""#), harness = try run(#"exec "$0" -data "$1" < "$2""#)
        defer { app.terminate(); harness.terminate() }
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: data.appending(path: "data.db").path) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(harness.isRunning)
        kill(app.processIdentifier, SIGKILL)
        for _ in 0..<700 where harness.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(harness.isRunning, "harness остался работать без приложения")
    }

    /// Запись черновика уже отправлена, когда его удаляют: harness успевает записать и не слышит отмену.
    /// Удаление должно уйти только после её ответа, иначе черновик вернётся.
    func testDiscardWaitsForAutosave() async throws {
        let log = try folder().appendingPathExtension("log")
        addTeardownBlock { try? FileManager.default.removeItem(at: log) }
        let b = HarnessBackend(language: "ru") { _ in
            try await HarnessClient.launch(executable: URL(filePath: "/bin/sh"), arguments: ["-c", """
            say() { echo '{"jsonrpc":"2.0","id":'$1',"result":null}'; }
            IFS= read -r m; echo '{"jsonrpc":"2.0","id":1,"result":{"protocol":1,"version":"x"}}'
            IFS= read -r m; echo save >> "$0"
            IFS= read -r m; case "$m" in *'"method":"cancel"'*) echo cancel >> "$0";; *) echo early >> "$0";; esac
            sleep 0.1; echo saved >> "$0"; say 2
            IFS= read -r m; case "$m" in *'"method":"agents.delete"'*) echo delete >> "$0";; esac; say 3
            cat > /dev/null
            """, log.path], language: "ru")
        }
        let editor = DraftEditor(backend: b, saveDelay: .zero)
        editor.fillManually()
        editor.edit(.name) { $0.name = "Имя" }
        for _ in 0..<1000 where (try? String(contentsOf: log, encoding: .utf8)) == nil { try await Task.sleep(for: .milliseconds(3)) }
        try await editor.discard()
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "save\ncancel\nsaved\ndelete\n")
        await b.stop()
    }
}

private actor Box<Value: Sendable> {
    private(set) var all: [Value] = []
    func add(_ value: Value) { all.append(value) }
}

private actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}

final class HarnessTextTests: XCTestCase {
    override func tearDown() { Localization.use(.ru) }

    /// В каждом примере есть код, а в harness для каждого кода есть пример.
    func testEveryCodeHasTextInBothLanguages() throws {
        let folder = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "contract", withExtension: nil))
        let problems = try HarnessJSON.decoder().decode([HarnessProblem].self, from: Data(contentsOf: folder.appending(path: "problems.json")))
        for language in [AppLanguage.ru, .en] {
            Localization.use(language, home: Bundle(for: Self.self))
            for problem in problems {
                let text = try XCTUnwrap(problem.knownText, "\(language): нет текста для \(problem.code)")
                XCTAssertFalse(text.contains("%"), text)
                XCTAssertEqual(text.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil, language == .ru, text)
                for name in ["tool", "model", "timeZone"] { if let value = problem.params[name] { XCTAssertTrue(text.contains(value), text) } }
            }
        }
    }

    func testLimits() {
        func text(_ limit: String, _ low: String, _ high: String) -> String {
            HarnessProblem(code: "limit_out_of_range", params: ["limit": limit, "min": low, "max": high]).text
        }
        XCTAssertEqual(text("maxMinutes", "1", "120"), "Минут за запуск может быть от 1 до 120.")
        XCTAssertEqual(text("maxCost", "0.01", "100"), "Сумма за запуск может быть от $0.01 до $100.00.")
        XCTAssertEqual(text("later", "1", "2"), HarnessError.internalText)
    }

    func testCodeFromNewerHarness() {
        let error = BackendError.explaining(HarnessProblem(code: "later", action: .reconnect(.jira))) as? BackendError
        XCTAssertEqual(error, BackendError(message: HarnessError.internalText, action: .reconnect(.jira)))
    }

    /// Подробности для журнала на экран не попадают.
    func testFailuresHideDetails() {
        let failures: [(HarnessError, BackendError.Action?)] = [
            (.cannotStart("secret"), .retry), (.failed(code: -32603, message: "secret"), .retry), (.unreadable("secret"), .retry),
            (.stopped(.init(code: nil, reason: "secret")), .retry), (.stopped(.init(code: 3, reason: "secret")), .retry),
            (.stopped(.init(code: 4, reason: "secret")), nil),
        ]
        for (failure, action) in failures {
            let shown = BackendError.explaining(failure) as? BackendError
            XCTAssertEqual(shown?.action, action)
            XCTAssertFalse(shown?.message.contains("secret") ?? true)
        }
        XCTAssertTrue(BackendError.explaining(CancellationError()) is CancellationError)
    }
}
