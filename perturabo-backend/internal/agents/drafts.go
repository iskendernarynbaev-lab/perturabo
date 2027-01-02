package agents

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

// SaveDraft stores an unfinished agent, whatever is missing in it. A draft that
// arrives after its agent was saved is late and changes nothing.
func (a *Agents) SaveDraft(ctx context.Context, draft contract.Draft) error {
	_, err := a.changeAgent(ctx, func(tx *sql.Tx) (string, bool, error) {
		old, err := get(ctx, tx, draft.Agent.ID)
		switch p, missing := errors.AsType[*contract.Problem](err); {
		case missing && p.Code == contract.AgentNotFound:
		case err != nil:
			return "", false, err
		case old.State != contract.AgentDraft:
			return old.ID, false, nil
		}
		return draft.Agent.ID, true, a.putDraft(ctx, tx, draft)
	})
	return err
}

func (a *Agents) putDraft(ctx context.Context, tx *sql.Tx, draft contract.Draft) error {
	now := contract.TimeOf(a.now())
	draft.Agent.State, draft.Agent.Version, draft.Agent.UpdatedAt = contract.AgentDraft, 0, now
	draft.Agent.LastRunAt = nil
	data, err := json.Marshal(draft)
	if err != nil {
		return fmt.Errorf("write draft: %w", err)
	}
	if _, err := tx.ExecContext(ctx, `
INSERT INTO drafts (id, draft, created_at, updated_at) VALUES (?1, ?2, ?3, ?3)
ON CONFLICT (id) DO UPDATE SET draft = excluded.draft, updated_at = excluded.updated_at`,
		draft.Agent.ID, string(data), int64(now)); err != nil {
		return fmt.Errorf("save draft: %w", err)
	}
	return nil
}

// Draft returns a draft. For a saved agent it is one without guesses.
func (a *Agents) Draft(ctx context.Context, id string) (contract.Draft, error) {
	draft, err := getDraft(ctx, a.db.Read(), id)
	if !errors.Is(err, sql.ErrNoRows) {
		return draft, err
	}
	agent, err := a.Get(ctx, id)
	return contract.Draft{Agent: agent}, err
}

// getDraft returns sql.ErrNoRows if there is none.
func getDraft(ctx context.Context, q querier, id string) (contract.Draft, error) {
	var draft contract.Draft
	var data []byte
	if err := q.QueryRowContext(ctx, "SELECT draft FROM drafts WHERE id = ?", id).Scan(&data); err != nil {
		return draft, fmt.Errorf("get draft: %w", err)
	}
	if err := json.Unmarshal(data, &draft); err != nil {
		return draft, fmt.Errorf("read draft %s: %w", id, err)
	}
	return draft, nil
}

func (a *Agents) duplicateDraft(ctx context.Context, tx *sql.Tx, id, suffix string) (newID string, err error) {
	draft, err := getDraft(ctx, tx, id)
	if err != nil {
		return "", err
	}
	draft.Agent.ID = rand.Text()
	if draft.Agent.Name != "" {
		draft.Agent.Name += suffix
	}
	return draft.Agent.ID, a.putDraft(ctx, tx, draft)
}
