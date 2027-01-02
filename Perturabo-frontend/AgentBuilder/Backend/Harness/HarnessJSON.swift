import Foundation

/// Как данные выглядят в сообщениях harness. Примеры лежат в `perturabo-backend/testdata/contract`.
enum HarnessJSON {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(string(from: date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = date(from: text) else { throw corrupted(decoder, "не время: \(text)") }
            return date
        }
        return decoder
    }

    /// UTC, всегда три цифры после секунд: `2027-01-04T03:00:00.000Z`.
    static func string(from date: Date) -> String {
        // Сначала округляем: дробь вроде 0.129 хранится чуть меньшей, и форматтер показал бы 0.128.
        let milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded())
        let (seconds, rest) = (milliseconds.quotientAndRemainder(dividingBy: 1000))
        let whole = rest < 0 ? seconds - 1 : seconds
        let text = Date(timeIntervalSince1970: Double(whole)).formatted(.iso8601)
        return text.dropLast() + String(format: ".%03dZ", rest < 0 ? rest + 1000 : rest)
    }

    static func date(from text: String) -> Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
    }

    /// Деньги идут строкой: число в JSON могло бы потерять последние знаки. Harness принимает не больше шести знаков после точки.
    static func string(from money: Decimal) -> String {
        var value = money, rounded = Decimal()
        NSDecimalRound(&rounded, &value, 6, .plain)
        return rounded.description
    }

    static func money(from text: String) -> Decimal? {
        // Decimal(string:) молча отбрасывает хвост: «1x» превратилось бы в 1.
        guard text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }

    fileprivate static func corrupted(_ decoder: Decoder, _ text: String) -> DecodingError {
        .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
    }
}

extension RunLimits: Codable {
    private enum Key: CodingKey { case maxSteps, maxMinutes, maxCost }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let cost: Decimal
        if let text = try? values.decode(String.self, forKey: .maxCost) {
            guard let money = HarnessJSON.money(from: text) else { throw HarnessJSON.corrupted(decoder, "не сумма: \(text)") }
            cost = money
        } else {
            // В настройках прежних версий сумма записана числом.
            cost = try values.decode(Decimal.self, forKey: .maxCost)
        }
        self.init(maxSteps: try values.decode(Int.self, forKey: .maxSteps), maxMinutes: try values.decode(Int.self, forKey: .maxMinutes), maxCost: cost)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(maxSteps, forKey: .maxSteps)
        try values.encode(maxMinutes, forKey: .maxMinutes)
        try values.encode(HarnessJSON.string(from: maxCost), forKey: .maxCost)
    }
}

extension AgentTrigger: Codable {
    private enum Key: CodingKey { case kind, schedule }
    private enum Kind: String, Codable { case chat, schedule }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(Kind.self, forKey: .kind) {
        case .chat: self = .chat
        case .schedule: self = .schedule(try values.decode(AgentSchedule.self, forKey: .schedule))
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case .chat: try values.encode(Kind.chat, forKey: .kind)
        case let .schedule(schedule):
            try values.encode(Kind.schedule, forKey: .kind)
            try values.encode(schedule, forKey: .schedule)
        }
    }
}

extension AgentSchedule: Codable {
    private enum Key: CodingKey { case times, weekdays, timeZone }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let name = try values.decode(String.self, forKey: .timeZone)
        guard let zone = TimeZone(identifier: name) else { throw HarnessJSON.corrupted(decoder, "нет часового пояса \(name)") }
        self.init(times: try values.decode([Time].self, forKey: .times), weekdays: try values.decode(Set<Int>.self, forKey: .weekdays), timeZone: zone)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(times, forKey: .times)
        try values.encode(weekdays.sorted(), forKey: .weekdays)
        try values.encode(timeZone.identifier, forKey: .timeZone)
    }
}

/// В сообщениях это «09:30».
extension AgentSchedule.Time: Codable {
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let match = text.wholeMatch(of: /([01][0-9]|2[0-3]):([0-5][0-9])/), let hour = Int(match.1), let minute = Int(match.2) else {
            throw HarnessJSON.corrupted(decoder, "не время суток: \(text)")
        }
        self.init(hour: hour, minute: minute)
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(String(format: "%02d:%02d", hour, minute))
    }
}

/// Списки запусков и разрешений пока всегда пустые: harness ещё не запускает агентов.
extension Overview: Decodable {
    private enum Key: CodingKey { case running, canPause }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(running: try values.decode(Int.self, forKey: .running), canPause: try values.decode(Bool.self, forKey: .canPause))
    }
}

/// Событие harness. nil: вид, которого приложение ещё не знает.
struct HarnessEvent: Decodable {
    var event: BackendEvent?

    private enum Key: CodingKey { case kind, agent, id }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(String.self, forKey: .kind) {
        case "agentChanged": event = .agentChanged(try values.decode(Agent.self, forKey: .agent))
        case "agentDeleted": event = .agentDeleted(try values.decode(String.self, forKey: .id))
        default: event = nil
        }
    }
}

/// Отказ, который можно объяснить пользователю. Тексты на двух языках живут в приложении.
struct HarnessProblem: Error, Hashable, Sendable, Decodable {
    var code: String
    /// Что подставить в текст.
    var params: [String: String] = [:]
    var action: BackendError.Action?
}

extension BackendError.Action: Decodable {
    private enum Key: CodingKey { case kind, service }
    private enum Kind: String, Decodable { case retry, reconnect }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        switch try values.decode(Kind.self, forKey: .kind) {
        case .retry: self = .retry
        case .reconnect: self = .reconnect(try values.decode(ConnectionService.self, forKey: .service))
        }
    }
}
