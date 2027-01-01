import Foundation

/// Группы агентов. Настоящей работы нет: шаги идут по графу и отдают тестовый текст.
extension MockBackend {
    func groups() async throws -> [AgentGroup] {
        try await respondToLoad("groups")
        return data.groups
    }

    func group(id: AgentGroup.ID) async throws -> AgentGroup {
        try await respond()
        return data.groups[try index(group: id)]
    }

    private func index(group id: AgentGroup.ID) throws -> Int {
        guard let i = data.groups.firstIndex(where: { $0.id == id }) else { throw BackendError(message: t("Группа не найдена.")) }
        return i
    }

    func createGroup() async throws -> AgentGroup {
        try await respond()
        return add(AgentGroup(id: newID("group"), name: t("Новая группа"), task: "", updatedAt: .now))
    }

    /// Раскладывает задачу на шаги. Если в ней упомянут готовый агент, берёт его.
    func buildGroup(task: String) async throws -> AgentGroup {
        try await respondToLoad("buildGroup")
        try await pause(1.2)
        func mentions(_ words: String...) -> Bool { words.contains { task.localizedCaseInsensitiveContains($0) } }
        var sources: [GroupNode] = []
        for (agentID, found) in [("jira", mentions("jira")), ("mail", mentions("почт", "письм", "mail"))] where found {
            if let agent = data.agents.first(where: { $0.id == agentID }) {
                sources.append(GroupNode(id: newID("node"), agentID: agentID, title: agent.name))
            }
        }
        if sources.isEmpty {
            sources = [GroupNode(id: newID("node"), title: t("Сбор данных"), instructions: t("Собери всё, что нужно для задачи. Отметь, чего не хватает."))]
        }
        let analysis = GroupNode(id: newID("node"), title: t("Анализ"), instructions: t("Найди главное: выводы, связи и закономерности."))
        let check = GroupNode(id: newID("node"), title: t("Проверка"), instructions: t("Найди ошибки, противоречия и риски."))
        let result = GroupNode(id: newID("node"), title: t("Итог"), instructions: t("Собери из выводов и замечаний один короткий ответ."))
        var group = AgentGroup(id: newID("group"), name: task.split(separator: " ").prefix(4).joined(separator: " "), task: task,
                               nodes: sources + [analysis, check, result], updatedAt: .now)
        for source in sources { group.link(source.id, to: analysis.id); group.link(source.id, to: check.id) }
        group.link(analysis.id, to: result.id)
        group.link(check.id, to: result.id)
        group.arrange()
        return add(group)
    }

    private func add(_ group: AgentGroup) -> AgentGroup {
        data.groups.insert(group, at: 0)
        emit(.groupChanged(group))
        return group
    }

    func saveGroup(_ group: AgentGroup) async throws {
        try await respond()
        let i = try index(group: group.id)
        var saved = group
        saved.lastRun = data.groups[i].lastRun
        saved.updatedAt = .now
        data.groups[i] = saved
        emit(.groupChanged(saved))
    }

    func deleteGroup(id: AgentGroup.ID) async throws {
        try await respond()
        _ = try index(group: id)
        stopGroup(id)
        data.groups.removeAll { $0.id == id }
        emit(.groupDeleted(id))
    }

    // MARK: - Запуск

    func startGroup(id: AgentGroup.ID) async throws -> GroupRun {
        try await respond()
        let i = try index(group: id), group = data.groups[i]
        if group.lastRun?.state.isActive == true { throw BackendError(message: t("Группа уже работает.")) }
        if group.nodes.isEmpty { throw BackendError(message: t("В группе пока нет агентов.")) }
        for node in group.nodes {
            if let issue = group.issue(of: node, agents: data.agents) {
                throw BackendError(message: issue == .agentDeleted ? t("Агент шага «\(node.title)» удалён.", "The agent for “\(node.title)” was deleted.")
                                   : t("Напиши, что делать на шаге «\(node.title)».", "Say what to do in “\(node.title)”."))
            }
            if let agent = data.agents.first(where: { $0.id == node.agentID }) { try checkReady(agent) }
        }
        let run = GroupRun(id: newID("group-run"), groupID: id, startedAt: .now,
                           steps: Dictionary(group.nodes.map { ($0.id, GroupRun.Step()) }, uniquingKeysWith: { a, _ in a }))
        data.groups[i].lastRun = run
        emit(.groupRunChanged(run))
        let fails = scenario == .errors && failedOnce.insert("groupRun").inserted
        groupWork[id] = Task { await play(group, run: run.id, failing: fails ? group.levels.max { $0.value < $1.value }?.key : nil) }
        return run
    }

    func stopGroup(id: AgentGroup.ID) async throws {
        try await respond()
        _ = try index(group: id)
        stopGroup(id)
    }

    private func stopGroup(_ id: AgentGroup.ID) {
        groupWork[id]?.cancel()
        guard let run = data.groups.first(where: { $0.id == id })?.lastRun, run.state.isActive else { return }
        finish(group: id, run: run.id, .stopped)
    }

    private func play(_ group: AgentGroup, run: GroupRun.ID, failing: GroupNode.ID?) async {
        var waiting = group.nodes, done: Set<GroupNode.ID> = [], failed = false
        await withTaskGroup(of: (GroupNode.ID, Bool).self) { tasks in
            func startReady() {
                let ready = waiting.filter { node in group.sources(of: node.id).allSatisfy { done.contains($0.id) } }
                waiting.removeAll { ready.contains($0) }
                for node in ready { tasks.addTask { (node.id, await self.play(node, in: group, run: run, fails: node.id == failing)) } }
            }
            startReady()
            for await (id, ok) in tasks {
                if ok { done.insert(id) } else { failed = true }
                if !failed, !Task.isCancelled { startReady() }
            }
        }
        guard !Task.isCancelled else { return }
        finish(group: group.id, run: run, failed ? .failed : .completed)
    }

    private func play(_ node: GroupNode, in group: AgentGroup, run: GroupRun.ID, fails: Bool) async -> Bool {
        update(group.id, run) { $0.steps[node.id]?.state = .running }
        guard (try? await pause(Double.random(in: 1.5...3))) != nil, !Task.isCancelled else { return false }
        if fails {
            update(group.id, run) { $0.steps[node.id] = .init(state: .failed, failure: t("Нет сети. Проверь подключение к интернету.")) }
            return false
        }
        var output = t("Тестовый результат шага «\(node.title)».", "Test result of “\(node.title)”.")
        let sources = group.sources(of: node.id).map(\.title)
        if !sources.isEmpty { output += "\n" + t("Использует: ", "Uses: ") + sources.joined(separator: ", ") + "." }
        if let agent = data.agents.first(where: { $0.id == node.agentID }) {
            // Право «спросить» действует и внутри группы.
            if agent.tools.contains(where: { $0.name == "telegram.send" && $0.permission == .ask }) {
                guard let allowed = await ask(agent, step: node.id, group: group.id, run: run) else { return false }
                if !allowed { output = t("Отказано") }
            }
        }
        update(group.id, run) { $0.steps[node.id] = .init(state: .completed, output: output) }
        return true
    }

    /// nil: запуск остановили раньше, чем ответили.
    private func ask(_ agent: Agent, step: GroupNode.ID, group: AgentGroup.ID, run: GroupRun.ID) async -> Bool? {
        let sample = MockData.approval(runID: run, agentName: agent.name, now: .now)
        let approval = Approval(id: "\(sample.id)-\(step)", runID: run, agentName: agent.name, action: sample.action,
                                recipient: sample.recipient, details: sample.details, createdAt: .now)
        data.approvals.append(approval)
        update(group, run) { $0.steps[step]?.state = .waitingForAnswer }
        emit(.approvalRequested(approval))
        while groupAnswers[approval.id] == nil {
            guard (try? await pause(0.2)) != nil, !Task.isCancelled else { return nil }
        }
        update(group, run) { $0.steps[step]?.state = .running }
        return groupAnswers.removeValue(forKey: approval.id)
    }

    /// true, если запрос пришёл из группы: дальше её ведёт `play`.
    func answerGroup(_ approval: Approval, allowed: Bool) -> Bool {
        guard data.groups.contains(where: { $0.lastRun?.id == approval.runID }) else { return false }
        groupAnswers[approval.id] = allowed
        return true
    }

    private func update(_ id: AgentGroup.ID, _ run: GroupRun.ID, _ change: (inout GroupRun) -> Void) {
        // Остановленный запуск уже не меняется.
        guard let i = data.groups.firstIndex(where: { $0.id == id }), var new = data.groups[i].lastRun, new.id == run, new.state.isActive else { return }
        change(&new)
        if new.state.isActive { new.state = new.steps.values.contains { $0.state == .waitingForAnswer } ? .waitingForAnswer : .running }
        data.groups[i].lastRun = new
        emit(.groupRunChanged(new))
    }

    private func finish(group id: AgentGroup.ID, run: GroupRun.ID, _ state: RunState) {
        groupWork[id] = nil
        for approval in data.approvals where approval.runID == run {
            data.approvals.removeAll { $0.id == approval.id }
            emit(.approvalResolved(approval.id))
        }
        update(id, run) { new in
            for key in new.steps.keys where new.steps[key]!.state.isActive { new.steps[key]!.state = .stopped }
            if state == .failed {
                new.failure = BackendError(message: new.steps.values.compactMap(\.failure).first ?? t("Группа остановилась."), action: .retry)
            }
            new.state = state
            new.finishedAt = .now
        }
    }
}

extension MockData {
    /// Пример: письма и задачи сходятся в один отчёт.
    static func reportGroup(now: Date) -> AgentGroup {
        var group = AgentGroup(id: "report", name: t("Отчёт за неделю"), task: t("Собери отчёт за неделю по задачам и письмам"), nodes: [
            GroupNode(id: "report-jira", agentID: "jira", title: t("Сводка Jira")),
            GroupNode(id: "report-mail", agentID: "mail", title: t("Разбор почты")),
            GroupNode(id: "report-draft", title: t("Черновик отчёта"), instructions: t("Сведи задачи и письма в один отчёт на страницу.")),
            GroupNode(id: "report-check", title: t("Проверка"), instructions: t("Найди ошибки, противоречия и риски.")),
        ], updatedAt: now.addingTimeInterval(-86_400))
        group.link("report-jira", to: "report-draft")
        group.link("report-mail", to: "report-draft")
        group.link("report-draft", to: "report-check")
        group.arrange()
        return group
    }
}
