import XCTest

@MainActor
final class DraftEditorTests: XCTestCase {
    private func make(_ scenario: MockScenario = .normal) -> (MockBackend, DraftEditor) {
        let b = MockBackend(scenario: scenario, pace: 0.005)
        return (b, DraftEditor(backend: b, saveDelay: .milliseconds(5)))
    }

    private func until(_ condition: () async -> Bool, line: UInt = #line) async {
        for _ in 0..<1000 { if await condition() { return }; try? await Task.sleep(for: .milliseconds(3)) }
        XCTFail("не дождались", line: line)
    }

    private func built(_ task: String = "Сводка из Jira утром", _ scenario: MockScenario = .normal) async -> (MockBackend, DraftEditor) {
        let (b, e) = make(scenario)
        e.taskText = task
        e.build()
        await until { e.phase == .editing && e.saveStatus == .saved }
        return (b, e)
    }

    /// Без сценария сводка Jira превратилась бы в обычного агента.
    func testRecipeSurvivesCopying() async throws {
        let b = MockBackend(scenario: .normal, pace: 0.005)
        var template = MockData.jiraAgent(now: .now)
        template.recipe = "jira_digest"
        XCTAssertEqual(DraftEditor(backend: b, template: template).draft.agent.recipe, "jira_digest")
        try await b.save(template)
        let copy = try await b.duplicateAgent(id: template.id)
        XCTAssertEqual(copy.recipe, "jira_digest")
    }

    func testEmptyTaskCannotBuild() {
        let (_, e) = make()
        e.taskText = "  \n"
        XCTAssertFalse(e.canBuild)
        e.build()
        XCTAssertEqual(e.phase, .describing)
    }

    func testBuildSavesDraftThenBecomesAgent() async throws {
        let (b, e) = await built()
        let id = e.draft.agent.id
        var saved = try await b.agent(id: id)
        XCTAssertEqual(saved.state, .draft)
        XCTAssertTrue(e.canSave)
        try await e.finish()
        saved = try await b.agent(id: id)
        XCTAssertEqual(saved.state, .idle)
        XCTAssertEqual(saved.version, 1)
        // Запоздавшее автосохранение ничего не портит.
        try await b.saveDraft(e.draft)
        saved = try await b.agent(id: id)
        XCTAssertEqual(saved.state, .idle)
    }

    func testCancelKeepsTaskAndSavesNothing() async throws {
        let (b, e) = make(.empty)
        e.taskText = "Задача"
        e.build()
        e.cancelBuild()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(e.phase, .describing)
        XCTAssertEqual(e.taskText, "Задача")
        let agents = try await b.agents()
        XCTAssertTrue(agents.isEmpty)
    }

    func testBuildErrorReturnsToDescription() async {
        let (_, e) = make(.errors)
        e.taskText = "Задача"
        e.build()
        await until { e.buildError != nil }
        XCTAssertEqual(e.phase, .describing)
        e.build()
        await until { e.phase == .editing }
    }

    func testManualEditIsNotOverwrittenWithoutConsent() async {
        let (_, e) = await built()
        e.edit(.instructions) { $0.instructions = "Мои инструкции" }
        e.propose("сделай короче")
        await until { e.proposal != nil }
        XCTAssertEqual(e.proposal?.changes.first?.overwritesManualEdit, true)
        e.applyProposal()
        XCTAssertEqual(e.draft.agent.instructions, "Мои инструкции")
        e.propose("сделай короче")
        await until { e.proposal != nil }
        e.applyProposal(overwriting: [.instructions])
        XCTAssertTrue(e.draft.agent.instructions.contains("короче"))
    }

    func testEditMadeAfterProposalSurvives() async {
        let (_, e) = await built()
        e.propose("сделай короче")
        await until { e.proposal != nil }
        e.edit(.instructions) { $0.instructions = "Написал сам" }
        e.applyProposal()
        XCTAssertEqual(e.draft.agent.instructions, "Написал сам")
    }

    func testProposalChangesTime() async {
        let (_, e) = await built()
        e.propose("присылай в 18:30")
        await until { e.proposal != nil }
        e.applyProposal()
        XCTAssertEqual(e.draft.agent.trigger.summary, "18:30, пн-пт")
        XCTAssertTrue(e.draft.guesses.isEmpty)
    }

    func testTestRunShowsDryRun() async {
        let (_, e) = await built()
        e.test("Проверь на сегодня")
        XCTAssertFalse(e.canTest)
        await until { !e.isTesting }
        XCTAssertNotNil(e.turns[0].steps.answer)
        XCTAssertEqual(e.turns[0].steps.work.filter(\.isDryRun).map(\.title), ["telegram.send"])
    }

    func testMissingConnections() async {
        let (_, e) = await built("Сводка из Jira утром", .empty)
        await e.loadContext()
        XCTAssertEqual(e.draft.missing, [.jira, .telegram])
        e.edit(.tools) { $0.tools[1].permission = .denied }
        XCTAssertEqual(e.draft.missing, [.jira])
    }

    func testClosingSavesLastEdit() async throws {
        let (b, e) = await built()
        e.edit(.name) { $0.name = "Последнее имя" }
        e.suspend()
        await until { (try? await b.agent(id: e.draft.agent.id))?.name == "Последнее имя" }
        let restored = try await b.draft(id: e.draft.agent.id)
        XCTAssertEqual(restored.editedByHand, [.name])
    }

    func testTemplateIsNotListedUntilChanged() async throws {
        let b = MockBackend(scenario: .empty, pace: 0.005)
        let e = DraftEditor(backend: b, template: MockData.jiraAgent(now: .now))
        XCTAssertTrue(e.canSave)
        e.suspend()
        try await Task.sleep(for: .milliseconds(50))
        let agents = try await b.agents()
        XCTAssertTrue(agents.isEmpty)
    }

    func testDiscardRemovesDraft() async throws {
        let (b, e) = await built("Сводка из Jira", .empty)
        try await e.discard()
        let agents = try await b.agents()
        XCTAssertTrue(agents.isEmpty)
    }
}
