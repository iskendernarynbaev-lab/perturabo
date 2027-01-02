import XCTest

/// Те же примеры читают тесты harness. Разошлись стороны, упадут одни из них.
final class HarnessJSONTests: XCTestCase {
    private func example(_ name: String) throws -> Data {
        let folder = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "contract", withExtension: nil))
        return try Data(contentsOf: folder.appending(path: name))
    }

    private func read<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
        try HarnessJSON.decoder().decode(T.self, from: example(name))
    }

    private func object(_ data: Data) throws -> NSObject { try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSObject) }

    private func date(_ text: String) throws -> Date { try XCTUnwrap(HarnessJSON.date(from: text)) }

    func testAgent() throws {
        let agent: Agent = try read("agent.json")
        let schedule = AgentSchedule(times: [.init(hour: 9, minute: 0), .init(hour: 18, minute: 30)], weekdays: AgentSchedule.workdays,
                                     timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Bishkek")))
        XCTAssertEqual(agent, Agent(
            id: "5B0C2A3E-6E0B-4B43-9C39-0A4B1F6D2E11", name: "Сводка Jira", task: "Каждое утро присылай в Telegram сводку моих задач из Jira",
            instructions: "Возьми незавершённые задачи.\nСгруппируй по статусам — и отправь 📬", model: "claude-opus-5-6",
            tools: [
                AgentTool(name: "jira.search", title: "Jira", permission: .auto, service: .jira, parameters: ["jql": "project = \"ABC\" AND statusCategory != Done"]),
                AgentTool(name: "telegram.send", title: "Telegram", permission: .ask, service: .telegram, parameters: ["chat": "selected"]),
                AgentTool(name: "time.now", title: "Time", permission: .denied),
            ],
            trigger: .schedule(schedule), limits: RunLimits(maxSteps: 30, maxMinutes: 10, maxCost: Decimal(string: "0.5")!), memory: true,
            recipe: "jira_digest", state: .waitingForAnswer, version: 3, updatedAt: try date("2027-01-04T03:00:00.000Z"),
            lastRunAt: try date("2027-01-05T03:00:04.125Z")))
    }

    /// То, что приложение отправляет, должно вернуться в JSON без потерь.
    func testSentDataSurvivesRoundTrip() throws {
        func check<T: Codable>(_ type: T.Type, _ name: String) throws {
            let sent = try HarnessJSON.encoder().encode(read(name, as: type))
            XCTAssertEqual(try normalized(object(sent)), try normalized(object(example(name))), name)
        }
        try check(Agent.self, "agent.json")
        try check(Agent.self, "agent-minimal.json")
        try check(AgentDraft.self, "draft.json")
        try check(AgentDraft.self, "draft-minimal.json")
    }

    /// Вручную изменённые поля хранятся множеством, их порядок не важен.
    private func normalized(_ object: NSObject) throws -> NSObject {
        guard var draft = object as? [String: Any], let fields = draft["editedByHand"] as? [String] else { return object }
        draft["editedByHand"] = fields.sorted()
        return draft as NSObject
    }

    func testAnswers() throws {
        let version: AgentVersion = try read("agent-version.json")
        XCTAssertEqual(version.number, 3)
        XCTAssertEqual(version.agent, try read("agent.json"))

        let draft: AgentDraft = try read("draft.json")
        XCTAssertEqual(draft.guesses, [DraftGuess(id: "guess-1", field: .trigger, text: "Время не указано, поставил 9:00")])
        XCTAssertEqual(draft.missing, [.telegram, .model])
        XCTAssertEqual(draft.editedByHand, Set(AgentField.allCases))

        let catalog: AgentCatalog = try read("catalog.json")
        XCTAssertEqual(catalog.tools.map(\.name), ["jira.search", "telegram.send"])
        XCTAssertEqual(catalog.models.first, "claude-opus-5-6")

        let templates: [AgentTemplate] = try read("templates.json")
        XCTAssertEqual(templates.map(\.id), ["jira-telegram", "news", "docs"])
        XCTAssertEqual(templates.map { $0.blank?.recipe }, ["jira_digest", nil, nil])

        let connections: [Connection] = try read("connections.json")
        XCTAssertEqual(connections.map(\.state), [.needsNewToken, .connected, .notConnected])
        XCTAssertEqual(connections[0].tokenExpiresAt, try date("2027-07-20T18:00:00.000Z"))
        XCTAssertEqual(connections.map(\.account), ["me@example.com", "my_digest_bot", nil])

        let statistics: Statistics = try read("statistics.json")
        XCTAssertEqual([statistics.created, statistics.running, statistics.runsToday, statistics.waiting], [4, 1, 3, 2])
        XCTAssertEqual(statistics.week.map(\.runs), [5, 3, 4, 0, 2, 5, 3])

        XCTAssertEqual(try read("overview.json", as: Overview.self), Overview(canPause: true))
    }

    func testProblems() throws {
        let problems: [HarnessProblem] = try read("problems.json")
        for known in [
            HarnessProblem(code: "hello_required"),
            HarnessProblem(code: "protocol_mismatch", params: ["app": "2", "harness": "1"]),
            HarnessProblem(code: "offline", action: .retry),
            HarnessProblem(code: "token_expired", action: .reconnect(.jira)),
        ] { XCTAssertTrue(problems.contains(known), known.code) }
    }

    func testEvents() throws {
        let events: [HarnessEvent] = try read("events.json")
        guard events.count == 2, case let .agentChanged(agent) = events[0].event, case let .agentDeleted(id) = events[1].event else {
            return XCTFail("\(events)")
        }
        XCTAssertEqual(agent, try read("agent-minimal.json"))
        XCTAssertEqual(id, "blank")
        // Событие из будущей версии пропускаем.
        XCTAssertNil(try HarnessJSON.decoder().decode(HarnessEvent.self, from: Data(#"{"kind":"later","x":[1]}"#.utf8)).event)
    }

    /// Новый пример harness не должен остаться без проверки здесь.
    func testEveryExampleIsKnown() throws {
        let folder = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "contract", withExtension: nil))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), [
            "agent-minimal.json", "agent-version.json", "agent.json", "catalog.json", "connections.json", "draft-minimal.json", "draft.json",
            "events.json", "overview.json", "problems.json", "statistics.json", "templates.json",
        ])
    }

    func testUnknownFieldIsIgnored() throws {
        let guess = try HarnessJSON.decoder().decode(DraftGuess.self, from: Data(#"{"id":"1","field":"name","text":"x","later":{"a":1}}"#.utf8))
        XCTAssertEqual(guess.text, "x")
    }

    func testMoney() {
        let amounts: [(String, String)] = [("0.5", "0.5"), ("100", "100"), ("0.000001", "0.000001"), ("0.1234565", "0.123457"), ("0.00000001", "0")]
        for (money, text) in amounts { XCTAssertEqual(HarnessJSON.string(from: Decimal(string: money)!), text) }
        XCTAssertEqual(HarnessJSON.money(from: "0.0130"), Decimal(string: "0.013"))
        for bad in ["", "x", "1x", "1,5", ".5", "5.", "1e5"] { XCTAssertNil(HarnessJSON.money(from: bad), bad) }
    }

    /// Лимиты в настройках раньше хранились числом.
    func testOldSavedLimitsAreRead() throws {
        let old = Data(#"{"maxSteps":5,"maxMinutes":6,"maxCost":0.25}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RunLimits.self, from: old), RunLimits(maxSteps: 5, maxMinutes: 6, maxCost: Decimal(string: "0.25")!))
    }

    func testTime() throws {
        for milliseconds in stride(from: 0, to: 1000, by: 7) {
            let text = String(format: "2027-01-04T03:00:00.%03dZ", milliseconds)
            XCTAssertEqual(HarnessJSON.string(from: try date(text)), text)
        }
        XCTAssertEqual(HarnessJSON.string(from: Date(timeIntervalSince1970: 1.9996)), "1970-01-01T00:00:02.000Z")
        XCTAssertEqual(HarnessJSON.string(from: Date(timeIntervalSince1970: -0.25)), "1969-12-31T23:59:59.750Z")
        XCTAssertNil(HarnessJSON.date(from: "вчера"))
    }

    func testBadValuesAreRefused() {
        func refuses<T: Decodable>(_ type: T.Type, _ json: String, line: UInt = #line) {
            XCTAssertThrowsError(try HarnessJSON.decoder().decode(T.self, from: Data(json.utf8)), json, line: line)
        }
        refuses(AgentTrigger.self, #"{"kind":"email"}"#)
        refuses(AgentTrigger.self, #"{"kind":"schedule"}"#)
        refuses(AgentSchedule.self, #"{"times":["9:00"],"weekdays":[2],"timeZone":"UTC"}"#)
        refuses(AgentSchedule.self, #"{"times":["24:00"],"weekdays":[2],"timeZone":"UTC"}"#)
        refuses(AgentSchedule.self, #"{"times":[],"weekdays":[2],"timeZone":"Mars/Base"}"#)
        refuses(RunLimits.self, #"{"maxSteps":1,"maxMinutes":1,"maxCost":"много"}"#)
        refuses([Date].self, #"["2027-01-04"]"#)
    }
}
