import XCTest

@MainActor
final class AgentPageTests: XCTestCase {
    private func until(_ condition: () async -> Bool, line: UInt = #line) async {
        for _ in 0..<1500 { if await condition() { return }; try? await Task.sleep(for: .milliseconds(3)) }
        XCTFail("не дождались", line: line)
    }

    private func open(_ id: String, _ scenario: MockScenario = .normal) async -> (MockBackend, AgentPage) {
        let b = MockBackend(scenario: scenario, pace: 0.005), page = AgentPage(id: id, backend: b)
        await page.load()
        return (b, page)
    }

    // MARK: Чат

    func testChatMessageBecomesRunWithAnswer() async throws {
        let (b, page) = await open("jobs")
        page.message = " Найди что-нибудь "
        XCTAssertTrue(page.canSend)
        try await page.send()
        XCTAssertEqual(page.message, "")
        XCTAssertFalse(page.canSend)
        let run = try XCTUnwrap(page.conversation.last)
        XCTAssertEqual(run.message, "Найди что-нибудь")
        await until { (try? await b.runs())?.first { $0.id == run.id }?.state == .completed }
        let steps = try await b.steps(runID: run.id)
        XCTAssertEqual(steps.answer?.input, "Найди что-нибудь")
        XCTAssertEqual(Set(steps.map(\.id)).count, steps.count)
    }

    func testFailedMessageStaysInField() async throws {
        let (b, page) = await open("jira")
        try await b.deleteConnection(id: "jira")
        page.message = "Привет"
        do { try await page.send(); XCTFail("ожидалась ошибка") } catch { XCTAssertEqual(BackendError(error).action, .reconnect(.jira)) }
        XCTAssertEqual(page.message, "Привет")
        XCTAssertTrue(page.canSend)
    }

    func testChatAfterRejectStillAnswers() async throws {
        let (b, page) = await open("jira")
        var agent = try await b.agent(id: "jira")
        agent.tools[1].permission = .ask
        try await b.save(agent)
        page.message = "Пришли сводку"
        try await page.send()
        await until { (try? await b.approvals())?.isEmpty == false }
        let approval = try await b.approvals()[0]
        try await b.reject(id: approval.id, reason: "")
        let steps = try await b.steps(runID: approval.runID)
        XCTAssertNotNil(steps.answer)
        XCTAssertFalse(steps.contains { $0.title == "telegram.send" })
    }

    func testPausedAgentCannotBeMessaged() async {
        let (_, page) = await open("news")
        page.message = "Привет"
        XCTAssertFalse(page.canSend)
    }

    // MARK: Настройки и версии

    func testEditsWaitForSaveAndSurviveRefresh() async throws {
        let (b, page) = await open("mail")
        let settings = try XCTUnwrap(page.settings)
        XCTAssertFalse(settings.hasChanges)
        settings.edit(.name) { $0.name = "Почта" }
        await page.load()
        XCTAssertEqual(settings.draft.agent.name, "Почта")
        var stored = try await b.agent(id: "mail")
        XCTAssertEqual(stored.name, "Разбор почты")
        try await page.saveSettings()
        XCTAssertFalse(settings.hasChanges)
        stored = try await b.agent(id: "mail")
        XCTAssertEqual(stored.name, "Почта")
        XCTAssertEqual(stored.version, 2)
        XCTAssertEqual(page.agent?.version, 2)
    }

    func testSavingDoesNotStopRunningAgent() async throws {
        let (b, page) = await open("mail")
        XCTAssertEqual(page.agent?.state, .running)
        page.settings?.edit(.instructions) { $0.instructions = "Новое" }
        try await page.saveSettings()
        let state = try await b.agent(id: "mail").state
        XCTAssertEqual(state, .running)
    }

    func testRestoreCreatesNewVersion() async throws {
        let (_, page) = await open("jobs")
        page.settings?.edit(.name) { $0.name = "Другое" }
        try await page.saveSettings()
        page.settings?.edit(.name) { $0.name = "Несохранённое" }
        try await page.restore(version: 1)
        XCTAssertEqual(page.agent?.name, "Поиск вакансий")
        XCTAssertEqual(page.settings?.draft.agent.name, "Поиск вакансий")
        XCTAssertEqual(page.settings?.hasChanges, false)
        await page.loadVersions()
        XCTAssertEqual(page.versions?.map(\.number), [3, 2, 1])
    }

    func testEveryKindOfChangeIsVisibleInComparison() {
        let old = MockData.jiraAgent(now: .now)
        XCTAssertTrue(old.differences(to: old).isEmpty)
        let changes: [(inout Agent) -> Void] = [
            { $0.name = "x" }, { $0.task = "x" }, { $0.instructions = "x" }, { $0.model = "x" }, { $0.memory.toggle() }, { $0.limits.maxSteps = 5 },
            { $0.limits.maxMinutes = 5 }, { $0.limits.maxCost = 2 }, { $0.tools[1].permission = .ask }, { $0.tools.removeLast() }, { $0.trigger = .chat },
            { $0.tools[0].parameters["jql"] = JiraScope.project("ABC").jql },
            { if case var .schedule(s) = $0.trigger { s.timeZone = TimeZone(identifier: "America/New_York")!; $0.trigger = .schedule(s) } },
        ]
        for (i, change) in changes.enumerated() {
            var new = old
            change(&new)
            XCTAssertFalse(old.hasSameContent(as: new), "\(i)")
            XCTAssertEqual(old.differences(to: new).count, 1, "\(i)")
        }
    }

    func testMissingConnections() async throws {
        let (b, page) = await open("jira")
        XCTAssertTrue(page.missing.isEmpty)
        try await b.deleteConnection(id: "telegram")
        await page.load()
        XCTAssertEqual(page.missing, [.telegram])
    }

    // MARK: Лента и списки

    func testFeedLoadsAndFollowsEvents() async throws {
        let b = MockBackend(scenario: .normal, pace: 0.005), events = await b.events()
        let run = try await b.startRun(agentID: "jobs")
        let feed = RunFeed(id: run.id, run: run, backend: b)
        let listening = Task { for await e in events { feed.handle(e) } }
        await feed.load()
        await until { feed.run?.state == .completed }
        listening.cancel()
        XCTAssertEqual(feed.steps.count, 4)
        XCTAssertEqual(Set(feed.steps.map(\.id)).count, 4)
        XCTAssertEqual(feed.run?.stepCount, 4)
    }

    func testFeedRecoversFromError() async {
        let feed = RunFeed(id: "run-expired", backend: MockBackend(scenario: .errors, pace: 0.005))
        await feed.load()
        XCTAssertNotNil(feed.error)
        for _ in 0..<2 where !feed.isLoaded { await feed.load() }
        XCTAssertNil(feed.error)
        XCTAssertEqual(feed.run?.failure?.action, .reconnect(.jira))
    }

    func testFrequentReloadsDoNotStarveLoading() async {
        let loader = Loader<Int>()
        for _ in 0..<10 {
            loader.load(epoch: 0) { try await Task.sleep(for: .milliseconds(40)); return 1 }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(loader.value, 1)
    }

    func testOldDataSetIsIgnoredAfterSwitch() async {
        let loader = Loader<Int>()
        loader.load(epoch: 0) { try? await Task.sleep(for: .milliseconds(30)); return 1 }
        loader.load(epoch: 1) { 2 }
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(loader.value, 2)
    }

    func testSearchAndQuery() async throws {
        let b = MockBackend(scenario: .normal, pace: 0.005)
        let agents = try await b.agents(), runs = try await b.runs()
        XCTAssertEqual(agents.filter { $0.matches(search: "ПОЧТЫ разбор") }.map(\.id), ["mail"])
        XCTAssertEqual(agents.filter { $0.matches(search: "  ") }.count, 4)
        XCTAssertTrue(agents.filter { $0.matches(search: "нетакого") }.isEmpty)
        let query = RunQuery(period: .all, agentID: "jira", state: .stopped)
        XCTAssertTrue(runs.filter(query.matches).allSatisfy { $0.agentID == "jira" && $0.state == .stopped })
        XCTAssertEqual(runs.filter(RunQuery().matches).count, runs.count)
    }
}
