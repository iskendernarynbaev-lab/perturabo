package api

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

func problem(code string) string {
	return fmt.Sprintf(`"error":{"code":-32000,"message":%q,"data":{"code":%[1]q,"params":{}}}`, code)
}

// agent calls a method that returns an agent.
func (c *client) agent(method, params string) contract.Agent {
	c.t.Helper()
	answer := c.call(method, params)
	data, ok := strings.CutPrefix(answer, `"result":`)
	var agent contract.Agent
	if !ok {
		c.t.Fatalf("%s(%s) = %s", method, params, answer)
	}
	if err := json.Unmarshal([]byte(data), &agent); err != nil {
		c.t.Fatal(err)
	}
	return agent
}

const newAgent = `{"agent":{"id":"one","name":"Сводка","task":"","instructions":"Собери","tools":[],"trigger":{"kind":"chat"},` +
	`"limits":{"maxSteps":30,"maxMinutes":10,"maxCost":"0.5"},"memory":false,"state":"draft","version":0,"updatedAt":"2027-01-04T03:00:00.000Z"}}`

func TestAgentMethods(t *testing.T) {
	c := connect(t)
	c.want("agents.list", `{}`, refusal)
	c.want("hello", hello, greeting)
	c.want("agents.list", `{}`, `"result":[]`)

	saved := c.agent("agents.save", newAgent)
	if saved.ID != "one" || saved.Name != "Сводка" || saved.Version != 1 || saved.State != contract.AgentIdle {
		t.Errorf("saved = %+v", saved)
	}
	stored := c.call("agents.get", `{"id":"one"}`)
	c.want("agents.list", `{}`, `"result":[`+strings.TrimPrefix(stored, `"result":`)+`]`)

	if got := c.agent("agents.duplicate", `{"id":"one"}`).Name; got != "Сводка (копия)" {
		t.Errorf("copy = %q", got)
	}
	c.want("settings.setLanguage", `{"language":"en"}`, `"result":null`)
	if got := c.agent("agents.duplicate", `{"id":"one"}`).Name; got != "Сводка (copy)" {
		t.Errorf("copy = %q", got)
	}

	renamed := c.agent("agents.save", strings.Replace(newAgent, "Сводка", "Отчёт", 1))
	if renamed.Version != 2 {
		t.Errorf("version = %d, want 2", renamed.Version)
	}
	if got := c.call("agents.versions", `{"id":"one"}`); strings.Count(got, `"number":`) != 2 || !strings.HasPrefix(got, `"result":[{"number":2,`) {
		t.Errorf("versions = %s", got)
	}
	if got := c.agent("agents.restore", `{"id":"one","version":1}`); got.Name != "Сводка" || got.Version != 3 {
		t.Errorf("restored = %+v", got)
	}
	c.want("agents.restore", `{"id":"one"}`, problem("version_not_found"))

	c.want("agents.setPaused", `{"id":"one","paused":true}`, `"result":null`)
	if got := c.agent("agents.get", `{"id":"one"}`).State; got != contract.AgentPaused {
		t.Errorf("state = %s, want paused", got)
	}
	c.want("agents.delete", `{"id":"one"}`, `"result":null`)
	c.want("agents.get", `{"id":"one"}`, problem("agent_not_found"))
}

func TestAgentMethodsRefuse(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	badParams := func(reason string) string {
		return fmt.Sprintf(`"error":{"code":-32602,"message":"invalid params: %s"}`, reason)
	}
	c.want("agents.save", `{}`, badParams("agent.id is required"))
	c.want("agents.save", strings.Replace(newAgent, "Сводка", " ", 1), problem("name_required"))
	c.want("agents.setPaused", `{"id":"one"}`, badParams("paused is required"))
	for _, method := range []string{"get", "duplicate", "delete", "versions", "restore"} {
		c.want("agents."+method, `{}`, problem("agent_not_found"))
	}
	if got := c.call("agents.save", strings.Replace(newAgent, `"0.5"`, `0.5`, 1)); !strings.Contains(got, `"code":-32602`) {
		t.Errorf("cost as a number = %s, want invalid params", got)
	}
	c.want("agents.list", `{}`, `"result":[]`)
}

func TestDraftMethods(t *testing.T) {
	c := connect(t)
	c.want("drafts.get", `{"id":"one"}`, refusal)
	c.want("hello", hello, greeting)
	c.want("drafts.get", `{"id":"one"}`, problem("agent_not_found"))
	c.want("drafts.save", `{}`, `"error":{"code":-32602,"message":"invalid params: draft.agent.id is required"}`)
	c.want("drafts.save", `{"draft":{"agent":{"id":"one"},"guesses":[{"id":"g","field":"name","text":"?"}]}}`, `"result":null`)
	if got := c.call("drafts.get", `{"id":"one"}`); !strings.Contains(got, `"guesses":[{"id":"g","field":"name","text":"?"}],"missing":[],"editedByHand":[]`) {
		t.Errorf("draft = %s", got)
	}
	c.want("agents.setPaused", `{"id":"one","paused":true}`, problem("draft_not_saved"))
	if got := c.agent("agents.save", newAgent); got.State != contract.AgentIdle {
		t.Errorf("saved = %+v", got)
	}
}
