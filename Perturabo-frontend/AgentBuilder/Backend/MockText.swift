import Foundation

/// Тексты тестовых данных. Они приходят «из бэкенда», поэтому лежат здесь, а не в каталоге строк интерфейса.
enum MockText {
    static let jiraMessage = """
    Jira, 9:00

    Главное: ABC-20 новая и со сроком завтра.

    ИЗМЕНИЛОСЬ
    ABC-12  Ошибка входа: В работе -> На проверке
    ABC-20  Новая задача

    В РАБОТЕ (2)
    ABC-15  Отчёт за месяц
    ABC-18  Оптимизация запросов

    К ВЫПОЛНЕНИЮ (1)
    ABC-20  Экспорт в Excel, срок завтра
    """

    static let english: [String: String] = [
        jiraMessage: """
        Jira, 9:00

        Top: ABC-20 is new and due tomorrow.

        CHANGED
        ABC-12  Login error: In progress -> In review
        ABC-20  New issue

        IN PROGRESS (2)
        ABC-15  Monthly report
        ABC-18  Query optimisation

        TO DO (1)
        ABC-20  Export to Excel, due tomorrow
        """,
        "Сводка Jira": "Jira digest",
        "Каждое утро присылай в Telegram сводку моих задач из Jira": "Every morning, send me a Telegram digest of my Jira issues",
        "Возьми незавершённые задачи из Jira, сравни с прошлой сводкой, сгруппируй по статусам и отправь в Telegram. В начале одной фразой скажи, на что обратить внимание.":
            "Take my open issues from Jira, compare them with the last digest, group them by status and send the result to Telegram. Start with one sentence on what needs attention.",
        "Сводка Jira в Telegram": "Jira digest in Telegram",
        "В заданное время собирает твои задачи и изменения и присылает сводку.": "Collects your issues and changes at a set time and sends you a digest.",
        "Сводка новостей по теме": "News digest on a topic",
        "Следит за темой и коротко пересказывает главное.": "Follows a topic and sums up what matters.",
        "Ответы по моим документам": "Answers from my documents",
        "Отвечает на вопросы по файлам, которые ты выбрал.": "Answers questions about the files you choose.",
        "Решает, что сделать": "Decides what to do",
        "Собери сводку по задачам": "Put together an issue digest",
        "Нужно запросить задачи в Jira": "Need to request issues from Jira",
        "Найдено задач: 4": "Issues found: 4",
        "Пишет вступление": "Writes the intro",
        "4 задачи, 2 изменения": "4 issues, 2 changes",
        "Главное: ABC-20 новая и со сроком завтра.": "Top: ABC-20 is new and due tomorrow.",
        "Отправлено": "Sent",
        "Мой чат": "My chat",
        "Модель по умолчанию": "Default model",
        "Разбор почты": "Mail triage",
        "Разбирай входящие письма и отмечай важные": "Go through incoming mail and flag what is important",
        "Поиск вакансий": "Job search",
        "Ищи новые вакансии по моим условиям": "Find new jobs that match my criteria",
        "Новости отрасли": "Industry news",
        "Раз в неделю собирай главные новости": "Collect the main news once a week",
        "Проверка большого списка": "Checking a long list",
        "Токен Jira истёк.": "The Jira token has expired.",
        "Нет сети. Проверь подключение к интернету.": "You are offline. Check your internet connection.",
        "Достигнут лимит: 30 шагов.": "Limit reached: 30 steps.",
        "Отправить сообщение в Telegram": "Send a Telegram message",
        "Агент не найден.": "Agent not found.",
        " (копия)": " (copy)",
        "присылать в 09:00 по будням": "send at 09:00 on weekdays",
        "Быстрая (тест)": "Fast (test)",
        "Точная (тест)": "Precise (test)",
        "Не отправлено, это тест": "Not sent, this is a test",
        "Можно ответить сразу": "Can answer right away",
        "Ответ": "Answer",
        "Запуск не найден.": "Run not found.",
        "Отказано": "Denied",
        "Готово, сообщение отправлено.": "Done, the message is sent.",
        "Хорошо, ничего не отправляю.": "All right, I won’t send anything.",
        "Версия не найдена.": "Version not found.",
        "Этот запрос уже закрыт.": "This request is already closed.",
        "Заполни адрес, почту и токен.": "Fill in the address, email and token.",
        "Вставь токен бота.": "Paste the bot token.",
        "Вставь ключ модели.": "Paste the model key.",
        "Сначала напиши своему боту.": "Message your bot first.",
        "Группа не найдена.": "Group not found.",
        "Группа уже работает.": "The group is already running.",
        "Группа остановилась.": "The group stopped.",
        "В группе пока нет агентов.": "The group has no agents yet.",
        "Новая группа": "New group",
        "Отчёт за неделю": "Weekly report",
        "Собери отчёт за неделю по задачам и письмам": "Put together a weekly report from my issues and mail",
        "Черновик отчёта": "Report draft",
        "Сведи задачи и письма в один отчёт на страницу.": "Combine the issues and mail into a one-page report.",
        "Сбор данных": "Research",
        "Собери всё, что нужно для задачи. Отметь, чего не хватает.": "Collect everything the task needs. Note what is missing.",
        "Анализ": "Analysis",
        "Найди главное: выводы, связи и закономерности.": "Find what matters: conclusions, connections and patterns.",
        "Проверка": "Review",
        "Найди ошибки, противоречия и риски.": "Find mistakes, contradictions and risks.",
        "Итог": "Summary",
        "Собери из выводов и замечаний один короткий ответ.": "Turn the findings and remarks into one short answer.",
    ]

    private static let russian = Dictionary(english.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

    /// Переводит уже созданные тестовые данные. То, что написал пользователь, в словаре не найдётся и останется как есть.
    static func convert(_ text: String) -> String {
        if Localization.code == "ru" { return russian[text] ?? text.replacing(/^Agent (?=\d+$)/, with: "Агент ") }
        return english[text] ?? text.replacing(/^Агент (?=\d+$)/, with: "Agent ")
    }
}

/// Тестовый текст на языке интерфейса.
func t(_ russian: String) -> String { Localization.code == "ru" ? russian : MockText.english[russian] ?? russian }
func t(_ russian: String, _ english: String) -> String { Localization.code == "ru" ? russian : english }

extension MockData {
    /// Язык сменился: переводим готовые данные, ничего не теряя.
    mutating func convertLanguage() {
        func text(_ s: inout String) { s = MockText.convert(s) }
        func agent(_ a: inout Agent) { text(&a.name); text(&a.task); text(&a.instructions); if let m = a.model { a.model = MockText.convert(m) } }
        for i in agents.indices { agent(&agents[i]) }
        for id in drafts.keys { agent(&drafts[id]!.agent) }
        versions = versions.mapValues { $0.map { v in var a = v.agent; agent(&a); return AgentVersion(number: v.number, date: v.date, agent: a) } }
        for i in runs.indices {
            text(&runs[i].agentName)
            if let message = runs[i].failure?.message { runs[i].failure?.message = MockText.convert(message) }
        }
        for id in steps.keys { for i in steps[id]!.indices { text(&steps[id]![i].title); text(&steps[id]![i].input); text(&steps[id]![i].output) } }
        approvals = approvals.map {
            Approval(id: $0.id, runID: $0.runID, agentName: MockText.convert($0.agentName), action: MockText.convert($0.action),
                     recipient: MockText.convert($0.recipient), details: MockText.convert($0.details), createdAt: $0.createdAt)
        }
        for i in connections.indices { text(&connections[i].name) }
        for i in groups.indices {
            text(&groups[i].name); text(&groups[i].task)
            for n in groups[i].nodes.indices { text(&groups[i].nodes[n].title); text(&groups[i].nodes[n].instructions) }
        }
    }
}
