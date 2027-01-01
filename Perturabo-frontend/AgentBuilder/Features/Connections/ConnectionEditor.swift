import Foundation
import Observation

/// Логика формы подключения. Секреты живут только здесь и стираются при закрытии и сохранении.
@MainActor @Observable
final class ConnectionEditor: Identifiable {
    enum Phase: Hashable {
        case editing
        case checking
        /// Telegram: токен подошёл, ждём сообщение боту.
        case waitingForMessage(bot: String)
        case ready(String)
        case saving
    }

    enum TestMessage { case none, sending, sent }

    let service: ConnectionService
    /// Токен уже был, меняем на новый.
    let isReplacing: Bool
    private(set) var phase = Phase.editing
    private(set) var error: BackendError?
    private(set) var testMessage = TestMessage.none

    var site: String { didSet { if site != oldValue { invalidate() } } }
    var email: String { didSet { if email != oldValue { invalidate() } } }
    var expiresAt: Date { didSet { if expiresAt != oldValue { invalidate() } } }
    var provider: String { didSet { if provider != oldValue { invalidate() } } }
    var secret = "" { didSet { if secret != oldValue { invalidate() } } }

    static let providers = ["Anthropic", "Google", "OpenAI"]

    private var chat: TelegramChat?
    @ObservationIgnored private let backend: any AgentBackend
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var onSaved: () -> Void = {}

    init(service: ConnectionService, current: Connection?, backend: any AgentBackend, now: Date = .now, onSaved: @escaping () -> Void = {}) {
        self.service = service
        self.backend = backend
        self.onSaved = onSaved
        isReplacing = current.map { $0.state != .notConnected } ?? false
        site = service == .jira ? current?.name ?? "" : ""
        email = current?.account ?? ""
        // Atlassian выдаёт токены не дольше чем на год.
        expiresAt = Calendar.current.date(byAdding: .year, value: 1, to: now) ?? now
        provider = service == .model ? current.map(\.name).flatMap { Self.providers.contains($0) ? $0 : nil } ?? Self.providers[0] : ""
    }

    // MARK: Проверка полей

    /// «https://Team.atlassian.net/jira/…» превращается в «team.atlassian.net».
    static func host(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URLComponents(string: text.contains("://") ? text : "https://" + text)?.host?.lowercased() else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.allSatisfy { !$0.isEmpty } ? host : nil
    }

    static func isEmail(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s.]+/) != nil
    }

    var siteProblem: Bool { !site.isEmpty && Self.host(site) == nil }
    var emailProblem: Bool { !email.isEmpty && !Self.isEmail(email) }

    private var token: String { secret.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var credentials: Credentials? {
        guard !token.isEmpty else { return nil }
        switch service {
        case .jira:
            guard let host = Self.host(site), Self.isEmail(email) else { return nil }
            return .jira(site: host, email: email.trimmingCharacters(in: .whitespacesAndNewlines), token: token, expiresAt: expiresAt)
        case .telegram: return .telegram(token: token, chat: chat)
        case .model: return .model(provider: provider, key: token)
        }
    }

    var canCheck: Bool { phase == .editing && credentials != nil }
    var canSave: Bool { if case .ready = phase { testMessage != .sending } else { false } }
    /// Пока идёт проверка или сохранение, поля не трогаем.
    var isBusy: Bool { phase == .checking || phase == .saving }

    /// Поля изменились: прежняя проверка уже ничего не значит.
    private func invalidate() {
        work?.cancel()
        phase = .editing
        error = nil
        chat = nil
        testMessage = .none
    }

    // MARK: Действия

    func check() {
        guard canCheck, let credentials else { return }
        run(.checking) { [self] in
            let result = try await backend.check(credentials)
            try Task.checkCancellation()
            guard case let .telegram(token, _) = credentials else { phase = .ready(result.summary); return }
            phase = .waitingForMessage(bot: result.summary)
            let found = try await backend.findTelegramChat(token: token)
            try Task.checkCancellation()
            chat = found
            phase = .ready(found.title)
        }
    }

    func sendTestMessage() {
        guard canSave, let chat, testMessage != .sending else { return }
        let token = token
        error = nil
        testMessage = .sending
        work = Task {
            do {
                try await backend.sendTelegramTest(token: token, chat: chat)
                if !Task.isCancelled { testMessage = .sent }
            } catch {
                guard !Task.isCancelled else { return }
                testMessage = .none
                self.error = BackendError(error)
            }
        }
    }

    func save() {
        guard canSave, let credentials else { return }
        let checked = phase
        run(.saving, failingTo: checked) { [self] in
            try await backend.saveConnection(credentials)
            // Сохранение уже состоялось, даже если форму успели закрыть.
            guard !Task.isCancelled else { return }
            onSaved()
        }
    }

    private func run(_ next: Phase, failingTo fallback: Phase = .editing, _ operation: @escaping () async throws -> Void) {
        work?.cancel()
        error = nil
        phase = next
        work = Task {
            do { try await operation() } catch {
                guard !Task.isCancelled else { return }
                phase = fallback
                self.error = BackendError(error)
            }
        }
    }

    /// Прервать проверку или ожидание сообщения.
    func cancelWork() { invalidate() }

    /// Форму закрыли: забываем всё секретное.
    func close() {
        secret = ""
        invalidate()
    }
}
