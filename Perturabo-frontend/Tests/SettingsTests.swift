import XCTest

private final class FakeLogin: LoginItemService {
    struct Refused: Error {}
    var state = LoginItemState.off
    var afterRegister = LoginItemState.on
    var refuses = false
    func register() throws { state = afterRegister; if refuses { throw Refused() } }
    func unregister() throws { if refuses { throw Refused() }; state = .off }
}

@MainActor
final class SettingsTests: XCTestCase {
    private func backend(_ scenario: MockScenario = .normal) -> MockBackend { MockBackend(scenario: scenario, pace: 0.005) }

    // MARK: Вход в систему

    func testLoginItemFollowsSystem() {
        let fake = FakeLogin(), item = LoginItem(service: fake)
        item.set(true)
        XCTAssertEqual(item.state, .on)
        fake.state = .off
        item.refresh()
        XCTAssertEqual(item.state, .off)
    }

    func testRefusedLoginItemStaysOffAndExplains() {
        let fake = FakeLogin(), item = LoginItem(service: fake)
        fake.refuses = true
        fake.afterRegister = .off
        item.set(true)
        XCTAssertEqual(item.state, .off)
        XCTAssertTrue(item.failed)
    }

    func testPendingApprovalIsNotAnError() {
        let fake = FakeLogin(), item = LoginItem(service: fake)
        fake.refuses = true
        fake.afterRegister = .needsApproval
        item.set(true)
        XCTAssertEqual(item.state, .needsApproval)
        XCTAssertFalse(item.failed)
    }

    // MARK: Лимиты

    func testLimitsSurviveStorageAndStayInRange() throws {
        let limits = RunLimits(maxSteps: 12, maxMinutes: 3, maxCost: Decimal(string: "0.25")!)
        XCTAssertEqual(try JSONDecoder().decode(RunLimits.self, from: JSONEncoder().encode(limits)), limits)
        XCTAssertEqual(limits.clamped, limits)
        XCTAssertEqual(RunLimits(maxSteps: 0, maxMinutes: 999, maxCost: 0).clamped,
                       RunLimits(maxSteps: 1, maxMinutes: 120, maxCost: Decimal(string: "0.01")!))
    }

    func testEveryWayToCreateAgentUsesDefaultLimits() async throws {
        let limits = RunLimits(maxSteps: 7, maxMinutes: 2, maxCost: 1), b = backend()
        let template = DraftEditor(backend: b, template: MockData.jiraAgent(now: .now), limits: limits)
        XCTAssertEqual(template.draft.agent.limits, limits)

        let manual = DraftEditor(backend: b)
        manual.defaultLimits = limits
        manual.fillManually()
        XCTAssertEqual(manual.draft.agent.limits, limits)

        let built = DraftEditor(backend: b)
        built.defaultLimits = limits
        built.taskText = "Сводка из Jira"
        built.build()
        for _ in 0..<1000 where built.phase != .editing { try await Task.sleep(for: .milliseconds(3)) }
        XCTAssertEqual(built.phase, .editing)
        XCTAssertEqual(built.draft.agent.limits, limits)
    }

    // MARK: Строка меню

    func testOverview() async throws {
        let o = try await backend(.needsAnswer).overview()
        XCTAssertEqual(o.waiting.count, 1)
        XCTAssertEqual(o.recentRuns.count, 3)
        XCTAssertEqual(o.recentRuns.map(\.startedAt), o.recentRuns.map(\.startedAt).sorted(by: >))
        let empty = try await backend(.empty).overview()
        XCTAssertEqual(empty, Overview())
    }

    func testPauseAllStopsEveryoneButDrafts() async throws {
        let b = backend(.needsAnswer)
        try await b.saveDraft(AgentDraft(agent: .blank(id: "draft", task: "x")))
        try await b.pauseAll()
        let agents = try await b.agents()
        XCTAssertEqual(agents.first { $0.id == "draft" }?.state, .draft)
        XCTAssertTrue(agents.filter { $0.id != "draft" }.allSatisfy { $0.state == .paused })
        let o = try await b.overview()
        XCTAssertTrue(o.waiting.isEmpty)
        XCTAssertEqual(o.running, 0)
        XCTAssertFalse(o.canPause)
    }
}

final class ContrastTests: XCTestCase {
    /// ТЗ, раздел 11: текст читается при любом акценте, даже почти чёрном.
    func testTextIsReadableWithAnyAccent() {
        for r in stride(from: 0.0, through: 255, by: 51) {
            for g in stride(from: 0.0, through: 255, by: 51) {
                for b in stride(from: 0.0, through: 255, by: 51) {
                    let c = RGBColor(r: r, g: g, b: b)
                    XCTAssertGreaterThanOrEqual(c.onSoft.contrast(with: RGBColor.card.mixed(with: c, 0.16)), 4.5, c.hex)
                    XCTAssertGreaterThanOrEqual(c.text.contrast(with: .cardHover), 4.5, c.hex)
                    XCTAssertGreaterThanOrEqual(c.onAccent.contrast(with: c), 4.5, c.hex)
                    XCTAssertGreaterThanOrEqual(c.hover.onAccent.contrast(with: c.hover), 4.5, c.hex)
                }
            }
        }
    }
}
