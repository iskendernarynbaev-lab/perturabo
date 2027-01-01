import XCTest

final class MockBackendTests: XCTestCase {
    private func make(_ scenario: MockScenario) -> MockBackend { MockBackend(scenario: scenario, pace: 0.005) }

    private func wait(_ stream: AsyncStream<BackendEvent>, until match: @escaping @Sendable (BackendEvent) -> Bool) async throws {
        try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask { for await e in stream where match(e) { return true }; return false }
            group.addTask { try await Task.sleep(for: .seconds(5)); return false }
            let ok = try await group.next() ?? false
            group.cancelAll()
            XCTAssertTrue(ok, "событие не пришло")
        }
    }

    func testScenarioCounts() async throws {
        let expected: [(MockScenario, Int, Int, Int)] = [
            (.empty, 0, 0, 0), (.normal, 4, 1, 0), (.needsAnswer, 4, 0, 1), (.busy, 13, 12, 0), (.slow, 4, 1, 0), (.errors, 4, 0, 0),
        ]
        for (scenario, created, running, waiting) in expected {
            let s = try await make(scenario).statistics()
            XCTAssertEqual([s.created, s.running, s.waiting], [created, running, waiting], scenario.rawValue)
            XCTAssertEqual(s.week.count, 7)
            XCTAssertEqual(s.week.last?.runs, s.runsToday)
        }
    }

    func testRunGoesToCompletion() async throws {
        let b = make(.normal), events = await b.events()
        let run = try await b.startRun(agentID: "jira")
        try await wait(events) { if case let .runFinished(r) = $0 { r.id == run.id && r.state == .completed } else { false } }
        let steps = try await b.steps(runID: run.id)
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(Set(steps.map(\.id)).count, 4)
        let agent = try await b.agent(id: "jira")
        XCTAssertEqual(agent.state, .idle)
    }

    func testAskPermissionWaitsForApproval() async throws {
        let b = make(.normal), events = await b.events()
        var agent = try await b.agent(id: "jira")
        agent.tools[1].permission = .ask
        try await b.save(agent)
        let run = try await b.startRun(agentID: "jira")
        try await wait(events) { if case .approvalRequested = $0 { true } else { false } }
        var steps = try await b.steps(runID: run.id)
        XCTAssertFalse(steps.contains { $0.title == "telegram.send" }, "отправлено без разрешения")
        let approvals = try await b.approvals()
        try await b.approve(id: approvals[0].id)
        steps = try await b.steps(runID: run.id)
        XCTAssertEqual(steps.last?.title, "telegram.send")
        let runs = try await b.runs()
        XCTAssertEqual(runs.first { $0.id == run.id }?.state, .completed)
    }

    func testRejectDoesNotSend() async throws {
        let b = make(.needsAnswer)
        let approval = try await b.approvals()[0]
        try await b.reject(id: approval.id, reason: "рано")
        let steps = try await b.steps(runID: approval.runID)
        XCTAssertFalse(steps.contains { $0.title == "telegram.send" })
        let left = try await b.approvals()
        XCTAssertTrue(left.isEmpty)
    }

    func testStopAndPause() async throws {
        let b = make(.needsAnswer)
        try await b.setPaused(true, agentID: "jira")
        let agent = try await b.agent(id: "jira"), left = try await b.approvals(), runs = try await b.runs()
        XCTAssertEqual(agent.state, .paused)
        XCTAssertTrue(left.isEmpty)
        XCTAssertFalse(runs.contains { $0.agentID == "jira" && $0.state.isActive })
    }

    func testErrorsScenarioRecoversOnRetry() async throws {
        let b = make(.errors)
        do { _ = try await b.agents(); XCTFail("ожидалась ошибка") } catch { XCTAssertEqual(BackendError(error).action, .retry) }
        let agents = try await b.agents()
        XCTAssertEqual(agents.count, 4)
        do { try await b.startRun(agentID: "jira"); XCTFail("ожидалась ошибка") } catch {
            XCTAssertEqual(BackendError(error).action, .reconnect(.jira))
        }
    }

    func testRunCountersMatchSteps() async throws {
        for scenario in MockScenario.allCases {
            let b = make(scenario)
            _ = try? await b.runs(); _ = try? await b.steps(runID: "")
            for run in try await b.runs() {
                let steps = try await b.steps(runID: run.id)
                XCTAssertEqual(run.stepCount, steps.count, run.id)
                XCTAssertEqual(run.cost, steps.reduce(0) { $0 + $1.cost }, run.id)
            }
        }
    }

    func testLastRunIsReported() async throws {
        let b = make(.normal)
        let before = try await b.agent(id: "jira").lastRunAt
        let run = try await b.startRun(agentID: "jira")
        let agents = try await b.agents()
        XCTAssertNotNil(before)
        XCTAssertEqual(agents.first { $0.id == "jira" }?.lastRunAt, run.startedAt)
        XCTAssertNil(agents.first { $0.id == "news" }?.lastRunAt)
    }

    func testStartNeedsConnection() async throws {
        let b = make(.empty)
        try await b.save(MockData.jiraAgent(now: .now))
        do { try await b.startRun(agentID: "jira"); XCTFail("ожидалась ошибка") } catch {
            XCTAssertEqual(BackendError(error).action, .reconnect(.jira))
        }
    }

    func testDraftArrivesInParts() async throws {
        let b = make(.empty)
        var fields: [AgentField] = [], result: AgentDraft?
        for try await update in try await b.buildDraft(task: "Сводка из Jira утром", limits: RunLimits()) {
            switch update {
            case let .field(f, _): fields.append(f)
            case let .finished(d): result = d
            }
        }
        XCTAssertEqual(fields, AgentField.allCases)
        XCTAssertEqual(result?.missing, [.jira, .telegram])
        XCTAssertEqual(result?.agent.state, .draft)
    }

    func testTestRunNeverSends() async throws {
        let b = make(.normal)
        let draft = AgentDraft(agent: MockData.jiraAgent(now: .now))
        var sent: RunStep?
        for try await step in try await b.testRun(draft: draft, message: "проверь") where step.title == "telegram.send" { sent = step }
        XCTAssertEqual(sent?.isDryRun, true)
    }

    func testVersions() async throws {
        let b = make(.normal)
        var agent = try await b.agent(id: "mail")
        agent.name = "Другое имя"
        try await b.save(agent)
        try await b.restore(version: 1, agentID: "mail")
        let now = try await b.agent(id: "mail"), versions = try await b.versions(agentID: "mail")
        XCTAssertEqual(now.name, "Разбор почты")
        XCTAssertEqual(versions.map(\.number), [3, 2, 1])
    }

    func testScenarioSwitchEmitsReset() async throws {
        let b = make(.normal), events = await b.events()
        await b.load(.busy)
        try await wait(events) { if case .reset = $0 { true } else { false } }
    }

    func testNextRun() {
        let utc = TimeZone(identifier: "UTC")!
        let s = AgentSchedule(times: [.init(hour: 9, minute: 0)], weekdays: AgentSchedule.workdays, timeZone: utc)
        let friday = ISO8601DateFormatter().date(from: "2027-01-01T10:00:00Z")!
        XCTAssertEqual(s.nextRun(after: friday), ISO8601DateFormatter().date(from: "2027-01-04T09:00:00Z")!)
    }
}

final class RGBColorTests: XCTestCase {
    func testAccentTextIsReadableForAnyColor() {
        for r in stride(from: 0.0, through: 255, by: 51) { for g in stride(from: 0.0, through: 255, by: 51) { for b in stride(from: 0.0, through: 255, by: 51) {
            let c = RGBColor(r: r, g: g, b: b)
            // Самый светлый фон, на котором стоит цветной текст: карточка при наведении.
            XCTAssertGreaterThanOrEqual(c.text.contrast(with: .cardHover), 4.5, c.hex)
            XCTAssertGreaterThanOrEqual(c.onAccent.contrast(with: c), 4.5, c.hex)
        } } }
    }

    func testHex() {
        XCTAssertEqual(RGBColor(hex: "#e11d26"), .defaultAccent)
        XCTAssertEqual(RGBColor.defaultAccent.hex, "#E11D26")
        XCTAssertNil(RGBColor(hex: "12345"))
    }
}
