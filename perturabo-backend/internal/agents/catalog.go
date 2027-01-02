package agents

import (
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

const (
	openIssues   = "assignee = currentUser() AND statusCategory != Done"
	digestRecipe = "jira_digest"
)

func jiraSearch() contract.Tool {
	return contract.Tool{
		Name: "jira.search", Title: "Jira", Permission: contract.Auto, Service: contract.Jira,
		Parameters: contract.Params{"jql": openIssues},
	}
}

// A message cannot be taken back, so by default the agent asks first.
func telegramSend() contract.Tool {
	return contract.Tool{
		Name: "telegram.send", Title: "Telegram", Permission: contract.Ask, Service: contract.Telegram,
		Parameters: contract.Params{"chat": "selected"},
	}
}

// Catalog returns the tools and models that an agent may have.
func Catalog() contract.Catalog {
	return contract.Catalog{
		Tools:  contract.List[contract.Tool]{jiraSearch(), telegramSend()},
		Models: contract.List[string]{"claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"},
	}
}

// Templates returns the ready ideas in the language, "ru" or "en". Their
// schedules are in the time zone of the user.
func Templates(language, timeZone string, now time.Time) (contract.List[contract.Template], error) {
	if _, err := Zone(timeZone); err != nil {
		return nil, err
	}
	say := func(ru, en string) string {
		if language == "ru" {
			return ru
		}
		return en
	}
	// The digest goes to the user's own chat on schedule, so it does not ask.
	send := telegramSend()
	send.Permission = contract.Auto
	digest := contract.Agent{
		ID: "jira-telegram", State: contract.AgentDraft, UpdatedAt: contract.TimeOf(now),
		AgentConfig: contract.AgentConfig{
			Name: say("Сводка Jira", "Jira digest"),
			Task: say("Каждое утро присылай в Telegram сводку моих задач из Jira",
				"Every morning, send me a Telegram digest of my Jira issues"),
			Instructions: say("Возьми незавершённые задачи из Jira, сравни с прошлой сводкой, сгруппируй по статусам и отправь в Telegram. В начале одной фразой скажи, на что обратить внимание.",
				"Take my open issues from Jira, compare them with the last digest, group them by status and send the result to Telegram. Start with one sentence on what needs attention."),
			Tools: contract.List[contract.Tool]{jiraSearch(), send},
			Trigger: contract.Trigger{Schedule: &contract.Schedule{
				Times:    contract.List[contract.TimeOfDay]{{Hour: 9}},
				Weekdays: contract.List[contract.Weekday]{2, 3, 4, 5, 6},
				TimeZone: timeZone,
			}},
			Limits: contract.Limits{MaxSteps: 30, MaxMinutes: 10, MaxCost: contract.Dollar / 2},
			Recipe: digestRecipe,
		},
	}
	return contract.List[contract.Template]{
		{
			ID:    "jira-telegram",
			Title: say("Сводка Jira в Telegram", "Jira digest in Telegram"),
			Summary: say("В заданное время собирает твои задачи и изменения и присылает сводку.",
				"Collects your issues and changes at a set time and sends you a digest."),
			Services: contract.List[contract.Service]{contract.Jira, contract.Telegram},
			Blank:    &digest,
		},
		{
			ID:       "news",
			Title:    say("Сводка новостей по теме", "News digest on a topic"),
			Summary:  say("Следит за темой и коротко пересказывает главное.", "Follows a topic and sums up what matters."),
			Services: contract.List[contract.Service]{contract.Telegram},
		},
		{
			ID:       "docs",
			Title:    say("Ответы по моим документам", "Answers from my documents"),
			Summary:  say("Отвечает на вопросы по файлам, которые ты выбрал.", "Answers questions about the files you choose."),
			Services: contract.List[contract.Service]{contract.Model},
		},
	}, nil
}
