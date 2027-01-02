package agents

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

// Versions returns every saved version of the agent, the newest first. Each
// holds the agent as it was, but in its current state. A draft has none.
func (a *Agents) Versions(ctx context.Context, id string) (_ contract.List[contract.AgentVersion], err error) {
	current, err := a.Get(ctx, id)
	if err != nil {
		return nil, err
	}
	rows, err := a.db.Read().QueryContext(ctx,
		"SELECT number, created_at, config FROM agent_versions WHERE agent_id = ? ORDER BY number DESC", id)
	if err != nil {
		return nil, fmt.Errorf("list versions: %w", err)
	}
	defer func() { err = errors.Join(err, rows.Close()) }()
	var list contract.List[contract.AgentVersion]
	for rows.Next() {
		var v contract.AgentVersion
		var config []byte
		if err := rows.Scan(&v.Number, &v.Date, &config); err != nil {
			return nil, fmt.Errorf("list versions: %w", err)
		}
		v.Agent = contract.Agent{ID: id, State: current.State, Version: v.Number, UpdatedAt: v.Date}
		if err := json.Unmarshal(config, &v.Agent.AgentConfig); err != nil {
			return nil, fmt.Errorf("read version %d of agent %s: %w", v.Number, id, err)
		}
		list = append(list, v)
	}
	return list, rows.Err()
}

// Restore makes the settings of an old version current again, as a new version.
// The history stays whole.
func (a *Agents) Restore(ctx context.Context, id string, number int) (contract.Agent, error) {
	return a.changeAgent(ctx, func(tx *sql.Tx) (string, bool, error) {
		current, err := get(ctx, tx, id)
		if err != nil {
			return "", false, err
		}
		var data []byte
		err = tx.QueryRowContext(ctx, "SELECT config FROM agent_versions WHERE agent_id = ? AND number = ?", id, number).Scan(&data)
		if errors.Is(err, sql.ErrNoRows) {
			return "", false, &contract.Problem{Code: contract.VersionNotFound}
		}
		if err != nil {
			return "", false, fmt.Errorf("get version: %w", err)
		}
		var config contract.AgentConfig
		if err := json.Unmarshal(data, &config); err != nil {
			return "", false, fmt.Errorf("read version %d of agent %s: %w", number, id, err)
		}
		// The rules may have become stricter since then.
		if config, err = check(config); err != nil {
			return "", false, err
		}
		changed, err := a.update(ctx, tx, current, config)
		return id, changed, err
	})
}
