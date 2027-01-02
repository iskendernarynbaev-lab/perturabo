// Package api holds the methods the app can call.
package api

import (
	"context"
	"encoding/json"
	"errors"
	"sync/atomic"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/agents"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/rpc"
	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/store"
)

// Protocol grows with every change that an older app or harness would not understand.
const Protocol = 1

// CodeProblem marks an error whose data is a contract.Problem.
const CodeProblem = -32000

// API is the state shared by the methods.
type API struct {
	version  string
	agents   *agents.Agents
	language atomic.Pointer[string] // nil until the app says hello
}

// Register adds all methods to the server, and sends the app an "event" after
// each change of its data. version is that of the harness build.
func Register(s *rpc.Server, version string, db *store.Store) *API {
	a := &API{version: version, agents: agents.New(db, func(e contract.Event) { s.Notify("event", e) })}
	s.Handle("hello", withProblems(method(a.hello)))
	a.handle(s, "settings.setLanguage", method(a.setLanguage))
	a.handle(s, "agents.list", method(a.listAgents))
	a.handle(s, "agents.get", method(a.getAgent))
	a.handle(s, "agents.save", method(a.saveAgent))
	a.handle(s, "agents.duplicate", method(a.duplicateAgent))
	a.handle(s, "agents.delete", method(a.deleteAgent))
	a.handle(s, "agents.setPaused", method(a.setAgentPaused))
	a.handle(s, "agents.versions", method(a.agentVersions))
	a.handle(s, "agents.restore", method(a.restoreAgent))
	a.handle(s, "drafts.get", method(a.getDraft))
	a.handle(s, "drafts.save", method(a.saveDraft))
	a.handle(s, "catalog.get", method(a.catalog))
	a.handle(s, "templates.list", method(a.templates))
	a.handle(s, "connections.list", method(a.connections))
	a.handle(s, "statistics.get", method(a.statistics))
	a.handle(s, "overview.get", method(a.overview))
	for _, name := range alwaysEmpty {
		a.handle(s, name, method(emptyList))
	}
	for _, name := range notReady {
		a.handle(s, name, method(refuseNotReady))
	}
	return a
}

// handle adds a method that works only after hello.
func (a *API) handle(s *rpc.Server, name string, h rpc.Handler) {
	s.Handle(name, withProblems(func(ctx context.Context, params json.RawMessage) (any, error) {
		if a.language.Load() == nil {
			return nil, &contract.Problem{Code: contract.HelloRequired}
		}
		return h(ctx, params)
	}))
}

// withProblems lets the app see a problem. Other errors stay in the log.
func withProblems(h rpc.Handler) rpc.Handler {
	return func(ctx context.Context, params json.RawMessage) (any, error) {
		result, err := h(ctx, params)
		if p, ok := errors.AsType[*contract.Problem](err); ok {
			return nil, &rpc.Error{Code: CodeProblem, Message: p.Code, Data: p}
		}
		return result, err
	}
}

// method decodes the params for f. Missing params are the same as an empty object.
func method[P any](f func(context.Context, P) (any, error)) rpc.Handler {
	return func(ctx context.Context, raw json.RawMessage) (any, error) {
		var params P
		if raw != nil {
			if err := json.Unmarshal(raw, &params); err != nil {
				return nil, invalid(err.Error())
			}
		}
		return f(ctx, params)
	}
}

func invalid(reason string) *rpc.Error {
	return &rpc.Error{Code: rpc.CodeInvalidParams, Message: "invalid params: " + reason}
}
