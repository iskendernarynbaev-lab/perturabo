package api

import (
	"context"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

type agentParams struct {
	ID string `json:"id"`
}

func (a *API) listAgents(ctx context.Context, _ struct{}) (any, error) {
	return a.agents.List(ctx)
}

func (a *API) getAgent(ctx context.Context, p agentParams) (any, error) {
	return a.agents.Get(ctx, p.ID)
}

func (a *API) saveAgent(ctx context.Context, p struct {
	Agent contract.Agent `json:"agent"`
}) (any, error) {
	if p.Agent.ID == "" {
		return nil, invalid("agent.id is required")
	}
	return a.agents.Save(ctx, p.Agent)
}

func (a *API) duplicateAgent(ctx context.Context, p agentParams) (any, error) {
	suffix := " (copy)"
	if a.Language() == "ru" {
		suffix = " (копия)"
	}
	return a.agents.Duplicate(ctx, p.ID, suffix)
}

func (a *API) deleteAgent(ctx context.Context, p agentParams) (any, error) {
	return nil, a.agents.Delete(ctx, p.ID)
}

func (a *API) setAgentPaused(ctx context.Context, p struct {
	ID     string `json:"id"`
	Paused *bool  `json:"paused"`
}) (any, error) {
	if p.Paused == nil {
		return nil, invalid("paused is required")
	}
	return nil, a.agents.SetPaused(ctx, p.ID, *p.Paused)
}

func (a *API) agentVersions(ctx context.Context, p agentParams) (any, error) {
	return a.agents.Versions(ctx, p.ID)
}

func (a *API) restoreAgent(ctx context.Context, p struct {
	ID      string `json:"id"`
	Version int    `json:"version"`
}) (any, error) {
	return a.agents.Restore(ctx, p.ID, p.Version)
}

func (a *API) getDraft(ctx context.Context, p agentParams) (any, error) {
	return a.agents.Draft(ctx, p.ID)
}

func (a *API) saveDraft(ctx context.Context, p struct {
	Draft contract.Draft `json:"draft"`
}) (any, error) {
	if p.Draft.Agent.ID == "" {
		return nil, invalid("draft.agent.id is required")
	}
	return nil, a.agents.SaveDraft(ctx, p.Draft)
}
