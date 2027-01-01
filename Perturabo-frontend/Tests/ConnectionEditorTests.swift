import XCTest

@MainActor
final class ConnectionEditorTests: XCTestCase {
    private func until(_ condition: () async -> Bool, line: UInt = #line) async {
        for _ in 0..<1000 { if await condition() { return }; try? await Task.sleep(for: .milliseconds(3)) }
        XCTFail("не дождались", line: line)
    }

    private func make(_ service: ConnectionService, _ scenario: MockScenario = .empty, onSaved: @escaping () -> Void = {}) -> (MockBackend, ConnectionEditor) {
        let b = MockBackend(scenario: scenario, pace: 0.005)
        return (b, ConnectionEditor(service: service, current: nil, backend: b, onSaved: onSaved))
    }

    private func fillJira(_ e: ConnectionEditor) {
        e.site = "https://Team.atlassian.net/jira/projects"
        e.email = "me@team.com"
        e.secret = "test"
    }

    func testHostAndEmail() {
        XCTAssertEqual(ConnectionEditor.host(" https://Team.atlassian.net/jira?x=1 "), "team.atlassian.net")
        XCTAssertEqual(ConnectionEditor.host("team.atlassian.net"), "team.atlassian.net")
        for bad in ["", "team", "https://", "team.", ".net", "a b.net"] { XCTAssertNil(ConnectionEditor.host(bad), bad) }
        XCTAssertTrue(ConnectionEditor.isEmail("me@team.com"))
        for bad in ["me", "me@team", "@team.com", "a b@team.com"] { XCTAssertFalse(ConnectionEditor.isEmail(bad), bad) }
    }

    func testJiraCheckAndSave() async throws {
        var saved = false
        let (b, e) = make(.jira) { saved = true }
        XCTAssertFalse(e.canCheck)
        fillJira(e)
        e.check()
        await until { e.canSave }
        e.save()
        await until { saved }
        let jira = try await b.connections().first { $0.service == .jira }
        XCTAssertEqual(jira?.state, .connected)
        XCTAssertEqual(jira?.name, "team.atlassian.net")
        XCTAssertEqual(jira?.tokenExpiresAt, e.expiresAt)
    }

    func testEditingAfterCheckNeedsNewCheck() async {
        let (_, e) = make(.jira)
        fillJira(e)
        e.check()
        await until { e.canSave }
        e.secret = "other"
        XCTAssertFalse(e.canSave)
        XCTAssertTrue(e.canCheck)
    }

    func testWrongTokenExplains() async throws {
        let (b, e) = make(.jira)
        fillJira(e)
        e.secret = "wrong"
        e.check()
        await until { e.error != nil }
        XCTAssertEqual(e.phase, .editing)
        let connections = try await b.connections()
        XCTAssertTrue(connections.allSatisfy { $0.state == .notConnected })
    }

    func testTelegramWaitsForMessage() async throws {
        var saved = false
        let (b, e) = make(.telegram) { saved = true }
        e.secret = "test"
        e.check()
        await until { if case .waitingForMessage = e.phase { true } else { false } }
        XCTAssertFalse(e.canSave)
        await until { e.canSave }
        e.sendTestMessage()
        await until { e.testMessage == .sent }
        e.save()
        await until { saved }
        let telegram = try await b.connections().first { $0.service == .telegram }
        XCTAssertEqual(telegram?.name, "Мой чат")
    }

    func testClosingForgetsSecretAndStops() async throws {
        let (b, e) = make(.telegram)
        e.secret = "test"
        e.check()
        e.close()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(e.secret, "")
        XCTAssertEqual(e.phase, .editing)
        let connections = try await b.connections()
        XCTAssertTrue(connections.allSatisfy { $0.state == .notConnected })
    }

    func testSecretIsNotPrinted() {
        let c = Credentials.jira(site: "s", email: "e", token: "secret-value", expiresAt: nil)
        var dumped = ""
        dump(c, to: &dumped)
        XCTAssertFalse("\(c) \(String(reflecting: c)) \(dumped)".contains("secret-value"))
    }

    /// Весь путь из раздела 13: шаблон, подключения, тест, сохранение, запуск, лента шагов.
    func testTemplateToRunningAgent() async throws {
        let b = MockBackend(scenario: .empty, pace: 0.005)
        let blank = try await b.templates()[0].blank!
        let draft = DraftEditor(backend: b, template: blank)
        await draft.loadContext()
        XCTAssertEqual(draft.draft.missing, [.jira, .telegram])
        for service in [ConnectionService.jira, .telegram] {
            let e = ConnectionEditor(service: service, current: nil, backend: b)
            fillJira(e)
            e.check()
            await until { e.canSave }
            e.save()
            await until { (try? await b.connections())?.first { $0.service == service }?.state == .connected }
        }
        await draft.loadContext()
        XCTAssertTrue(draft.draft.missing.isEmpty)
        draft.test("Пришли сводку")
        await until { draft.turns.first?.isRunning == false }
        XCTAssertNotNil(draft.turns.first?.steps.answer)
        try await draft.finish()
        let run = try await b.startRun(agentID: draft.draft.agent.id)
        await until { (try? await b.runs())?.first { $0.id == run.id }?.state == .completed }
        let feed = RunFeed(id: run.id, backend: b)
        await feed.load()
        XCTAssertEqual(feed.steps.count, 4)
        XCTAssertEqual(feed.run?.state, .completed)
    }

    func testJiraScope() {
        XCTAssertEqual(JiraScope(jql: MockData.jiraTool.parameters["jql"]!), .mine)
        for scope in [JiraScope.mine, .project("ABC"), .custom("labels = bug")] { XCTAssertEqual(JiraScope(jql: scope.jql), scope) }
        XCTAssertEqual(JiraScope.project("A\" OR \"1").jql, "project = \"A OR 1\" AND statusCategory != Done")
    }
}

final class LanguageTests: XCTestCase {
    override func tearDown() { Localization.use(.ru) }

    func testMockSpeaksEnglishAndBack() async throws {
        let b = MockBackend(scenario: .errors, pace: 0.005)
        _ = try? await b.runs(); _ = try? await b.agents(); _ = try? await b.templates(); _ = try? await b.steps(runID: "")
        Localization.use(.en)
        await b.setLanguage("en")
        func cyrillic(_ s: String) -> Bool { s.contains(/[А-Яа-яЁё]/) }
        let agents = try await b.agents(), runs = try await b.runs(), templates = try await b.templates()
        for a in agents { XCTAssertFalse(cyrillic(a.name + a.task + a.instructions), a.name) }
        for t in templates { XCTAssertFalse(cyrillic(t.title + t.summary), t.title) }
        for r in runs {
            XCTAssertFalse(cyrillic(r.agentName + (r.failure?.message ?? "")), r.id)
            for s in try await b.steps(runID: r.id) { XCTAssertFalse(cyrillic(s.title + s.input + s.output), s.title) }
        }
        Localization.use(.ru)
        await b.setLanguage("ru")
        let back = try await b.agent(id: "jira")
        XCTAssertEqual(back, { var a = MockData.jiraAgent(now: .now); a.state = back.state; a.updatedAt = back.updatedAt; a.lastRunAt = back.lastRunAt; a.tools = back.tools; a.trigger = back.trigger; return a }())
    }

    func testOwnTextIsNotTranslated() async throws {
        let b = MockBackend(scenario: .empty, pace: 0.005)
        var agent = MockData.jiraAgent(now: .now)
        agent.name = "Мой агент"
        try await b.save(agent)
        Localization.use(.en)
        await b.setLanguage("en")
        let name = try await b.agent(id: "jira").name
        XCTAssertEqual(name, "Мой агент")
    }
}
