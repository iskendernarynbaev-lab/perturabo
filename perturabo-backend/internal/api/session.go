package api

import (
	"context"
	"strconv"

	"github.com/iskendernarynbaev-lab/perturabo/perturabo-backend/internal/contract"
)

type helloParams struct {
	Protocol int    `json:"protocol"`
	Language string `json:"language"`
}

type helloResult struct {
	Protocol int    `json:"protocol"`
	Version  string `json:"version"`
}

// hello opens the session. The app waits for its answer before other calls.
func (a *API) hello(ctx context.Context, p helloParams) (any, error) {
	if p.Protocol <= 0 {
		return nil, invalid("protocol is required")
	}
	if p.Protocol != Protocol {
		return nil, &contract.Problem{Code: contract.ProtocolMismatch, Params: contract.Params{
			"app": strconv.Itoa(p.Protocol), "harness": strconv.Itoa(Protocol),
		}}
	}
	if _, err := a.setLanguage(ctx, languageParams{p.Language}); err != nil {
		return nil, err
	}
	return helloResult{Protocol: Protocol, Version: a.version}, nil
}

type languageParams struct {
	Language string `json:"language"`
}

func (a *API) setLanguage(_ context.Context, p languageParams) (any, error) {
	if p.Language != "ru" && p.Language != "en" {
		return nil, invalid("language must be ru or en")
	}
	a.language.Store(&p.Language)
	return nil, nil
}

// Language is the one chosen in the app: "ru" or "en". It is "en" before hello.
func (a *API) Language() string {
	if l := a.language.Load(); l != nil {
		return *l
	}
	return "en"
}
