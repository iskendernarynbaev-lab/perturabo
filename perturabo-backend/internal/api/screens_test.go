package api

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

func TestScreensOfNewUser(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	c.want("connections.list", `{}`, `"result":[{"id":"jira","service":"jira","name":"","state":"notConnected"},`+
		`{"id":"telegram","service":"telegram","name":"","state":"notConnected"},{"id":"model","service":"model","name":"","state":"notConnected"}]`)
	c.want("overview.get", `{}`, `"result":{"running":0,"waiting":[],"recentRuns":[],"canPause":false}`)
	for _, method := range alwaysEmpty {
		c.want(method, `{}`, `"result":[]`)
	}
	if got := c.call("catalog.get", `{}`); !strings.HasPrefix(got, `"result":{"tools":[{"name":"jira.search"`) {
		t.Errorf("catalog = %s", got)
	}
}

func TestTemplatesFollowLanguage(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	for language, title := range map[string]string{"ru": "Сводка Jira в Telegram", "en": "Jira digest in Telegram"} {
		c.want("settings.setLanguage", `{"language":"`+language+`"}`, `"result":null`)
		if got := c.call("templates.list", `{"timeZone":"Asia/Bishkek"}`); !strings.Contains(got, title) || !strings.Contains(got, `"timeZone":"Asia/Bishkek"`) {
			t.Errorf("templates in %s = %s", language, got)
		}
	}
}

func TestZoneIsRequired(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	for _, method := range []string{"templates.list", "statistics.get"} {
		if got := c.call(method, `{}`); !strings.Contains(got, `"message":"time_zone_unknown"`) {
			t.Errorf("%s without a zone = %s", method, got)
		}
	}
}

func TestNumbersCountAgents(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	canPause := func(want string) {
		t.Helper()
		c.want("overview.get", `{}`, `"result":{"running":0,"waiting":[],"recentRuns":[],"canPause":`+want+`}`)
	}
	c.want("drafts.save", `{"draft":{"agent":{"id":"draft"}}}`, `"result":null`)
	canPause("false")
	c.agent("agents.save", newAgent)
	canPause("true")
	c.want("agents.setPaused", `{"id":"one","paused":true}`, `"result":null`)
	canPause("false")

	var got contract.Statistics
	answer := c.call("statistics.get", `{"timeZone":"Asia/Bishkek"}`)
	if err := json.Unmarshal([]byte(strings.TrimPrefix(answer, `"result":`)), &got); err != nil {
		t.Fatalf("%s: %v", answer, err)
	}
	if got.Created != 2 || got.Running+got.RunsToday+got.Waiting != 0 || len(got.Week) != 7 {
		t.Errorf("statistics = %+v", got)
	}
	if age := time.Since(got.Week[6].Date.Std()); age < 0 || age > 24*time.Hour {
		t.Errorf("the last day began %s ago, want today", age)
	}
}

func TestWeekStartsAtLocalMidnight(t *testing.T) {
	for name, c := range map[string]struct{ zone, now, first, last string }{
		// It is already the 4th there, though still the 3rd in UTC.
		"east of UTC": {"Asia/Bishkek", "2027-01-03T20:00:00Z", "2026-12-28T18:00:00.000Z", "2027-01-03T18:00:00.000Z"},
		// The clock moved on March 14, so the days are not all 24 hours long.
		"clock change": {"America/New_York", "2027-03-16T12:00:00Z", "2027-03-10T05:00:00.000Z", "2027-03-16T04:00:00.000Z"},
	} {
		t.Run(name, func(t *testing.T) {
			zone, err := time.LoadLocation(c.zone)
			if err != nil {
				t.Fatal(err)
			}
			now, err := time.Parse(time.RFC3339, c.now)
			if err != nil {
				t.Fatal(err)
			}
			days := week(now.In(zone))
			if len(days) != 7 || days[0].Date.String() != c.first || days[6].Date.String() != c.last {
				t.Errorf("week = %v, want from %s to %s", days, c.first, c.last)
			}
		})
	}
}

func TestNotReadyMethods(t *testing.T) {
	c := connect(t)
	c.want("connections.check", `{}`, refusal)
	c.want("hello", hello, greeting)
	for _, method := range notReady {
		c.want(method, `{"any":"thing"}`, problem("not_ready"))
	}
}

// Every operation in the plan has an answer, even if it is a refusal.
func TestAllMethodsExist(t *testing.T) {
	c := connect(t)
	for prefix, names := range map[string]string{
		"agents":      "list get save duplicate delete setPaused versions restore",
		"drafts":      "get save build proposeEdit test",
		"catalog":     "get",
		"runs":        "list start stop steps",
		"groups":      "list get create build save delete start stop",
		"approvals":   "list approve reject",
		"connections": "list check save delete",
		"telegram":    "findChat sendTest",
		"templates":   "list",
		"statistics":  "get",
		"overview":    "get",
		"settings":    "setLanguage",
	} {
		for name := range strings.FieldsSeq(names) {
			c.want(prefix+"."+name, `{}`, refusal) // a method that is missing would be unknown
		}
	}
}
