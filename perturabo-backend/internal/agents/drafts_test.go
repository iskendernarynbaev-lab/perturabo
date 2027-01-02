package agents

import (
	"context"
	"database/sql"
	"errors"
	"reflect"
	"strings"
	"testing"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

func exampleDraft(id string) contract.Draft {
	return contract.Draft{
		Agent:        example(id),
		Guesses:      contract.List[contract.Guess]{{ID: "time", Field: contract.FieldTrigger, Text: "в 9:00"}},
		Missing:      contract.List[contract.Service]{contract.Telegram},
		EditedByHand: contract.List[contract.Field]{contract.FieldName, contract.FieldTools},
	}
}

func saveDraft(t *testing.T, a *Agents, draft contract.Draft) {
	t.Helper()
	if err := a.SaveDraft(t.Context(), draft); err != nil {
		t.Fatal(err)
	}
}

func wantDraft(t *testing.T, a *Agents, want contract.Draft) {
	t.Helper()
	got, err := a.Draft(t.Context(), want.Agent.ID)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("draft = %+v\nwant    %+v", got, want)
	}
}

func TestDraftIsKept(t *testing.T) {
	dir := t.TempDir()
	a := open(t, dir)
	save(t, a, example("old"))
	draft := exampleDraft("one")
	draft.Agent.State, draft.Agent.Version = contract.AgentRunning, 5 // the harness decides on these
	saveDraft(t, a, draft)
	save(t, a, example("new"))

	want := exampleDraft("one")
	want.Agent.UpdatedAt = after(2)
	wantDraft(t, a, want)
	wantDraft(t, open(t, dir), want) // and after opening the database anew
	wantStored(t, a, want.Agent)
	wantIDs(t, a, "new", "one", "old")

	want.Guesses, want.Agent.Name = contract.List[contract.Guess]{}, "Другое"
	saveDraft(t, a, want)
	want.Agent.UpdatedAt = after(4)
	wantDraft(t, a, want)
	wantIDs(t, a, "new", "one", "old") // an edit does not move it
}

func TestEmptyDraftIsKept(t *testing.T) {
	a := open(t, t.TempDir())
	saveDraft(t, a, contract.Draft{Agent: contract.Agent{ID: "one"}})
	got, err := a.Draft(t.Context(), "one")
	if err != nil || got.Agent.State != contract.AgentDraft || got.Agent.Name != "" {
		t.Errorf("draft = %+v, %v", got, err)
	}
}

func TestDraftBecomesAgent(t *testing.T) {
	a := open(t, t.TempDir())
	saveDraft(t, a, exampleDraft("one"))

	// A refused save leaves the draft alone.
	_, err := a.Save(t.Context(), named("one", ""))
	wantProblem(t, err, contract.NameRequired)
	want := exampleDraft("one")
	want.Agent.UpdatedAt = after(1)
	wantDraft(t, a, want)

	saved := save(t, a, example("one"))
	if saved.State != contract.AgentIdle || saved.Version != 1 {
		t.Errorf("saved = %+v", saved)
	}
	wantIDs(t, a, "one")
	wantDraft(t, a, contract.Draft{Agent: saved}) // no guesses any more

	// Autosave may be late. It must not undo the saving.
	late := exampleDraft("one")
	late.Agent.Name = "опоздал"
	saveDraft(t, a, late)
	wantIDs(t, a, "one")
	wantStored(t, a, saved)
}

func TestDuplicateDraft(t *testing.T) {
	a := open(t, t.TempDir())
	saveDraft(t, a, exampleDraft("one"))
	copied, err := a.Duplicate(t.Context(), "one", " (copy)")
	if err != nil {
		t.Fatal(err)
	}
	want := exampleDraft(copied.ID)
	want.Agent.Name += " (copy)"
	want.Agent.UpdatedAt = after(2)
	if copied.ID == "one" || !reflect.DeepEqual(copied, want.Agent) {
		t.Errorf("copy = %+v", copied)
	}
	wantDraft(t, a, want)
	wantIDs(t, a, copied.ID, "one")

	saveDraft(t, a, contract.Draft{Agent: contract.Agent{ID: "blank"}})
	if blank, err := a.Duplicate(t.Context(), "blank", " (copy)"); err != nil || blank.Name != "" {
		t.Errorf("copy of a nameless draft = %q, %v", blank.Name, err)
	}
}

func TestDraftIsNotAnAgentYet(t *testing.T) {
	a := open(t, t.TempDir())
	saveDraft(t, a, exampleDraft("one"))
	wantProblem(t, a.SetPaused(t.Context(), "one", true), contract.DraftNotSaved)
	wantVersions(t, a, "one")
	_, err := a.Restore(t.Context(), "one", 1)
	wantProblem(t, err, contract.VersionNotFound)
	if err := a.Delete(t.Context(), "one"); err != nil {
		t.Fatal(err)
	}
	wantIDs(t, a)
	_, err = a.Draft(t.Context(), "one")
	wantProblem(t, err, contract.AgentNotFound)
}

func TestDraftFailures(t *testing.T) {
	a := open(t, t.TempDir())
	saveDraft(t, a, exampleDraft("one"))
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	_, err := a.Draft(ctx, "one")
	for _, err := range []error{err, a.SaveDraft(ctx, exampleDraft("one"))} {
		if !errors.Is(err, context.Canceled) {
			t.Errorf("error = %v, want %v", err, context.Canceled)
		}
	}
	if err := a.db.Write(t.Context(), func(tx *sql.Tx) error {
		_, err := tx.ExecContext(t.Context(), `UPDATE drafts SET draft = '{"agent":{},"guesses":1}'`)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Draft(t.Context(), "one"); err == nil || !strings.Contains(err.Error(), "draft one") {
		t.Errorf("error = %v, want one that names the draft", err)
	}
}
