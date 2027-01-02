package agents

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"reflect"
	"strings"
	"sync"
	"testing"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

func named(id, name string) contract.Agent {
	agent := example(id)
	agent.Name = name
	return agent
}

// wantVersions checks the names of all versions, the newest first.
func wantVersions(t *testing.T, a *Agents, id string, names ...string) contract.List[contract.AgentVersion] {
	t.Helper()
	list, err := a.Versions(t.Context(), id)
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for i, v := range list {
		got = append(got, v.Agent.Name)
		if v.Number != len(list)-i || v.Agent.Version != v.Number || v.Agent.UpdatedAt != v.Date {
			t.Errorf("version %d at place %d is %+v", v.Number, i, v)
		}
	}
	if !reflect.DeepEqual(got, names) {
		t.Errorf("versions = %q, want %q", got, names)
	}
	return list
}

func TestVersions(t *testing.T) {
	a := open(t, t.TempDir())
	first := save(t, a, named("one", "A"))
	save(t, a, named("other", "X"))
	save(t, a, named("one", "B"))
	if err := a.SetPaused(t.Context(), "one", true); err != nil {
		t.Fatal(err)
	}
	list := wantVersions(t, a, "one", "B", "A")
	first.State = contract.AgentPaused // the state is not a part of a version
	if want := (contract.AgentVersion{Number: 1, Date: after(1), Agent: first}); !reflect.DeepEqual(list[1], want) {
		t.Errorf("version = %+v\nwant      %+v", list[1], want)
	}
}

func TestSaveWithoutChangesAddsNothing(t *testing.T) {
	a := open(t, t.TempDir())
	saved := save(t, a, example("one"))
	same := saved
	same.Name = " " + same.Name + " "
	schedule := *same.Trigger.Schedule
	schedule.Weekdays = contract.List[contract.Weekday]{3, 2, 3} // the app keeps them in a set
	same.Trigger.Schedule = &schedule
	same.Version, same.UpdatedAt, same.State = 9, 9, contract.AgentRunning
	if got := save(t, a, same); !reflect.DeepEqual(got, saved) {
		t.Errorf("Save() = %+v\nwant     %+v", got, saved)
	}
	wantVersions(t, a, "one", "Сводка")
}

func TestEveryFieldMakesVersion(t *testing.T) {
	a := open(t, t.TempDir())
	before := save(t, a, example("one"))
	config := reflect.TypeFor[contract.AgentConfig]()
	for i := range config.NumField() {
		changed := before
		switch f := reflect.ValueOf(&changed.AgentConfig).Elem().Field(i); config.Field(i).Name {
		case "Model":
			changed.Model = "" // the default one
		case "Tools":
			changed.Tools = nil
		case "Trigger":
			changed.Trigger = contract.Trigger{}
		case "Limits":
			changed.Limits.MaxCost++
		case "Memory":
			changed.Memory = !changed.Memory
		default:
			f.SetString(f.String() + "!")
		}
		saved := save(t, a, changed)
		if saved.Version != before.Version+1 {
			t.Errorf("a change of %s made no version", config.Field(i).Name)
		}
		before = saved
	}
}

func TestRestore(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, named("one", "A"))
	save(t, a, named("one", "B"))
	if err := a.SetPaused(t.Context(), "one", true); err != nil {
		t.Fatal(err)
	}
	got, err := a.Restore(t.Context(), "one", 1)
	if err != nil {
		t.Fatal(err)
	}
	if got.Name != "A" || got.Version != 3 || got.State != contract.AgentPaused || got.UpdatedAt != after(3) {
		t.Errorf("restored = %+v", got)
	}
	wantStored(t, a, got)
	wantVersions(t, a, "one", "A", "B", "A")

	// What is current already needs no new version.
	for _, number := range []int{1, 3} {
		if again, err := a.Restore(t.Context(), "one", number); err != nil || !reflect.DeepEqual(again, got) {
			t.Errorf("Restore(%d) = %+v, %v", number, again, err)
		}
	}
	wantVersions(t, a, "one", "A", "B", "A")
}

func TestVersionsRefuse(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, named("one", "A"))
	save(t, a, named("other", "X"))
	save(t, a, named("other", "Y"))
	for _, number := range []int{-1, 0, 2} {
		_, err := a.Restore(t.Context(), "one", number)
		wantProblem(t, err, contract.VersionNotFound)
	}
	_, err := a.Restore(t.Context(), "no", 1)
	wantProblem(t, err, contract.AgentNotFound)
	_, err = a.Versions(t.Context(), "no")
	wantProblem(t, err, contract.AgentNotFound)
	wantVersions(t, a, "one", "A")

	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	_, listErr := a.Versions(ctx, "one")
	_, restoreErr := a.Restore(ctx, "one", 1)
	for _, err := range []error{listErr, restoreErr} {
		if !errors.Is(err, context.Canceled) {
			t.Errorf("error = %v, want %v", err, context.Canceled)
		}
	}
}

// An old version may break today's rules, or be unreadable.
func TestRestoreChecksOldSettings(t *testing.T) {
	a := open(t, t.TempDir())
	save(t, a, named("one", "A"))
	current := save(t, a, named("one", "B"))
	spoil := func(config string) {
		t.Helper()
		if err := a.db.Write(t.Context(), func(tx *sql.Tx) error {
			_, err := tx.ExecContext(t.Context(), "UPDATE agent_versions SET config = ? WHERE number = 1", config)
			return err
		}); err != nil {
			t.Fatal(err)
		}
	}
	spoil(`{"name":"A","instructions":"x","limits":{"maxSteps":1000,"maxMinutes":1,"maxCost":"1"},"trigger":{"kind":"chat"}}`)
	_, err := a.Restore(t.Context(), "one", 1)
	wantProblem(t, err, contract.LimitOutOfRange)
	spoil(`{"name":1}`)
	_, restoreErr := a.Restore(t.Context(), "one", 1)
	_, listErr := a.Versions(t.Context(), "one")
	for _, err := range []error{restoreErr, listErr} {
		if err == nil || !strings.Contains(err.Error(), "version 1 of agent one") {
			t.Errorf("error = %v, want one that names the version", err)
		}
	}
	wantStored(t, a, current)
}

func TestConcurrentSaves(t *testing.T) {
	a := open(t, t.TempDir())
	const saves = 20
	var wg sync.WaitGroup
	for i := range saves {
		wg.Go(func() {
			if _, err := a.Save(t.Context(), named("one", fmt.Sprint("name ", i))); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	list, err := a.Versions(t.Context(), "one")
	if err != nil {
		t.Fatal(err)
	}
	seen := map[string]bool{}
	for i, v := range list {
		if v.Number != len(list)-i {
			t.Errorf("version %d is at place %d", v.Number, i)
		}
		seen[v.Agent.Name] = true
	}
	if len(list) != saves || len(seen) != saves {
		t.Errorf("%d versions with %d names, want %d: a save was lost", len(list), len(seen), saves)
	}
}
