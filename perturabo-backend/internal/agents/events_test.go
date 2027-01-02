package agents

import (
	"context"
	"database/sql"
	"fmt"
	"reflect"
	"slices"
	"sync"
	"testing"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

// record collects events and checks that the database already knows of each.
func record(t *testing.T, a *Agents) *[]contract.Event {
	t.Helper()
	var events []contract.Event
	a.notify = func(e contract.Event) {
		events = append(events, e)
		switch e.Kind {
		case contract.AgentChanged:
			wantStored(t, a, *e.Agent)
		case contract.AgentDeleted:
			_, err := a.Get(t.Context(), e.ID)
			wantProblem(t, err, contract.AgentNotFound)
		}
	}
	return &events
}

func TestChangesSendEvents(t *testing.T) {
	a := open(t, t.TempDir())
	events := record(t, a)
	// do runs one change and returns the agent from its only event.
	do := func(name string, change func() error) contract.Agent {
		t.Helper()
		*events = nil
		if err := change(); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		if len(*events) != 1 || (*events)[0].Kind != contract.AgentChanged {
			t.Fatalf("%s sent %+v, want one change", name, *events)
		}
		return *(*events)[0].Agent
	}
	returned := func(f func() (contract.Agent, error)) func() error {
		return func() error { _, err := f(); return err }
	}
	ctx := t.Context()

	if got := do("draft", func() error { return a.SaveDraft(ctx, exampleDraft("one")) }); got.State != contract.AgentDraft {
		t.Errorf("draft = %+v", got)
	}
	do("copy of a draft", returned(func() (contract.Agent, error) { return a.Duplicate(ctx, "one", "") }))
	if got := do("create", returned(func() (contract.Agent, error) { return a.Save(ctx, named("one", "A")) })); got.Version != 1 {
		t.Errorf("created = %+v", got)
	}
	if got := do("edit", returned(func() (contract.Agent, error) { return a.Save(ctx, named("one", "B")) })); got.Name != "B" {
		t.Errorf("edited = %+v", got)
	}
	if got := do("restore", returned(func() (contract.Agent, error) { return a.Restore(ctx, "one", 1) })); got.Name != "A" || got.Version != 3 {
		t.Errorf("restored = %+v", got)
	}
	if got := do("pause", func() error { return a.SetPaused(ctx, "one", true) }); got.State != contract.AgentPaused {
		t.Errorf("paused = %+v", got)
	}
	if got := do("copy", returned(func() (contract.Agent, error) { return a.Duplicate(ctx, "one", "") })); got.ID == "one" {
		t.Errorf("copy = %+v", got)
	}

	*events = nil
	if err := a.Delete(ctx, "one"); err != nil {
		t.Fatal(err)
	}
	if want := []contract.Event{{Kind: contract.AgentDeleted, ID: "one"}}; !reflect.DeepEqual(*events, want) {
		t.Errorf("events = %+v, want %+v", *events, want)
	}
}

func TestNothingChangedSendsNothing(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, example("one"))
	events := record(t, a)
	ctx := t.Context()
	save(t, a, example("one"))
	saveDraft(t, a, exampleDraft("one")) // late
	if err := a.SetPaused(ctx, "one", false); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Restore(ctx, "one", 1); err != nil {
		t.Fatal(err)
	}
	if len(*events) != 0 {
		t.Errorf("events = %+v, want none", *events)
	}
}

func TestFailureSendsNothing(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, example("one"))
	events := record(t, a)
	failures := func(ctx context.Context, id string) map[string]error {
		_, saveErr := a.Save(ctx, contract.Agent{ID: id, Version: 1, AgentConfig: named(id, "B").AgentConfig})
		_, copyErr := a.Duplicate(ctx, id, "")
		_, restoreErr := a.Restore(ctx, id, 9)
		return map[string]error{
			"Save": saveErr, "Duplicate": copyErr, "Restore": restoreErr,
			"Delete": a.Delete(ctx, id), "SetPaused": a.SetPaused(ctx, id, true),
		}
	}
	cancelled, cancel := context.WithCancel(t.Context())
	cancel()
	for name, errs := range map[string]map[string]error{
		"missing agent": failures(t.Context(), "no"),
		"cancelled":     failures(cancelled, "one"),
	} {
		for method, err := range errs {
			if err == nil {
				t.Errorf("%s: %s() worked", name, method)
			}
		}
	}

	// The change itself goes well, but the database refuses it at the very end.
	err := a.change(t.Context(), func(tx *sql.Tx) (*contract.Event, error) {
		if _, err := tx.ExecContext(t.Context(), "PRAGMA defer_foreign_keys = 1"); err != nil {
			return nil, err
		}
		_, err := tx.ExecContext(t.Context(), "INSERT INTO agent_versions VALUES ('nobody', 1, '{}', 0)")
		return &contract.Event{Kind: contract.AgentDeleted, ID: "one"}, err
	})
	if err == nil {
		t.Error("the database accepted a version without an agent")
	}
	if len(*events) != 0 {
		t.Errorf("events = %+v, want none", *events)
	}
}

func TestEventsKeepOrderOfChanges(t *testing.T) {
	a := open(t, t.TempDir())
	var versions []int
	a.notify = func(e contract.Event) { versions = append(versions, e.Agent.Version) }
	var wg sync.WaitGroup
	for i := range 20 {
		wg.Go(func() {
			if _, err := a.Save(t.Context(), named("one", fmt.Sprint("name ", i))); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if len(versions) != 20 || !slices.IsSorted(versions) {
		t.Errorf("versions in events = %v, want 1 to 20", versions)
	}
}
