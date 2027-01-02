package agents

import (
	"context"
	"database/sql"
	"errors"
	"log/slog"
	"reflect"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/store"
)

var start = time.Date(2027, 1, 4, 3, 0, 0, 0, time.UTC)

// open gives agents whose clock moves a second with every look at it.
func open(t *testing.T, dir string) *Agents {
	t.Helper()
	db, err := store.Open(t.Context(), dir, slog.New(slog.DiscardHandler))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := db.Close(); err != nil {
			t.Error(err)
		}
	})
	a := New(db, func(contract.Event) {})
	var mu sync.Mutex
	clock := start
	a.now = func() time.Time {
		mu.Lock()
		defer mu.Unlock()
		clock = clock.Add(time.Second)
		return clock
	}
	return a
}

func after(seconds int) contract.Time {
	return contract.TimeOf(start.Add(time.Duration(seconds) * time.Second))
}

func example(id string) contract.Agent {
	return contract.Agent{ID: id, State: contract.AgentDraft, AgentConfig: contract.AgentConfig{
		Name:         "Сводка",
		Task:         "задача",
		Instructions: "Собери сводку",
		Model:        "claude-opus-5-6",
		Tools: contract.List[contract.Tool]{{
			Name: "jira.search", Title: "Jira", Permission: contract.Ask, Service: contract.Jira, Parameters: contract.Params{"jql": `a = "b"`},
		}},
		Trigger: contract.Trigger{Schedule: &contract.Schedule{
			Times:    contract.List[contract.TimeOfDay]{{Hour: 9}},
			Weekdays: contract.List[contract.Weekday]{2, 3},
			TimeZone: "Asia/Bishkek",
		}},
		Limits: contract.Limits{MaxSteps: 30, MaxMinutes: 10, MaxCost: contract.Dollar / 2},
		Memory: true,
		Recipe: "jira_digest",
	}}
}

func save(t *testing.T, a *Agents, agent contract.Agent) contract.Agent {
	t.Helper()
	saved, err := a.Save(t.Context(), agent)
	if err != nil {
		t.Fatal(err)
	}
	return saved
}

func wantStored(t *testing.T, a *Agents, want contract.Agent) {
	t.Helper()
	got, err := a.Get(t.Context(), want.ID)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("stored %+v\nwant   %+v", got, want)
	}
}

func wantIDs(t *testing.T, a *Agents, want ...string) {
	t.Helper()
	list, err := a.List(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, agent := range list {
		got = append(got, agent.ID)
	}
	if !slices.Equal(got, want) {
		t.Errorf("list = %v, want %v", got, want)
	}
}

func wantProblem(t *testing.T, err error, code string) contract.Params {
	t.Helper()
	p, ok := errors.AsType[*contract.Problem](err)
	if !ok || p.Code != code {
		t.Fatalf("error = %v, want %s", err, code)
	}
	return p.Params
}

func TestSaveCreates(t *testing.T) {
	dir := t.TempDir()
	a := open(t, dir)
	wantIDs(t, a)
	agent := example("one")
	agent.UpdatedAt = 1 // the harness decides on these itself
	lastRun := contract.Time(1)
	agent.LastRunAt = &lastRun
	saved := save(t, a, agent)

	want := example("one")
	want.State, want.Version, want.UpdatedAt = contract.AgentIdle, 1, after(1)
	if !reflect.DeepEqual(saved, want) {
		t.Errorf("Save() = %+v\nwant     %+v", saved, want)
	}
	wantStored(t, a, want)
	wantStored(t, open(t, dir), want) // and after opening the database anew
}

func TestSaveChanges(t *testing.T) {
	a := open(t, t.TempDir())
	first := save(t, a, example("one"))
	save(t, a, example("two"))
	if err := a.SetPaused(t.Context(), "one", true); err != nil {
		t.Fatal(err)
	}
	first.Name = "  Новое имя\n"
	first.Trigger = contract.Trigger{}
	first.Tools = nil
	first.State = contract.AgentRunning // an edit does not change the state
	first.Version = 7                   // nor can it choose the number
	saved := save(t, a, first)
	if saved.Name != "Новое имя" || saved.Trigger.Schedule != nil || len(saved.Tools) != 0 {
		t.Errorf("settings were not changed: %+v", saved)
	}
	if saved.State != contract.AgentPaused || saved.Version != 2 || saved.UpdatedAt != after(3) {
		t.Errorf("state %s, version %d, updated %s", saved.State, saved.Version, saved.UpdatedAt)
	}
	wantStored(t, a, saved)
	wantIDs(t, a, "two", "one") // an edit does not move an agent
}

func TestSaveDoesNotBringBackDeleted(t *testing.T) {
	a := open(t, t.TempDir())
	saved := save(t, a, example("one"))
	if err := a.Delete(t.Context(), "one"); err != nil {
		t.Fatal(err)
	}
	_, err := a.Save(t.Context(), saved)
	wantProblem(t, err, contract.AgentNotFound)
	wantIDs(t, a)
}

func TestSaveRefusesBadSettings(t *testing.T) {
	schedule := func(change func(*contract.Schedule)) func(*contract.Agent) {
		return func(a *contract.Agent) { change(a.Trigger.Schedule) }
	}
	outside := func(limit, low, high string) contract.Params {
		return contract.Params{"limit": limit, "min": low, "max": high}
	}
	zone := func(name string) func(*contract.Agent) {
		return schedule(func(s *contract.Schedule) { s.TimeZone = name })
	}
	for name, c := range map[string]struct {
		change func(*contract.Agent)
		code   string
		params contract.Params
	}{
		"no name":         {func(a *contract.Agent) { a.Name = "" }, contract.NameRequired, nil},
		"blank name":      {func(a *contract.Agent) { a.Name = " \n\u00a0" }, contract.NameRequired, nil},
		"no instructions": {func(a *contract.Agent) { a.Instructions = "\t " }, contract.InstructionsRequired, nil},
		"no steps":        {func(a *contract.Agent) { a.Limits.MaxSteps = 0 }, contract.LimitOutOfRange, outside("maxSteps", "1", "200")},
		"many steps":      {func(a *contract.Agent) { a.Limits.MaxSteps = 201 }, contract.LimitOutOfRange, outside("maxSteps", "1", "200")},
		"negative time":   {func(a *contract.Agent) { a.Limits.MaxMinutes = -1 }, contract.LimitOutOfRange, outside("maxMinutes", "1", "120")},
		"long time":       {func(a *contract.Agent) { a.Limits.MaxMinutes = 121 }, contract.LimitOutOfRange, outside("maxMinutes", "1", "120")},
		"too cheap":       {func(a *contract.Agent) { a.Limits.MaxCost = minCost - 1 }, contract.LimitOutOfRange, outside("maxCost", "0.01", "100")},
		"too expensive":   {func(a *contract.Agent) { a.Limits.MaxCost = maxCost + 1 }, contract.LimitOutOfRange, outside("maxCost", "0.01", "100")},
		"same tool twice": {func(a *contract.Agent) { a.Tools = append(a.Tools, a.Tools[0]) }, contract.ToolRepeated, contract.Params{"tool": "jira.search"}},
		"unknown model":   {func(a *contract.Agent) { a.Model = "gpt" }, contract.ModelUnknown, contract.Params{"model": "gpt"}},
		"unknown tool":    {func(a *contract.Agent) { a.Tools[0].Name = "mail.send" }, contract.ToolUnknown, contract.Params{"tool": "mail.send"}},
		"no times":        {schedule(func(s *contract.Schedule) { s.Times = nil }), contract.ScheduleEmpty, nil},
		"no weekdays":     {schedule(func(s *contract.Schedule) { s.Weekdays = nil }), contract.ScheduleEmpty, nil},
		"unknown zone":    {zone("Asia/Nowhere"), contract.TimeZoneUnknown, contract.Params{"timeZone": "Asia/Nowhere"}},
		"no zone":         {zone(""), contract.TimeZoneUnknown, contract.Params{"timeZone": ""}},
		"local zone":      {zone("Local"), contract.TimeZoneUnknown, contract.Params{"timeZone": "Local"}},
	} {
		t.Run(name, func(t *testing.T) {
			a := open(t, t.TempDir())
			saved := save(t, a, example("old"))
			for _, agent := range []contract.Agent{example("new"), example("old")} {
				c.change(&agent)
				_, err := a.Save(t.Context(), agent)
				if params := wantProblem(t, err, c.code); !reflect.DeepEqual(params, c.params) {
					t.Errorf("params = %v, want %v", params, c.params)
				}
			}
			wantIDs(t, a, "old")
			wantStored(t, a, saved)
		})
	}
}

func TestSaveAcceptsEdgesOfLimits(t *testing.T) {
	a := open(t, t.TempDir())
	for _, limits := range []contract.Limits{{MaxSteps: 1, MaxMinutes: 1, MaxCost: minCost}, {MaxSteps: 200, MaxMinutes: 120, MaxCost: maxCost}} {
		agent := example("one")
		agent.Limits = limits
		if got := save(t, a, agent).Limits; got != limits {
			t.Errorf("limits = %v, want %v", got, limits)
		}
	}
}

func TestSaveOrdersSchedule(t *testing.T) {
	a := open(t, t.TempDir())
	agent := example("one")
	times := contract.List[contract.TimeOfDay]{{Hour: 18, Minute: 30}, {Hour: 9}, {Hour: 18}, {Hour: 9}}
	agent.Trigger.Schedule.Times = slices.Clone(times)
	agent.Trigger.Schedule.Weekdays = contract.List[contract.Weekday]{6, 2, 6}
	got := save(t, a, agent).Trigger.Schedule
	if !slices.Equal(got.Times, contract.List[contract.TimeOfDay]{{Hour: 9}, {Hour: 18}, {Hour: 18, Minute: 30}}) ||
		!slices.Equal(got.Weekdays, contract.List[contract.Weekday]{2, 6}) {
		t.Errorf("schedule = %+v", got)
	}
	if !slices.Equal(agent.Trigger.Schedule.Times, times) {
		t.Error("Save changed the agent it was given")
	}
}

func TestDuplicate(t *testing.T) {
	a := open(t, t.TempDir())
	original := save(t, a, example("one"))
	original.Task = "другая задача"
	original = save(t, a, original)
	if err := a.SetPaused(t.Context(), "one", true); err != nil {
		t.Fatal(err)
	}
	original.State = contract.AgentPaused
	copied, err := a.Duplicate(t.Context(), "one", " (копия)")
	if err != nil {
		t.Fatal(err)
	}
	if copied.ID == "" || copied.ID == "one" {
		t.Errorf("id = %q", copied.ID)
	}
	want := example(copied.ID)
	want.Name, want.Task = "Сводка (копия)", "другая задача"
	want.State, want.Version, want.UpdatedAt = contract.AgentIdle, 1, after(3)
	if !reflect.DeepEqual(copied, want) {
		t.Errorf("Duplicate() = %+v\nwant          %+v", copied, want)
	}
	wantStored(t, a, want)
	wantStored(t, a, original)
	wantIDs(t, a, copied.ID, "one")

	// The two live apart.
	if err := a.Delete(t.Context(), "one"); err != nil {
		t.Fatal(err)
	}
	wantStored(t, a, want)
}

func TestSetPaused(t *testing.T) {
	a := open(t, t.TempDir())
	want := save(t, a, example("one"))
	other := save(t, a, example("two"))
	for _, paused := range []bool{true, true, false, false} {
		if err := a.SetPaused(t.Context(), "one", paused); err != nil {
			t.Fatal(err)
		}
		want.State = contract.AgentIdle
		if paused {
			want.State = contract.AgentPaused
		}
		wantStored(t, a, want) // the version and the date stay
		wantStored(t, a, other)
	}
}

func TestDelete(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, example("one"))
	save(t, a, named("one", "B"))
	two := save(t, a, example("two"))
	if err := a.Delete(t.Context(), "one"); err != nil {
		t.Fatal(err)
	}
	wantIDs(t, a, "two")
	wantStored(t, a, two)
	var versions int
	if err := a.db.Read().QueryRowContext(t.Context(), "SELECT count(*) FROM agent_versions WHERE agent_id = 'one'").Scan(&versions); err != nil {
		t.Fatal(err)
	}
	if versions != 0 {
		t.Errorf("%d versions of a deleted agent are left", versions)
	}
	if again := save(t, a, example("one")); again.Version != 1 {
		t.Errorf("version = %d, want a fresh start", again.Version)
	}
}

func TestMissingAgent(t *testing.T) {
	a := open(t, t.TempDir())
	kept := save(t, a, example("one"))
	for name, call := range map[string]func(ctx context.Context) error{
		"Get":       func(ctx context.Context) error { _, err := a.Get(ctx, "no"); return err },
		"Duplicate": func(ctx context.Context) error { _, err := a.Duplicate(ctx, "no", ""); return err },
		"Delete":    func(ctx context.Context) error { return a.Delete(ctx, "no") },
		"SetPaused": func(ctx context.Context) error { return a.SetPaused(ctx, "no", true) },
	} {
		t.Run(name, func(t *testing.T) { wantProblem(t, call(t.Context()), contract.AgentNotFound) })
	}
	wantIDs(t, a, "one")
	wantStored(t, a, kept)
}

// A failure of the database is not a problem for the user to read about.
func TestDatabaseFailures(t *testing.T) {
	a := open(t, t.TempDir())
	saved := save(t, a, example("one"))
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	for name, call := range map[string]func() error{
		"List":      func() error { _, err := a.List(ctx); return err },
		"Get":       func() error { _, err := a.Get(ctx, "one"); return err },
		"Save":      func() error { _, err := a.Save(ctx, saved); return err },
		"Duplicate": func() error { _, err := a.Duplicate(ctx, "one", ""); return err },
		"Delete":    func() error { return a.Delete(ctx, "one") },
		"SetPaused": func() error { return a.SetPaused(ctx, "one", true) },
	} {
		if err := call(); !errors.Is(err, context.Canceled) {
			t.Errorf("%s() = %v, want %v", name, err, context.Canceled)
		}
	}
	wantStored(t, a, saved)
}

func TestDamagedSettingsAreReported(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, example("one"))
	if err := a.db.Write(t.Context(), func(tx *sql.Tx) error {
		_, err := tx.ExecContext(t.Context(), `UPDATE agent_versions SET config = '{"trigger":{"kind":"later"}}'`)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	_, getErr := a.Get(t.Context(), "one")
	_, listErr := a.List(t.Context())
	for _, err := range []error{getErr, listErr} {
		if err == nil || !strings.Contains(err.Error(), "agent one") {
			t.Errorf("error = %v, want one that names the agent", err)
		}
	}
}
