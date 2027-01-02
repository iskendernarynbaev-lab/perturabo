package api

import (
	"context"
	"time"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/agents"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

// notReady are the methods of later steps. The app shows them as coming soon.
var notReady = []string{
	"drafts.build", "drafts.proposeEdit", "drafts.test",
	"runs.start", "runs.stop", "runs.steps",
	"groups.get", "groups.create", "groups.build", "groups.save", "groups.delete", "groups.start", "groups.stop",
	"approvals.approve", "approvals.reject",
	"connections.check", "connections.save", "connections.delete",
	"telegram.findChat", "telegram.sendTest",
}

// alwaysEmpty are the lists that nothing can fill yet.
var alwaysEmpty = []string{"runs.list", "groups.list", "approvals.list"}

func refuseNotReady(context.Context, struct{}) (any, error) {
	return nil, &contract.Problem{Code: contract.NotReady}
}

func emptyList(context.Context, struct{}) (any, error) { return contract.List[struct{}]{}, nil }

func (a *API) catalog(context.Context, struct{}) (any, error) { return agents.Catalog(), nil }

// zoneParams carry the time zone of the user. It may change while the harness
// runs, and the harness would not notice.
type zoneParams struct {
	TimeZone string `json:"timeZone"`
}

func (a *API) templates(_ context.Context, p zoneParams) (any, error) {
	return agents.Templates(a.Language(), p.TimeZone, time.Now())
}

func (a *API) connections(context.Context, struct{}) (any, error) {
	var list contract.List[contract.Connection]
	for _, s := range []contract.Service{contract.Jira, contract.Telegram, contract.Model} {
		list = append(list, contract.Connection{ID: string(s), Service: s, State: contract.NotConnected})
	}
	return list, nil
}

func (a *API) statistics(ctx context.Context, p zoneParams) (any, error) {
	zone, err := agents.Zone(p.TimeZone)
	if err != nil {
		return nil, err
	}
	list, err := a.agents.List(ctx)
	if err != nil {
		return nil, err
	}
	return contract.Statistics{Created: len(list), Week: week(time.Now().In(zone))}, nil
}

// week returns the seven days that end with now, without runs.
func week(now time.Time) contract.List[contract.Day] {
	year, month, day := now.Date()
	var days contract.List[contract.Day]
	for ago := 6; ago >= 0; ago-- {
		days = append(days, contract.Day{Date: contract.TimeOf(time.Date(year, month, day-ago, 0, 0, 0, 0, now.Location()))})
	}
	return days
}

func (a *API) overview(ctx context.Context, _ struct{}) (any, error) {
	list, err := a.agents.List(ctx)
	if err != nil {
		return nil, err
	}
	var overview contract.Overview
	for _, agent := range list {
		if agent.State != contract.AgentDraft && agent.State != contract.AgentPaused {
			overview.CanPause = true
		}
	}
	return overview, nil
}
