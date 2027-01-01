import XCTest

final class GroupTests: XCTestCase {
    private func make(_ scenario: MockScenario = .normal) -> MockBackend { MockBackend(scenario: scenario, pace: 0.005) }

    private func graph(_ links: [(String, String)], nodes: String = "abcd") -> AgentGroup {
        var g = AgentGroup(id: "g", name: "", task: "", nodes: nodes.map { GroupNode(id: String($0), title: String($0), instructions: "x") }, updatedAt: .now)
        for (from, to) in links { g.link(from, to: to) }
        return g
    }

    /// Ждёт конца запуска и возвращает все промежуточные состояния.
    private func finish(_ id: AgentGroup.ID, _ events: AsyncStream<BackendEvent>, _ onApproval: @escaping @Sendable (Approval) async throws -> Void = { _ in }) async throws -> [GroupRun] {
        try await withThrowingTaskGroup(of: [GroupRun].self) { tasks in
            tasks.addTask {
                var all: [GroupRun] = []
                for await event in events {
                    if case let .approvalRequested(a) = event { try await onApproval(a) }
                    if case let .groupRunChanged(run) = event, run.groupID == id { all.append(run); if !run.state.isActive { return all } }
                }
                return all
            }
            tasks.addTask { try await Task.sleep(for: .seconds(5)); throw BackendError(message: "не дождались") }
            defer { tasks.cancelAll() }
            return try await tasks.next()!
        }
    }

    func testLinkRules() {
        var g = graph([("a", "b"), ("b", "c")])
        XCTAssertEqual(g.link("a", to: "a"), .same)
        XCTAssertEqual(g.link("a", to: "b"), .exists)
        XCTAssertEqual(g.link("b", to: "a"), .cycle)
        XCTAssertEqual(g.link("c", to: "a"), .cycle)
        XCTAssertNil(g.link("a", to: "c"))
        XCTAssertEqual(g.links.count, 3)
        g.remove("b")
        XCTAssertEqual(g.links, [GroupLink(from: "a", to: "c")])
    }

    func testArrangePutsStepsInColumnsWithoutOverlap() {
        var g = graph([("a", "b"), ("a", "c"), ("b", "d"), ("c", "d"), ("a", "d")])
        XCTAssertEqual(g.levels, ["a": 0, "b": 1, "c": 1, "d": 2])
        g.arrange()
        XCTAssertEqual(g.node("b")!.x, g.node("c")!.x)
        XCTAssertLessThan(g.node("b")!.x, g.node("d")!.x)
        XCTAssertGreaterThanOrEqual(abs(g.node("b")!.y - g.node("c")!.y), AgentGroup.Layout.height)
        XCTAssertEqual(g.node("a")!.y, g.node("d")!.y)
        var empty = graph([], nodes: "")
        empty.arrange()
        let spot = g.freeSpot(nearX: g.node("a")!.x, y: g.node("a")!.y)
        XCTAssertGreaterThanOrEqual(spot.y - g.node("a")!.y, AgentGroup.Layout.height)
    }

    func testRunFollowsGraph() async throws {
        let b = make(), events = await b.events()
        let group = try await b.buildGroup(task: "Сравни конкурентов и сделай выводы")
        XCTAssertEqual(group.nodes.count, 4)
        try await b.startGroup(id: group.id)
        let states = try await finish(group.id, events)
        XCTAssertEqual(states.last?.state, .completed)
        for run in states {
            for link in group.links where run.steps[link.to]!.state != .queued {
                XCTAssertEqual(run.steps[link.from]!.state, .completed, "шаг начался раньше, чем получил данные")
            }
        }
        XCTAssertTrue(states.contains { $0.runningCount == 2 }, "независимые шаги должны идти одновременно")
    }

    func testAskPermissionWorksInsideGroup() async throws {
        let b = make(.needsAnswer), events = await b.events()
        try await b.startGroup(id: "report")
        let states = try await finish("report", events) { approval in try await b.reject(id: approval.id, reason: "") }
        XCTAssertTrue(states.contains { $0.state == .waitingForAnswer })
        XCTAssertEqual(states.last?.state, .completed)
        XCTAssertTrue(["Отказано", "Denied"].contains(states.last?.steps["report-jira"]?.output))
    }

    func testFailureStopsGroupAndRetryWorks() async throws {
        let b = make(.errors), events = await b.events()
        _ = try? await b.buildGroup(task: "тема")
        let group = try await b.buildGroup(task: "тема")
        try await b.startGroup(id: group.id)
        let failed = try await finish(group.id, events)
        XCTAssertEqual(failed.last?.state, .failed)
        XCTAssertEqual(failed.last?.failure?.action, .retry)
        XCTAssertFalse(failed.last!.steps.values.contains { $0.state.isActive })
        let again = await b.events()
        try await b.startGroup(id: group.id)
        let retried = try await finish(group.id, again)
        XCTAssertEqual(retried.last?.state, .completed)
    }

    func testStopDeletedAgentAndMissingToken() async throws {
        let b = make()
        try await b.startGroup(id: "report")
        try await b.pauseAll()
        let stopped = try await b.group(id: "report")
        XCTAssertEqual(stopped.lastRun?.state, .stopped)
        try await b.deleteAgent(id: "mail")
        do { try await b.startGroup(id: "report"); XCTFail("агента уже нет") } catch {}
        do { try await make(.errors).startGroup(id: "report"); XCTFail("токен истёк") } catch {
            XCTAssertEqual((error as? BackendError)?.action, .reconnect(.jira))
        }
    }

    @MainActor func testPageEditsUndoAndSave() async throws {
        let b = make(), page = GroupPage(id: "report", backend: b), undo = UndoManager()
        undo.groupsByEvent = false
        func step(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }
        await page.load()
        XCTAssertTrue(page.canStart)
        step { page.add(nil, after: "report-check", x: 900, y: 100, undo) }
        let added = try XCTUnwrap(page.selectedNode)
        XCTAssertFalse(page.canStart, "у помощника ещё нет инструкции")
        page.edit { $0.nodes[$0.nodes.count - 1].instructions = "Переведи" }
        XCTAssertTrue(page.canStart)
        step { page.link("report-jira", to: added.id, undo) }
        undo.undo()
        XCTAssertEqual(page.group?.sources(of: added.id).map(\.id), ["report-check"])
        XCTAssertEqual(page.group?.node(added.id)?.instructions, "Переведи", "отмена связи не стирает текст")
        undo.undo()
        XCTAssertNil(page.group?.node(added.id))
        XCTAssertNil(page.selection)
        undo.redo()
        XCTAssertNotNil(page.group?.node(added.id))
        // Запуск сначала сохраняет то, что на экране.
        page.edit { $0.nodes[$0.nodes.count - 1].instructions = "Переведи" }
        try await page.start()
        let saved = try await b.group(id: "report")
        XCTAssertEqual(saved.nodes.count, 5)
        XCTAssertEqual(saved.lastRun?.steps.count, 5)
    }
}
