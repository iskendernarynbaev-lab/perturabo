// Package agents stores agents and the versions of their settings.
package agents

import (
	"bytes"
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"sync"
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/store"
)

// Agents works with the agents in the database.
type Agents struct {
	db     *store.Store
	notify func(contract.Event)
	now    func() time.Time

	order sync.Mutex // events go out in the order of the changes
}

// New returns the agents kept in db. notify gets an event after every change
// that has reached the database. It must not change agents itself.
func New(db *store.Store, notify func(contract.Event)) *Agents {
	return &Agents{db: db, notify: notify, now: time.Now}
}

// selectAgents reads saved agents and drafts alike. An agent is as old as its
// first version.
const selectAgents = `
SELECT id, version, state, updated_at, config FROM (
    SELECT a.id, a.version, iif(a.paused, 'paused', 'idle') AS state, a.updated_at, v.config,
        first.created_at AS created_at, a.rowid AS place
    FROM agents a
    JOIN agent_versions v ON v.agent_id = a.id AND v.number = a.version
    JOIN agent_versions first ON first.agent_id = a.id AND first.number = 1
    UNION ALL
    SELECT id, 0, 'draft', updated_at, draft ->> '$.agent', created_at, rowid FROM drafts
) `

// List returns all agents and drafts, the newest first. Editing does not move them.
func (a *Agents) List(ctx context.Context) (_ contract.List[contract.Agent], err error) {
	rows, err := a.db.Read().QueryContext(ctx, selectAgents+"ORDER BY created_at DESC, place DESC")
	if err != nil {
		return nil, fmt.Errorf("list agents: %w", err)
	}
	defer func() { err = errors.Join(err, rows.Close()) }()
	var list contract.List[contract.Agent]
	for rows.Next() {
		agent, err := scan(rows)
		if err != nil {
			return nil, fmt.Errorf("list agents: %w", err)
		}
		list = append(list, agent)
	}
	return list, rows.Err()
}

// Get returns one agent or draft.
func (a *Agents) Get(ctx context.Context, id string) (contract.Agent, error) {
	return get(ctx, a.db.Read(), id)
}

// querier is a connection or a transaction.
type querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func get(ctx context.Context, q querier, id string) (contract.Agent, error) {
	agent, err := scan(q.QueryRowContext(ctx, selectAgents+"WHERE id = ?", id))
	if errors.Is(err, sql.ErrNoRows) {
		return agent, notFound()
	}
	if err != nil {
		return agent, fmt.Errorf("get agent: %w", err)
	}
	return agent, nil
}

func notFound() error { return &contract.Problem{Code: contract.AgentNotFound} }

func scan(row interface{ Scan(to ...any) error }) (contract.Agent, error) {
	var agent contract.Agent
	var config []byte
	if err := row.Scan(&agent.ID, &agent.Version, &agent.State, &agent.UpdatedAt, &config); err != nil {
		return agent, err
	}
	if err := json.Unmarshal(config, &agent.AgentConfig); err != nil {
		return agent, fmt.Errorf("read settings of agent %s: %w", agent.ID, err)
	}
	return agent, nil
}

// Save checks the settings and stores them as a new version, unless they are the
// same as now. An agent with version 0 that is not in the database yet is
// created, and a draft with its id becomes that agent. The state and the dates that came with the agent are ignored.
func (a *Agents) Save(ctx context.Context, agent contract.Agent) (contract.Agent, error) {
	config, err := check(agent.AgentConfig)
	if err != nil {
		return contract.Agent{}, err
	}
	return a.changeAgent(ctx, func(tx *sql.Tx) (string, bool, error) {
		old, err := get(ctx, tx, agent.ID)
		if p, ok := errors.AsType[*contract.Problem](err); ok && p.Code == contract.AgentNotFound && agent.Version == 0 {
			return agent.ID, true, a.create(ctx, tx, agent.ID, config)
		}
		// An agent saved earlier but missing now was deleted. It must not come back.
		if err != nil {
			return "", false, err
		}
		if old.State == contract.AgentDraft {
			if _, err := tx.ExecContext(ctx, "DELETE FROM drafts WHERE id = ?", agent.ID); err != nil {
				return "", false, fmt.Errorf("finish draft: %w", err)
			}
			return agent.ID, true, a.create(ctx, tx, agent.ID, config)
		}
		changed, err := a.update(ctx, tx, old, config)
		return agent.ID, changed, err
	})
}

// Duplicate creates a new agent with the same settings, adding suffix to the
// name. The copy is not paused and starts its own history. A copy of a draft is
// a draft.
func (a *Agents) Duplicate(ctx context.Context, id, suffix string) (contract.Agent, error) {
	return a.changeAgent(ctx, func(tx *sql.Tx) (string, bool, error) {
		agent, err := get(ctx, tx, id)
		if err != nil {
			return "", false, err
		}
		if agent.State == contract.AgentDraft {
			newID, err := a.duplicateDraft(ctx, tx, id, suffix)
			return newID, true, err
		}
		agent.Name += suffix
		newID := rand.Text()
		return newID, true, a.create(ctx, tx, newID, agent.AgentConfig)
	})
}

// change runs f in a transaction. The event of f, if any, goes out only after
// everything is in the database.
func (a *Agents) change(ctx context.Context, f func(tx *sql.Tx) (*contract.Event, error)) error {
	a.order.Lock()
	defer a.order.Unlock()
	var event *contract.Event
	err := a.db.Write(ctx, func(tx *sql.Tx) (err error) {
		event, err = f(tx)
		return err
	})
	if err != nil {
		return err
	}
	if event != nil {
		a.notify(*event)
	}
	return nil
}

// changeAgent is change for one agent. It returns the agent whose id f gave, as
// it is in the database.
func (a *Agents) changeAgent(ctx context.Context, f func(tx *sql.Tx) (id string, changed bool, err error)) (agent contract.Agent, err error) {
	err = a.change(ctx, func(tx *sql.Tx) (*contract.Event, error) {
		id, changed, err := f(tx)
		if err != nil {
			return nil, err
		}
		agent, err = get(ctx, tx, id)
		if err != nil || !changed {
			return nil, err
		}
		return &contract.Event{Kind: contract.AgentChanged, Agent: &agent}, nil
	})
	if err != nil {
		return contract.Agent{}, err
	}
	return agent, nil
}

func (a *Agents) create(ctx context.Context, tx *sql.Tx, id string, config contract.AgentConfig) error {
	if _, err := tx.ExecContext(ctx, "INSERT INTO agents (id, version, updated_at) VALUES (?, 0, 0)", id); err != nil {
		return fmt.Errorf("create agent: %w", err)
	}
	return a.addVersion(ctx, tx, id, 1, config)
}

// update adds a version if config differs from the current one.
func (a *Agents) update(ctx context.Context, tx *sql.Tx, old contract.Agent, config contract.AgentConfig) (changed bool, err error) {
	// Equal settings have equal JSON: check puts lists in order, and maps are sorted.
	before, err := json.Marshal(old.AgentConfig)
	if err != nil {
		return false, fmt.Errorf("compare settings: %w", err)
	}
	after, err := json.Marshal(config)
	if err != nil {
		return false, fmt.Errorf("compare settings: %w", err)
	}
	if bytes.Equal(before, after) {
		return false, nil
	}
	return true, a.addVersion(ctx, tx, old.ID, old.Version+1, config)
}

func (a *Agents) addVersion(ctx context.Context, tx *sql.Tx, id string, number int, config contract.AgentConfig) error {
	data, err := json.Marshal(config)
	if err != nil {
		return fmt.Errorf("write settings: %w", err)
	}
	now := int64(contract.TimeOf(a.now()))
	if _, err := tx.ExecContext(ctx, "INSERT INTO agent_versions (agent_id, number, config, created_at) VALUES (?, ?, ?, ?)",
		id, number, string(data), now); err != nil {
		return fmt.Errorf("add version: %w", err)
	}
	if _, err := tx.ExecContext(ctx, "UPDATE agents SET version = ?, updated_at = ? WHERE id = ?", number, now, id); err != nil {
		return fmt.Errorf("update agent: %w", err)
	}
	return nil
}

// Delete removes the agent with all its versions, or the draft.
func (a *Agents) Delete(ctx context.Context, id string) error {
	return a.change(ctx, func(tx *sql.Tx) (*contract.Event, error) {
		if _, err := get(ctx, tx, id); err != nil {
			return nil, err
		}
		for _, query := range []string{"DELETE FROM agents WHERE id = ?", "DELETE FROM drafts WHERE id = ?"} {
			if _, err := tx.ExecContext(ctx, query, id); err != nil {
				return nil, fmt.Errorf("delete agent: %w", err)
			}
		}
		return &contract.Event{Kind: contract.AgentDeleted, ID: id}, nil
	})
}

// SetPaused pauses the agent or lets it work again. It is not a new version.
func (a *Agents) SetPaused(ctx context.Context, id string, paused bool) error {
	_, err := a.changeAgent(ctx, func(tx *sql.Tx) (string, bool, error) {
		agent, err := get(ctx, tx, id)
		if err != nil {
			return "", false, err
		}
		if agent.State == contract.AgentDraft {
			return "", false, &contract.Problem{Code: contract.DraftNotSaved}
		}
		if _, err := tx.ExecContext(ctx, "UPDATE agents SET paused = ? WHERE id = ?", paused, id); err != nil {
			return "", false, fmt.Errorf("pause agent: %w", err)
		}
		return id, paused != (agent.State == contract.AgentPaused), nil
	})
	return err
}
