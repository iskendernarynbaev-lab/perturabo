package api

import (
	"slices"
	"strings"
	"testing"
)

func TestEventsReachApp(t *testing.T) {
	c := connect(t)
	c.want("hello", hello, greeting)
	stored := strings.TrimPrefix(c.call("agents.save", newAgent), `"result":`)
	if want := []string{`{"kind":"agentChanged","agent":` + stored + `}`}; !slices.Equal(c.events, want) {
		t.Errorf("events = %s, want %s", c.events, want)
	}
	c.call("agents.save", strings.Replace(newAgent, "Сводка", "", 1))
	c.call("agents.list", `{}`)
	if len(c.events) != 0 {
		t.Errorf("events = %s, want none", c.events)
	}
	c.want("agents.delete", `{"id":"one"}`, `"result":null`)
	if want := []string{`{"kind":"agentDeleted","id":"one"}`}; !slices.Equal(c.events, want) {
		t.Errorf("events = %s, want %s", c.events, want)
	}
}
